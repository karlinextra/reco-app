import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';

import 'app.dart';
import 'audio/audio_engine.dart';
import 'audio/fake_audio_engine.dart';
import 'audio/fake_sample_player.dart';
import 'audio/native_audio_engine.dart';
import 'audio/native_sample_player.dart';
import 'audio/platform_bridge.dart';
import 'data/settings.dart';
import 'data/take_repository.dart';
import 'state/recorder_controller.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);

  final settings = await AppSettings.load();
  final takes = await TakeRepository.open();
  if (Platform.isAndroid) {
    unawaited(
      getTemporaryDirectory().then(TakeRepository.clearEditorLeftovers),
    );
  }
  // The native core exists for Android only; elsewhere the UI runs on a fake.
  final AudioEngine engine = Platform.isAndroid
      ? NativeAudioEngine()
      : FakeAudioEngine();
  final controller = RecorderController(
    engine: engine,
    bridge: PlatformBridge(),
    settings: settings,
    takes: takes,
    requestPermission: _requestMicrophone,
    requestStoragePermission: () async =>
        (await Permission.storage.request()).isGranted,
  );

  runApp(
    RecoApp(
      controller: controller,
      takes: takes,
      player: Platform.isAndroid ? NativeSamplePlayer() : FakeSamplePlayer(),
    ),
  );
  await controller.init();
}

Future<PermissionOutcome> _requestMicrophone() async {
  if (!Platform.isAndroid) return PermissionOutcome.granted;
  final status = await Permission.microphone.request();
  if (status.isGranted) {
    // Needed only to show the "Recording" notification on Android 13+;
    // recording works without it, so the answer is ignored.
    await Permission.notification.request();
    return PermissionOutcome.granted;
  }
  return status.isPermanentlyDenied
      ? PermissionOutcome.blocked
      : PermissionOutcome.denied;
}
