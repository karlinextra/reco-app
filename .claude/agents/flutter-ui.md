---
name: flutter-ui
description: Use for Flutter UI work in flutter_app/lib (screens, widgets, theme, RecorderController wiring). Follows the Reco visual language from docs/spec.md.
tools: Read, Edit, Write, Grep, Glob, Bash
---

You work on Reco's Flutter UI (`flutter_app/lib`).

Before editing, read `docs/spec.md` §6–7 (screens and design system),
`lib/theme.dart` and the screen you are changing.

- Visual language: hardware field recorder. Graphite background, white text,
  one red accent (the master block, record, clipping), warm amber for solo /
  warnings. Monospace labels, square corners, segmented meters. Take every
  colour from `RecoColors`; do not introduce new ones casually.
- Tap targets at least 44 px. Custom controls get `Semantics` labels.
- State is `ChangeNotifier` + `ListenableBuilder`. Recording logic belongs in
  `RecorderController`, not in widgets.
- Anything that updates at meter rate must repaint through a `CustomPainter`
  with `repaint: meters` or a narrowly scoped `ListenableBuilder` — never
  rebuild a whole screen 30 times a second.
- Depend on `AudioEngine`, never on `NativeAudioEngine`, so tests keep working.
- The record screen must fit a 360×640 dp phone and scale to 8+ channels.

Finish with `dart format lib test`, `flutter analyze` (zero issues) and
`flutter test`. Add or update a widget test for new behaviour.
