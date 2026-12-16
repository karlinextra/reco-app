import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// An audio input as reported by android.media.AudioManager.
class InputDevice {
  const InputDevice({
    required this.id,
    required this.name,
    required this.kind,
    this.address = '',
    this.channelCounts = const [],
    this.sampleRates = const [],
  });

  /// System default input: lets Android pick (usually the built-in mic).
  static const systemDefault = InputDevice(
    id: 0,
    name: 'System default',
    kind: 'default',
  );

  /// AudioDeviceInfo id; changes when a device is re-plugged. 0 = default.
  final int id;
  final String name;

  /// One of: default, builtin, usb, wired, bluetooth.
  final String kind;
  final String address;
  final List<int> channelCounts;
  final List<int> sampleRates;

  /// Stable-ish key to remember the user's choice across re-plugs.
  String get key => '$kind|$name|$address';

  String get label => switch (kind) {
    'builtin' => address.isEmpty ? 'Built-in mic' : 'Built-in mic ($address)',
    'default' => name,
    _ => name.isEmpty ? kind.toUpperCase() : name,
  };

  /// Channels to request: everything a USB interface offers, stereo otherwise.
  int get preferredChannels {
    if (channelCounts.isEmpty) return 2;
    final most = channelCounts.reduce((a, b) => a > b ? a : b);
    return kind == 'usb' ? most : most.clamp(1, 2);
  }

  factory InputDevice.fromMap(Map<dynamic, dynamic> m) => InputDevice(
    id: m['id'] as int,
    name: (m['name'] as String?) ?? '',
    kind: (m['kind'] as String?) ?? 'other',
    address: (m['address'] as String?) ?? '',
    channelCounts: ((m['channelCounts'] as List?) ?? const []).cast<int>(),
    sampleRates: ((m['sampleRates'] as List?) ?? const []).cast<int>(),
  );
}

/// Who has the microphone, as far as Android tells apps.
class InputStatus {
  const InputStatus({this.silenced = false, this.inCall = false});

  /// Android 10+ feeds this app silence: a call or another app has the mic.
  final bool silenced;

  /// A phone or VoIP call is going on.
  final bool inCall;

  static const free = InputStatus();
}

/// Why copying a take to the Music folder failed.
class ExportException implements Exception {
  const ExportException(this.code, this.message);

  /// [noPermission] or [failed].
  final String code;
  final String message;

  static const noPermission = 'NO_PERMISSION';
  static const failed = 'EXPORT_FAILED';

  @override
  String toString() => message;
}

/// Calls into MainActivity.kt (channel "reco/platform") for the few things
/// that need Android Java APIs. Audio data never travels through here.
class PlatformBridge {
  PlatformBridge() {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'devicesChanged') onDevicesChanged?.call();
    });
  }

  static const _channel = MethodChannel('reco/platform');

  /// Fired when an input is plugged in or removed.
  VoidCallback? onDevicesChanged;

  Future<List<InputDevice>> listInputDevices() async {
    try {
      final raw = await _channel.invokeListMethod<Map<dynamic, dynamic>>(
        'listInputDevices',
      );
      return [InputDevice.systemDefault, ...?raw?.map(InputDevice.fromMap)];
    } on MissingPluginException {
      return [InputDevice.systemDefault];
    }
  }

  /// Keeps recording alive with the screen off. Safe to call when unsupported.
  Future<void> startRecordingService(String title) =>
      _invokeQuietly('startRecordingService', {'title': title});

  Future<void> stopRecordingService() => _invokeQuietly('stopRecordingService');

  /// Null when not running on Android. [sessions] are the audio session ids
  /// of this app's own input streams: the system lists every app's
  /// recordings, and only ours being silenced matters.
  Future<InputStatus?> inputStatus({List<int> sessions = const []}) async {
    try {
      final m = await _channel.invokeMapMethod<String, bool>('inputStatus', {
        'sessions': sessions,
      });
      if (m == null) return null;
      return InputStatus(
        silenced: m['silenced'] ?? false,
        inCall: m['inCall'] ?? false,
      );
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  /// Copies [files] into the shared Music/Reco folder (Music/Reco/[folder]
  /// when given) as [names]; there they survive uninstalling the app.
  /// Throws [ExportException].
  Future<void> exportToMusic({
    required List<String> files,
    required List<String> names,
    String? folder,
  }) async {
    try {
      await _channel.invokeMethod<int>('exportToMusic', {
        'files': files,
        'names': names,
        'folder': folder,
      });
    } on MissingPluginException {
      throw const ExportException(
        ExportException.failed,
        'Saving to Music works on Android only',
      );
    } on PlatformException catch (e) {
      throw ExportException(e.code, e.message ?? e.code);
    }
  }

  Future<void> _invokeQuietly(String method, [Object? args]) async {
    try {
      await _channel.invokeMethod<void>(method, args);
    } on MissingPluginException {
      // Not running on Android (tests, desktop).
    } on PlatformException catch (e) {
      debugPrint('reco/platform $method failed: $e');
    }
  }
}
