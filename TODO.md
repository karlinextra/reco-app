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

- [ ] Final application ID, app icon, release signing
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
- [ ] Markers during recording
- [ ] Input monitoring through headphones (off by default — feedback risk)
- [ ] Storage: free-space / remaining-time indicator, stop cleanly when full
- [ ] RF64 for takes over 4 GB
- [ ] Channel naming and stereo linking
- [ ] Per-channel waveform overview in the library

## Later

- [ ] Undo / redo and A/B compare in Process
- [ ] EQ, compressor, high-pass filter
- [ ] Routing matrix for interfaces with many inputs
- [ ] Cloud export (Drive, Dropbox)
- [ ] iOS (needs a second audio backend; the Dart side already targets `AudioEngine`)
- [ ] Localisation (ru / en), light theme

## Next up

Planned, not started: a real mixer (several inputs, pan, linked and finer
faders, add / remove strips, stereo live waveform) and editor tabs without
scrolling. See `docs/plan-mixer-and-editor-tabs.md`.
