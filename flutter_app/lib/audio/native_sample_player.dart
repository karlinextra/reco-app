import 'dart:ffi';

import 'package:ffi/ffi.dart';

import 'sample_player.dart';

/// dart:ffi bindings for the reco_player_* part of
/// native_audio/include/reco_audio.h. Keep the signatures in sync with it.
class NativeSamplePlayer implements SamplePlayer {
  NativeSamplePlayer() : _lib = DynamicLibrary.open('libreco_audio.so') {
    _load = _lib
        .lookupFunction<
          Int32 Function(Pointer<Utf8>),
          int Function(Pointer<Utf8>)
        >('reco_player_load');
    _unload = _lib.lookupFunction<Void Function(), void Function()>(
      'reco_player_unload',
    );
    _setPlaying = _lib.lookupFunction<Void Function(Int32), void Function(int)>(
      'reco_player_set_playing',
    );
    _isPlaying = _lib.lookupFunction<Int32 Function(), int Function()>(
      'reco_player_is_playing',
    );
    _seek = _lib.lookupFunction<Void Function(Double), void Function(double)>(
      'reco_player_seek',
    );
    _scratch = _lib
        .lookupFunction<
          Void Function(Int32, Double),
          void Function(int, double)
        >('reco_player_scratch');
    _setFeel = _lib
        .lookupFunction<
          Void Function(Double, Double),
          void Function(double, double)
        >('reco_player_set_feel');
    _getPosition = _lib.lookupFunction<Double Function(), double Function()>(
      'reco_player_get_position',
    );
    _getLength = _lib.lookupFunction<Int64 Function(), int Function()>(
      'reco_player_get_length',
    );
    _getSampleRate = _lib.lookupFunction<Int32 Function(), int Function()>(
      'reco_player_get_sample_rate',
    );
    _startCapture = _lib
        .lookupFunction<
          Int32 Function(Pointer<Utf8>, Int32),
          int Function(Pointer<Utf8>, int)
        >('reco_player_start_capture');
    _stopCapture = _lib.lookupFunction<Int64 Function(), int Function()>(
      'reco_player_stop_capture',
    );
    _lastError = _lib
        .lookupFunction<Pointer<Utf8> Function(), Pointer<Utf8> Function()>(
          'reco_player_last_error',
        );
  }

  final DynamicLibrary _lib;
  late final int Function(Pointer<Utf8>) _load;
  late final void Function() _unload;
  late final void Function(int) _setPlaying;
  late final int Function() _isPlaying;
  late final void Function(double) _seek;
  late final void Function(int, double) _scratch;
  late final void Function(double, double) _setFeel;
  late final double Function() _getPosition;
  late final int Function() _getLength;
  late final int Function() _getSampleRate;
  late final int Function(Pointer<Utf8>, int) _startCapture;
  late final int Function() _stopCapture;
  late final Pointer<Utf8> Function() _lastError;

  bool _loaded = false;

  @override
  bool load(String path) {
    final ptr = path.toNativeUtf8();
    try {
      _loaded = _load(ptr) == 0;
    } finally {
      calloc.free(ptr);
    }
    return _loaded;
  }

  @override
  void unload() {
    _unload();
    _loaded = false;
  }

  @override
  bool get isLoaded => _loaded;

  @override
  void setPlaying(bool playing) => _setPlaying(playing ? 1 : 0);

  @override
  bool get playing => _isPlaying() != 0;

  @override
  void seek(double frame) => _seek(frame);

  @override
  void scratch({required bool held, double targetFrame = 0}) =>
      _scratch(held ? 1 : 0, targetFrame);

  @override
  void setFeel({required double followSeconds, required double motorSeconds}) =>
      _setFeel(followSeconds, motorSeconds);

  @override
  double get position => _getPosition();

  @override
  int get length => _getLength();

  @override
  int get sampleRate => _getSampleRate();

  @override
  bool startCapture(String path, int bitDepth) {
    final ptr = path.toNativeUtf8();
    try {
      return _startCapture(ptr, bitDepth) == 0;
    } finally {
      calloc.free(ptr);
    }
  }

  @override
  int stopCapture() => _stopCapture();

  @override
  String get lastError => _lastError().toDartString();
}
