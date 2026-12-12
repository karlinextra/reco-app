/// The editor's transport: plays one WAV file with a turntable on top (the
/// jog) and can record what it plays. The real implementation is
/// [NativeSamplePlayer]; tests and non-Android platforms use
/// [FakeSamplePlayer].
library;

abstract class SamplePlayer {
  /// Loads [path], paused at the start. Returns false on failure, see
  /// [lastError].
  bool load(String path);
  void unload();
  bool get isLoaded;

  /// Motor on / off. Playback stops by itself at the end of the file.
  void setPlaying(bool playing);
  bool get playing;
  void seek(double frame);

  /// [held] true: a finger is on the platter and the audio follows
  /// [targetFrame]. False: the motor takes over again.
  void scratch({required bool held, double targetFrame = 0});

  /// How the platter answers: [followSeconds] to catch up with the finger
  /// (small = tight vinyl, large = heavy tape reel), [motorSeconds] for the
  /// motor to bring it back to speed.
  void setFeel({required double followSeconds, required double motorSeconds});

  /// Position in frames (fractional), and the loaded file's size and rate.
  double get position;
  int get length;
  int get sampleRate;

  /// Records everything the player outputs into a WAV at [path].
  bool startCapture(String path, int bitDepth);

  /// Finalises the capture and returns the number of frames written.
  int stopCapture();

  String get lastError;
}
