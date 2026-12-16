/// Abstraction over the native audio core so the UI and tests do not depend
/// on FFI. The real implementation is [NativeAudioEngine]; tests and
/// non-Android platforms use [FakeAudioEngine].
///
/// The engine is a small mixer. Sources (input devices) feed strips; each
/// strip takes one channel of one source and has gain, pan, mute and solo;
/// the strips are summed into a stereo master.
library;

enum EngineState { closed, ready, recording, paused }

/// Why the disk stopped taking a take. Values match RECO_WRITE_* in
/// reco_audio.h.
enum WriteError {
  none,

  /// No space left on the storage (or the quota is used up).
  diskFull,

  /// Any other write failure.
  failed,
}

/// What a take holds on disk. Values match RECO_FILES_* in reco_audio.h.
enum FileMode {
  /// One stereo WAV: the master, with gain and pan applied.
  mix,

  /// One mono WAV per strip, after gain and before pan.
  tracks,
}

/// Peaks (linear, 0..1+) and clip flags since the previous read: one entry
/// per strip, and left / right for the master.
class LevelFrame {
  const LevelFrame(
    this.peaks,
    this.clips, {
    this.masterPeaks = const [0, 0],
    this.masterClips = const [false, false],
  });
  final List<double> peaks;
  final List<bool> clips;
  final List<double> masterPeaks;
  final List<bool> masterClips;

  static const empty = LevelFrame([], []);
}

abstract class AudioEngine {
  /// Must match RECO_MAX_SOURCES and RECO_MAX_STRIPS in reco_audio.h.
  static const maxSources = 4;
  static const maxStrips = 16;

  /// Opens an input device in [slot]. [deviceId] 0 = system default.
  ///
  /// Slot 0 is the clock master: opening it closes every other source, and
  /// its rate ([sampleRate] 0 = device native) becomes the session's rate.
  /// The other slots follow the master's clock. Returns false on failure,
  /// see [lastError].
  bool openSource({
    required int slot,
    required int deviceId,
    required int sampleRate,
    required int channelCount,
  });

  /// Reopens the master (slot 0) after [lostSources] reported it lost, at the
  /// session's rate, without stopping a take: recording goes on and the time
  /// without input is added to [droppedFrames]. Returns false on failure.
  bool reopenMaster({required int deviceId, required int channelCount});

  /// Closes one of the sources 1.. ; the master goes with [close].
  void closeSource(int slot);
  void close();

  EngineState get state;

  /// Channels negotiated with the device in [slot] (0 when not open).
  int sourceChannels(int slot);

  /// Android audio session id of the stream in [slot]; -1 when it has none.
  int sourceSession(int slot);

  /// Rate of the session (0 when closed).
  int get sampleRate;

  /// Bit n is set when source n lost its device since it was opened.
  int get lostSources;

  void setStripCount(int count);

  /// A source that is not open, or -1, gives silence.
  void setStripInput(int strip, {required int source, required int channel});
  void setGainDb(int strip, double gainDb);

  /// -1 = left, 0 = centre, 1 = right.
  void setPan(int strip, double pan);
  void setMute(int strip, bool muted);
  void setSolo(int strip, bool solo);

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

  /// Frames that reached the take's files: [recordedFrames] once a take has
  /// stopped, unless the disk failed — then what the files really hold.
  int get writtenFrames;

  /// Set when the disk stopped taking the current (or last) take. The take
  /// keeps running until it is stopped, but nothing more is saved.
  WriteError get writeError;

  /// Free bytes on the storage holding [path]; null when unknown.
  int? freeBytes(String path);
  String get lastError;
}
