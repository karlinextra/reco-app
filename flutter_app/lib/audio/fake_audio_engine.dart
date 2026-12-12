import 'dart:math';

import 'audio_engine.dart';

/// In-memory engine for widget tests and for running the UI on platforms
/// without the native core. Produces moving levels and writes no files.
class FakeAudioEngine implements AudioEngine {
  EngineState _state = EngineState.closed;
  int _channels = 0;
  int _rate = 0;
  int _frames = 0;
  double _phase = 0;
  final _muted = <int>{};

  @override
  bool open({
    required int deviceId,
    required int sampleRate,
    required int channelCount,
  }) {
    _channels = channelCount;
    _rate = sampleRate > 0 ? sampleRate : 48000;
    _state = EngineState.ready;
    return true;
  }

  @override
  void close() => _state = EngineState.closed;

  @override
  EngineState get state => _state;

  @override
  int get channelCount => _state == EngineState.closed ? 0 : _channels;

  @override
  int get sampleRate => _state == EngineState.closed ? 0 : _rate;

  @override
  bool get streamLost => false;

  @override
  void setGainDb(int channel, double gainDb) {}

  @override
  void setMute(int channel, bool muted) =>
      muted ? _muted.add(channel) : _muted.remove(channel);

  @override
  void setSolo(int channel, bool solo) {}

  @override
  LevelFrame readLevels() {
    _phase += 0.15;
    if (_state == EngineState.recording) _frames += _rate ~/ 30;
    return LevelFrame(
      List.generate(
        _channels,
        (i) => _muted.contains(i) ? 0.0 : 0.3 + 0.25 * sin(_phase + i),
      ),
      List.filled(_channels, false),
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
    _frames = 0;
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

  @override
  int get droppedFrames => 0;

  @override
  String get lastError => '';
}
