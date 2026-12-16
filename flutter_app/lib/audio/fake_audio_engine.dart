import 'dart:math';

import 'audio_engine.dart';

/// In-memory engine for widget tests and for running the UI on platforms
/// without the native core. Produces moving levels and writes no files.
/// It remembers what the controller set, so tests can check it.
class FakeAudioEngine implements AudioEngine {
  EngineState _state = EngineState.closed;
  int _rate = 0;
  int _frames = 0;
  double _phase = 0;

  /// Channel count per open source slot.
  final sources = <int, int>{};

  /// Device id per open source slot.
  final sourceDevices = <int, int>{};
  int stripCount = 0;
  final stripSource = List.filled(AudioEngine.maxStrips, 0);
  final stripChannel = List.filled(AudioEngine.maxStrips, 0);
  final gainDb = List.filled(AudioEngine.maxStrips, 0.0);
  final pan = List.filled(AudioEngine.maxStrips, 0.0);
  final muted = List.filled(AudioEngine.maxStrips, false);
  final soloed = List.filled(AudioEngine.maxStrips, false);

  /// Set by a test to simulate an unplugged device (see [lostSources]).
  @override
  int lostSources = 0;
  FileMode? lastFileMode;

  /// Set by a test to simulate a failing disk (see [writeError]).
  @override
  WriteError writeError = WriteError.none;

  /// Free space a test wants the storage to report; null = unknown.
  int? free = 64 * 1024 * 1024 * 1024;

  /// Set by a test: whether [reopenMaster] succeeds.
  bool reopenWorks = true;

  /// Device id [reopenMaster] was last called with; null = never.
  int? reopenedDevice;

  /// Frames the fake "disk" took; stops growing while [writeError] is set.
  int _written = 0;

  @override
  bool openSource({
    required int slot,
    required int deviceId,
    required int sampleRate,
    required int channelCount,
  }) {
    if (slot == 0) {
      sources.clear();
      sourceDevices.clear();
      lostSources = 0;
      _rate = sampleRate > 0 ? sampleRate : 48000;
      _state = EngineState.ready;
    } else if (_state == EngineState.closed) {
      return false;
    }
    sources[slot] = channelCount;
    sourceDevices[slot] = deviceId;
    return true;
  }

  @override
  bool reopenMaster({required int deviceId, required int channelCount}) {
    if (_state == EngineState.closed || !reopenWorks) return false;
    reopenedDevice = deviceId;
    lostSources &= ~1;
    return true;
  }

  @override
  void closeSource(int slot) {
    if (slot > 0) {
      sources.remove(slot);
      sourceDevices.remove(slot);
      lostSources &= ~(1 << slot);
    }
  }

  @override
  void close() {
    sources.clear();
    sourceDevices.clear();
    _state = EngineState.closed;
  }

  @override
  EngineState get state => _state;

  @override
  int sourceChannels(int slot) => sources[slot] ?? 0;

  @override
  int sourceSession(int slot) => sources.containsKey(slot) ? 100 + slot : -1;

  @override
  int get sampleRate => _state == EngineState.closed ? 0 : _rate;

  @override
  void setStripCount(int count) => stripCount = count;

  @override
  void setStripInput(int strip, {required int source, required int channel}) {
    stripSource[strip] = source;
    stripChannel[strip] = channel;
  }

  @override
  void setGainDb(int strip, double db) => gainDb[strip] = db;

  @override
  void setPan(int strip, double value) => pan[strip] = value;

  @override
  void setMute(int strip, bool value) => muted[strip] = value;

  @override
  void setSolo(int strip, bool value) => soloed[strip] = value;

  @override
  LevelFrame readLevels() {
    _phase += 0.15;
    if (_state == EngineState.recording) {
      _frames += _rate ~/ 30;
      if (writeError == WriteError.none) _written = _frames;
    }
    final peaks = List.generate(
      stripCount,
      (i) => muted[i] || !sources.containsKey(stripSource[i])
          ? 0.0
          : 0.3 + 0.25 * sin(_phase + i),
    );
    var left = 0.0, right = 0.0;
    for (var i = 0; i < stripCount; i++) {
      final angle = (pan[i] + 1) * pi / 4;
      left = max(left, peaks[i] * cos(angle));
      right = max(right, peaks[i] * sin(angle));
    }
    return LevelFrame(
      peaks,
      List.filled(stripCount, false),
      masterPeaks: [left, right],
    );
  }

  @override
  bool startRecording({
    required String dir,
    required String baseName,
    required int bitDepth,
    required FileMode fileMode,
  }) {
    if (_state != EngineState.ready) return false;
    lastFileMode = fileMode;
    _frames = 0;
    _written = 0;
    droppedFrames = 0;
    writeError = WriteError.none;
    _state = EngineState.recording;
    return true;
  }

  @override
  void pauseRecording() {
    if (_state == EngineState.recording) _state = EngineState.paused;
  }

  @override
  void resumeRecording() {
    if (_state == EngineState.paused) _state = EngineState.recording;
  }

  @override
  void stopRecording() {
    if (_state != EngineState.closed) _state = EngineState.ready;
  }

  @override
  int get recordedFrames => _frames;

  /// Set by a test to simulate dropouts.
  @override
  int droppedFrames = 0;

  @override
  int get writtenFrames => _written;

  @override
  int? freeBytes(String path) => free;

  @override
  String get lastError => '';
}
