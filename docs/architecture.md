# Architecture

```
┌──────────────────────── Flutter (Dart) ────────────────────────┐
│ screens/  ── RecorderController ── AudioEngine (interface)     │
│                 │        │             ├─ NativeAudioEngine ───┼─ dart:ffi ─┐
│                 │        │             └─ FakeAudioEngine      │            │
│                 │        └─ TakeRepository (take.json, files)  │            │
│                 └─ PlatformBridge ─────────────────────────────┼─ MethodChannel "reco/platform"
└────────────────────────────────────────────────────────────────┘            │      │
┌──────────── Kotlin ────────────┐   ┌──────────── C++ (libreco_audio.so) ────▼──┐   │
│ MainActivity: device list,     │◄──┼───────────────────────────────────────────┼───┘
│   device-change events         │   │ reco_audio.h (C API) → Engine              │
│ RecordingService: foreground   │   │   Oboe input stream → onAudioReady()       │
│   service (keeps process alive)│   │     → atomics (meters)                     │
└────────────────────────────────┘   │     → RingBuffer → writer thread → WAV     │
                                     └────────────────────────────────────────────┘
```

## Why this shape

The first version used JUCE. It was replaced because the Android build needed a
host MSVC toolchain and manual copying of a 100 MB library, JUCE on Android
expects to own the Activity, and its licence is AGPL or commercial. Oboe is
Apache-2.0, ships as a Gradle dependency and does exactly what a recorder
needs: a reliable input stream.

## Audio path

1. `RecorderController` asks `PlatformBridge` for input devices
   (`AudioManager.getDevices`) and opens a stream with `reco_open(deviceId,
   sampleRate, channelCount)`. Device id 0 and sample rate 0 mean "let Android
   choose".
2. Oboe calls `Engine::onAudioReady` on its real-time thread with interleaved
   float frames. The callback applies per-channel gain / mute / solo, updates
   the peak and clip atomics, and — while recording — pushes the processed
   frames into the ring buffer.
3. The writer thread wakes every 20 ms, drains the ring buffer and writes WAV
   data (one interleaved file, or one mono file per channel). Every 2 s it
   rewrites the WAV headers so an interrupted take is still playable.
4. `reco_stop_recording` flips the state, joins the writer thread after a final
   drain, and closes the files.

The stream runs whenever the record screen is alive, so meters work before the
user presses record. It is closed when the app goes to the background without
an active take.

### Threads

| Thread | Runs | May block? |
| --- | --- | --- |
| Dart UI isolate | all `reco_*` calls, UI | briefly (stop joins the writer) |
| Oboe audio thread | `onAudioReady` | **never** — no locks, allocation, IO, logs |
| Writer thread | `writerLoop` / `drainToDisk` | yes, on disk |

Control calls take `controlMutex_`; the audio thread never does. If the disk
stalls for longer than the ring buffer holds (4 s), frames are dropped and
counted (`reco_get_dropped_frames`); the UI shows `DROPOUTS`.

### Gain, mute and solo

They are applied before metering and before the ring buffer, so the meters show
what lands in the file. A muted channel (or a non-soloed one while any solo is
on) is recorded as silence — the channel layout of the file never changes
mid-take.

### Device loss

When an interface is unplugged Oboe calls `onErrorAfterClose`; the engine sets
a flag that the controller sees on its next poll. The controller stops the take
(the audio captured so far is kept), refreshes the device list and reopens the
default input.

## FFI contract

`native_audio/include/reco_audio.h` is the source of truth.
`lib/audio/native_audio_engine.dart` mirrors it by hand; `AudioEngine` is the
Dart-side interface and `FakeAudioEngine` its test double. All four change
together. Levels are *pulled*: `reco_read_levels` returns the peak since the
previous call and resets it, so the UI can poll at any rate without missing
transients.

## Storage

```
<external files dir>/Recordings/
  REC_0001/
    REC_0001.wav            (or REC_0001_ch1.wav, REC_0001_ch2.wav, ...)
    take.json               name, createdAt, format, frames, files, peaks
```

`take.json` is written when a take stops. A folder without it is a take that
was cut short; `TakeRepository.refresh` rebuilds the metadata from the WAV
header and the file size. Renaming edits only `name` in the JSON.

WAV files use the `WAVE_FORMAT_EXTENSIBLE` header (68 bytes) and are limited to
4 GB; RF64 is on the roadmap.

## UI update model

`RecorderController` (a `ChangeNotifier`) owns coarse state: status, device,
channel strips, transport. A 33 ms timer polls the engine and writes into
`Meters`, a separate notifier that only the meter painters, the peak readouts
and the waveform listen to. Elapsed time is a `ValueNotifier` derived from
captured frames, so it is exact and stops during pause.

## Android specifics

- Permissions: `RECORD_AUDIO`; `FOREGROUND_SERVICE` +
  `FOREGROUND_SERVICE_MICROPHONE` for `RecordingService`; `POST_NOTIFICATIONS`
  for its notification on Android 13+ (optional — recording works without it).
- `RecordingService` owns no audio. It exists so Android keeps the process and
  its microphone access while the screen is off.
- Input preset is `Unprocessed` (no AGC / noise suppression), falling back to
  the default preset on devices that reject it. Performance mode is `None`:
  a recorder wants large, stable buffers rather than low latency.
