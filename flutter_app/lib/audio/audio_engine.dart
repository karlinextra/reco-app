/// Abstraction over the native audio core so the UI and tests do not depend
/// on FFI. The real implementation is [NativeAudioEngine]; tests and
/// non-Android platforms use [FakeAudioEngine].
library;

enum EngineState { closed, ready, recording, paused }

/// How a take is laid out on disk. Values match RECO_FILES_* in reco_audio.h.
enum FileMode { interleaved, splitMono }

/// Per-channel peaks (linear, 0..1+) and clip flags since the previous read.
class LevelFrame {
  const LevelFrame(this.peaks, this.clips);
  final List<double> peaks;
  final List<bool> clips;

  static const empty = LevelFrame([], []);
}

abstract class AudioEngine {
  /// Opens the input stream. [deviceId] 0 = system default, [sampleRate] 0 =
  /// device native. Returns false on failure, see [lastError].
  bool open({
    required int deviceId,
    required int sampleRate,
    required int channelCount,
  });
  void close();

  EngineState get state;

  /// Values actually negotiated with the device (0 when closed).
  int get channelCount;
  int get sampleRate;

  /// True when the device disappeared since the last [open].
  bool get streamLost;

  void setGainDb(int channel, double gainDb);
  void setMute(int channel, bool muted);
  void setSolo(int channel, bool solo);

  LevelFrame readLevels();

  /// [bitDepth] is 16, 24 or 32 (float).
  bool startRecording({
    required String dir,
    required String baseName,
    required int bitDepth,
    required FileMode fileMode,
  });
  void pauseRecording();
  void resumeRecording();

  /// Blocks briefly while buffered audio is flushed to disk.
  void stopRecording();

  int get recordedFrames;
  int get droppedFrames;
  String get lastError;
}
