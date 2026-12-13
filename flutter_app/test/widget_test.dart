import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_app/audio/fake_sample_player.dart';
import 'package:flutter_app/app.dart';
import 'package:flutter_app/audio/audio_engine.dart';
import 'package:flutter_app/audio/fake_audio_engine.dart';
import 'package:flutter_app/audio/platform_bridge.dart';
import 'package:flutter_app/data/settings.dart';
import 'package:flutter_app/data/take.dart';
import 'package:flutter_app/data/take_processor.dart' show wavHeader;
import 'package:flutter_app/data/take_repository.dart';
import 'package:flutter_app/screens/record_screen.dart' show formatTimeLeft;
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

  test('WavInfo reads the header the app writes', () async {
    final dir = await Directory.systemTemp.createTemp('reco_wav');
    final file = File('${dir.path}/a.wav');
    // Stereo, 48 kHz, 24-bit, then 600 bytes (100 frames) of audio.
    await file.writeAsBytes([
      ...wavHeader(2, 48000, 24, 100),
      ...List<int>.filled(600, 0),
    ]);

    final info = await WavInfo.read(file);
    expect(info!.channels, 2);
    expect(info.sampleRate, 48000);
    expect(info.bitDepth, 24);
    expect(info.frames, 100);
    expect(info.dataOffset, WavInfo.headerSize);
    await dir.delete(recursive: true);
  });

  test('WavInfo still reads the 68-byte header of older takes', () async {
    final dir = await Directory.systemTemp.createTemp('reco_wav');
    final file = File('${dir.path}/a.wav');
    final header = List<int>.filled(68, 0);
    header.setRange(0, 4, 'RIFF'.codeUnits);
    header.setRange(8, 12, 'WAVE'.codeUnits);
    header.setRange(12, 16, 'fmt '.codeUnits);
    header[16] = 40;
    header[22] = 2;
    header[24] = 0x80;
    header[25] = 0xBB; // 48000 = 0xBB80
    header[32] = 6;
    header[34] = 24;
    header.setRange(60, 64, 'data'.codeUnits);
    await file.writeAsBytes([...header, ...List<int>.filled(600, 0)]);

    final info = await WavInfo.read(file);
    expect(info!.channels, 2);
    expect(info.sampleRate, 48000);
    expect(info.frames, 100);
    expect(info.dataOffset, 68);
    await dir.delete(recursive: true);
  });

  test('a header past 4 GB turns into RF64 with a ds64 chunk', () {
    // One stereo 32-bit file of 600 M frames is 4.8 GB.
    const frames = 600000000;
    final header = wavHeader(2, 48000, 32, frames);
    final data = ByteData.sublistView(header);
    expect(String.fromCharCodes(header, 0, 4), 'RF64');
    expect(data.getUint32(4, Endian.little), 0xFFFFFFFF);
    expect(String.fromCharCodes(header, 12, 16), 'ds64');
    expect(data.getUint64(28, Endian.little), frames * 8);
    expect(data.getUint64(36, Endian.little), frames);
    expect(String.fromCharCodes(header, 96, 100), 'data');
    expect(data.getUint32(100, Endian.little), 0xFFFFFFFF);

    final info = WavInfo.parse(header, WavInfo.headerSize + frames * 8);
    expect(info!.frames, frames);
    expect(info.channels, 2);
  });

  test('a small header stays plain RIFF with a JUNK chunk', () {
    final header = wavHeader(1, 44100, 16, 1000);
    expect(String.fromCharCodes(header, 0, 4), 'RIFF');
    expect(String.fromCharCodes(header, 12, 16), 'JUNK');
    expect(
      ByteData.sublistView(header).getUint32(4, Endian.little),
      2000 + WavInfo.headerSize - 8,
    );
  });

  test('a disk error stops the take and keeps what reached the file', () async {
    final (controller, takes, dir) = await _setUp();
    final engine = controller.engine as FakeAudioEngine;
    await controller.init();
    await controller.startRecording();
    await Future<void>.delayed(const Duration(milliseconds: 150));

    engine.writeError = WriteError.diskFull;
    await Future<void>.delayed(const Duration(milliseconds: 200));

    expect(controller.isTakeActive, isFalse);
    expect(controller.notice.value, contains('Storage is full'));
    final take = takes.takes.single;
    expect(take.frames, engine.writtenFrames);
    expect(take.frames, lessThan(engine.recordedFrames));
    controller.dispose();
    await dir.delete(recursive: true);
  });

  test('the take stops while some storage is still free', () async {
    final (controller, takes, dir) = await _setUp();
    final engine = controller.engine as FakeAudioEngine;
    await controller.init();
    await controller.startRecording();
    await Future<void>.delayed(const Duration(milliseconds: 150));

    engine.free = RecorderController.storageReserveBytes - 1;
    // Free space is read about once a second.
    await Future<void>.delayed(const Duration(milliseconds: 1500));

    expect(controller.isTakeActive, isFalse);
    expect(controller.notice.value, contains('almost full'));
    expect(takes.takes, hasLength(1));
    controller.dispose();
    await dir.delete(recursive: true);
  });

  test('a take does not start without free storage', () async {
    final (controller, takes, dir) = await _setUp();
    final engine = controller.engine as FakeAudioEngine;
    await controller.init();
    engine.free = RecorderController.storageReserveBytes;

    await controller.startRecording();

    expect(controller.isTakeActive, isFalse);
    expect(controller.notice.value, contains('Not enough free storage'));
    controller.dispose();
    await dir.delete(recursive: true);
  });

  test('the free time follows the format', () async {
    final (controller, _, dir) = await _setUp();
    final engine = controller.engine as FakeAudioEngine;
    // One hour of 48 kHz / 24-bit stereo (288000 B/s), plus the reserve.
    engine.free = RecorderController.storageReserveBytes + 288000 * 3600;
    await controller.init();
    await Future<void>.delayed(const Duration(milliseconds: 1200));

    expect(controller.freeTime.value, const Duration(hours: 1));
    expect(formatTimeLeft(const Duration(hours: 2, minutes: 5)), '2 h 05 min');
    expect(formatTimeLeft(const Duration(minutes: 42)), '42 min');
    expect(formatTimeLeft(const Duration(seconds: 30)), '<1 min');
    controller.dispose();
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
