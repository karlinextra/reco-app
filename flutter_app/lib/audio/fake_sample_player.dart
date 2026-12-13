import 'dart:io';

import '../data/take.dart';
import 'sample_player.dart';

/// Silent stand-in for the native player. Time does not pass by itself:
/// tests move the playhead with [position]. A capture "records" a copy of
/// the loaded file, so the whole scratch-to-new-take flow can run.
class FakeSamplePlayer implements SamplePlayer {
  String? _path;
  String? _capturePath;
  int _length = 0;
  int _sampleRate = 0;

  @override
  bool playing = false;

  @override
  double position = 0;

  /// Last value passed to [scratch].
  bool held = false;
  double target = 0;

  @override
  bool load(String path) {
    final file = File(path);
    if (!file.existsSync()) {
      lastError = 'No such file: $path';
      return false;
    }
    final raf = file.openSync();
    final head = raf.readSync(512);
    raf.closeSync();
    final info = WavInfo.parse(head, file.lengthSync());
    if (info == null) {
      lastError = 'Not a WAV file: $path';
      return false;
    }
    _sampleRate = info.sampleRate;
    _length = info.frames;
    _path = path;
    playing = false;
    position = 0;
    return true;
  }

  @override
  void unload() {
    _path = null;
    _capturePath = null;
    playing = false;
    position = 0;
  }

  @override
  bool get isLoaded => _path != null;

  @override
  void setPlaying(bool playing) => this.playing = playing && isLoaded;

  @override
  void seek(double frame) => position = frame;

  @override
  void scratch({required bool held, double targetFrame = 0}) {
    this.held = held;
    if (held) {
      target = targetFrame;
      position = targetFrame.clamp(0, _length.toDouble());
    }
  }

  @override
  void setFeel({required double followSeconds, required double motorSeconds}) {}

  @override
  int get length => _length;

  @override
  int get sampleRate => _sampleRate;

  @override
  bool startCapture(String path, int bitDepth) {
    if (!isLoaded) return false;
    _capturePath = path;
    return true;
  }

  @override
  int stopCapture() {
    final path = _capturePath;
    if (path == null || _path == null) return 0;
    File(_path!).copySync(path);
    _capturePath = null;
    return _length;
  }

  @override
  String lastError = '';
}
