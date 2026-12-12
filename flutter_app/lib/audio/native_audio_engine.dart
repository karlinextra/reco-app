import 'dart:ffi';

import 'package:ffi/ffi.dart';

import 'audio_engine.dart';

/// dart:ffi bindings for native_audio/include/reco_audio.h.
/// Keep the signatures in sync with that header.
class NativeAudioEngine implements AudioEngine {
  NativeAudioEngine() : _lib = DynamicLibrary.open('libreco_audio.so') {
    _open = _lib
        .lookupFunction<
          Int32 Function(Int32, Int32, Int32),
          int Function(int, int, int)
        >('reco_open');
    _close = _lib.lookupFunction<Void Function(), void Function()>(
      'reco_close',
    );
    _getState = _lib.lookupFunction<Int32 Function(), int Function()>(
      'reco_get_state',
    );
    _getChannelCount = _lib.lookupFunction<Int32 Function(), int Function()>(
      'reco_get_channel_count',
    );
    _getSampleRate = _lib.lookupFunction<Int32 Function(), int Function()>(
      'reco_get_sample_rate',
    );
    _streamLost = _lib.lookupFunction<Int32 Function(), int Function()>(
      'reco_stream_lost',
    );
    _setGainDb = _lib
        .lookupFunction<
          Void Function(Int32, Float),
          void Function(int, double)
        >('reco_set_gain_db');
    _setMute = _lib
        .lookupFunction<Void Function(Int32, Int32), void Function(int, int)>(
          'reco_set_mute',
        );
    _setSolo = _lib
        .lookupFunction<Void Function(Int32, Int32), void Function(int, int)>(
          'reco_set_solo',
        );
    _readLevels = _lib
        .lookupFunction<
          Int32 Function(Pointer<Float>, Pointer<Int32>, Int32),
          int Function(Pointer<Float>, Pointer<Int32>, int)
        >('reco_read_levels');
    _startRecording = _lib
        .lookupFunction<
          Int32 Function(Pointer<Utf8>, Pointer<Utf8>, Int32, Int32),
          int Function(Pointer<Utf8>, Pointer<Utf8>, int, int)
        >('reco_start_recording');
    _pause = _lib.lookupFunction<Void Function(), void Function()>(
      'reco_pause_recording',
    );
    _resume = _lib.lookupFunction<Void Function(), void Function()>(
      'reco_resume_recording',
    );
    _stop = _lib.lookupFunction<Void Function(), void Function()>(
      'reco_stop_recording',
    );
    _recordedFrames = _lib.lookupFunction<Int64 Function(), int Function()>(
      'reco_get_recorded_frames',
    );
    _droppedFrames = _lib.lookupFunction<Int64 Function(), int Function()>(
      'reco_get_dropped_frames',
    );
    _lastError = _lib
        .lookupFunction<Pointer<Utf8> Function(), Pointer<Utf8> Function()>(
          'reco_last_error',
        );
  }

  /// Must match RECO_MAX_CHANNELS.
  static const maxChannels = 32;

  final DynamicLibrary _lib;
  late final int Function(int, int, int) _open;
  late final void Function() _close;
  late final int Function() _getState;
  late final int Function() _getChannelCount;
  late final int Function() _getSampleRate;
  late final int Function() _streamLost;
  late final void Function(int, double) _setGainDb;
  late final void Function(int, int) _setMute;
  late final void Function(int, int) _setSolo;
  late final int Function(Pointer<Float>, Pointer<Int32>, int) _readLevels;
  late final int Function(Pointer<Utf8>, Pointer<Utf8>, int, int)
  _startRecording;
  late final void Function() _pause;
  late final void Function() _resume;
  late final void Function() _stop;
  late final int Function() _recordedFrames;
  late final int Function() _droppedFrames;
  late final Pointer<Utf8> Function() _lastError;

  // Reused for every level read; lives as long as the app.
  final Pointer<Float> _peaks = calloc<Float>(maxChannels);
  final Pointer<Int32> _clips = calloc<Int32>(maxChannels);

  @override
  bool open({
    required int deviceId,
    required int sampleRate,
    required int channelCount,
  }) => _open(deviceId, sampleRate, channelCount) == 0;

  @override
  void close() => _close();

  @override
  EngineState get state =>
      EngineState.values[_getState().clamp(0, EngineState.values.length - 1)];

  @override
  int get channelCount => _getChannelCount();

  @override
  int get sampleRate => _getSampleRate();

  @override
  bool get streamLost => _streamLost() != 0;

  @override
  void setGainDb(int channel, double gainDb) => _setGainDb(channel, gainDb);

  @override
  void setMute(int channel, bool muted) => _setMute(channel, muted ? 1 : 0);

  @override
  void setSolo(int channel, bool solo) => _setSolo(channel, solo ? 1 : 0);

  @override
  LevelFrame readLevels() {
    final n = _readLevels(_peaks, _clips, maxChannels);
    return LevelFrame(
      List<double>.generate(n, (i) => _peaks[i]),
      List<bool>.generate(n, (i) => _clips[i] != 0),
    );
  }

  @override
  bool startRecording({
    required String dir,
    required String baseName,
    required int bitDepth,
    required FileMode fileMode,
  }) {
    final dirPtr = dir.toNativeUtf8();
    final namePtr = baseName.toNativeUtf8();
    try {
      return _startRecording(dirPtr, namePtr, bitDepth, fileMode.index) == 0;
    } finally {
      calloc.free(dirPtr);
      calloc.free(namePtr);
    }
  }

  @override
  void pauseRecording() => _pause();

  @override
  void resumeRecording() => _resume();

  @override
  void stopRecording() => _stop();

  @override
  int get recordedFrames => _recordedFrames();

  @override
  int get droppedFrames => _droppedFrames();

  @override
  String get lastError => _lastError().toDartString();
}
