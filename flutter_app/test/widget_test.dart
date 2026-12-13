import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_app/audio/fake_sample_player.dart';
import 'package:flutter_app/app.dart';
import 'package:flutter_app/audio/audio_engine.dart';
import 'package:flutter_app/audio/fake_audio_engine.dart';
import 'package:flutter_app/audio/platform_bridge.dart';
import 'package:flutter_app/data/settings.dart';
import 'package:flutter_app/data/take.dart';
import 'package:flutter_app/data/take_repository.dart';
import 'package:flutter_app/state/recorder_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<(RecorderController, TakeRepository, Directory)> _setUp({
  PermissionOutcome permission = PermissionOutcome.granted,
}) async {
  SharedPreferences.setMockInitialValues({});
  final dir = await Directory.systemTemp.createTemp('reco_test');
  final takes = TakeRepository(dir);
  final controller = RecorderController(
    engine: FakeAudioEngine(),
    bridge: PlatformBridge(),
    settings: await AppSettings.load(),
    takes: takes,
    requestPermission: () async => permission,
  );
  return (controller, takes, dir);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a take goes from record to the library', () async {
    final (controller, takes, dir) = await _setUp();
    await controller.init();
    expect(controller.status, RecorderStatus.ready);
    expect(controller.strips, hasLength(2));
    expect(controller.takeName, 'REC_0001');

    await controller.startRecording();
    expect(controller.state, EngineState.recording);
    // Let the meter timer run so the fake engine "captures" some frames.
    await Future<void>.delayed(const Duration(milliseconds: 200));

    controller.togglePause();
    expect(controller.isPaused, isTrue);
    controller.togglePause();

    final take = await controller.stopRecording();
    expect(take, isNotNull);
    expect(take!.frames, greaterThan(0));
    expect(takes.takes.single.name, 'REC_0001');
    expect(File('${take.dir}/take.json').existsSync(), isTrue);
    expect(controller.takeName, 'REC_0002');

    // A fresh repository finds the take again from disk.
    final reopened = TakeRepository(dir);
    await reopened.refresh();
    expect(reopened.takes.single.frames, take.frames);

    controller.dispose();
    await dir.delete(recursive: true);
  });

  test('denied permission is reported, not treated as an error', () async {
    final (controller, _, dir) = await _setUp(
      permission: PermissionOutcome.blocked,
    );
    await controller.init();
    expect(controller.status, RecorderStatus.permissionBlocked);
    controller.dispose();
    await dir.delete(recursive: true);
  });

  test('WavInfo reads the header written by the native core', () async {
    final dir = await Directory.systemTemp.createTemp('reco_wav');
    final file = File('${dir.path}/a.wav');
    // 68-byte extensible header: stereo, 48 kHz, 24-bit, then 600 bytes of audio.
    final header = List<int>.filled(WavInfo.headerSize, 0);
    header.setRange(0, 4, 'RIFF'.codeUnits);
    header.setRange(8, 12, 'WAVE'.codeUnits);
    header[22] = 2;
    header[24] = 0x80;
    header[25] = 0xBB; // 48000 = 0xBB80
    header[32] = 6;
    header[34] = 24;
    await file.writeAsBytes([...header, ...List<int>.filled(600, 0)]);

    final info = await WavInfo.read(file);
    expect(info!.channels, 2);
    expect(info.sampleRate, 48000);
    expect(info.bitDepth, 24);
    expect(info.frames, 100);
    await dir.delete(recursive: true);
  });

  testWidgets('record screen shows transport and channel strips', (
    tester,
  ) async {
    late RecorderController controller;
    late TakeRepository takes;
    late Directory dir;
    await tester.runAsync(() async {
      (controller, takes, dir) = await _setUp();
      await controller.init();
    });
    // A typical phone in portrait.
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 2.625;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      RecoApp(controller: controller, takes: takes, player: FakeSamplePlayer()),
    );
    await tester.pump();

    expect(find.text('READY'), findsOneWidget);
    expect(find.text('REC_0001'), findsOneWidget);
    expect(find.text('In 1'), findsOneWidget);
    expect(find.text('In 2'), findsOneWidget);
    expect(find.bySemanticsLabel('Start recording'), findsOneWidget);

    await tester.tap(find.text('Library'));
    await tester.pump();
    expect(find.textContaining('No takes yet'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() async {
      controller.dispose();
      await dir.delete(recursive: true);
    });
  });
}
