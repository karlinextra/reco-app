import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_app/data/take.dart';
import 'package:flutter_app/data/take_processor.dart';
import 'package:flutter_app/data/take_repository.dart';
import 'package:flutter_test/flutter_test.dart';

const _rate = 1000;

/// Writes a mono 16-bit WAV with a constant sample value.
Future<String> _writeConstant(
  Directory dir,
  String name,
  int frames,
  double level,
) async {
  final data = ByteData(frames * 2);
  for (var i = 0; i < frames; i++) {
    data.setInt16(i * 2, (level * 32767).round(), Endian.little);
  }
  final file = File('${dir.path}/$name');
  await file.writeAsBytes([
    ...wavHeader(1, _rate, 16, frames),
    ...data.buffer.asUint8List(),
  ]);
  return file.path;
}

Future<List<double>> _readSamples(String path) async {
  final bytes = await File(path).readAsBytes();
  final data = ByteData.sublistView(bytes, WavInfo.headerSize);
  return [
    for (var i = 0; i < data.lengthInBytes ~/ 2; i++)
      data.getInt16(i * 2, Endian.little) / 32767,
  ];
}

void main() {
  late Directory dir;
  setUp(() async => dir = await Directory.systemTemp.createTemp('reco_proc'));
  tearDown(() => dir.delete(recursive: true));

  test('crop keeps exactly the selected frames', () async {
    final src = await _writeConstant(dir, 'a.wav', 1000, 0.5);
    final dst = '${dir.path}/out.wav';
    final result = await renderProcessed(
      [src],
      [dst],
      const ProcessParams(startFrame: 200, endFrame: 700),
    );

    expect(result.frames, 500);
    final info = await WavInfo.read(File(dst));
    expect(info!.frames, 500);
    expect(info.sampleRate, _rate);
    final samples = await _readSamples(dst);
    expect(samples.every((s) => (s - 0.5).abs() < 0.001), isTrue);
  });

  test('normalize brings the peak to -1 dBFS', () async {
    final src = await _writeConstant(dir, 'a.wav', 400, 0.25);
    final dst = '${dir.path}/out.wav';
    final result = await renderProcessed(
      [src],
      [dst],
      const ProcessParams(startFrame: 0, endFrame: 400, normalize: true),
    );

    final target = math.pow(10, ProcessParams.normalizeTargetDb / 20);
    final samples = await _readSamples(dst);
    expect(samples.reduce(math.max), closeTo(target, 0.001));
    expect(result.peaks.reduce(math.max), closeTo(target, 0.001));
  });

  test('fades start and end at silence and leave the middle alone', () async {
    final src = await _writeConstant(dir, 'a.wav', 1000, 0.5);
    final dst = '${dir.path}/out.wav';
    await renderProcessed(
      [src],
      [dst],
      const ProcessParams(
        startFrame: 0,
        endFrame: 1000,
        fadeInFrames: 100,
        fadeOutFrames: 100,
      ),
    );

    final samples = await _readSamples(dst);
    expect(samples.first, closeTo(0, 0.001));
    expect(samples.last, closeTo(0, 0.001));
    expect(samples[50], closeTo(0.25, 0.01)); // half way up the raised cosine
    expect(samples[500], closeTo(0.5, 0.001));
    // Monotonic rise: no clicks inside the fade.
    for (var i = 1; i < 100; i++) {
      expect(samples[i], greaterThanOrEqualTo(samples[i - 1]));
    }
  });

  test('split takes share one gain so channel balance survives', () async {
    final loud = await _writeConstant(dir, 'a_ch1.wav', 300, 0.5);
    final quiet = await _writeConstant(dir, 'a_ch2.wav', 300, 0.25);
    final out = ['${dir.path}/o1.wav', '${dir.path}/o2.wav'];
    await renderProcessed(
      [loud, quiet],
      out,
      const ProcessParams(startFrame: 0, endFrame: 300, normalize: true),
    );

    final a = (await _readSamples(out[0])).first;
    final b = (await _readSamples(out[1])).first;
    expect(a / b, closeTo(2, 0.01));
  });

  test('an empty selection is rejected', () async {
    final src = await _writeConstant(dir, 'a.wav', 100, 0.5);
    expect(
      renderProcessed(
        [src],
        ['${dir.path}/out.wav'],
        const ProcessParams(startFrame: 50, endFrame: 50),
      ),
      throwsArgumentError,
    );
  });

  test(
    'repository saves the edit as a new take and keeps the source',
    () async {
      final takes = TakeRepository(dir);
      final srcDir = Directory('${dir.path}/REC_0001')..createSync();
      await _writeConstant(srcDir, 'REC_0001.wav', 1000, 0.5);
      final source = Take(
        dir: srcDir.path,
        name: 'Interview',
        createdAt: DateTime(2026),
        sampleRate: _rate,
        bitDepth: 16,
        channels: 1,
        frames: 1000,
        files: ['REC_0001.wav'],
      );
      await takes.add(source);

      final edited = await takes.createProcessed(
        source,
        const ProcessParams(startFrame: 0, endFrame: 250),
      );

      expect(edited.name, 'Interview (edit)');
      expect(edited.frames, 250);
      expect(edited.duration, const Duration(milliseconds: 250));
      expect(File(edited.filePaths.single).existsSync(), isTrue);
      expect(takes.takes, hasLength(2));
      expect((await WavInfo.read(File(source.filePaths.single)))!.frames, 1000);
    },
  );

  test(
    'preview renders a playable file without touching the library',
    () async {
      final takes = TakeRepository(dir);
      final srcDir = Directory('${dir.path}/REC_0001')..createSync();
      await _writeConstant(srcDir, 'REC_0001.wav', 1000, 0.5);
      final source = Take(
        dir: srcDir.path,
        name: 'Interview',
        createdAt: DateTime(2026),
        sampleRate: _rate,
        bitDepth: 16,
        channels: 1,
        frames: 1000,
        files: ['REC_0001.wav'],
      );
      await takes.add(source);

      // As in the app: previews live outside the recordings folder.
      final previewDir = await Directory.systemTemp.createTemp('reco_preview');
      addTearDown(() => previewDir.delete(recursive: true));

      final path = await takes.renderPreview(
        source,
        const ProcessParams(startFrame: 100, endFrame: 400, normalize: true),
        previewDir,
      );

      expect((await WavInfo.read(File(path)))!.frames, 300);
      expect(takes.takes, hasLength(1));
      await takes.refresh();
      expect(takes.takes, hasLength(1)); // nothing leaked into the recordings
    },
  );
}
