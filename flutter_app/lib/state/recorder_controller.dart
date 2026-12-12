import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../audio/audio_engine.dart';
import '../audio/platform_bridge.dart';
import '../data/settings.dart';
import '../data/take.dart';
import '../data/take_repository.dart';

enum RecorderStatus {
  starting,
  needsPermission,
  permissionBlocked,
  error,
  ready,
}

enum PermissionOutcome { granted, denied, blocked }

/// UI-side state of one input channel. The engine holds the same values.
class ChannelStrip {
  ChannelStrip(this.name);
  final String name;
  double gainDb = 0;
  bool mute = false;
  bool solo = false;
}

/// Meter values refreshed ~30 times a second. Kept apart from
/// [RecorderController] so only the meter widgets repaint at that rate.
class Meters extends ChangeNotifier {
  static const minDb = -60.0;

  /// Rolling window of master peaks for the live waveform (linear 0..1).
  static const waveformPoints = 240;

  List<double> levelDb = [];
  List<double> holdDb = [];
  List<bool> clip = [];
  double masterDb = minDb;
  final List<double> waveform = List.filled(waveformPoints, 0, growable: true);

  void _resize(int channels) {
    levelDb = List.filled(channels, minDb);
    holdDb = List.filled(channels, minDb);
    clip = List.filled(channels, false);
    masterDb = minDb;
  }

  void _notify() => notifyListeners();
}

/// Owns the audio engine: device selection, the input stream lifecycle,
/// channel controls, metering and the record / pause / stop transport.
class RecorderController extends ChangeNotifier with WidgetsBindingObserver {
  RecorderController({
    required this.engine,
    required this.bridge,
    required this.settings,
    required this.takes,
    required this.requestPermission,
  });

  final AudioEngine engine;
  final PlatformBridge bridge;
  final AppSettings settings;
  final TakeRepository takes;
  final Future<PermissionOutcome> Function() requestPermission;

  static const _tick = Duration(milliseconds: 33);
  static const _meterFallDbPerTick = 0.9; // ~27 dB/s
  static const _holdTicks = 45; // 1.5 s
  static const _clipTicks = 60; // 2 s
  static const _savedPeakBuckets = 300;

  final meters = Meters();
  final elapsed = ValueNotifier<Duration>(Duration.zero);

  RecorderStatus status = RecorderStatus.starting;
  String errorMessage = '';
  List<InputDevice> devices = [InputDevice.systemDefault];
  InputDevice device = InputDevice.systemDefault;
  List<ChannelStrip> channels = [];

  /// Name the next take will get; the user may edit it before recording.
  String takeName = '';
  bool _takeNameEdited = false;

  Timer? _timer;
  List<int> _holdAge = [];
  List<int> _clipAge = [];
  final List<double> _takePeaks = [];
  String? _takeBaseName;
  DateTime? _takeStarted;
  bool _busy = false;

  EngineState get state => engine.state;
  bool get isRecording => state == EngineState.recording;
  bool get isPaused => state == EngineState.paused;
  bool get isTakeActive => isRecording || isPaused;
  int get sampleRate => engine.sampleRate;
  int get droppedFrames => engine.droppedFrames;

  Future<void> init() async {
    WidgetsBinding.instance.addObserver(this);
    bridge.onDevicesChanged = _onDevicesChanged;
    settings.addListener(_onSettingsChanged);
    await takes.refresh();
    await _prepareNextTakeName();
    await start();
  }

  /// Asks for the microphone permission and opens the input stream.
  Future<void> start() async {
    final outcome = await requestPermission();
    if (outcome != PermissionOutcome.granted) {
      status = outcome == PermissionOutcome.blocked
          ? RecorderStatus.permissionBlocked
          : RecorderStatus.needsPermission;
      notifyListeners();
      return;
    }
    await refreshDevices();
    _openStream();
  }

  Future<void> refreshDevices() async {
    devices = await bridge.listInputDevices();
    final wanted = settings.deviceKey;
    device = devices.firstWhere(
      (d) => d.key == wanted,
      orElse: () => InputDevice.systemDefault,
    );
    notifyListeners();
  }

  Future<void> selectDevice(InputDevice selected) async {
    if (isTakeActive) return;
    device = selected;
    settings.deviceKey = selected.id == 0 ? '' : selected.key;
    _openStream();
  }

  void _openStream() {
    var ok = engine.open(
      deviceId: device.id,
      sampleRate: settings.sampleRate,
      channelCount: device.preferredChannels,
    );
    if (!ok && device.id != 0) {
      // The remembered device is gone or refuses the format: use the default.
      device = InputDevice.systemDefault;
      ok = engine.open(
        deviceId: 0,
        sampleRate: settings.sampleRate,
        channelCount: 2,
      );
    }
    if (!ok) {
      status = RecorderStatus.error;
      errorMessage = engine.lastError;
      _timer?.cancel();
      notifyListeners();
      return;
    }

    final count = engine.channelCount;
    if (channels.length != count) {
      channels = [
        for (var i = 0; i < count; i++) ChannelStrip(_channelName(i, count)),
      ];
    }
    for (var i = 0; i < count; i++) {
      engine.setGainDb(i, channels[i].gainDb);
      engine.setMute(i, channels[i].mute);
      engine.setSolo(i, channels[i].solo);
    }
    _lastRate = settings.sampleRate;
    meters._resize(count);
    _holdAge = List.filled(count, 0);
    _clipAge = List.filled(count, 0);
    status = RecorderStatus.ready;
    _timer?.cancel();
    _timer = Timer.periodic(_tick, (_) => _poll());
    notifyListeners();
  }

  String _channelName(int index, int count) {
    if (count == 1) return 'MONO';
    if (count == 2) return index == 0 ? 'L' : 'R';
    return 'CH ${index + 1}';
  }

  void setGainDb(int channel, double gainDb) {
    channels[channel].gainDb = gainDb;
    engine.setGainDb(channel, gainDb);
    notifyListeners();
  }

  void toggleMute(int channel) {
    final strip = channels[channel]..mute = !channels[channel].mute;
    engine.setMute(channel, strip.mute);
    notifyListeners();
  }

  void toggleSolo(int channel) {
    final strip = channels[channel]..solo = !channels[channel].solo;
    engine.setSolo(channel, strip.solo);
    notifyListeners();
  }

  void renameNextTake(String name) {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return;
    takeName = trimmed;
    _takeNameEdited = true;
    notifyListeners();
  }

  Future<void> _prepareNextTakeName() async {
    _takeBaseName = await takes.nextBaseName();
    takeName = _takeBaseName!;
    _takeNameEdited = false;
    notifyListeners();
  }

  Future<void> startRecording() async {
    if (_busy || status != RecorderStatus.ready || state != EngineState.ready) {
      return;
    }
    _busy = true;
    try {
      final baseName = await takes.nextBaseName();
      if (!_takeNameEdited) takeName = baseName;
      _takeBaseName = baseName;
      await Directory(takes.dirFor(baseName)).create(recursive: true);
      final ok = engine.startRecording(
        dir: takes.dirFor(baseName),
        baseName: baseName,
        bitDepth: settings.bitDepth,
        fileMode: settings.fileMode,
      );
      if (!ok) {
        await takes.discardDir(baseName);
        errorMessage = engine.lastError;
        notifyListeners();
        return;
      }
      _takeStarted = DateTime.now();
      _takePeaks.clear();
      elapsed.value = Duration.zero;
      await bridge.startRecordingService(takeName);
      notifyListeners();
    } finally {
      _busy = false;
    }
  }

  void togglePause() {
    if (isRecording) {
      engine.pauseRecording();
    } else if (isPaused) {
      engine.resumeRecording();
    }
    notifyListeners();
  }

  /// Stops the take, finalises the files and adds it to the library.
  Future<Take?> stopRecording() async {
    if (_busy || !isTakeActive) return null;
    _busy = true;
    try {
      final rate = engine.sampleRate;
      final count = engine.channelCount;
      final split = settings.fileMode == FileMode.splitMono;
      engine.stopRecording();
      await bridge.stopRecordingService();

      final baseName = _takeBaseName!;
      final frames = engine.recordedFrames;
      Take? take;
      if (frames == 0) {
        await takes.discardDir(baseName);
      } else {
        take = Take(
          dir: takes.dirFor(baseName),
          name: takeName,
          createdAt: _takeStarted ?? DateTime.now(),
          sampleRate: rate,
          bitDepth: settings.bitDepth,
          channels: count,
          frames: frames,
          files: split
              ? [for (var i = 1; i <= count; i++) '${baseName}_ch$i.wav']
              : ['$baseName.wav'],
          peaks: _downsample(_takePeaks, _savedPeakBuckets),
          droppedFrames: engine.droppedFrames,
        );
        await takes.add(take);
      }
      await _prepareNextTakeName();
      return take;
    } finally {
      _busy = false;
    }
  }

  static List<double> _downsample(List<double> peaks, int buckets) {
    if (peaks.length <= buckets) return List.of(peaks);
    return [
      for (var b = 0; b < buckets; b++)
        peaks
            .sublist(
              b * peaks.length ~/ buckets,
              math.max(
                (b + 1) * peaks.length ~/ buckets,
                b * peaks.length ~/ buckets + 1,
              ),
            )
            .reduce(math.max),
    ];
  }

  void _poll() {
    if (engine.streamLost) {
      _recoverFromLostStream();
      return;
    }
    final frame = engine.readLevels();
    final n = math.min(frame.peaks.length, meters.levelDb.length);
    var master = 0.0;
    for (var i = 0; i < n; i++) {
      final peak = frame.peaks[i];
      master = math.max(master, peak);
      final db = _toDb(peak);
      meters.levelDb[i] = math.max(db, meters.levelDb[i] - _meterFallDbPerTick);
      if (db >= meters.holdDb[i] || ++_holdAge[i] > _holdTicks) {
        meters.holdDb[i] = db;
        _holdAge[i] = 0;
      }
      if (frame.clips[i]) {
        meters.clip[i] = true;
        _clipAge[i] = 0;
      } else if (meters.clip[i] && ++_clipAge[i] > _clipTicks) {
        meters.clip[i] = false;
      }
    }
    meters.masterDb = math.max(
      _toDb(master),
      meters.masterDb - _meterFallDbPerTick,
    );
    if (!isPaused) {
      meters.waveform
        ..removeAt(0)
        ..add(master.clamp(0.0, 1.0));
    }
    if (isRecording) {
      _takePeaks.add(master.clamp(0.0, 1.0));
    }
    if (isTakeActive && sampleRate > 0) {
      final now = Duration(
        milliseconds: engine.recordedFrames * 1000 ~/ sampleRate,
      );
      if (now.inMilliseconds ~/ 100 != elapsed.value.inMilliseconds ~/ 100) {
        elapsed.value = now;
      }
    }
    meters._notify();
  }

  static double _toDb(double linear) => linear <= 0.001
      ? Meters.minDb
      : math.max(Meters.minDb, 20 * math.log(linear) / math.ln10);

  /// The input was unplugged: keep what was recorded and fall back to another input.
  Future<void> _recoverFromLostStream() async {
    _timer?.cancel();
    if (isTakeActive) await stopRecording();
    await refreshDevices();
    _openStream();
  }

  void _onDevicesChanged() {
    // While a take runs the device list is refreshed by the lost-stream path.
    if (!isTakeActive && status == RecorderStatus.ready) {
      refreshDevices().then((_) {
        if (device.id == 0 || !devices.any((d) => d.id == device.id)) {
          _openStream();
        }
      });
    }
  }

  int _lastRate = 0;
  void _onSettingsChanged() {
    // Only the sample rate needs a new stream; bit depth and layout apply per take.
    if (_lastRate != settings.sampleRate &&
        status == RecorderStatus.ready &&
        !isTakeActive) {
      _lastRate = settings.sampleRate;
      _openStream();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (status != RecorderStatus.ready && status != RecorderStatus.error) {
      return;
    }
    if (state == AppLifecycleState.paused && !isTakeActive) {
      // Release the microphone while nobody is looking at the meters.
      _timer?.cancel();
      engine.close();
    } else if (state == AppLifecycleState.resumed &&
        engine.state == EngineState.closed) {
      _openStream();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    settings.removeListener(_onSettingsChanged);
    _timer?.cancel();
    engine.close();
    elapsed.dispose();
    meters.dispose();
    super.dispose();
  }
}
