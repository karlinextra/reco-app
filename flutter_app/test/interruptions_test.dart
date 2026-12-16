import 'dart:io';

import 'package:flutter_app/audio/fake_audio_engine.dart';
import 'package:flutter_app/audio/platform_bridge.dart';
import 'package:flutter_app/data/settings.dart';
import 'package:flutter_app/data/take.dart';
import 'package:flutter_app/data/take_repository.dart';
import 'package:flutter_app/state/recorder_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A bridge whose microphone status and Music exports a test controls.
class _Bridge extends PlatformBridge {
  InputStatus status = InputStatus.free;
  final exports =
      <({List<String> files, List<String> names, String? folder})>[];

  /// Thrown by the next export, then cleared.
  ExportException? failNext;

  @override
  Future<List<InputDevice>> listInputDevices() async => [
    InputDevice.systemDefault,
  ];

  @override
  Future<InputStatus?> inputStatus({List<int> sessions = const []}) async =>
      status;

  @override
  Future<void> exportToMusic({
    required List<String> files,
    required List<String> names,
    String? folder,
  }) async {
    final fail = failNext;
    failNext = null;
    if (fail != null) throw fail;
    exports.add((files: files, names: names, folder: folder));
  }
}

late Directory _dir;
late FakeAudioEngine _engine;
late _Bridge _bridge;
late TakeRepository _takes;
var _storageAsked = 0;

Future<RecorderController> _controller({bool storageGranted = true}) async {
  SharedPreferences.setMockInitialValues({});
  _dir = await Directory.systemTemp.createTemp('reco_interrupt');
  _engine = FakeAudioEngine();
  _bridge = _Bridge();
  _takes = TakeRepository(_dir);
  _storageAsked = 0;
  final controller = RecorderController(
    engine: _engine,
    bridge: _bridge,
    settings: await AppSettings.load(),
    takes: _takes,
    requestPermission: () async => PermissionOutcome.granted,
    requestStoragePermission: () async {
      _storageAsked++;
      return storageGranted;
    },
  );
  await controller.init();
  return controller;
}

Future<void> _tearDown(RecorderController c) async {
  c.dispose();
  await _dir.delete(recursive: true);
}

Future<void> _wait(int ms) => Future<void>.delayed(Duration(milliseconds: ms));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a lost input is reopened and the take goes on', () async {
    final c = await _controller();
    await c.startRecording();
    await _wait(100);

    _engine.lostSources = 1;
    await _wait(100);

    expect(_engine.reopenedDevice, 0);
    expect(c.isRecording, isTrue);
    expect(c.notice.value, isNull);
    await c.stopRecording();
    await _tearDown(c);
  });

  test(
    'when the input will not reopen, the take is stopped and saved',
    () async {
      final c = await _controller();
      await c.startRecording();
      await _wait(100);

      _engine.reopenWorks = false;
      _engine.lostSources = 1;
      await _wait(150);

      expect(c.isTakeActive, isFalse);
      expect(_takes.takes, hasLength(1));
      expect(c.notice.value, contains('The input was lost'));
      await _tearDown(c);
    },
  );

  test('lost audio shows while recording', () async {
    final c = await _controller();
    await c.startRecording();
    _engine.droppedFrames = 48000 * 3 ~/ 10; // 0.3 s at 48 kHz
    await _wait(100);

    expect(c.lostTime.value, const Duration(milliseconds: 300));
    final take = await c.stopRecording();
    expect(take!.droppedFrames, 14400);
    await _tearDown(c);
  });

  test('a call taking the microphone is shown and kept in the take', () async {
    final c = await _controller();
    await c.startRecording();
    await _wait(200);

    _bridge.status = const InputStatus(silenced: true, inCall: true);
    await _wait(1200);
    expect(c.inputTaken.value, InputTaken.call);
    expect(c.isRecording, isTrue, reason: 'the take goes on through a call');

    _bridge.status = InputStatus.free;
    await _wait(1200);
    expect(c.inputTaken.value, InputTaken.none);

    final take = await c.stopRecording();
    expect(take!.interruptions, hasLength(1));
    final (start, end) = take.interruptions.single;
    expect(start, greaterThan(0));
    expect(end, greaterThan(start));

    // It survives take.json.
    final reopened = TakeRepository(_dir);
    await reopened.refresh();
    expect(reopened.takes.single.interruptions, take.interruptions);
    await _tearDown(c);
  });

  test('another app silencing the input counts as taken', () async {
    final c = await _controller();
    _bridge.status = const InputStatus(silenced: true);
    await _wait(1200);
    expect(c.inputTaken.value, InputTaken.otherApp);
    await _tearDown(c);
  });

  test('save to Music names the files after the take', () async {
    final c = await _controller();
    await c.startRecording();
    await _wait(100);
    final take = await c.stopRecording();
    await _takes.rename(take!, 'Live: set 1');

    final message = await c.saveToMusic(take);

    expect(message, 'Saved Live: set 1 to Music/Reco.');
    final export = _bridge.exports.single;
    expect(export.files, take.filePaths);
    expect(export.names, ['Live_ set 1.wav']);
    expect(export.folder, isNull);
    await _tearDown(c);
  });

  test('separate tracks go into a folder of their own', () async {
    final c = await _controller();
    final take = Take(
      dir: _dir.path,
      name: 'Band',
      createdAt: DateTime(2026),
      sampleRate: 48000,
      bitDepth: 24,
      channels: 2,
      frames: 10,
      files: const ['REC_0001_ch1.wav', 'REC_0001_ch2.wav'],
    );

    await c.saveToMusic(take);

    final export = _bridge.exports.single;
    expect(export.names, ['Band_ch1.wav', 'Band_ch2.wav']);
    expect(export.folder, 'Band');
    await _tearDown(c);
  });

  test('without storage access it asks once, then retries', () async {
    final c = await _controller();
    await c.startRecording();
    await _wait(100);
    final take = await c.stopRecording();
    _bridge.failNext = const ExportException(
      ExportException.noPermission,
      'no access',
    );

    final message = await c.saveToMusic(take!);

    expect(_storageAsked, 1);
    expect(message, startsWith('Saved'));
    expect(_bridge.exports, hasLength(1));
    await _tearDown(c);
  });

  test('a refused storage access is reported', () async {
    final c = await _controller(storageGranted: false);
    await c.startRecording();
    await _wait(100);
    final take = await c.stopRecording();
    _bridge.failNext = const ExportException(
      ExportException.noPermission,
      'no access',
    );

    final message = await c.saveToMusic(take!);

    expect(message, contains('Storage access is needed'));
    expect(_bridge.exports, isEmpty);
    await _tearDown(c);
  });

  test('with "keep a copy" on, every take is copied to Music', () async {
    final c = await _controller();
    c.settings.copyToMusic = true;
    await c.startRecording();
    await _wait(100);
    await c.stopRecording();
    await _wait(50);

    expect(_bridge.exports, hasLength(1));
    await _tearDown(c);
  });
}
