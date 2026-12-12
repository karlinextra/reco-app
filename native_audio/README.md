# native_audio — JUCE Integration & Android Build Setup

## 1. Add JUCE as a Submodule

From the root of your repository, run:

```sh
git submodule add https://github.com/juce-framework/JUCE.git native_audio/JUCE
git submodule update --init --recursive
```

## 2. Android Build Prerequisites

- Install Android Studio and ensure you have the Android SDK and NDK installed.
- Set the environment variables `ANDROID_SDK_ROOT` and `ANDROID_NDK_ROOT` as needed.

## 3. CMake Configuration

Update your `CMakeLists.txt` to include JUCE and set up for Android. Example snippet:

```cmake
# Add this after project(native_audio)
add_subdirectory(JUCE)

add_library(native_audio_app SHARED
    src/main.cpp
)

target_link_libraries(native_audio_app
    PRIVATE
        juce::juce_audio_devices
        juce::juce_audio_utils
        juce::juce_core
        juce::juce_events
)

# For Android-specific settings, see JUCE documentation:
# https://juce.com/discover/stories/juce-android-cmake
```

## 4. Build for Android

### Recommended Build Steps (Windows, PowerShell/Developer Command Prompt)

1. **Remove the previous build directory (important if you change generators):**

   ```powershell
   if (Test-Path build-android) { Remove-Item -Recurse -Force build-android }
   ```

   \*\*cmd IMPORANT SYNTSXIS !!! SAVE IT - if exist build-android rmdir /s /q build-android

2. **Run CMake with explicit source and build directories, and set ANDROID_PLATFORM=android-29:**

   ```powershell
   & "C:\Users\karli\AppData\Local\Android\Sdk\cmake\3.31.6\bin\cmake.exe" `
     -S . `
     -B build-android `
     -G "Ninja" `
     -DCMAKE_TOOLCHAIN_FILE="C:/Users/karli/AppData/Local/Android/Sdk/ndk/29.0.13846066/build/cmake/android.toolchain.cmake" `
     -DANDROID_ABI=arm64-v8a `
     -DANDROID_PLATFORM=android-29
   ```

   \*\*cmd IMPORANT SYNTSXIS !!! SAVE IT
   "C:\Users\karli\AppData\Local\Android\Sdk\cmake\3.31.6\bin\cmake.exe" ^
   -S . ^
   -B build-android ^
   -G "Ninja" ^
   -DCMAKE_TOOLCHAIN_FILE="C:/Users/karli/AppData/Local/Android/Sdk/ndk/29.0.13846066/build/cmake/android.toolchain.cmake" ^
   -DANDROID_ABI=arm64-v8a ^
   -DANDROID_PLATFORM=android-29

   - **Important:** JUCE 7+ requires Android API 29+ due to font APIs. Using a lower API will cause build errors like `error: 'AFontMatcher_destroy' is unavailable: introduced in Android 29 android`.
   - Make sure the toolchain file path is correct and matches your NDK version.
   - If you see a CMake deprecation warning about `cmake_minimum_required`, it is not critical and can be ignored for now.

3. **(Optional) Use the "Developer Command Prompt for VS" for best results.**

4. **Build the project:**

   ```powershell
   & "C:\Users\karli\AppData\Local\Android\Sdk\cmake\3.31.6\bin\cmake.exe" --build build-android --config Release
   ```

5. The resulting `.so` file will be in `build-android/` (e.g., `libnative_audio_app.so`).

---

## 5. Integrate with Flutter

1. **Update your Flutter app's `android/app/build.gradle`:**

   - Set `minSdkVersion 29` to match the native build.
   - Example:
     ```gradle
     defaultConfig {
         minSdkVersion 29
         // ...
     }
     ```

2. Create the directory `flutter_app/android/app/src/main/jniLibs/arm64-v8a/` if it doesn't exist.
3. Copy the built `libnative_audio_app.so` into this directory.
4. Rebuild your Flutter app for Android:
   ```sh
   cd flutter_app
   flutter build apk
   ```

---

## Troubleshooting

- **Build error about `AFontMatcher_destroy` or `AFont_close` unavailable:**  
  You must use `-DANDROID_PLATFORM=android-29` or higher, and set `minSdkVersion 29` in your Flutter app.

- **Linker error about `undefined symbol: main`:**  
  This means you are building an executable instead of a shared library.  
  **Fix:** Use `add_library(native_audio_app SHARED ...)` in your `CMakeLists.txt` (not `juce_add_console_app`).

- **CMake deprecation warning:**  
  This is not critical and can be ignored.

---

## References

- [JUCE CMake Android Guide](https://juce.com/discover/stories/juce-android-cmake)
- [Flutter FFI Docs](https://docs.flutter.dev/development/platform-integration/c-interop)
