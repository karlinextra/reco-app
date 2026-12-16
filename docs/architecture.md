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

The engine is a small mixer: up to 4 **sources** (open input devices) feed up
to 16 **strips**, which are summed into a stereo master.

1. `RecorderController` asks `PlatformBridge` for input devices
   (`AudioManager.getDevices`) and opens the main input with
   `reco_open_source(0, deviceId, sampleRate, channelCount)`. Device id 0 and
   sample rate 0 mean "let Android choose". Slot 0 is the clock: its Oboe
   callback drives the whole mix, and its sample rate is the session rate.
2. Each strip listens to one channel of one source
   (`reco_set_strip_input`) and has a gain, a pan, mute and solo. A strip
   whose source is missing is silent.
3. On every callback of source 0, `Engine::mix` builds each strip
   (gain / mute / solo), updates its peak and clip atomics, pans it
   (constant power) into the master, updates the master L / R peaks and —
   while recording — pushes frames into the ring buffer: the stereo master
   (`RECO_FILES_MIX`) or one channel per strip, after gain and before pan
   (`RECO_FILES_TRACKS`).
4. The writer thread wakes every 20 ms, drains the ring buffer and writes WAV
   data (one stereo file, or one mono file per strip). Every 2 s it flushes
   and rewrites the WAV headers so an interrupted take is still playable.
   A failed write or flush (`ENOSPC` included) sets `reco_get_write_error`;
   from then on the audio is drained and discarded, and
   `reco_get_written_frames` stays at what the files really hold.
   `RecorderController` sees the error on its next poll, stops the take and
   saves it with that frame count. It also reads the free space
   (`reco_get_free_bytes`, statvfs) about once a second: the record screen
   shows the recording time left, a take does not start with less than
   128 MB free and stops on its own below 64 MB, before the disk is full.
5. `reco_stop_recording` flips the state, joins the writer thread after a final
   drain, and closes the files.

The streams run whenever the record screen is alive, so meters work before the
user presses record. They are closed when the app goes to the background
without an active take.

### Several devices at once

Two devices never share a clock. Sources 1–3 are opened at the session rate
(`reco_open_source(slot, …)` when a strip first picks one of their channels,
closed when no strip uses them) and their own callbacks only write into a
per-source SPSC ring. The master callback pulls from that ring through a
4-point Hermite resampler whose ratio is nudged (at most ±0.3 %) to keep the
ring around 0.12 s full, averaged over 2 s — slow enough not to be heard as
pitch wobble, fast enough to follow real crystal drift. An underrun outputs
silence and re-primes; an overrun skips ahead. The constants are at the top of
`engine.cpp`. This path was exercised on the emulator (two inputs of the same
virtual card); drift between two real devices can only be judged on hardware.

The fill target of a follower is at least 0.12 s, and at least 1.5 times the
largest bursts the two devices were seen to deliver, so inputs that hand over
audio in long bursts are not drained dry by one master callback.

### Threads

| Thread | Runs | May block? |
| --- | --- | --- |
| Dart UI isolate | all `reco_*` calls, UI | briefly (stop joins the writer) |
| Oboe audio thread of source 0 | `Engine::mix` | **never** — no locks, allocation, IO, logs |
| Oboe audio threads of sources 1–3 | a ring write | **never** |
| Writer thread | `writerLoop` / `drainToDisk` | yes, on disk |

Control calls take `controlMutex_`; the audio threads never do. Before a
follower's buffers are freed, or the writer is stopped, the control thread
waits for the master callback to pass once (`waitForMasterCallback`; skipped
when the master is lost, since it delivers no more callbacks). If the
disk stalls for longer than the ring buffer holds (4 s), frames are dropped and
counted (`reco_get_dropped_frames`); the UI shows `DROPOUTS`.

### Gain, pan, mute and solo

They are applied before metering and before the ring buffer, so the meters show
what lands in the file. A muted strip (or a non-soloed one while any solo is
on) is recorded as silence — the layout of the files never changes mid-take,
which is also why strips cannot be added or removed during a take.

Linking is UI-side only: `RecorderController.linkGroup` walks the `linkNext`
flags, and a fader move is applied to the whole group as the same dB delta
(offsets are kept; the move stops when one member reaches the end of its
range). Mute and solo follow the group; pan does not.

### Device loss

When a stream dies (`ErrorDisconnected`: the device was unplugged, the route
changed, a call started) Oboe calls `onErrorAfterClose`; the engine sets that
source's bit in `reco_lost_sources` and notes the time. The controller sees it
on its next poll.

Losing source 0 during a take: if the device is still listed (or the input is
the system default), `reco_reopen_master` opens it again at the session's
rate and the take goes on into the same files; the time without input is
added to the dropped frames. Only when the device is gone, or will not reopen,
is the take stopped and saved, with a notice. Outside a take the device list
is refreshed and the input reopened as before. Losing another source only
closes it: its strips show "No input" and record silence, and the take goes
on.

The record screen shows the audio lost so far ("Lost 0.3 s", from
`reco_get_dropped_frames`) while a take runs.

### Calls and other apps

On Android 10+ a call or a privileged app takes the microphone and the
others keep running on silence; nothing fails. About once a second the
controller asks `MainActivity` (`inputStatus`): `AudioManager.mode` says
whether a phone or VoIP call is on, and `AudioRecordingConfiguration
.isClientSilenced` whether this app is being fed silence. The record screen
says "Mic taken by a call" / "by another app", the take goes on, and the
stretches are stored as `interruptions` (start and end frame) in
`take.json`; the library marks such takes. On the emulator a call also
disconnects the input stream, which the reopen above handles.

### Copies in Music

Takes live in the app's external files folder, which Android deletes with
the app. "Save to Music" (library) and Settings → Keep a copy copy them
through `MainActivity.exportToMusic` into `Music/Reco/` (separate tracks in
a folder named after the take) with MediaStore on Android 10+, and as plain
files with `WRITE_EXTERNAL_STORAGE` (asked for when needed) on Android 8–9.
The copy runs on a background thread and leaves the original in place.

### A take without its UI

The core is a singleton of the process, and the recording notification
(`RecordingService`, a foreground service) keeps the process alive when the
task is swiped away: the take goes on. Two things end it cleanly:

- **Stop in the notification.** The service calls the core directly through
  JNI (`nativeStopRecording`), because the Flutter UI may be gone. If the UI
  is alive, `RecorderController` sees on its next poll that a take it started
  is no longer running and files it as usual.
- **The next start.** `RecorderController.init` finds the core still
  recording, stops it, and the library refresh files the take from its WAV
  files (as a recovered take).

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

WAV files have a 104-byte header: `RIFF`, a 28-byte `JUNK` chunk, a
`WAVE_FORMAT_EXTENSIBLE` fmt chunk and the data chunk header. When a file
grows past 4 GB the header is rewritten in place as RF64 (EBU Tech 3306):
`RIFF` becomes `RF64`, `JUNK` becomes `ds64` with the 64-bit sizes, and the
32-bit size fields read `0xFFFFFFFF`. Readers (`WavInfo.parse`,
`parseWav` in `player.cpp`) walk the chunks to the data chunk, so takes
recorded with the older 68-byte header still open, and take the data size
from the file length.

## UI update model

`RecorderController` (a `ChangeNotifier`) owns coarse state: status, device,
mixer strips, transport. A 33 ms timer polls the engine and writes into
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

## Offline processing

Editing happens after the fact and in Dart, not in the native core:
`take_processor.dart` reads the take's WAV file(s) in 32k-frame chunks, applies
crop, raised-cosine fades and a peak normalisation gain, and writes new files
with the same 104-byte header the native writer produces (`wavHeader`). It runs in a
background isolate (`Isolate.run`) so the UI stays responsive.

Edits are non-destructive at the take level: the result is a new take folder,
the source is never opened for writing. Normalisation measures the peak over
the kept region across *all* files of the take and applies one gain to all of
them, so the balance between the mono files of a split take is preserved.

Doing this in Dart keeps it unit-testable without a device. If processing
grows real-time needs (effects that follow a control while it moves), that part
moves into the native core behind new `reco_*` functions.

### Speed and pitch

`lib/data/warp.dart`. Runs first in `renderProcessed`, on the cropped region,
into a temporary 32-bit float file; tape colour, gain and fades then work on
the result (fade lengths count frames of the result). Three modes:

- **Tape** — plain resampling with a 32-tap windowed sinc whose cutoff drops
  when speeding up. Speed and pitch move together. No artefacts.
- **Beats / Tones** — independent speed and pitch. A WSOLA time-stretch
  (overlapping grains, each nudged to where its waveform best continues the
  previous one) followed by the same resampler for the pitch part. Beats uses
  30 ms grains (transients stay sharp), Tones 85 ms (sustained notes stay
  smooth). This is a time-domain method: good within about ±50 % speed and a
  few semitones, audibly grainy beyond. A phase vocoder would be the next
  step up.

Everything is streamed through a sliding window, so memory does not grow with
the take.

### Tape effect

`tape_effect.dart` is one more stage of the same offline render, placed after
the crop and before the gain and fades. Per sample: tanh saturation → low
"head bump" → a delay line whose length wobbles at 0.6 Hz (wow) and 6.5 Hz
(flutter) → two-stage high cut → filtered hiss. The three presets only differ
in the numbers in `TapeSettings`.

Tape can raise the peak (bump, hiss), so a render with tape always does the
measuring pass: with normalise on the result lands at −1 dBFS as usual, with
normalise off it is only turned down if it would otherwise clip. The wobble is
a function of the frame position, so all channels and all files of a split
take drift together; the hiss is seeded per file and independent per channel.

### Sample player, playhead, scratch and tape

The editor does not use `just_audio` (the Library still does). Its transport
is `Player` in `native_audio/src/player.cpp`, reached through the
`reco_player_*` functions and the Dart `SamplePlayer` interface
(`NativeSamplePlayer` / `FakeSamplePlayer`).

- **What it plays.** Pressing play renders the selection with the current
  settings (`renderProcessed`, same as saving) into the app cache and loads
  that file. So play is always "what you will get", and any change to a
  setting unloads it. The working folder is in the cache on purpose: inside
  `Recordings/` it would be picked up as a crashed take and "recovered".
- **How it plays.** The file is `mmap`ed and decoded sample by sample in the
  output callback, so length is not limited by RAM. The callback runs a small
  turntable model: a position and a speed. With the motor on, speed glides to
  1; off, to 0. While a finger holds the deck, the position chases the
  finger's target instead (any speed, both directions). On release the motor
  takes over again.
- **Sound quality while scratching.** Three things, all in the callback:
  1. *Band-limited interpolation.* 16-tap windowed-sinc kernels, precomputed
     for 128 phases and 8 cutoffs. Above normal speed the kernel with the
     lower cutoff is used, so the spectrum that would fold back as aliasing
     is filtered out. (The earlier 4-point Hermite had no such filter.)
  2. *Glide between touch events.* The finger position arrives in steps at
     the touch rate. Each step is spread over the time the previous one took,
     so a steady hand gives a steady speed rather than a flutter.
  3. *Lock-on.* At exactly normal speed the position snaps to the sample grid
     and samples are copied without interpolation: plain playback is
     bit-exact.
- **Feel.** `reco_player_set_feel(followSeconds, motorSeconds)` sets how
  tightly the audio follows the hand and how heavy the motor is. The editor
  uses a tight setting for the record, a slow heavy one for the cassette and
  a near-instant motor on the other tabs.
- **The tabs.** The editor is one page that never scrolls: the waveform, the
  readouts and the transport are fixed, and the space between holds one of
  four tabs — Tone (fades, normalise, speed and pitch), FX (tape colour),
  Scratch (blue, `JogWheel`, one turn = 1.8 s) and Tape (green,
  `CassetteDeck`, dragged sideways; a swipe across it winds 6 s). A tab too
  tall for a short screen is scaled down rather than scrolled. A dot marks a
  tab whose settings differ from the defaults. Scratch and Tape are the decks:
  they report hand movement, the screen turns it into a target frame and calls
  `scratch(held, targetFrame)`, and only they show the record key. The screen
  polls `position` at ~30 Hz to draw the playhead, rotate the platter or reels
  and move tape from one reel to the other.
- **Recording a performance.** `startCapture` taps the player's own output into a
  ring buffer and a writer thread (the same pattern as the recorder). On stop
  `TakeRepository.importCapture` files the result as a new take, which opens
  in the editor; the source take is untouched.

Limits: mono or stereo files only; a split take is auditioned and scratched
through its first channel; the mapped file can page-fault on the audio thread
(not observed in practice, the file was just written and is in the page cache).
