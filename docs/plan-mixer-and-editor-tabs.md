# Plan: real mixer, several inputs, editor tabs

Status: **implemented** (mixer, several inputs, pan, links, typed dB, stereo
waveform, editor tabs). Still open: the Digitakt hint, and everything marked
*phone only*. Written down from the owner's dictated notes
(2026-12-13). Decided since: the file holds the stereo mix by default; linked
faders keep their offsets; tabs are Tone, FX, Scratch, Tape. Items marked *decide* needed the
owner's answer; items marked *phone only* cannot be
verified on the emulator.

## What the owner asked for

### Record screen: a real mixer

1. **Several inputs at once.** Not only the two channels of one device: record
   from the phone and from a USB device at the same time, when one is plugged
   in (an FM synth over USB already records fine on the owner's phone).
2. **Add and remove strips.** With two strips the layout stays as it is now,
   full width. A small "+" adds a strip; strips share the width equally and
   simply get narrower (M / S keys too). Five or six still fit; no scrolling.
3. **An input per strip.** Each strip chooses its own device and channel.
   The input selector at the top stops being the only place a device is chosen.
4. **Pan instead of L / R labels.** Strips are not named "L" and "R". With
   System default the two strips are panned hard left and hard right. Each
   strip has a pan control, as on a mixer.
5. **Smoother faders, exact values.** The faders are too coarse, and once left
   and right are apart it is hard to hit the same level again. Wanted: finer
   movement and a way to type the level in dB.
6. **Link neighbouring strips.** A small chain icon between two neighbouring
   strips, near the level readout at the bottom. When on, moving one fader
   moves the other. Links can be chained, so strips 3 and 4 (or 1 to 4) move
   together.
7. **Stereo waveform while recording.** The live waveform shows one line; a
   stereo recording should show two.

### Hardware note

8. **Digitakt was detected but gave no sound.** Possibly the USB-A to USB-C
   adapter. See "Digitakt" below: there is a likelier cause to check first.

### Editor: no scrolling, everything on one page

9. Split the editor settings into tabs so the page never scrolls. The owner's
   sketch: **Scratch** (only the jog), **Tape** (only the cassette), **FX**
   (the Subtle / Warm / Lo-fi colour), **Tone** (fades, speed, pitch). The
   owner asked for a better split if there is one.

## Proposed design

### A. Mixer model

Today the engine opens one input stream and the UI shows one strip per channel
of that stream, with gain, mute and solo. The file holds the raw channels.

New model:

- A **source** is one open input stream (a device). Several sources can be
  open at once.
- A **strip** is one channel of one source, with gain, pan, mute, solo and a
  link flag to the next strip.
- The **master** is the stereo sum of all strips after gain and pan. The
  master meter and the live waveform show this sum, left and right.

*Decide 1 — what goes into the file.* Two sensible answers, and they differ:

- **Mix**: one stereo WAV, exactly what the master shows (gain and pan baked
  in). Simple, ready to share. Recommended default.
- **Tracks**: one mono WAV per strip, before pan (and optionally before gain),
  for mixing later in a DAW. This is what "Mono per channel" in Settings means
  today.

Proposal: keep the existing Settings choice and make it mean exactly this:
"Stereo mix" or "Separate tracks". Both at once (mix plus tracks) is possible
later and costs only disk space.

*Decide 2 — pan law.* Proposal: constant-power (-3 dB at the centre), the
usual mixer behaviour. A strip panned hard left or right is at full level, so
the default two-strip setup records exactly what it records today.

### B. Several devices at once

What is certain: Android lets one app open more than one input stream, and a
USB audio device with 4 or more inputs can already be recorded as one source
with 4 strips. That part is straightforward.

What is not certain and is *phone only*:

- Whether a given phone really delivers the built-in microphone and a USB
  device **at the same time**. Some phones silence one of the two.
- **Clock drift.** Two devices run on two clocks. Over a long take they drift
  apart by milliseconds per minute. The first source should be the clock
  master and the others resampled to follow it (a small adaptive resampler
  per extra source). Without this, long multi-device takes slowly go out of
  sync.
- Different devices may insist on different sample rates; each extra source is
  converted to the rate of the take.

Order of work so that each step is useful on its own:

1. Mixer on **one** source: strips, pan, link, stereo master, stereo waveform,
   "+" for the extra channels of a multichannel USB device.
2. Per-strip input choice among the channels of that source.
3. A second source (second device), with drift correction. Test on the
   owner's phone with the FM synth plus the built-in microphone.

Native side (`native_audio/`): the engine grows from one stream to a small
fixed array of sources, each with its own callback and ring buffer; mixing to
the master happens on a mixer/writer thread, not in any callback. `reco_audio.h`,
`native_audio_engine.dart`, `AudioEngine` and `FakeAudioEngine` change together.
The real-time rules stay as they are.

### C. Strip layout

- A row of strips, each `Expanded`, so 2 look as now and 3 to 6 get narrower.
  Below about 56 px per strip the M and S keys stack vertically.
- Strip header: a short name of its input (for example "Mic 1", "USB 2"),
  tapping it opens the input menu for that strip. No "L" / "R".
- Pan: a short horizontal slider under the meter, with a centre detent;
  double tap returns to centre. Readout "L 100", "C", "R 30".
- "+" as a narrow column at the right end of the row; long press on a strip
  header offers "Remove". A hard cap of 8 strips.
- The top input selector becomes "Inputs": a list of connected devices with
  how many strips each feeds.

### D. Faders

- **Finer movement.** The fader stops jumping to the finger: dragging moves it
  relative to where it was. Normal drag covers the range; dragging with the
  finger moved sideways away from the fader gives fine control (about 0.1 dB
  per step), like in DAW mobile apps.
- **Exact value.** Tapping the dB readout under the fader opens a small number
  field. Double tap on the fader returns it to 0 dB.
- **Link.** A chain icon sits between two neighbouring strips at the level of
  the dB readout. Linked strips form a group; moving one fader moves all of
  the group by the same number of dB, keeping any offset they had when the
  link was switched on. Mute and solo also follow within a group.
  *Decide 3:* should linking keep the existing offset between faders (proposed)
  or snap them to the same value?

### E. Stereo waveform while recording

The live waveform block draws two lanes, left and right of the master. In
"Separate tracks" mode it still shows the master: one lane per strip would be
unreadable at 4 or more.

### F. Digitakt

Check before blaming the adapter: Elektron boxes only send audio to a phone
when the USB mode is set to class-compliant audio (Settings, System, USB
Config, "USB Audio/MIDI" rather than "Overbridge"). In Overbridge mode the
device is listed but stays silent, which matches what the owner saw. If it is
already in class-compliant mode, then the adapter or the cable is next.
Nothing to change in the app unless this test says otherwise; the app could
show "device connected, but no signal" as a hint.

### G. Editor tabs

Fixed on every tab: the waveform with the selection and playhead on top, the
Start / End / Length readouts, and the transport row at the bottom (play,
record when a deck is open, Save as new take). Only the middle changes, and it
never scrolls.

Proposed tabs, following the owner's sketch:

| Tab | Colour | Holds |
| --- | --- | --- |
| Tone | white | Fade in, Fade out, Normalize, warp mode, Speed, Pitch |
| FX | amber | Tape colour: Off, Subtle, Warm, Lo-fi, with its description |
| Scratch | blue | The jog wheel, as large as the space allows |
| Tape | green | The cassette, as large as the space allows |

Notes:

- Tone is the default tab: it is what an edit usually needs.
- If Tone does not fit on a small phone without scrolling, it splits into
  **Trim** (fades, normalize) and **Speed** (mode, speed, pitch). On the
  emulator's phone it should fit.
- The tape colour leaves the Tape tab. The Tape tab is then only the cassette
  and its record key; the colour chosen in FX is still heard there.
- A small dot on a tab marks that something on it is changed from the default,
  so an active effect is never hidden.
- The record key stays visible only on Scratch and Tape.

## Tests and checks

- Dart: pan law and link-group maths, strip add / remove, the mixer state in
  `RecorderController` with `FakeAudioEngine`; widget tests for the editor
  tabs (no scrollable in the tree, each tab shows its controls).
- Emulator: one source, 2 strips, pan and link, stereo waveform, stereo mix
  file plays correctly.
- *Phone only:* a multichannel USB device, two devices at once, drift over a
  10-minute take, fader feel.

## Open questions for the owner

1. File content: stereo mix, separate tracks, or both (Decide 1)?
2. Linked faders: keep the offset or snap to the same value (Decide 3)?
3. Should gain apply to separate tracks, or should tracks always be recorded
   untouched (pre-fader)?
4. Tabs: is "Tone, FX, Scratch, Tape" the right order, with Tone first?
