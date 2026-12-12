import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_app/data/tape_effect.dart';
import 'package:flutter_test/flutter_test.dart';

const _rate = 48000;

Float64List _sine(double hz, double amplitude, {int frames = _rate}) =>
    Float64List.fromList([
      for (var i = 0; i < frames; i++)
        amplitude * math.sin(2 * math.pi * hz * i / _rate),
    ]);

Float64List _run(
  TapePreset preset,
  Float64List input, {
  int channels = 1,
  int seed = 0,
}) {
  final out = Float64List.fromList(input);
  // Feed in uneven chunks to prove state carries across chunk borders.
  final tape = TapeProcessor(preset.settings!, _rate, channels, seed: seed);
  const chunk = 1000 * 2;
  for (var at = 0; at < out.length; at += chunk) {
    final end = math.min(at + chunk, out.length);
    final view = Float64List.sublistView(out, at, end);
    tape.process(view, at ~/ channels);
  }
  return out;
}

/// RMS of the second half, after filters and the delay line have settled.
double _rms(Float64List x) {
  var sum = 0.0;
  for (var i = x.length ~/ 2; i < x.length; i++) {
    sum += x[i] * x[i];
  }
  return math.sqrt(sum / (x.length - x.length ~/ 2));
}

void main() {
  test('OFF has no settings, every other preset does', () {
    expect(TapePreset.off.settings, isNull);
    for (final p in TapePreset.values.skip(1)) {
      expect(p.settings, isNotNull);
    }
  });

  test('output is finite and deterministic', () {
    final input = _sine(440, 0.8);
    final a = _run(TapePreset.lofi, input);
    final b = _run(TapePreset.lofi, input);
    expect(a.every((s) => s.isFinite), isTrue);
    expect(a, orderedEquals(b));
    expect(a, isNot(orderedEquals(input)));
  });

  test('high cut dulls the top: lo-fi removes most of a 12 kHz tone', () {
    // Compare 12 kHz against 300 Hz per preset, so saturation gain cancels out.
    double tilt(TapePreset p) =>
        _rms(_run(p, _sine(12000, 0.2))) / _rms(_run(p, _sine(300, 0.2)));
    expect(tilt(TapePreset.lofi), lessThan(0.3));
    // The subtle preset must leave the same tone mostly intact.
    expect(tilt(TapePreset.subtle), greaterThan(tilt(TapePreset.lofi) * 2));
  });

  test(
    'saturation compresses: quiet material gains more than loud material',
    () {
      final quiet =
          _rms(_run(TapePreset.warm, _sine(1000, 0.05))) /
          _rms(_sine(1000, 0.05));
      final loud =
          _rms(_run(TapePreset.warm, _sine(1000, 0.9))) /
          _rms(_sine(1000, 0.9));
      expect(quiet, greaterThan(loud * 1.2));
    },
  );

  test('head bump lifts the lows relative to the mids', () {
    final lows =
        _rms(_run(TapePreset.lofi, _sine(50, 0.05))) / _rms(_sine(50, 0.05));
    final mids =
        _rms(_run(TapePreset.lofi, _sine(1000, 0.05))) /
        _rms(_sine(1000, 0.05));
    expect(lows, greaterThan(mids * 1.2));
  });

  test('silence in gives hiss near the preset level, and only hiss', () {
    final out = _run(TapePreset.lofi, Float64List(_rate));
    final peak = out.map((s) => s.abs()).reduce(math.max);
    final level = math.pow(10, TapePreset.lofi.settings!.noiseDb / 20);
    expect(peak, greaterThan(0));
    expect(peak, lessThanOrEqualTo(level));
  });

  test('stereo channels wobble together but carry different hiss', () {
    final mono = _sine(440, 0.5);
    final stereo = Float64List(mono.length * 2);
    for (var i = 0; i < mono.length; i++) {
      stereo[i * 2] = mono[i];
      stereo[i * 2 + 1] = mono[i];
    }
    final out = _run(TapePreset.warm, stereo, channels: 2);
    var maxDiff = 0.0;
    for (var i = 0; i < mono.length; i++) {
      maxDiff = math.max(maxDiff, (out[i * 2] - out[i * 2 + 1]).abs());
    }
    final hiss = math.pow(10, TapePreset.warm.settings!.noiseDb / 20);
    expect(maxDiff, greaterThan(0)); // independent noise
    expect(maxDiff, lessThanOrEqualTo(2 * hiss)); // but the same programme
  });
}
