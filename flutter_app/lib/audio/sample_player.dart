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
