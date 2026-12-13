import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_app/app.dart';
import 'package:flutter_app/audio/audio_engine.dart';
import 'package:flutter_app/audio/fake_audio_engine.dart';
import 'package:flutter_app/audio/fake_sample_player.dart';
import 'package:flutter_app/audio/platform_bridge.dart';
import 'package:flutter_app/data/settings.dart';
import 'package:flutter_app/data/take_repository.dart';
import 'package:flutter_app/state/recorder_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _usb = InputDevice(id: 7, name: 'Synth', kind: 'usb', channelCounts: [2]);

class _Bridge extends PlatformBridge {
  _Bridge(this.extra);
  final List<InputDevice> extra;

  @override
  Future<List<InputDevice>> listInputDevices() async => [
    InputDevice.systemDefault,
    ...extra,
  ];
}

late Directory _dir;
late FakeAudioEngine _engine;

Future<RecorderController> _controller({
  List<InputDevice> extra = const [],
}) async {
  SharedPreferences.setMockInitialValues({});
  _dir = await Directory.systemTemp.createTemp('reco_mixer');
  _engine = FakeAudioEngine();
  final controller = RecorderController(
    engine: _engine,
    bridge: _Bridge(extra),
    settings: await AppSettings.load(),
    takes: TakeRepository(_dir),
    requestPermission: () async => PermissionOutcome.granted,
  );
  await controller.init();
  return controller;
}

Future<void> _tearDown(RecorderController controller) async {
  controller.dispose();
  await _dir.delete(recursive: true);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('two channels start panned hard left and right', () async {
    final c = await _controller();
    expect(c.strips.map((s) => s.pan), [-1, 1]);
    expect(c.strips.map((s) => s.channel), [0, 1]);
    expect(_engine.stripCount, 2);
    expect(_engine.pan.take(2), [-1, 1]);
    expect(c.stripLabel(0), 'In 1');
    await _tearDown(c);
  });

  test('strips can be added and removed, within limits', () async {
    final c = await _controller();
    c.addStrip();
    expect(c.strips, hasLength(3));
    expect(_engine.stripCount, 3);
    // Both input channels are taken, so the new strip starts on the first.
    expect(c.strips[2].channel, 0);
    expect(c.strips[2].pan, 0);

    while (c.canAddStrip) {
      c.addStrip();
    }
    expect(c.strips, hasLength(RecorderController.maxStrips));

    while (c.canRemoveStrip) {
      c.removeStrip(c.strips.length - 1);
    }
    expect(c.strips, hasLength(1));
    expect(_engine.stripCount, 1);
    await _tearDown(c);
  });

  test('linked faders move together and keep their offset', () async {
    final c = await _controller();
    c.addStrip();
    c.setGainDb(1, -6);
    c.toggleLink(0);
    expect(c.linkGroup(1), [0, 1]);
    expect(c.linkGroup(2), [2]);

    c.setGainDb(0, 3);
    expect(c.strips[0].gainDb, 3);
    expect(c.strips[1].gainDb, -3);
    expect(c.strips[2].gainDb, 0);
    expect(_engine.gainDb.take(3), [3, -3, 0]);

    // The group stops when its first member reaches the end of the range.
    c.setGainDb(0, RecorderController.maxGainDb + 10);
    expect(c.strips[0].gainDb, RecorderController.maxGainDb);
    expect(c.strips[1].gainDb, RecorderController.maxGainDb - 6);

    // Mute and solo follow the link; an unlinked strip does not.
    c.toggleMute(1);
    expect(c.strips.map((s) => s.mute), [true, true, false]);

    // Chaining a second link makes one group of three.
    c.toggleLink(1);
    expect(c.linkGroup(0), [0, 1, 2]);
    c.toggleSolo(2);
    expect(c.strips.every((s) => s.solo), isTrue);
    await _tearDown(c);
  });

  test('removing a strip does not leave a link pointing nowhere', () async {
    final c = await _controller();
    c.toggleLink(0);
    c.removeStrip(1);
    expect(c.strips.single.linkNext, isFalse);
    await _tearDown(c);
  });

  test('a strip can listen to a second device', () async {
    final c = await _controller(extra: [_usb]);
    final choices = c.inputChoices;
    // Two channels of the main input, two of the USB device.
    expect(choices, hasLength(4));

    c.addStrip();
    expect(c.setStripInput(2, _usb, 1), isTrue);
    expect(_engine.sourceDevices[1], _usb.id);
    expect(_engine.stripSource[2], 1);
    expect(_engine.stripChannel[2], 1);
    expect(c.stripLabel(2), 'USB 2');

    // Pointing the strip back at the main input closes the unused device.
    expect(c.setStripInput(2, InputDevice.systemDefault, 0), isTrue);
    expect(_engine.sources.containsKey(1), isFalse);
    await _tearDown(c);
  });

  test('an unplugged second device silences its strips only', () async {
    final c = await _controller(extra: [_usb]);
    c.addStrip();
    c.setStripInput(2, _usb, 0);
    await c.startRecording();

    _engine.lostSources = 1 << 1;
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(c.isRecording, isTrue);
    expect(c.strips[2].source, ChannelStrip.noSource);
    expect(c.stripLabel(2), 'No input');
    expect(c.strips[0].source, 0);

    await c.stopRecording();
    await _tearDown(c);
  });

  test(
    'the mix is saved as a stereo take, tracks as one file per strip',
    () async {
      final c = await _controller();
      c.addStrip();
      await c.startRecording();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      var take = await c.stopRecording();
      expect(_engine.lastFileMode, FileMode.mix);
      expect(take!.channels, 2);
      expect(take.files, hasLength(1));

      c.settings.fileMode = FileMode.tracks;
      await c.startRecording();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      take = await c.stopRecording();
      expect(_engine.lastFileMode, FileMode.tracks);
      expect(take!.channels, 3);
      expect(take.files, hasLength(3));
      await _tearDown(c);
    },
  );

  testWidgets('six strips fit a phone without overflowing', (tester) async {
    late RecorderController controller;
    await tester.runAsync(() async {
      controller = await _controller();
    });
    for (var i = 0; i < 4; i++) {
      controller.addStrip();
    }
    // A small phone in portrait.
    tester.view.physicalSize = const Size(720, 1480);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      RecoApp(
        controller: controller,
        takes: controller.takes,
        player: FakeSamplePlayer(),
      ),
    );
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(find.bySemanticsLabel('Add channel'), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('^Link channels')), findsNWidgets(5));

    await tester.tap(find.bySemanticsLabel('Link channels 1 and 2'));
    await tester.pump();
    expect(controller.strips[0].linkNext, isTrue);

    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() => _tearDown(controller));
  });
}
