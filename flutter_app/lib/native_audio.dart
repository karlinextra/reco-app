import 'dart:ffi' as ffi;
import 'dart:io';
import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart';

// Dart FFI structs must be 'final' or 'base' and use correct pointer types
final class AudioDeviceInfo extends ffi.Struct {
  @ffi.Int32()
  external int id;

  external ffi.Pointer<ffi.Char> name;

  @ffi.Int32()
  external int numChannels;
}

final class AudioChannelInfo extends ffi.Struct {
  @ffi.Int32()
  external int channelIndex;

  external ffi.Pointer<ffi.Char> name;

  @ffi.Float()
  external double gain;

  @ffi.Int32()
  external int muted;

  @ffi.Int32()
  external int solo;
}

// Native typedefs (C signatures)
typedef NativeGetNumInputDevicesC = ffi.Int32 Function();
typedef NativeGetInputDeviceInfoC = AudioDeviceInfo Function(ffi.Int32);

typedef NativeGetNumInputChannelsC = ffi.Int32 Function();
typedef NativeGetInputChannelInfoC = AudioChannelInfo Function(ffi.Int32);

typedef NativeSelectInputDeviceC = ffi.Void Function(ffi.Int32);
typedef NativeSelectInputChannelsC =
    ffi.Void Function(ffi.Pointer<ffi.Int32>, ffi.Int32);

typedef NativeSetChannelGainC = ffi.Void Function(ffi.Int32, ffi.Float);
typedef NativeSetChannelMuteC = ffi.Void Function(ffi.Int32, ffi.Int32);
typedef NativeSetChannelSoloC = ffi.Void Function(ffi.Int32, ffi.Int32);

typedef NativeStartRecordingC = ffi.Void Function();
typedef NativeStopRecordingC = ffi.Void Function();
typedef NativePauseRecordingC = ffi.Void Function();
typedef NativeResumeRecordingC = ffi.Void Function();
typedef NativeIsRecordingC = ffi.Int32 Function();

typedef NativeGetRecordingStateC = ffi.Int32 Function();

typedef NativeGetInputLevelsC = ffi.Pointer<ffi.Float> Function();
typedef NativeGetInputClippingC = ffi.Pointer<ffi.Int32> Function();

typedef NativeFreeC = ffi.Void Function(ffi.Pointer<ffi.Void>);

// Dart typedefs (Dart signatures)
typedef NativeGetNumInputDevicesDart = int Function();
typedef NativeGetInputDeviceInfoDart = AudioDeviceInfo Function(int);

typedef NativeGetNumInputChannelsDart = int Function();
typedef NativeGetInputChannelInfoDart = AudioChannelInfo Function(int);

typedef NativeSelectInputDeviceDart = void Function(int);
typedef NativeSelectInputChannelsDart =
    void Function(ffi.Pointer<ffi.Int32>, int);

typedef NativeSetChannelGainDart = void Function(int, double);
typedef NativeSetChannelMuteDart = void Function(int, int);
typedef NativeSetChannelSoloDart = void Function(int, int);

typedef NativeStartRecordingDart = void Function();
typedef NativeStopRecordingDart = void Function();
typedef NativePauseRecordingDart = void Function();
typedef NativeResumeRecordingDart = void Function();
typedef NativeIsRecordingDart = int Function();

typedef NativeGetRecordingStateDart = int Function();

typedef NativeGetInputLevelsDart = ffi.Pointer<ffi.Float> Function();
typedef NativeGetInputClippingDart = ffi.Pointer<ffi.Int32> Function();

typedef NativeFreeDart = void Function(ffi.Pointer<ffi.Void>);

class NativeAudio {
  static final ffi.DynamicLibrary _lib = () {
    if (Platform.isAndroid) {
      return ffi.DynamicLibrary.open('libnative_audio_app.so');
    } else if (Platform.isMacOS) {
      return ffi.DynamicLibrary.open('libnative_audio_app.dylib');
    } else if (Platform.isWindows) {
      return ffi.DynamicLibrary.open('native_audio_app.dll');
    } else if (Platform.isLinux) {
      return ffi.DynamicLibrary.open('libnative_audio_app.so');
    } else {
      throw UnsupportedError('Unsupported platform');
    }
  }();

  static final NativeGetNumInputDevicesDart _getNumInputDevices = _lib
      .lookupFunction<NativeGetNumInputDevicesC, NativeGetNumInputDevicesDart>(
        'getNumInputDevices',
      );

  static final NativeGetInputDeviceInfoDart _getInputDeviceInfo = _lib
      .lookupFunction<NativeGetInputDeviceInfoC, NativeGetInputDeviceInfoDart>(
        'getInputDeviceInfo',
      );

  static final NativeGetNumInputChannelsDart _getNumInputChannels = _lib
      .lookupFunction<
        NativeGetNumInputChannelsC,
        NativeGetNumInputChannelsDart
      >('getNumInputChannels');

  static final NativeGetInputChannelInfoDart _getInputChannelInfo = _lib
      .lookupFunction<
        NativeGetInputChannelInfoC,
        NativeGetInputChannelInfoDart
      >('getInputChannelInfo');

  static final NativeSelectInputDeviceDart _selectInputDevice = _lib
      .lookupFunction<NativeSelectInputDeviceC, NativeSelectInputDeviceDart>(
        'selectInputDevice',
      );

  static final NativeSelectInputChannelsDart _selectInputChannels = _lib
      .lookupFunction<
        NativeSelectInputChannelsC,
        NativeSelectInputChannelsDart
      >('selectInputChannels');

  static final NativeSetChannelGainDart _setChannelGain = _lib
      .lookupFunction<NativeSetChannelGainC, NativeSetChannelGainDart>(
        'setChannelGain',
      );

  static final NativeSetChannelMuteDart _setChannelMute = _lib
      .lookupFunction<NativeSetChannelMuteC, NativeSetChannelMuteDart>(
        'setChannelMute',
      );

  static final NativeSetChannelSoloDart _setChannelSolo = _lib
      .lookupFunction<NativeSetChannelSoloC, NativeSetChannelSoloDart>(
        'setChannelSolo',
      );

  static final NativeStartRecordingDart _startRecording = _lib
      .lookupFunction<NativeStartRecordingC, NativeStartRecordingDart>(
        'startRecording',
      );

  static final NativeStopRecordingDart _stopRecording = _lib
      .lookupFunction<NativeStopRecordingC, NativeStopRecordingDart>(
        'stopRecording',
      );

  static final NativePauseRecordingDart _pauseRecording = _lib
      .lookupFunction<NativePauseRecordingC, NativePauseRecordingDart>(
        'pauseRecording',
      );

  static final NativeResumeRecordingDart _resumeRecording = _lib
      .lookupFunction<NativeResumeRecordingC, NativeResumeRecordingDart>(
        'resumeRecording',
      );

  static final NativeIsRecordingDart _isRecording = _lib
      .lookupFunction<NativeIsRecordingC, NativeIsRecordingDart>('isRecording');

  static final NativeGetRecordingStateDart _getRecordingState = _lib
      .lookupFunction<NativeGetRecordingStateC, NativeGetRecordingStateDart>(
        'getRecordingState',
      );

  static final NativeGetInputLevelsDart _getInputLevels = _lib
      .lookupFunction<NativeGetInputLevelsC, NativeGetInputLevelsDart>(
        'getInputLevels',
      );

  static final NativeGetInputClippingDart _getInputClipping = _lib
      .lookupFunction<NativeGetInputClippingC, NativeGetInputClippingDart>(
        'getInputClipping',
      );

  static final NativeFreeDart _nativeFree = _lib
      .lookupFunction<NativeFreeC, NativeFreeDart>('native_audio_free');

  // Dart wrappers
  // Android: Use MethodChannel for device enumeration/init (main thread)
  static Future<int> getNumInputDevices() async {
    if (Platform.isAndroid) {
      final channel = MethodChannel('native_audio/device');
      try {
        final num = await channel.invokeMethod<int>('getNumInputDevices');
        return num ?? 0;
      } catch (e, st) {
        print('[NativeAudio][ERROR] getNumInputDevices: $e\n$st');
        return 0;
      }
    } else {
      return _getNumInputDevices();
    }
  }

  static AudioDeviceInfo getInputDeviceInfo(int deviceIndex) =>
      _getInputDeviceInfo(deviceIndex);

  static Future<int> getNumInputChannels() async {
    if (Platform.isAndroid) {
      final channel = MethodChannel('native_audio/device');
      try {
        final num = await channel.invokeMethod<int>('getNumInputChannels');
        return num ?? 0;
      } catch (e, st) {
        print('[NativeAudio][ERROR] getNumInputChannels: $e\n$st');
        return 0;
      }
    } else {
      return _getNumInputChannels();
    }
  }

  static AudioChannelInfo getInputChannelInfo(int channelIndex) =>
      _getInputChannelInfo(channelIndex);

  static void selectInputDevice(int deviceIndex) =>
      _selectInputDevice(deviceIndex);

  static void selectInputChannels(List<int> channelIndices) {
    final ptr = calloc<ffi.Int32>(channelIndices.length);
    for (var i = 0; i < channelIndices.length; i++) {
      ptr[i] = channelIndices[i];
    }
    _selectInputChannels(ptr, channelIndices.length);
    calloc.free(ptr);
  }

  static void setChannelGain(int channelIndex, double gainDb) =>
      _setChannelGain(channelIndex, gainDb);

  static void setChannelMute(int channelIndex, int muted) =>
      _setChannelMute(channelIndex, muted);

  static void setChannelSolo(int channelIndex, int solo) =>
      _setChannelSolo(channelIndex, solo);

  static void startRecording() => _startRecording();

  static void stopRecording() => _stopRecording();

  static bool isRecording() => _isRecording() != 0;

  static Future<List<double>> getInputLevels() async {
    if (Platform.isAndroid) {
      final channel = MethodChannel('native_audio/device');
      try {
        final result = await channel.invokeMethod<List<dynamic>>(
          'getInputLevels',
        );
        if (result == null) return [];
        return result.map((e) => (e as num).toDouble()).toList();
      } catch (e, st) {
        print('[NativeAudio][ERROR] getInputLevels: $e\n$st');
        return [];
      }
    } else {
      final numChannels = await getNumInputChannels();
      final ptr = _getInputLevels();
      final levels = List<double>.generate(numChannels, (i) => ptr[i]);
      // No need to free, pointer is owned by native side
      return levels;
    }
  }

  static Future<List<int>> getInputClipping() async {
    if (Platform.isAndroid) {
      final channel = MethodChannel('native_audio/device');
      try {
        final result = await channel.invokeMethod<List<dynamic>>(
          'getInputClipping',
        );
        if (result == null) return [];
        return result.map((e) => (e as num).toInt()).toList();
      } catch (e, st) {
        print('[NativeAudio][ERROR] getInputClipping: $e\n$st');
        return [];
      }
    } else {
      final numChannels = await getNumInputChannels();
      final ptr = _getInputClipping();
      final clipping = List<int>.generate(numChannels, (i) => ptr[i]);
      // No need to free, pointer is owned by native side
      return clipping;
    }
  }

  // Temporary stub for legacy UI compatibility
  static Future<double> getSignalLevel() async {
    final levels = await getInputLevels();
    if (levels.isEmpty) return 0.0;
    // Return max level as a simple fallback
    return levels.reduce((a, b) => a > b ? a : b);
  }

  // Recording state enum (must match C side)
  static const int RECORDING_IDLE = 0;
  static const int RECORDING_ACTIVE = 1;
  static const int RECORDING_PAUSED = 2;
  static const int RECORDING_ERROR = -1;

  static void pauseRecording() => _pauseRecording();
  static void resumeRecording() => _resumeRecording();

  static int getRecordingStateRaw() => _getRecordingState();

  static RecordingState getRecordingState() {
    final state = _getRecordingState();
    switch (state) {
      case RECORDING_IDLE:
        return RecordingState.idle;
      case RECORDING_ACTIVE:
        return RecordingState.active;
      case RECORDING_PAUSED:
        return RecordingState.paused;
      case RECORDING_ERROR:
        return RecordingState.error;
      default:
        return RecordingState.error;
    }
  }
}

// Dart enum for recording state
enum RecordingState { idle, active, paused, error }
