# Status and roadmap

## Done

- [x] Native audio core on Oboe, compiled by Gradle (replaces the JUCE prototype)
- [x] Input device list and selection (built-in, USB, wired, Bluetooth), hot-plug handling
- [x] Multichannel capture, per-channel gain / mute / solo
- [x] Segmented per-channel meters with peak hold and clip, master meter, live waveform
- [x] Record / pause / resume / stop with a frame-accurate timer
- [x] WAV writer: 16 / 24-bit PCM, 32-bit float; single file or mono per channel
- [x] Crash-safe takes (periodic header refresh, recovery of orphaned takes)
- [x] Foreground service so recording continues with the screen off
- [x] Library: waveform, preview playback with seek, rename, share, delete
- [x] Settings: sample rate, bit depth, file layout (persisted)
- [x] Process screen: crop, fade in/out, normalise to -1 dBFS, saved as a new take (original kept)
- [x] Unit / widget tests on a fake engine, CI workflow

## Next — needs real hardware

- [ ] Test on a physical phone: long take (1 h), screen off, incoming call, low storage
- [ ] Test USB interfaces (Soundcraft, Focusrite Scarlett, Zoom): channel counts, 96 kHz, hot-unplug mid-take
- [ ] Measure dropouts at 8 ch / 96 kHz / 24-bit; tune ring buffer and writer interval

## Next — product

- [x] Final application ID, app icon; release signing still needs a keystore
- [x] Editor: play key with a playhead on the waveform; plays the rendered result (tape, fades, normalise applied)
- [x] Editor: scratch mode with a jog wheel (native sample player), record the scratch as a new take
- [x] UI pass: sentence-case type scale, 4 px spacing grid, record block red only while recording, pause inside the record key, blue solo
- [ ] Editor: zoom on the waveform, tap to seek, progress for long takes
- [x] Scratch quality: band-limited (sinc) interpolation, glide between touch events, bit-exact normal playback
- [x] Editor: Scratch and Tape deck tabs; windable cassette; both can be recorded as a new take
- [x] Editor: speed and pitch with three warp modes (Tape, Beats, Tones)
- [x] Bundled fonts (Inter, IBM Plex Sans, JetBrains Mono) and a font choice in Settings
- [x] REC + mark wordmark on the record screen
- [x] Logo: glowing lamp with a needle star; adaptive launcher icon from the same geometry
- [ ] Decks: tune the feel on real phones (latency, platter and reel mass), multi-channel takes, tape delay
- [ ] Warp: phase-vocoder mode for large stretches; live speed / pitch on the deck
- [ ] Bundle a typeface (e.g. Inter + JetBrains Mono) instead of the system fonts
- [x] Tape effect, offline: SUBTLE / WARM / LO-FI presets (saturation, head bump, wow and flutter, high cut, hiss)
- [ ] Tape: tune presets by ear on real recordings; user-adjustable amount
- [ ] Export to FLAC and AAC (MediaCodec)
- [x] Live "Lost" time on the record screen (dropouts and input gaps)
- [x] Copies in Music/Reco: "Save to Music" in the library, optional copy of every take
- [x] Input stream lost mid-take: reopened on the same device, the take goes on
- [x] Calls and other apps taking the mic: shown live, kept as interruptions in take.json
- [ ] Phone check: a real call, another recorder app, headset plug / unplug mid-take; copies surviving an uninstall; Android 8-9 storage permission
- [ ] Markers during recording
- [ ] Input monitoring through headphones (off by default — feedback risk)
- [x] Storage: remaining-time indicator, refuse to start and stop cleanly when the disk is (nearly) full; disk write errors stop the take
- [x] RF64 for takes over 4 GB (header grows into RF64 in place)
- [ ] Storage: check the auto-stop and an RF64 take (> 4 GB) on a real phone
- [ ] Channel naming and stereo linking
- [ ] Per-channel waveform overview in the library

## Later

- [ ] Undo / redo and A/B compare in Process
- [ ] EQ, compressor, high-pass filter
- [ ] Routing matrix for interfaces with many inputs
- [ ] Cloud export (Drive, Dropbox)
- [ ] iOS (needs a second audio backend; the Dart side already targets `AudioEngine`)
- [ ] Localisation (ru / en), light theme

## Mixer and editor tabs

Built (plan and decisions in `docs/plan-mixer-and-editor-tabs.md`):

- [x] Engine as a mixer: up to 4 devices at once, strips with gain / pan / mute / solo, stereo master
- [x] Take holds the stereo mix, or separate mono tracks (Settings)
- [x] Record screen: strips share the width, "+" adds one, per-strip input menu, pan, linked faders, typed dB, stereo live waveform
- [x] Editor without scrolling: Tone, FX, Scratch, Tape tabs

Needs a phone:

- [ ] Two real devices at once (phone mic + USB): drift, clicks, latency between them
- [ ] Fader and pan feel under a finger; fine mode (slide sideways while dragging)
- [ ] Multichannel USB interface: more than two strips from one device
- [ ] Digitakt: check it works in class-compliant "USB Audio/MIDI" mode (not Overbridge); add a hint if a USB device stays silent

## Audit, 2026-12-16

Fixed: stale WAV header and frame count after a disk error; UI stall when the
main input is lost; a WAV chunk walk that could spin on 32-bit; whole-frame
disk buffer; a second input at another sample rate is refused; capture frame
count; strips of an unplugged device detached in the core; a running take is
no longer "recovered" by a library refresh; atomic take.json and recovery from
a damaged one; no microphone reopen in the background or under a take; a
re-plugged main input is used again; return from the system settings after
granting the microphone; link flags when a strip is removed; transport pinned
below the scrolling part of the record screen; old editor previews deleted.

Still open, from the same audit:

- [x] A take that outlives the UI (task swiped away) is stopped and filed on the next start; Stop action in the notification
- [ ] Stale Oboe error callback can mark a freshly reopened stream as lost (needs a per-source generation counter); no backoff when a reopened master dies again at once
- [x] Follower fill target grows with the burst sizes of both devices (phone only: check with a long-burst USB or Bluetooth input)
- [ ] `closeSource` / `startRecording` continue after a timed-out wait for the master callback while the master is alive but slow
- [x] "Mic taken by another app" looks at our own audio sessions only (phone only: check with a call and with a second recorder app)
- [x] Music copy uses MIME `audio/x-wav` (phone only: check the file name on Android 10)
- [ ] `fdatasync` with the periodic header flush (survive power loss, not only a process kill); pad odd-sized data chunks
- [ ] Large font scale on the record screen; dispose dialog text controllers
- [x] Release signing reads `android/key.properties`; backups are off (`allowBackup`, data extraction rules)
- [x] Application ID `best.karlin.reco`
- [ ] Release: create a keystore and `android/key.properties`
- [ ] CI: failing runs on GitHub still not diagnosed (manual dispatch only)

Product ideas: mark interruptions and dropouts on the waveform; progress and
cancel for renders, saves and Music copies; stop library playback when a take
starts; remember the mixer layout per device; total size of takes in Settings;
auto-split of very long takes.
