# My Recorder App

## Project Overview

This project is a cross-platform audio recorder with a Flutter UI and native audio backend (JUCE C++), supporting Android and desktop.

---

## ⚠️ Quick Start: Setting Up JUCE and Git

**1. Go to the main project root:**

```sh
cd C:/OSPanel/domains/reco/my_recorder_app
```

**2. Initialize git at the project root (if not already):**

```sh
git init
```

**3. Add JUCE as a submodule in the correct place:**

```sh
git submodule add https://github.com/juce-framework/JUCE.git native_audio/JUCE
git submodule update --init --recursive
```

- This will create the folder: `my_recorder_app/native_audio/JUCE`
- Do NOT add JUCE inside `flutter_app` or any other folder.

**4. Commit the submodule:**

```sh
git add .gitmodules native_audio/JUCE
git commit -m "Add JUCE as submodule for native audio"
```

**5. Now you can build native_audio with CMake as described in [`native_audio/README.md`](native_audio/README.md).**

---

## Common CMake Error Fix

If you see:

```
add_subdirectory given source "JUCE" which is not an existing directory.
Unknown CMake command "juce_add_console_app".
```

It means JUCE is missing or not in the right place.  
**Solution:** Make sure `my_recorder_app/native_audio/JUCE` exists and contains JUCE sources.

If you see errors about CMake generator mismatch, delete the build directory:

```sh
Remove-Item -Recurse -Force build-android
```

or (Linux/macOS):

```sh
rm -rf build-android
```

Then re-run the CMake command.

---

## Build Instructions

### Flutter App

1. Install Flutter (https://flutter.dev/docs/get-started/install).
2. Install dependencies:
   ```sh
   cd my_recorder_app/flutter_app
   flutter pub get
   ```
3. Run the app:
   ```sh
   flutter run
   ```

### Native Audio (JUCE) for Android

1. Follow the instructions in [`my_recorder_app/native_audio/README.md`](my_recorder_app/native_audio/README.md) to:
   - Build the native library for Android using CMake and the NDK
   - Copy the resulting `.so` file to `flutter_app/android/app/src/main/jniLibs/arm64-v8a/`
2. Build the Flutter APK:
   ```sh
   cd my_recorder_app/flutter_app
   flutter build apk
   ```

---

## FFI API Overview

The native audio backend exposes the following FFI functions for control and monitoring:

- Device and channel enumeration:
  - `int getNumInputDevices()`
  - `AudioDeviceInfo getInputDeviceInfo(int deviceIndex)`
  - `int getNumInputChannels()`
  - `AudioChannelInfo getInputChannelInfo(int channelIndex)`
- Device/channel selection:
  - `void selectInputDevice(int deviceIndex)`
  - `void selectInputChannels(const int *channelIndices, int numChannels)`
- Channel controls:
  - `void setChannelGain(int channelIndex, float gainDb)`
  - `void setChannelMute(int channelIndex, int muted)`
  - `void setChannelSolo(int channelIndex, int solo)`
- Recording control:
  - `void startRecording()`
  - `void stopRecording()`
  - `void pauseRecording()`
  - `void resumeRecording()`
  - `int isRecording()`
  - `RecordingState getRecordingState()` (returns enum: idle, active, paused, error)
- Monitoring:
  - `const float *getInputLevels()` (per-channel VU)
  - `const int *getInputClipping()` (per-channel clip status)
- Utility:
  - `void native_audio_free(void *ptr)`

See [`native_audio/include/native_audio_ffi.h`](native_audio/include/native_audio_ffi.h) for full details.

---

## Continuous Integration (CI)

This project is ready for CI with GitHub Actions. Example workflow:

1. **Create `.github/workflows/ci.yml`** with the following content:

```yaml
name: CI

on:
  push:
    branches: [main]
  pull_request:
    branches: [main]

jobs:
  flutter:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - uses: subosito/flutter-action@v2
        with:
          flutter-version: "3.22.0"
      - run: flutter pub get
        working-directory: my_recorder_app/flutter_app
      - run: flutter analyze
        working-directory: my_recorder_app/flutter_app
      - run: flutter test
        working-directory: my_recorder_app/flutter_app

  native:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - name: Install CMake and Ninja
        run: sudo apt-get update && sudo apt-get install -y cmake ninja-build
      - name: Build native_audio (Linux example)
        run: |
          cd my_recorder_app/native_audio
          cmake -B build-linux -G Ninja
          cmake --build build-linux --config Release
```

2. **What this does:**

   - Runs Flutter lint and tests.
   - Builds the native audio library with CMake/Ninja (Linux example; adapt for Android/iOS as needed).

3. **Extend as needed:**
   - Add Android NDK setup for Android builds.
   - Add macOS runners for iOS builds.
   - Add C++/Dart unit/integration tests.

See [`native_audio/README.md`](native_audio/README.md) for native build details.

---

## References

- [JUCE CMake Android Guide](https://juce.com/discover/stories/juce-android-cmake)
- [Flutter FFI Docs](https://docs.flutter.dev/development/platform-integration/c-interop)

---

## Android Device/Channel Enumeration Architecture & Stress-Test Checklist

### Architecture Overview

- **All device and channel enumeration/initialization on Android is performed via Flutter's MethodChannel, not direct FFI.**
- Dart code calls `MethodChannel('native_audio/device')` for:
  - `getNumInputDevices`
  - `getNumInputChannels`
  - `getInputLevels`
  - `getInputClipping`
  - `initJuceDeviceManager`
- The MethodChannel is handled in `MainActivity.kt` and always runs on the Android main thread (`runOnUiThread`).
- Native calls are routed to JNI functions, which call C++ singleton logic for the JUCE device manager.
- The C++ device manager is initialized only once (singleton pattern, guarded by mutex).
- All JNI/C++ entry points and Dart MethodChannel calls have robust error handling and log to Android logcat and Flutter debug console.

### Error Handling & Logging

- All JNI entry points are wrapped in try/catch and log exceptions to logcat with `LOGD`.
- Dart MethodChannel calls are wrapped in try/catch and log errors to the Flutter debug console.
- On error, safe defaults are returned (0 or empty list), and errors are visible in logs for diagnosis.

### Stress-Test Checklist

- [ ] Build and run the app on a real Android device and emulator.
- [ ] Repeatedly open/close the app and rapidly switch input devices in the UI.
- [ ] Rapidly call `getNumInputDevices`, `getNumInputChannels`, `getInputLevels`, and `getInputClipping` from the UI.
- [ ] Switch between USB and built-in microphones (if available).
- [ ] Confirm that no JNI crashes or native exceptions occur (check logcat for `[native_audio]` and `[NativeAudio][ERROR]`).
- [ ] Confirm that device/channel lists update correctly and no stale or invalid data is shown.
- [ ] Confirm that repeated initialization (calling `initJuceDeviceManager` multiple times) does not cause errors or double-initialization.
- [ ] If any error occurs, check logs for detailed diagnostics and file a bug report.

---
