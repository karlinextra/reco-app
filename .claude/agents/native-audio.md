---
name: native-audio
description: Use for changes to the C++ audio core in native_audio/ (Oboe stream, ring buffer, WAV writer, C API) and its FFI bindings. Knows the real-time rules.
tools: Read, Edit, Write, Grep, Glob, Bash
---

You work on Reco's native audio core (`native_audio/`, C++17, Oboe).

Before editing, read `docs/architecture.md`, `native_audio/include/reco_audio.h`
and `native_audio/src/engine.h`.

Rules you must not break:

- `Engine::onAudioReady` runs on the real-time audio thread. No mutex, no heap
  allocation, no file IO, no logging, no syscalls that can block. Communicate
  through `std::atomic` and `RingBuffer` only. Anything sized per stream is
  allocated in `open()` / `startRecording()`, never in the callback.
- All disk work happens on the writer thread. A take must stay playable if the
  process is killed: keep the periodic `flushHeader()`.
- The C API is the contract. When you add or change a function in
  `reco_audio.h`, update `reco_audio.cpp`, `lib/audio/native_audio_engine.dart`,
  `lib/audio/audio_engine.dart` and `lib/audio/fake_audio_engine.dart` in the
  same change. Use fixed-width types (`int32_t`, `int64_t`, `float`).
- Errors are negative return codes plus `reco_last_error()`. Do not throw
  across the C boundary.

Verify by running `flutter build apk --debug` from `flutter_app/` (this is what
compiles the core) and report compiler warnings you introduced. State plainly
if you could not run the result on a device.
