import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_app/audio/audio_engine.dart';
import 'package:flutter_app/audio/fake_audio_engine.dart';
import 'package:flutter_app/audio/platform_bridge.dart';
import 'package:flutter_app/data/settings.dart';
import 'package:flutter_app/data/take_processor.dart';
import 'package:flutter_app/data/take_repository.dart';
import 'package:flutter_app/state/recorder_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _usb = InputDevice(id: 7, name: 'Synth', kind: 'usb', channelCounts: [2]);

class _Bridge extends PlatformBridge {
  List<InputDevice> extra = [_usb];

  @override
  Future<List<InputDevice>> listInputDevices() async => [
    InputDevice.systemDefault,
    ...extra,
  ];
}

/// A folder that looks like a take whose app died: audio, no take.json.
Directory _orphan(Directory root, String name) {
  final dir = Directory('${root.path}/$name')..createSync();
  File('${dir.path}/$name.wav').writeAsBytesSync([
    ...wavHeader(1, 1000, 16, 500),
    ...List<int>.filled(1000, 0),
  ]);
  return dir;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;
  late FakeAudioEngine engine;
  late _Bridge bridge;

  Future<RecorderController> controller() async {
    SharedPreferences.setMockInitialValues({});
    engine = FakeAudioEngine();
    bridge = _Bridge();
    final c = RecorderController(
      engine: engine,
      bridge: bridge,
      settings: await AppSettings.load(),
      takes: TakeRepository(root),
      requestPermission: () async => PermissionOutcome.granted,
    );
    await c.init();
    return c;
  }

  setUp(() => root = Directory.systemTemp.createTempSync('reco_audit'));
  tearDown(() => root.deleteSync(recursive: true));

  test('a take being written is not "recovered" by a refresh', () async {
    final takes = TakeRepository(root);
    _orphan(root, 'REC_0001');
    takes.begin('REC_0001');
    await takes.refresh();
    expect(takes.takes, isEmpty);
    expect(File('${root.path}/REC_0001/take.json').existsSync(), isFalse);

    // The same folder seen by a fresh app start is a crashed take.
    final later = TakeRepository(root);
    await later.refresh();
    expect(later.takes.single.name, 'REC_0001 (recovered)');
  });

  test('a damaged take.json falls back to the audio files', () async {
    final dir = _orphan(root, 'REC_0002');
    File('${dir.path}/take.json').writeAsStringSync('');
    final takes = TakeRepository(root);
    await takes.refresh();
    expect(takes.takes.single.frames, 500);
    // And the metadata is whole again, with no temp file left behind.
    expect(
      File('${dir.path}/take.json').readAsStringSync(),
      contains('"frames":500'),
    );
    expect(File('${dir.path}/take.json.tmp').existsSync(), isFalse);
  });

  test('adding the same folder twice keeps one entry', () async {
    final takes = TakeRepository(root);
    _orphan(root, 'REC_0003');
    await takes.refresh();
    final take = takes.takes.single;
    await takes.add(take);
    expect(takes.takes, hasLength(1));
  });

  test(
    'strips of an unplugged device are detached in the engine too',
    () async {
      final c = await controller();
      c.addStrip();
      c.addStrip();
      c.setStripInput(2, _usb, 0);
      c.setStripInput(3, _usb, 1);
      expect(engine.stripSource[3], 1);

      engine.lostSources = 1 << 1;
      await Future<void>.delayed(const Duration(milliseconds: 100));
      engine.lostSources = 0;
      expect(c.strips[3].source, ChannelStrip.noSource);
      expect(engine.stripSource[2], ChannelStrip.noSource);
      expect(engine.stripSource[3], ChannelStrip.noSource);
      c.dispose();
    },
  );

  test('removing a strip does not link its neighbours over the gap', () async {
    final c = await controller();
    c.addStrip();
    c.toggleLink(0); // 1-2 linked, 3 free
    c.removeStrip(1);
    expect(c.strips.map((s) => s.linkNext), [false, false]);

    c.addStrip();
    c.toggleLink(0);
    c.toggleLink(1); // 1-2-3 linked
    c.removeStrip(1);
    expect(c.linkGroup(0), [0, 1]);
    c.dispose();
  });

  test('a hidden app does not reopen the microphone', () async {
    final c = await controller();
    c.didChangeAppLifecycleState(AppLifecycleState.paused);
    expect(engine.state, EngineState.closed);

    // Headphones plugged in while in the background.
    bridge.onDevicesChanged?.call();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(engine.state, EngineState.closed);

    c.didChangeAppLifecycleState(AppLifecycleState.resumed);
    expect(engine.state, EngineState.ready);
    c.dispose();
  });

  test('a device change never reopens the input under a take', () async {
    final c = await controller();
    await c.startRecording();
    bridge.onDevicesChanged?.call();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(c.isRecording, isTrue);
    await c.stopRecording();
    c.dispose();
  });

  test('a take stopped from the notification is still filed', () async {
    final c = await controller();
    await c.startRecording();
    await Future<void>.delayed(const Duration(milliseconds: 100));

    // What RecordingService does: it stops the core behind the app's back.
    engine.stopRecording();
    await Future<void>.delayed(const Duration(milliseconds: 150));
    expect(c.isTakeActive, isFalse);
    expect(c.takes.takes.single.name, 'REC_0001');
    expect(c.takeName, 'REC_0002');
    c.dispose();
  });

  test('a take that outlived the UI is stopped on the next start', () async {
    SharedPreferences.setMockInitialValues({});
    engine = FakeAudioEngine();
    bridge = _Bridge();
    // The process survived with a take running; the UI starts afresh.
    engine.openSource(slot: 0, deviceId: 0, sampleRate: 48000, channelCount: 2);
    Directory('${root.path}/REC_0001').createSync();
    engine.startRecording(
      dir: '${root.path}/REC_0001',
      baseName: 'REC_0001',
      bitDepth: 24,
      fileMode: FileMode.mix,
    );
    expect(engine.state, EngineState.recording);

    final c = RecorderController(
      engine: engine,
      bridge: bridge,
      settings: await AppSettings.load(),
      takes: TakeRepository(root),
      requestPermission: () async => PermissionOutcome.granted,
    );
    await c.init();
    expect(c.isTakeActive, isFalse);
    expect(c.status, RecorderStatus.ready);
    expect(c.notice.value, contains('still running'));
    c.dispose();
  });

  test('a main input that comes back is used again', () async {
    final c = await controller();
    await c.selectDevice(_usb);
    expect(engine.sourceDevices[0], _usb.id);

    // Unplugged: the engine falls back to the default input.
    bridge.extra = [];
    bridge.onDevicesChanged?.call();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(engine.sourceDevices[0], 0);

    // Plugged back in: the remembered choice is opened, not just shown.
    bridge.extra = [_usb];
    bridge.onDevicesChanged?.call();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(c.device.id, _usb.id);
    expect(engine.sourceDevices[0], _usb.id);
    c.dispose();
  });
}
