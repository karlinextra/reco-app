# native_audio

Reco's audio core: one Oboe input stream, live meters, and WAV recording.
C++17, Android only.

It is compiled by Gradle (`flutter_app/android/app/build.gradle.kts`,
`externalNativeBuild`) into `libreco_audio.so` whenever the Flutter app is
built. Oboe arrives as a Gradle dependency (`com.google.oboe:oboe`) and is found
through prefab. Do not build this directory by hand.

| File | Role |
| --- | --- |
| `include/reco_audio.h` | The C API called from Dart. Documents every function. |
| `src/reco_audio.cpp` | Thin wrappers from the C API to `Engine`. |
| `src/engine.*` | Stream lifecycle, audio callback, writer thread. |
| `src/ring_buffer.h` | Lock-free SPSC buffer between the callback and the writer. |
| `src/wav_writer.*` | Streaming WAV (16/24-bit PCM, 32-bit float), crash-safe headers. |

Threading and the real-time rules are described in
[`../docs/architecture.md`](../docs/architecture.md).

Logs: `adb logcat -s reco_audio`.
