# Reco

A multichannel audio recorder for Android: a Flutter interface on top of a
small C++ audio core built with [Oboe](https://github.com/google/oboe).

- Records from the built-in microphone and USB audio interfaces — several
  devices at once, mixed on a strip per input channel.
- WAV, 16 / 24-bit PCM or 32-bit float, at 44.1 / 48 / 96 kHz; a take holds
  the stereo mix or one mono file per strip.
- Mixer: segmented meters with peak hold and clip indication, fader (drag,
  fine mode or a typed dB value), pan, mute and solo per strip; neighbouring
  faders can be linked; stereo master meter and live waveform.
- Keeps recording with the screen off (foreground service). A take survives an
  app crash: WAV headers are refreshed every two seconds and orphaned takes are
  recovered into the library.
- Library with waveform, preview playback, rename, share and delete.
- Editor: crop, fade in / out and normalise a take; play with a moving
  playhead; speed and pitch (tape-style or independent); a Scratch deck with
  a jog wheel and a Tape deck with a windable cassette, both recordable.
  Whatever is saved is stored
  as a new take and the original is kept.
- Tape colour (FX tab): Subtle, Warm and Lo-fi presets. The editor is four
  tabs on one page that never scrolls.
- Choice of typeface in Settings (Inter, IBM Plex Sans, JetBrains Mono, system).


EQ and export to compressed formats are not built yet — see
[`TODO.md`](TODO.md).

## Build

Requirements: Flutter 3.32+, Android SDK with NDK `29.0.13846066` and CMake
`3.22.1` (Android Studio installs both through the SDK Manager).

```sh
cd flutter_app
flutter pub get
flutter run                  # device or emulator
flutter build apk --release
```

Gradle compiles `native_audio/` as part of the app build; there is no separate
native step and no prebuilt library to copy.

On Windows, enable Developer Mode if Flutter asks for symlink support:
`start ms-settings:developers`.

## Test

```sh
cd flutter_app
flutter analyze
flutter test
```

The tests run against a fake audio engine. The native core is exercised only
by running the app on a device or emulator.

## Where recordings go

`Android/data/com.example.flutter_app/files/Recordings/REC_0001/` on the
device's shared storage — reachable over USB. Each take folder holds the WAV
file(s) and a `take.json` with the name, format and waveform overview.

That folder belongs to the app and Android deletes it when the app is
uninstalled. "Save to Music" in the library, or Settings → Keep a copy →
"Also in Music/Reco" for every take, puts a copy in `Music/Reco/`, which
stays.

## Documentation

- [`docs/architecture.md`](docs/architecture.md) — how the pieces fit, threading, the FFI contract
- [`docs/spec.md`](docs/spec.md) — product specification and design direction
- [`TODO.md`](TODO.md) — status and roadmap
- [`CLAUDE.md`](CLAUDE.md) / [`AGENTS.md`](AGENTS.md) — guidance for coding agents
