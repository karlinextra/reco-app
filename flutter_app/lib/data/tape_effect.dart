import 'dart:math' as math;
import 'dart:typed_data';

/// Tape emulation presets offered on the Process screen (docs/spec.md §15).
enum TapePreset {
  off('Off', 'No tape colour.'),
  subtle('Subtle', 'A little glue and warmth, barely audible wobble.'),
  warm('Warm', 'Rounded highs, fuller lows, gentle saturation.'),
  lofi('Lo-fi', 'Worn cassette: obvious wobble, hiss and dull highs.');

  const TapePreset(this.label, this.description);
  final String label;
  final String description;

  TapeSettings? get settings => switch (this) {
    TapePreset.off => null,
    TapePreset.subtle => const TapeSettings(
      drive: 1.2,
      wowPercent: 0.05,
      flutterPercent: 0.03,
      highCutHz: 16000,
      noiseDb: -72,
      bassBoostDb: 1,
    ),
    TapePreset.warm => const TapeSettings(
      drive: 2.0,
      wowPercent: 0.12,
      flutterPercent: 0.06,
      highCutHz: 11000,
      noiseDb: -64,
      bassBoostDb: 2.5,
    ),
    TapePreset.lofi => const TapeSettings(
      drive: 4.0,
      wowPercent: 0.45,
      flutterPercent: 0.2,
      highCutHz: 5500,
      noiseDb: -50,
      bassBoostDb: 4,
    ),
  };
}

class TapeSettings {
  const TapeSettings({
    required this.drive,
    required this.wowPercent,
    required this.flutterPercent,
    required this.highCutHz,
    required this.noiseDb,
    required this.bassBoostDb,
  });

  /// Input gain into the tanh saturator; 1 is almost clean.
  final double drive;

  /// Peak speed (pitch) deviation of the slow and the fast wobble, in percent.
  final double wowPercent;
  final double flutterPercent;

  /// Corner of the 12 dB/octave high cut.
  final double highCutHz;

  /// Level of the added hiss relative to full scale.
  final double noiseDb;

  /// Boost of the low "head bump" below [TapeProcessor.bumpHz].
  final double bassBoostDb;
}

/// Stateful tape emulation for one file: saturation → head bump → wow and
/// flutter → high cut → hiss. Feed it consecutive chunks of interleaved
/// samples; the result depends only on the input, the settings and [seed],
/// so two passes over the same audio give identical output.
class TapeProcessor {
  TapeProcessor(this.settings, this.sampleRate, this.channels, {int seed = 0})
    : _random = math.Random(0x7A9E + seed),
      _lowState = Float64List(channels),
      _cutState1 = Float64List(channels),
      _cutState2 = Float64List(channels),
      _noiseState = Float64List(channels) {
    // Delay swing (seconds) that produces the requested speed deviation:
    // deviation = d(delay)/dt = depth * 2π * rate.
    _wowDepth = settings.wowPercent / 100 / (2 * math.pi * wowHz) * sampleRate;
    _flutterDepth =
        settings.flutterPercent / 100 / (2 * math.pi * flutterHz) * sampleRate;
    _baseDelay = _wowDepth + _flutterDepth + 2;
    _delayLength = _baseDelay.ceil() * 2 + 4;
    _delay = [for (var c = 0; c < channels; c++) Float64List(_delayLength)];

    _saturationGain = 1 / _tanh(settings.drive);
    _bumpAmount = math.pow(10, settings.bassBoostDb / 20) - 1;
    _bumpCoeff = _onePole(bumpHz);
    // Keep the corner under Nyquist for low sample rates.
    _cutCoeff = _onePole(math.min(settings.highCutHz, sampleRate * 0.45));
    _noiseCoeff = _onePole(math.min(hissCornerHz, sampleRate * 0.45));
    _noiseLevel = math.pow(10, settings.noiseDb / 20).toDouble();
  }

  static const wowHz = 0.6;
  static const flutterHz = 6.5;
  static const bumpHz = 100.0;

  /// Hiss is white noise with the very top rolled off.
  static const hissCornerHz = 7000.0;

  final TapeSettings settings;
  final int sampleRate;
  final int channels;
  final math.Random _random;

  late final double _wowDepth;
  late final double _flutterDepth;
  late final double _baseDelay;
  late final int _delayLength;
  late final List<Float64List> _delay;
  late final double _saturationGain;
  late final double _bumpAmount;
  late final double _bumpCoeff;
  late final double _cutCoeff;
  late final double _noiseCoeff;
  late final double _noiseLevel;

  final Float64List _lowState;
  final Float64List _cutState1;
  final Float64List _cutState2;
  final Float64List _noiseState;
  int _writeIndex = 0;

  double _onePole(double hz) => 1 - math.exp(-2 * math.pi * hz / sampleRate);

  static double _tanh(double x) {
    final e = math.exp(2 * x);
    return (e - 1) / (e + 1);
  }

  /// Processes [samples] in place. [firstFrame] is the position of the
  /// chunk's first frame in the stream; it drives the wobble oscillators so
  /// every channel (and every file of a split take) wobbles together.
  void process(Float64List samples, int firstFrame) {
    final frames = samples.length ~/ channels;
    for (var f = 0; f < frames; f++) {
      final t = (firstFrame + f) / sampleRate;
      final delay =
          _baseDelay +
          _wowDepth * math.sin(2 * math.pi * wowHz * t) +
          _flutterDepth * math.sin(2 * math.pi * flutterHz * t);
      final readPos = (_writeIndex - delay) % _delayLength;
      final i0 = readPos.floor();
      final frac = readPos - i0;
      final i1 = (i0 + 1) % _delayLength;

      for (var c = 0; c < channels; c++) {
        final index = f * channels + c;

        // Saturation, scaled so a full-scale input stays at full scale.
        var s = _tanh(samples[index] * settings.drive) * _saturationGain;

        // Head bump: add back a low-passed copy.
        _lowState[c] += _bumpCoeff * (s - _lowState[c]);
        s += _bumpAmount * _lowState[c];

        // Wow and flutter: read from a delay line whose length wobbles.
        final line = _delay[c];
        line[_writeIndex] = s;
        s = line[i0] * (1 - frac) + line[i1] * frac;

        // High cut, two one-pole stages.
        _cutState1[c] += _cutCoeff * (s - _cutState1[c]);
        _cutState2[c] += _cutCoeff * (_cutState1[c] - _cutState2[c]);
        s = _cutState2[c];

        // Hiss.
        final white = (_random.nextDouble() * 2 - 1) * _noiseLevel;
        _noiseState[c] += _noiseCoeff * (white - _noiseState[c]);

        samples[index] = s + _noiseState[c];
      }
      _writeIndex = (_writeIndex + 1) % _delayLength;
    }
  }
}
