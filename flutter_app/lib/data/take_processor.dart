import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'take.dart';
import 'tape_effect.dart';
import 'warp.dart';

/// What to do to a take. Frames are counted from the start of the source.
class ProcessParams {
  const ProcessParams({
    required this.startFrame,
    required this.endFrame,
    this.fadeInFrames = 0,
    this.fadeOutFrames = 0,
    this.normalize = false,
    this.tape = TapePreset.off,
    this.warp = WarpSettings.none,
  });

  /// Kept region: [startFrame, endFrame).
  final int startFrame;
  final int endFrame;
  final int fadeInFrames;
  final int fadeOutFrames;

  /// Raise (or lower) the loudest peak of the kept region to [normalizeTargetDb].
  final bool normalize;

  /// Tape colour, applied after the crop and before normalisation and fades.
  final TapePreset tape;

  /// Speed and pitch change, applied to the kept region before anything else.
  /// Fade lengths count frames of the result.
  final WarpSettings warp;

  /// Just below full scale, so later lossy encoding does not clip.
  static const normalizeTargetDb = -1.0;
}

class ProcessResult {
  const ProcessResult(this.frames, this.peaks);
  final int frames;

  /// Waveform overview of the result, linear 0..1.
  final List<double> peaks;
}

const _chunkFrames = 32768;
const _peakBuckets = 300;

/// Renders [sources] (the WAV files of one take) into [destinations] with
/// crop, speed / pitch, tape colour, normalisation and fades applied. The sources are never modified.
///
/// All files get the same gain so the balance between channels of a
/// split-mono take is preserved. Runs file IO and sample maths in the calling
/// isolate — call it through `Isolate.run` from the UI.
Future<ProcessResult> renderProcessed(
  List<String> sources,
  List<String> destinations,
  ProcessParams params,
) async {
  final infos = <WavInfo>[];
  for (final path in sources) {
    final info = await WavInfo.read(File(path));
    if (info == null) throw FormatException('Not a Reco WAV file: $path');
    infos.add(info);
  }
  final total = infos.map((i) => i.frames).reduce(math.min);
  final start = params.startFrame.clamp(0, total);
  final end = params.endFrame.clamp(start, total);
  final frames = end - start;
  if (frames == 0) throw ArgumentError('The selection is empty');
  final outBits = [for (final info in infos) info.bitDepth];

  if (!params.warp.active) {
    return _renderRegion(
      sources,
      infos,
      outBits,
      destinations,
      start,
      frames,
      params,
    );
  }

  // Speed / pitch first, into temporary float files; everything else then
  // runs on those, so tape colour, gain and fades act on the final timing.
  final warped = [for (final d in destinations) '$d.warp'];
  try {
    final warpedInfos = <WavInfo>[];
    for (var i = 0; i < sources.length; i++) {
      final count = await warpFile(
        source: sources[i],
        info: infos[i],
        start: start,
        frames: frames,
        warp: params.warp,
        destination: warped[i],
      );
      warpedInfos.add(
        WavInfo(infos[i].channels, infos[i].sampleRate, 32, count),
      );
    }
    final warpedFrames = warpedInfos.map((i) => i.frames).reduce(math.min);
    return await _renderRegion(
      warped,
      warpedInfos,
      outBits,
      destinations,
      0,
      warpedFrames,
      params,
    );
  } finally {
    for (final path in warped) {
      final file = File(path);
      if (await file.exists()) await file.delete();
    }
  }
}

/// Tape colour, gain and fades over [frames] frames of [sources] starting at
/// [start], written to [destinations] with bit depths [outBits].
Future<ProcessResult> _renderRegion(
  List<String> sources,
  List<WavInfo> infos,
  List<int> outBits,
  List<String> destinations,
  int start,
  int frames,
  ProcessParams params,
) async {
  TapeProcessor? makeTape(int file) {
    final settings = params.tape.settings;
    return settings == null
        ? null
        : TapeProcessor(
            settings,
            infos[file].sampleRate,
            infos[file].channels,
            seed: file,
          );
  }

  // Measuring pass. Needed for normalisation, and with tape also to keep the
  // head bump and hiss from pushing the result past full scale. The tape
  // processor is deterministic, so this pass sees what the next one writes.
  var gain = 1.0;
  final tapeOn = params.tape != TapePreset.off;
  if (params.normalize || tapeOn) {
    var peak = 0.0;
    for (var i = 0; i < sources.length; i++) {
      final tape = makeTape(i);
      await _forEachChunk(sources[i], infos[i], start, frames, (
        samples,
        first,
      ) {
        tape?.process(samples, first);
        for (final s in samples) {
          peak = math.max(peak, s.abs());
        }
      });
    }
    if (params.normalize) {
      // Pure silence stays silence instead of being multiplied by infinity.
      if (peak > 0) {
        gain = math.pow(10, ProcessParams.normalizeTargetDb / 20) / peak;
      }
    } else if (peak > 1) {
      gain = 1 / peak;
    }
  }

  // Fades may not overlap: shrink both proportionally if they would.
  var fadeIn = params.fadeInFrames.clamp(0, frames);
  var fadeOut = params.fadeOutFrames.clamp(0, frames);
  if (fadeIn + fadeOut > frames) {
    final scale = frames / (fadeIn + fadeOut);
    fadeIn = (fadeIn * scale).floor();
    fadeOut = (fadeOut * scale).floor();
  }

  final peaks = List<double>.filled(math.min(_peakBuckets, frames), 0);
  for (var i = 0; i < sources.length; i++) {
    final info = infos[i];
    final tape = makeTape(i);
    final out = await File(destinations[i]).open(mode: FileMode.write);
    try {
      await out.writeFrom(
        wavHeader(info.channels, info.sampleRate, outBits[i], frames),
      );
      await _forEachChunk(sources[i], info, start, frames, (
        samples,
        first,
      ) async {
        tape?.process(samples, first);
        final channels = info.channels;
        for (var f = 0; f < samples.length ~/ channels; f++) {
          final pos = first + f;
          var g = gain;
          if (pos < fadeIn) g *= _fadeShape(pos / fadeIn);
          if (pos >= frames - fadeOut) {
            g *= _fadeShape((frames - 1 - pos) / fadeOut);
          }
          final bucket = pos * peaks.length ~/ frames;
          for (var c = 0; c < channels; c++) {
            final s = samples[f * channels + c] * g;
            samples[f * channels + c] = s;
            if (s.abs() > peaks[bucket]) peaks[bucket] = math.min(1.0, s.abs());
          }
        }
        await out.writeFrom(_encode(samples, outBits[i]));
      });
    } finally {
      await out.close();
    }
  }
  return ProcessResult(frames, peaks);
}

/// Raised cosine: starts and ends with zero slope, so fades have no audible corner.
double _fadeShape(double t) =>
    0.5 - 0.5 * math.cos(math.pi * t.clamp(0.0, 1.0));

/// Feeds [frames] frames starting at [start] to [onChunk] as interleaved
/// floats, together with the index (relative to [start]) of the chunk's first frame.
Future<void> _forEachChunk(
  String path,
  WavInfo info,
  int start,
  int frames,
  dynamic Function(Float64List samples, int firstFrame) onChunk,
) async {
  final blockAlign = info.channels * info.bitDepth ~/ 8;
  final raf = await File(path).open();
  try {
    await raf.setPosition(info.dataOffset + start * blockAlign);
    var done = 0;
    while (done < frames) {
      final want = math.min(_chunkFrames, frames - done);
      final bytes = await raf.read(want * blockAlign);
      final got = bytes.length ~/ blockAlign;
      if (got == 0) break;
      await onChunk(decodePcm(bytes, got * info.channels, info.bitDepth), done);
      done += got;
    }
  } finally {
    await raf.close();
  }
}

/// Decodes [count] little-endian PCM / float samples to -1..1.
Float64List decodePcm(Uint8List bytes, int count, int bitDepth) {
  final data = ByteData.sublistView(bytes);
  final out = Float64List(count);
  switch (bitDepth) {
    case 16:
      for (var i = 0; i < count; i++) {
        out[i] = data.getInt16(i * 2, Endian.little) / 32768.0;
      }
    case 24:
      for (var i = 0; i < count; i++) {
        final o = i * 3;
        // The top byte carries the sign.
        final v = bytes[o] | (bytes[o + 1] << 8) | (data.getInt8(o + 2) << 16);
        out[i] = v / 8388608.0;
      }
    case 32:
      for (var i = 0; i < count; i++) {
        out[i] = data.getFloat32(i * 4, Endian.little);
      }
    default:
      throw FormatException('Unsupported bit depth: $bitDepth');
  }
  return out;
}

/// Same scaling as native_audio/src/wav_writer.cpp, so a processed take is
/// bit-compatible with a recorded one.
Uint8List _encode(Float64List samples, int bitDepth) {
  final bytes = Uint8List(samples.length * bitDepth ~/ 8);
  final data = ByteData.sublistView(bytes);
  switch (bitDepth) {
    case 16:
      for (var i = 0; i < samples.length; i++) {
        data.setInt16(
          i * 2,
          (samples[i].clamp(-1.0, 1.0) * 32767).round(),
          Endian.little,
        );
      }
    case 24:
      for (var i = 0; i < samples.length; i++) {
        final v = (samples[i].clamp(-1.0, 1.0) * 8388607).round();
        bytes[i * 3] = v & 0xFF;
        bytes[i * 3 + 1] = (v >> 8) & 0xFF;
        bytes[i * 3 + 2] = (v >> 16) & 0xFF;
      }
    case 32:
      for (var i = 0; i < samples.length; i++) {
        data.setFloat32(i * 4, samples[i], Endian.little);
      }
  }
  return bytes;
}

/// Largest value of a 32-bit RIFF size field; past it the file is RF64.
const _riffLimit = 0xFFFFFFFF;

/// 104-byte header, identical in layout to the one the native core writes
/// (see WavWriter::buildHeader): RIFF, JUNK (ds64 once the sizes pass 4 GB,
/// with RF64 in place of RIFF), a WAVE_FORMAT_EXTENSIBLE fmt chunk, data.
Uint8List wavHeader(int channels, int sampleRate, int bitDepth, int frames) {
  final blockAlign = channels * bitDepth ~/ 8;
  final dataBytes = frames * blockAlign;
  final riffBytes = dataBytes + WavInfo.headerSize - 8;
  final rf64 = riffBytes > _riffLimit;
  final bytes = Uint8List(WavInfo.headerSize);
  final data = ByteData.sublistView(bytes);
  void tag(int offset, String s) =>
      bytes.setRange(offset, offset + 4, s.codeUnits);
  void put64(int offset, int v) {
    data.setUint32(offset, v & 0xFFFFFFFF, Endian.little);
    data.setUint32(offset + 4, v >> 32, Endian.little);
  }

  tag(0, rf64 ? 'RF64' : 'RIFF');
  data.setUint32(4, rf64 ? _riffLimit : riffBytes, Endian.little);
  tag(8, 'WAVE');
  tag(12, rf64 ? 'ds64' : 'JUNK');
  data.setUint32(16, 28, Endian.little);
  if (rf64) {
    put64(20, riffBytes);
    put64(28, dataBytes);
    put64(36, frames);
  }
  const fmt = 48;
  tag(fmt, 'fmt ');
  data.setUint32(fmt + 4, 40, Endian.little);
  data.setUint16(fmt + 8, 0xFFFE, Endian.little);
  data.setUint16(fmt + 10, channels, Endian.little);
  data.setUint32(fmt + 12, sampleRate, Endian.little);
  data.setUint32(fmt + 16, sampleRate * blockAlign, Endian.little);
  data.setUint16(fmt + 20, blockAlign, Endian.little);
  data.setUint16(fmt + 22, bitDepth, Endian.little);
  data.setUint16(fmt + 24, 22, Endian.little);
  data.setUint16(fmt + 26, bitDepth, Endian.little);
  data.setUint32(
    fmt + 28,
    channels == 1 ? 0x4 : (channels == 2 ? 0x3 : 0),
    Endian.little,
  );
  data.setUint16(fmt + 32, bitDepth == 32 ? 3 : 1, Endian.little);
  bytes.setRange(fmt + 34, fmt + 48, const [
    0x00,
    0x00,
    0x00,
    0x00,
    0x10,
    0x00,
    0x80,
    0x00,
    0x00,
    0xAA,
    0x00,
    0x38,
    0x9B,
    0x71, //
  ]);
  tag(96, 'data');
  data.setUint32(100, rf64 ? _riffLimit : dataBytes, Endian.little);
  return bytes;
}
