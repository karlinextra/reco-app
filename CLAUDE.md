# Reco

Android multichannel audio recorder: Flutter UI + a small C++ audio core on
[Oboe](https://github.com/google/oboe). Product intent and visual direction are
in `docs/spec.md`; what is built and what is next is in `TODO.md`.

The owner writes in Russian — answer in Russian. Code, comments, commit
messages and docs in this repo are in English.

## Layout

```
flutter_app/            Flutter project (the only thing you build)
  lib/audio/            AudioEngine interface, FFI bindings, fake engine, platform bridge
  lib/state/            RecorderController (all recording logic), Meters
  lib/data/             Take + take.json, TakeRepository, AppSettings, take_processor (offline edits), tape_effect (tape DSP)
  lib/screens/          record / library / process / settings
  lib/widgets/          SegmentMeter, WaveformView
  android/app/          Gradle config, MainActivity.kt, RecordingService.kt
native_audio/           C++ core, compiled by Gradle (externalNativeBuild)
  include/reco_audio.h  the C API — single source of truth for FFI
  src/                  engine (Oboe stream + writer thread), wav_writer, ring_buffer
docs/                   spec, architecture, reference images
```

## Commands

Run from `flutter_app/`:

```sh
flutter analyze                 # must report "No issues found"
flutter test                    # controller, WAV header and widget tests
flutter build apk --debug       # also compiles native_audio via CMake/NDK
flutter run                     # on a device or the emulator
dart format lib test
```

There is no separate native build step. Never build `native_audio/` by hand
and never commit `.so` files.

## Architecture rules

Read `docs/architecture.md` before changing the audio path. The short version:

- **Audio never crosses a platform channel.** Dart talks to the core through
  `dart:ffi` only. The `reco/platform` MethodChannel is for device listing and
  the foreground service — things that need Android Java APIs.
- **`reco_audio.h` and `lib/audio/native_audio_engine.dart` must change
  together.** A mismatched signature is a crash, not a compile error. Update
  `AudioEngine` and `FakeAudioEngine` in the same change.
- **The audio callback (`Engine::onAudioReady`) is real-time.** No locks, no
  allocation, no file IO, no logging. It talks to the rest of the engine through
  atomics and the SPSC ring buffer only. Disk work belongs to the writer thread.
- **The UI polls, the core never calls back.** `RecorderController` reads levels
  ~30×/s. Meter widgets repaint from `Meters` directly; do not `setState` or
  `notifyListeners` on the controller at meter rate.
- **UI code depends on `AudioEngine`, not on FFI**, so it runs in tests and on
  desktop with `FakeAudioEngine`.
- A take is a folder: WAV file(s) + `take.json`. Renaming changes `name` in the
  JSON only. A folder with WAVs but no JSON is a crashed take and is recovered
  by `TakeRepository`.

## Conventions

- State: plain `ChangeNotifier` / `ValueNotifier` + `ListenableBuilder`. No
  state-management package.
- Colours and the mono font come from `lib/theme.dart` (`RecoColors`,
  `monoLabel`). Square corners, 44 px minimum tap targets, `Semantics` labels
  on custom controls.
- Named constants instead of magic numbers; comments explain why, not what.
- C++17, no exceptions thrown across the C API; errors are negative return
  codes plus `reco_last_error()`.

## Verifying a change

Analyzer and tests do not exercise the native core. For anything touching
`native_audio/`, Gradle, the manifest or Kotlin: build the APK, run it on the
emulator (`Medium_Phone_API_36.0`) or a phone, record a few seconds, and check
the take plays in the Library and `adb logcat -s reco_audio` shows no errors.
USB interfaces and multichannel input can only be checked on real hardware —
say so when you could not test it.

## Gotchas

- Windows: Flutter plugins need symlinks — enable Developer Mode
  (`start ms-settings:developers`) if `flutter pub get` complains.
- `ndkVersion` is pinned in `android/app/build.gradle.kts`; Oboe needs
  `-DANDROID_STL=c++_shared` and `buildFeatures.prefab`.
- The application ID is still `com.example.flutter_app`; it must be changed
  (namespace, Kotlin package, manifest) before a store release.
- JUCE was removed on purpose (build fragility, 100 MB binary, AGPL/commercial
  licence). Do not reintroduce it.

## Agents

Project subagents live in `.claude/agents/`: `native-audio` (C++ core),
`flutter-ui` (screens and widgets), `build-verify` (build and device check).

## Offline processing

`lib/data/take_processor.dart` edits takes in pure Dart (crop, tape, fades,
normalise), streamed in chunks inside `Isolate.run`. It never modifies the
source: `TakeRepository.createProcessed` writes a new take. Its WAV header and
sample scaling must stay identical to `native_audio/src/wav_writer.cpp`. Unlike
the native core, this code is fully covered by `flutter test` — keep it so.

`lib/data/tape_effect.dart` holds the tape presets and `TapeProcessor`. It must
stay deterministic (seeded noise, wobble driven by the frame position): the
renderer runs it twice — once to measure the peak, once to write — and both
passes have to produce the same samples.
