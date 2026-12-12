import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_app/data/take.dart';
import 'package:flutter_app/data/take_processor.dart';
import 'package:flutter_app/data/warp.dart';
import 'package:flutter_test/flutter_test.dart';

const _rate = 8000;

Future<String> _writeSine(
  Directory dir,
  double hz,
  int frames, {
  int channels = 1,
}) async {
  final data = ByteData(frames * channels * 2);
  for (var i = 0; i < frames; i++) {
    final v = (0.5 * math.sin(2 * math.pi * hz * i / _rate) * 32767).round();
    for (var c = 0; c < channels; c++) {
      data.setInt16((i * channels + c) * 2, v, Endian.little);
    }
  }
  final file = File('${dir.path}/sine_${hz.round()}_$channels.wav');
  await file.writeAsBytes([
    ...wavHeader(channels, _rate, 16, frames),
    ...data.buffer.asUint8List(),
  ]);
  return file.path;
}

Future<List<double>> _read(String path) async {
  final bytes = await File(path).readAsBytes();
  final data = ByteData.sublistView(bytes, WavInfo.headerSize);
  return [
    for (var i = 0; i < data.lengthInBytes ~/ 2; i++)
      data.getInt16(i * 2, Endian.little) / 32767,
  ];
}

/// Dominant frequency from zero crossings of the middle of the signal.
double _frequency(List<double> s) {
  final from = s.length ~/ 4, to = s.length * 3 ~/ 4;
  var crossings = 0;
  for (var i = from + 1; i < to; i++) {
    if (s[i - 1] < 0 && s[i] >= 0) crossings++;
  }
  return crossings * _rate / (to - from);
}

double _rms(List<double> s) {
  final from = s.length ~/ 4, to = s.length * 3 ~/ 4;
  var sum = 0.0;
  for (var i = from; i < to; i++) {
    sum += s[i] * s[i];
  }
  return math.sqrt(sum / (to - from));
}

void main() {
  late Directory dir;
  setUp(() async => dir = await Directory.systemTemp.createTemp('reco_warp'));
  tearDown(() => dir.delete(recursive: true));

  Future<List<double>> render(String src, int frames, WarpSettings warp) async {
    final dst = '${dir.path}/out.wav';
    final result = await renderProcessed(
      [src],
      [dst],
      ProcessParams(startFrame: 0, endFrame: frames, warp: warp),
    );
    final samples = await _read(dst);
    expect(samples.length, result.frames);
    // Temporary files are cleaned up.
    expect(dir.listSync().where((f) => f.path.contains('.warp')), isEmpty);
    return samples;
  }

  test('settings know when they change anything', () {
    expect(WarpSettings.none.active, isFalse);
    expect(const WarpSettings(speed: 1.5).active, isTrue);
    // In tape mode the pitch control is ignored: pitch follows speed.
    expect(const WarpSettings(semitones: 3).active, isFalse);
    expect(
      const WarpSettings(semitones: 3, mode: WarpMode.beats).active,
      isTrue,
    );
    expect(const WarpSettings(speed: 2).effectiveSemitones, closeTo(12, 1e-9));
  });

  test(
    'tape mode: double speed halves the length and doubles the pitch',
    () async {
      final src = await _writeSine(dir, 440, _rate * 2);
      final out = await render(src, _rate * 2, const WarpSettings(speed: 2));
      expect(out.length, _rate);
      expect(_frequency(out), closeTo(880, 6));
      expect(_rms(out), closeTo(0.5 / math.sqrt2, 0.02));
    },
  );

  test(
    'tape mode: half speed doubles the length and halves the pitch',
    () async {
      final src = await _writeSine(dir, 440, _rate);
      final out = await render(src, _rate, const WarpSettings(speed: 0.5));
      expect(out.length, _rate * 2);
      expect(_frequency(out), closeTo(220, 4));
    },
  );

  for (final mode in [WarpMode.beats, WarpMode.tones]) {
    test('${mode.label}: speed changes the length but not the pitch', () async {
      final src = await _writeSine(dir, 440, _rate * 2);
      final out = await render(
        src,
        _rate * 2,
        WarpSettings(speed: 1.5, mode: mode),
      );
      expect(out.length, closeTo(_rate * 2 / 1.5, 2));
      expect(_frequency(out), closeTo(440, 6));
      // Grains line up: no big loss of level from phase cancellation.
      expect(_rms(out), greaterThan(0.5 / math.sqrt2 * 0.85));
    });

    test('${mode.label}: pitch changes the pitch but not the length', () async {
      final src = await _writeSine(dir, 440, _rate * 2);
      final out = await render(
        src,
        _rate * 2,
        WarpSettings(semitones: 7, mode: mode),
      );
      expect(out.length, closeTo(_rate * 2, 4));
      expect(_frequency(out), closeTo(440 * math.pow(2, 7 / 12), 10));
    });
  }

  test('stereo keeps both channels and the source bit depth', () async {
    final src = await _writeSine(dir, 300, _rate, channels: 2);
    final dst = '${dir.path}/out.wav';
    await renderProcessed(
      [src],
      [dst],
      const ProcessParams(
        startFrame: 0,
        endFrame: _rate,
        warp: WarpSettings(speed: 0.8, semitones: -3, mode: WarpMode.beats),
      ),
    );
    final info = await WavInfo.read(File(dst));
    expect(info!.channels, 2);
    expect(info.bitDepth, 16);
    expect(info.frames, closeTo(_rate / 0.8, 4));
    final samples = await _read(dst);
    for (var i = 0; i < samples.length; i += 2) {
      expect(samples[i], samples[i + 1]);
    }
  });
}
