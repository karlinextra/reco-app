# Agent instructions

All agent guidance for this repository lives in [`CLAUDE.md`](CLAUDE.md) — read
it first; it applies to every coding agent, not only Claude.

Essentials, in case you read nothing else:

- Work from `flutter_app/`: `flutter analyze`, `flutter test`,
  `flutter build apk --debug`. The C++ core in `native_audio/` is compiled by
  Gradle; there is no separate native build and no committed `.so`.
- `native_audio/include/reco_audio.h` and
  `flutter_app/lib/audio/native_audio_engine.dart` must always match.
- Nothing blocking in the audio callback: no locks, allocation, IO or logging.
- Audio data never goes through a MethodChannel.
- Reply to the owner in Russian; write code, comments and docs in English.
