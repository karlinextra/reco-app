import 'dart:ffi';

import 'package:ffi/ffi.dart';

import 'audio_engine.dart';

typedef _VoidIntInt = void Function(int, int);
typedef _NativeVoidIntInt = Void Function(Int32, Int32);

/// dart:ffi bindings for native_audio/include/reco_audio.h.
/// Keep the signatures in sync with that header.
class NativeAudioEngine implements AudioEngine {
  NativeAudioEngine() : _lib = DynamicLibrary.open('libreco_audio.so') {
    _openSource = _lib
        .lookupFunction<
          Int32 Function(Int32, Int32, Int32, Int32),
          int Function(int, int, int, int)
        >('reco_open_source');
    _closeSource = _lib
        .lookupFunction<Void Function(Int32), void Function(int)>(
          'reco_close_source',
        );
    _close = _lib.lookupFunction<Void Function(), void Function()>(
      'reco_close',
    );
    _getState = _lib.lookupFunction<Int32 Function(), int Function()>(
      'reco_get_state',
    );
    _getSourceChannels = _lib
        .lookupFunction<Int32 Function(Int32), int Function(int)>(
          'reco_get_source_channels',
        );
    _getSourceSession = _lib
        .lookupFunction<Int32 Function(Int32), int Function(int)>(
          'reco_get_source_session',
        );
    _getSampleRate = _lib.lookupFunction<Int32 Function(), int Function()>(
      'reco_get_sample_rate',
    );
    _lostSources = _lib.lookupFunction<Int32 Function(), int Function()>(
      'reco_lost_sources',
    );
    _setStripCount = _lib
        .lookupFunction<Void Function(Int32), void Function(int)>(
          'reco_set_strip_count',
        );
    _setStripInput = _lib
        .lookupFunction<
          Void Function(Int32, Int32, Int32),
          void Function(int, int, int)
        >('reco_set_strip_input');
    _setGainDb = _lib
        .lookupFunction<
          Void Function(Int32, Float),
          void Function(int, double)
        >('reco_set_gain_db');
    _setPan = _lib
        .lookupFunction<
          Void Function(Int32, Float),
          void Function(int, double)
        >('reco_set_pan');
    _setMute = _lib.lookupFunction<_NativeVoidIntInt, _VoidIntInt>(
      'reco_set_mute',
    );
    _setSolo = _lib.lookupFunction<_NativeVoidIntInt, _VoidIntInt>(
      'reco_set_solo',
    );
    _readLevels = _lib
        .lookupFunction<
          Int32 Function(Pointer<Float>, Pointer<Int32>, Int32),
          int Function(Pointer<Float>, Pointer<Int32>, int)
        >('reco_read_levels');
    _readMaster = _lib
        .lookupFunction<
          Void Function(Pointer<Float>, Pointer<Int32>),
          void Function(Pointer<Float>, Pointer<Int32>)
        >('reco_read_master');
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
    _reopenMaster = _lib
        .lookupFunction<Int32 Function(Int32, Int32), int Function(int, int)>(
          'reco_reopen_master',
        );
    _writtenFrames = _lib.lookupFunction<Int64 Function(), int Function()>(
      'reco_get_written_frames',
    );
    _writeError = _lib.lookupFunction<Int32 Function(), int Function()>(
      'reco_get_write_error',
    );
    _freeBytes = _lib
        .lookupFunction<
          Int64 Function(Pointer<Utf8>),
          int Function(Pointer<Utf8>)
        >('reco_get_free_bytes');
    _lastError = _lib
        .lookupFunction<Pointer<Utf8> Function(), Pointer<Utf8> Function()>(
          'reco_last_error',
        );
  }

  final DynamicLibrary _lib;
  late final int Function(int, int, int, int) _openSource;
  late final void Function(int) _closeSource;
  late final int Function(int, int) _reopenMaster;
  late final void Function() _close;
  late final int Function() _getState;
  late final int Function(int) _getSourceChannels;
  late final int Function(int) _getSourceSession;
  late final int Function() _getSampleRate;
  late final int Function() _lostSources;
  late final void Function(int) _setStripCount;
  late final void Function(int, int, int) _setStripInput;
  late final void Function(int, double) _setGainDb;
  late final void Function(int, double) _setPan;
  late final _VoidIntInt _setMute;
  late final _VoidIntInt _setSolo;
  late final int Function(Pointer<Float>, Pointer<Int32>, int) _readLevels;
  late final void Function(Pointer<Float>, Pointer<Int32>) _readMaster;
  late final int Function(Pointer<Utf8>, Pointer<Utf8>, int, int)
  _startRecording;
  late final void Function() _pause;
  late final void Function() _resume;
  late final void Function() _stop;
  late final int Function() _recordedFrames;
  late final int Function() _droppedFrames;
  late final int Function() _writtenFrames;
  late final int Function() _writeError;
  late final int Function(Pointer<Utf8>) _freeBytes;
  late final Pointer<Utf8> Function() _lastError;

  // Reused for every level read; live as long as the app.
  final Pointer<Float> _peaks = calloc<Float>(AudioEngine.maxStrips);
  final Pointer<Int32> _clips = calloc<Int32>(AudioEngine.maxStrips);
  final Pointer<Float> _masterPeaks = calloc<Float>(2);
  final Pointer<Int32> _masterClips = calloc<Int32>(2);

  @override
  bool openSource({
    required int slot,
    required int deviceId,
    required int sampleRate,
    required int channelCount,
  }) => _openSource(slot, deviceId, sampleRate, channelCount) == 0;

  @override
  bool reopenMaster({required int deviceId, required int channelCount}) =>
      _reopenMaster(deviceId, channelCount) == 0;

  @override
  void closeSource(int slot) => _closeSource(slot);

  @override
  void close() => _close();

  @override
  EngineState get state =>
      EngineState.values[_getState().clamp(0, EngineState.values.length - 1)];

  @override
  int sourceChannels(int slot) => _getSourceChannels(slot);

  @override
  int sourceSession(int slot) => _getSourceSession(slot);

  @override
  int get sampleRate => _getSampleRate();

  @override
  int get lostSources => _lostSources();

  @override
  void setStripCount(int count) => _setStripCount(count);

  @override
  void setStripInput(int strip, {required int source, required int channel}) =>
      _setStripInput(strip, source, channel);

  @override
  void setGainDb(int strip, double gainDb) => _setGainDb(strip, gainDb);

  @override
  void setPan(int strip, double pan) => _setPan(strip, pan);

  @override
  void setMute(int strip, bool muted) => _setMute(strip, muted ? 1 : 0);

  @override
  void setSolo(int strip, bool solo) => _setSolo(strip, solo ? 1 : 0);

  @override
  LevelFrame readLevels() {
    final n = _readLevels(_peaks, _clips, AudioEngine.maxStrips);
    _readMaster(_masterPeaks, _masterClips);
    return LevelFrame(
      List<double>.generate(n, (i) => _peaks[i]),
      List<bool>.generate(n, (i) => _clips[i] != 0),
      masterPeaks: [_masterPeaks[0], _masterPeaks[1]],
      masterClips: [_masterClips[0] != 0, _masterClips[1] != 0],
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
  int get writtenFrames => _writtenFrames();

  @override
  WriteError get writeError {
    final code = _writeError();
    return code >= 0 && code < WriteError.values.length
        ? WriteError.values[code]
        : WriteError.failed;
  }

  @override
  int? freeBytes(String path) {
    final p = path.toNativeUtf8();
    try {
      final bytes = _freeBytes(p);
      return bytes < 0 ? null : bytes;
    } finally {
      calloc.free(p);
    }
  }

  @override
  String get lastError => _lastError().toDartString();
}
