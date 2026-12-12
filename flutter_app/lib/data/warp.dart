import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'take.dart';
import 'take_processor.dart' show decodePcm, wavHeader;

/// How speed and pitch are changed.
enum WarpMode {
  tape(
    'Tape',
    'Speed and pitch move together, like a tape or a record. Cleanest sound.',
  ),
  beats(
    'Beats',
    'Speed and pitch are independent. Short grains keep drums and speech sharp.',
  ),
  tones(
    'Tones',
    'Speed and pitch are independent. Long grains keep sustained notes smooth.',
  );

  const WarpMode(this.label, this.description);
  final String label;
  final String description;

  /// Grain length and search range of the time-stretcher, in seconds.
  double get grainSeconds => this == WarpMode.tones ? 0.085 : 0.03;
  double get searchSeconds => this == WarpMode.tones ? 0.02 : 0.008;
}

/// Speed and pitch change of a take.
class WarpSettings {
  const WarpSettings({
    this.speed = 1,
    this.semitones = 0,
    this.mode = WarpMode.tape,
  });

  static const none = WarpSettings();
  static const minSpeed = 0.5;
  static const maxSpeed = 2.0;
  static const maxSemitones = 12.0;

  /// Playback speed: 2 is twice as fast (half as long).
  final double speed;

  /// Pitch shift. Ignored in [WarpMode.tape], where pitch follows [speed].
  final double semitones;
  final WarpMode mode;

  /// The pitch change that is actually heard, in semitones.
  double get effectiveSemitones =>
      mode == WarpMode.tape ? 12 * math.log(speed) / math.ln2 : semitones;

  bool get active => speed != 1 || (mode != WarpMode.tape && semitones != 0);

  /// How fast the resampler reads its input.
  double get _pitchRatio => math.pow(2, effectiveSemitones / 12).toDouble();

  /// Output length over input length of the time-stretch stage.
  double get _stretch => mode == WarpMode.tape ? 1 : _pitchRatio / speed;

  @override
  bool operator ==(Object other) =>
      other is WarpSettings &&
      other.speed == speed &&
      other.semitones == semitones &&
      other.mode == mode;

  @override
  int get hashCode => Object.hash(speed, semitones, mode);
}

const _chunkFrames = 16384;

/// Warps [frames] frames of [source] starting at [start] and writes the
/// result to [destination] as a 32-bit float WAV. Returns its length in
/// frames. Works in a stream: memory use does not grow with the take.
Future<int> warpFile({
  required String source,
  required WavInfo info,
  required int start,
  required int frames,
  required WarpSettings warp,
  required String destination,
}) async {
  final input = _Reader(source, info, start, frames);
  try {
    if (warp.mode == WarpMode.tape) {
      return await _resample(input, warp._pitchRatio, destination);
    }
    // Stretch to the length that the pitch resampler will then undo.
    final stretched = '$destination.stretch';
    try {
      final count = await _stretch(input, warp, stretched);
      if (warp._pitchRatio == 1) {
        await File(stretched).rename(destination);
        return count;
      }
      final middle = _Reader(
        stretched,
        WavInfo(info.channels, info.sampleRate, 32, count),
        0,
        count,
      );
      try {
        return await _resample(middle, warp._pitchRatio, destination);
      } finally {
        await middle.close();
      }
    } finally {
      final temp = File(stretched);
      if (await temp.exists()) await temp.delete();
    }
  } finally {
    await input.close();
  }
}

/// Random access to a region of a WAV file through a sliding window, for
/// algorithms that move forward through the audio but look a little back
/// and ahead. Frames outside the region read as silence.
class _Reader {
  _Reader(this.path, this.info, this.start, this.frames);

  final String path;
  final WavInfo info;
  final int start;
  final int frames;

  RandomAccessFile? _file;
  Float64List _buffer = Float64List(0);
  int _first = 0; // region frame held at _buffer[0]

  int get channels => info.channels;
  int get _held => _buffer.length ~/ channels;

  /// Makes region frames [from, to) available to [at].
  Future<void> ensure(int from, int to) async {
    from = from.clamp(0, frames);
    to = to.clamp(from, frames);
    if (from >= _first && to <= _first + _held) return;

    final file = _file ??= await File(path).open();
    final blockAlign = channels * info.bitDepth ~/ 8;
    // Read ahead generously: the callers move forward.
    final end = math.min(frames, math.max(to, from + _chunkFrames));
    final next = Float64List((end - from) * channels);
    // Keep what is already decoded and still wanted.
    var have = 0;
    if (from >= _first && from < _first + _held) {
      have = _first + _held - from;
      next.setRange(0, have * channels, _buffer, (from - _first) * channels);
    }
    final want = end - from - have;
    if (want > 0) {
      await file.setPosition(
        WavInfo.headerSize + (start + from + have) * blockAlign,
      );
      final bytes = await file.read(want * blockAlign);
      final got = bytes.length ~/ blockAlign;
      next.setRange(
        have * channels,
        (have + got) * channels,
        decodePcm(bytes, got * channels, info.bitDepth),
      );
    }
    _buffer = next;
    _first = from;
  }

  double at(int frame, int channel) {
    final i = frame - _first;
    if (i < 0 || i >= _held) return 0;
    return _buffer[i * channels + channel];
  }

  Future<void> close() async => _file?.close();
}

/// Collects output frames and writes them as a float WAV; the header is
/// written last, once the length is known.
class _Writer {
  _Writer(this.path, this.channels, this.sampleRate);

  final String path;
  final int channels;
  final int sampleRate;
  late final RandomAccessFile _file;
  int frames = 0;

  Future<void> open() async {
    _file = await File(path).open(mode: FileMode.write);
    await _file.writeFrom(Uint8List(WavInfo.headerSize));
  }

  Future<void> write(Float64List samples, int count) async {
    final bytes = ByteData(count * channels * 4);
    for (var i = 0; i < count * channels; i++) {
      bytes.setFloat32(i * 4, samples[i], Endian.little);
    }
    await _file.writeFrom(bytes.buffer.asUint8List());
    frames += count;
  }

  Future<void> close() async {
    await _file.setPosition(0);
    await _file.writeFrom(wavHeader(channels, sampleRate, 32, frames));
    await _file.close();
  }
}

// ---------------------------------------------------------------------------
// Resampling: windowed-sinc interpolation, read at `ratio` input frames per
// output frame. Above 1 the kernel's cutoff drops with the ratio so nothing
// folds back as aliasing.

const _taps = 32;
const _phases = 512;

Float64List _sincTable(double ratio) {
  final cutoff = 0.95 * math.min(1.0, 1 / ratio);
  const half = _taps ~/ 2;
  final table = Float64List((_phases + 1) * _taps);
  for (var p = 0; p <= _phases; p++) {
    final frac = p / _phases;
    var sum = 0.0;
    for (var k = 0; k < _taps; k++) {
      final x = (k - (half - 1)) - frac;
      final sinc = x == 0
          ? 1.0
          : math.sin(math.pi * cutoff * x) / (math.pi * cutoff * x);
      final w = (x + half) / _taps;
      // Blackman-Harris window over the kernel's span.
      final window = w <= 0 || w >= 1
          ? 0.0
          : 0.35875 -
                0.48829 * math.cos(2 * math.pi * w) +
                0.14128 * math.cos(4 * math.pi * w) -
                0.01168 * math.cos(6 * math.pi * w);
      final v = cutoff * sinc * window;
      table[p * _taps + k] = v;
      sum += v;
    }
    // Unity gain at DC for every phase.
    for (var k = 0; k < _taps; k++) {
      table[p * _taps + k] /= sum;
    }
  }
  return table;
}

Future<int> _resample(_Reader input, double ratio, String destination) async {
  final channels = input.channels;
  final total = math.max(1, (input.frames / ratio).floor());
  final table = _sincTable(ratio);
  const half = _taps ~/ 2;
  final out = _Writer(destination, channels, input.info.sampleRate);
  await out.open();
  try {
    final block = Float64List(_chunkFrames * channels);
    final coeff = Float64List(_taps);
    for (var done = 0; done < total; done += _chunkFrames) {
      final count = math.min(_chunkFrames, total - done);
      await input.ensure(
        (done * ratio).floor() - half,
        ((done + count) * ratio).ceil() + half + 1,
      );
      for (var j = 0; j < count; j++) {
        final pos = (done + j) * ratio;
        final i = pos.floor();
        final phase = (pos - i) * _phases;
        final p = phase.floor();
        final blend = phase - p;
        for (var k = 0; k < _taps; k++) {
          final a = table[p * _taps + k];
          coeff[k] = a + (table[(p + 1) * _taps + k] - a) * blend;
        }
        final first = i - (half - 1);
        for (var c = 0; c < channels; c++) {
          var acc = 0.0;
          for (var k = 0; k < _taps; k++) {
            acc += coeff[k] * input.at(first + k, c);
          }
          block[j * channels + c] = acc;
        }
      }
      await out.write(block, count);
    }
  } finally {
    await out.close();
  }
  return out.frames;
}

// ---------------------------------------------------------------------------
// Time-stretching: WSOLA. The output is built from overlapping grains of the
// input. Each grain is taken from near where the new tempo says it should
// come from, nudged within a small range to the spot whose waveform best
// continues the previous grain, so the overlaps add up without phasing.

/// The match is scored on a thinned-out signal; exact enough to line up
/// waveforms, and what keeps this usable on a phone.
const _matchStride = 3;
const _searchStep = 2;

Future<int> _stretch(
  _Reader input,
  WarpSettings warp,
  String destination,
) async {
  final channels = input.channels;
  final rate = input.info.sampleRate;
  final factor = warp._stretch;
  final hop = math.max(16, (warp.mode.grainSeconds * rate / 2).round());
  final grain = hop * 2;
  final search = (warp.mode.searchSeconds * rate).round();
  final total = math.max(1, (input.frames * factor).round());

  final window = Float64List(grain);
  for (var n = 0; n < grain; n++) {
    window[n] = 0.5 - 0.5 * math.cos(2 * math.pi * n / grain);
  }

  final out = _Writer(destination, channels, rate);
  await out.open();
  try {
    // Second half of the previous grain, waiting for the next one's first half.
    final tail = Float64List(hop * channels);
    final block = Float64List(hop * channels);
    var previous = 0;
    for (var k = 0; out.frames < total; k++) {
      final ideal = (k * hop / factor).round();
      var pos = ideal;
      if (k > 0) {
        // Where the previous grain would simply have carried on.
        final natural = previous + hop;
        await input.ensure(
          math.min(natural, ideal - search),
          math.max(natural, ideal + search) + grain,
        );
        pos = _bestMatch(input, natural, ideal, search, hop);
      } else {
        await input.ensure(0, grain);
      }

      for (var n = 0; n < hop; n++) {
        // The very first grain has nothing to cross-fade from.
        final rise = k == 0 ? 1.0 : window[n];
        final fall = window[n + hop];
        for (var c = 0; c < channels; c++) {
          final i = n * channels + c;
          block[i] = tail[i] + input.at(pos + n, c) * rise;
          tail[i] = input.at(pos + hop + n, c) * fall;
        }
      }
      await out.write(block, math.min(hop, total - out.frames));
      previous = pos;
    }
  } finally {
    await out.close();
  }
  return out.frames;
}

/// The grain start within [search] of [ideal] whose first [length] frames
/// look most like the audio at [natural].
int _bestMatch(_Reader input, int natural, int ideal, int search, int length) {
  final channels = input.channels;
  double mono(int frame) {
    var sum = 0.0;
    for (var c = 0; c < channels; c++) {
      sum += input.at(frame, c);
    }
    return sum;
  }

  final count = length ~/ _matchStride;
  final reference = Float64List(count);
  for (var n = 0; n < count; n++) {
    reference[n] = mono(natural + n * _matchStride);
  }

  double score(int start) {
    var dot = 0.0;
    var energy = 1e-12;
    for (var n = 0; n < count; n++) {
      final s = mono(start + n * _matchStride);
      dot += reference[n] * s;
      energy += s * s;
    }
    // Normalised, so a loud passage does not win just by being loud.
    return dot / math.sqrt(energy);
  }

  var best = ideal;
  var bestScore = double.negativeInfinity;
  void consider(int start) {
    final s = score(start);
    if (s > bestScore) {
      bestScore = s;
      best = start;
    }
  }

  for (var d = -search; d <= search; d += _searchStep) {
    consider(ideal + d);
  }
  // The coarse pass skipped every other position: check the neighbours.
  final coarse = best;
  consider(coarse - 1);
  consider(coarse + 1);
  return best;
}
