import 'package:flutter/material.dart';

import '../state/recorder_controller.dart';
import '../theme.dart';
import 'segment_meter.dart';

IconData deviceIcon(String kind) => switch (kind) {
  'usb' => Icons.usb,
  'bluetooth' => Icons.bluetooth,
  'wired' => Icons.headset_mic,
  _ => Icons.mic,
};

/// The mixer: one strip per input channel, sharing the width equally, a link
/// key between neighbours and a narrow "+" column at the end.
class MixerStrips extends StatelessWidget {
  const MixerStrips(this.controller, {super.key});
  final RecorderController controller;

  static const _addWidth = 36.0;
  static const _gap = 6.0;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final count = c.strips.length;
    return LayoutBuilder(
      builder: (context, box) {
        final showAdd = c.strips.length < RecorderController.maxStrips;
        final stripsWidth = box.maxWidth - (showAdd ? _addWidth + _gap : 0);
        // Distance between the left edges of two neighbouring strips.
        final pitch = (stripsWidth + _gap) / count;
        return Stack(
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var i = 0; i < count; i++) ...[
                  if (i > 0) const SizedBox(width: _gap),
                  Expanded(child: _StripView(c, i)),
                ],
                if (showAdd) ...[
                  const SizedBox(width: _gap),
                  SizedBox(
                    width: _addWidth,
                    child: _AddKey(enabled: c.canAddStrip, onTap: c.addStrip),
                  ),
                ],
              ],
            ),
            // Link keys sit on the seams, in the row the strips keep free.
            for (var i = 0; i < count - 1; i++)
              Positioned(
                left: (i + 1) * pitch - _gap / 2 - _LinkKey.width / 2,
                bottom: _StripView.linkRowBottom(
                  narrow: pitch - _gap < _StripView.narrowWidth,
                ),
                child: _LinkKey(
                  on: c.strips[i].linkNext,
                  semantics: 'Link channels ${i + 1} and ${i + 2}',
                  onTap: () => c.toggleLink(i),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _StripView extends StatelessWidget {
  const _StripView(this.controller, this.index);
  final RecorderController controller;
  final int index;

  // Heights of the rows under the fader. The link keys are placed
  // from these (see linkRowBottom), so keep them in step with the layout.
  static const _padding = 6.0;
  static const _keyHeight = 44.0;
  static const _keyHeightStacked = 32.0;
  static const _panHeight = 30.0;
  static const _readoutHeight = 22.0;
  static const _linkRowHeight = 24.0;
  static const _rowGap = 6.0;
  static const _stackGap = 4.0;

  /// Below this width the strip switches to its narrow layout: the fader
  /// lies over the meter and M / S are stacked.
  static const narrowWidth = 76.0;

  /// Distance from the bottom of the mixer to the bottom of the link row.
  static double linkRowBottom({required bool narrow}) =>
      1 +
      _padding +
      (narrow ? _keyHeightStacked * 2 + _stackGap : _keyHeight) +
      _rowGap +
      _panHeight +
      _rowGap +
      _readoutHeight;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final strip = c.strips[index];
    final meters = c.meters;
    final name = c.stripLabel(index);
    final anySolo = c.strips.any((s) => s.solo);
    final silent = strip.mute || (anySolo && !strip.solo);
    final hasInput = c.stripDevice(index) != null;

    return LayoutBuilder(
      builder: (context, box) {
        final narrow = box.maxWidth < narrowWidth;
        final meter = SegmentMeter(
          meters: meters,
          channel: index,
          active: !silent,
        );
        final fader = _Fader(
          valueDb: strip.gainDb,
          semantics: 'Gain $name',
          onChanged: (db) => c.setGainDb(index, db),
        );
        final mute = _ToggleKey(
          label: 'M',
          semantics: 'Mute $name',
          on: strip.mute,
          onColor: RecoColors.red,
          height: narrow ? _keyHeightStacked : _keyHeight,
          onTap: () => c.toggleMute(index),
        );
        final solo = _ToggleKey(
          label: 'S',
          semantics: 'Solo $name',
          on: strip.solo,
          onColor: RecoColors.blue,
          height: narrow ? _keyHeightStacked : _keyHeight,
          onTap: () => c.toggleSolo(index),
        );

        return Container(
          padding: const EdgeInsets.all(_padding),
          decoration: BoxDecoration(
            color: RecoColors.panel,
            border: Border.all(
              color: strip.solo ? RecoColors.blue : RecoColors.line,
            ),
          ),
          child: Column(
            children: [
              // Header: which input this strip listens to. Opens the menu.
              Semantics(
                button: true,
                label: 'Input of channel ${index + 1}: $name',
                child: InkWell(
                  onTap: () => _showStripMenu(context, c, index),
                  child: SizedBox(
                    height: 26,
                    child: Center(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: ExcludeSemantics(
                          child: Text(
                            name,
                            maxLines: 1,
                            style: RecoText.name.copyWith(
                              fontSize: 14,
                              color: hasInput
                                  ? RecoColors.white
                                  : RecoColors.warm,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              // Peak readout and clip lamp update at meter rate.
              ListenableBuilder(
                listenable: meters,
                builder: (context, _) {
                  final hold = index < meters.holdDb.length
                      ? meters.holdDb[index]
                      : Meters.minDb;
                  final clip = index < meters.clip.length && meters.clip[index];
                  return Container(
                    width: double.infinity,
                    height: 20,
                    color: clip ? RecoColors.red : RecoColors.bg,
                    alignment: Alignment.center,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        clip
                            ? 'Clip'
                            : (hold <= Meters.minDb
                                  ? '-∞'
                                  : hold.toStringAsFixed(0)),
                        style: RecoText.value.copyWith(
                          color: clip ? Colors.white : RecoColors.grey,
                        ),
                      ),
                    ),
                  );
                },
              ),
              const SizedBox(height: _rowGap),
              Expanded(
                child: narrow
                    ? Stack(fit: StackFit.expand, children: [meter, fader])
                    : Row(
                        children: [
                          Expanded(child: meter),
                          const SizedBox(width: 4),
                          SizedBox(width: 36, child: fader),
                        ],
                      ),
              ),
              // Free row: the link keys of MixerStrips sit over it.
              const SizedBox(height: _linkRowHeight),
              // Level readout. Tap to type a value, double tap for 0 dB.
              Semantics(
                button: true,
                label:
                    'Level of $name, ${strip.gainDb.toStringAsFixed(1)} decibels. Tap to enter a value.',
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => _enterGain(context, c, index),
                  onDoubleTap: () => c.setGainDb(index, 0),
                  child: SizedBox(
                    height: _readoutHeight,
                    width: double.infinity,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: ExcludeSemantics(
                        child: Text(
                          formatGainDb(strip.gainDb),
                          style: RecoText.value.copyWith(
                            color: RecoColors.white,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: _rowGap),
              SizedBox(
                height: _panHeight,
                child: _PanControl(
                  value: strip.pan,
                  semantics: 'Pan $name',
                  onChanged: (pan) => c.setPan(index, pan),
                ),
              ),
              const SizedBox(height: _rowGap),
              if (narrow) ...[
                mute,
                const SizedBox(height: _stackGap),
                solo,
              ] else
                Row(
                  children: [
                    Expanded(child: mute),
                    const SizedBox(width: 4),
                    Expanded(child: solo),
                  ],
                ),
            ],
          ),
        );
      },
    );
  }
}

String formatGainDb(double db) =>
    '${db >= 0 ? '+' : ''}${db.toStringAsFixed(1)} dB';

/// "L 100", "C", "R 30".
String formatPan(double pan) {
  final percent = (pan.abs() * 100).round();
  if (percent == 0) return 'C';
  return '${pan < 0 ? 'L' : 'R'} $percent';
}

Future<void> _enterGain(
  BuildContext context,
  RecorderController controller,
  int index,
) async {
  final field = TextEditingController(
    text: controller.strips[index].gainDb.toStringAsFixed(1),
  );
  field.selection = TextSelection(
    baseOffset: 0,
    extentOffset: field.text.length,
  );
  final text = await showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      shape: const RoundedRectangleBorder(),
      title: Text('Level of ${controller.stripLabel(index)}'),
      content: TextField(
        controller: field,
        autofocus: true,
        keyboardType: const TextInputType.numberWithOptions(
          signed: true,
          decimal: true,
        ),
        decoration: InputDecoration(
          suffixText: 'dB',
          helperText:
              '${RecorderController.minGainDb.round()} to +${RecorderController.maxGainDb.round()}',
        ),
        onSubmitted: (v) => Navigator.pop(context, v),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context, field.text),
          child: const Text('Set'),
        ),
      ],
    ),
  );
  // The strip may have been removed while the dialog was open.
  if (text == null || index >= controller.strips.length) return;
  // Some keyboards give a decimal comma or a typographic minus.
  final db = double.tryParse(
    text.trim().replaceAll(',', '.').replaceAll('−', '-'),
  );
  if (db != null) controller.setGainDb(index, db);
}

void _showStripMenu(
  BuildContext context,
  RecorderController controller,
  int index,
) {
  controller.refreshDevices();
  showModalBottomSheet<void>(
    context: context,
    shape: const RoundedRectangleBorder(),
    builder: (sheet) => SafeArea(
      child: ListenableBuilder(
        listenable: controller,
        builder: (context, _) {
          // The strip may have been removed while the sheet was open.
          if (index >= controller.strips.length) return const SizedBox();
          final strip = controller.strips[index];
          final current = controller.stripDevice(index);
          return ListView(
            shrinkWrap: true,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                child: Text(
                  'Input of channel ${index + 1}',
                  style: RecoText.label,
                ),
              ),
              for (final choice in controller.inputChoices)
                ListTile(
                  dense: true,
                  leading: Icon(
                    deviceIcon(choice.device.kind),
                    color: RecoColors.grey,
                  ),
                  title: Text('${choice.device.label} · ${choice.channel + 1}'),
                  trailing:
                      current?.id == choice.device.id &&
                          strip.channel == choice.channel
                      ? const Icon(Icons.check, color: RecoColors.red)
                      : null,
                  onTap: () {
                    final messenger = ScaffoldMessenger.of(context);
                    final ok = controller.setStripInput(
                      index,
                      choice.device,
                      choice.channel,
                    );
                    Navigator.pop(sheet);
                    if (!ok) {
                      messenger.showSnackBar(
                        SnackBar(content: Text(controller.errorMessage)),
                      );
                    }
                  },
                ),
              const Divider(height: 1, color: RecoColors.line),
              ListTile(
                dense: true,
                enabled: controller.canRemoveStrip,
                leading: const Icon(Icons.remove, color: RecoColors.grey),
                title: const Text('Remove channel'),
                onTap: () {
                  Navigator.pop(sheet);
                  controller.removeStrip(index);
                },
              ),
            ],
          );
        },
      ),
    ),
  );
}

/// A mixer fader. It does not jump to the finger: dragging moves it from
/// where it is. Sliding the finger sideways, away from the fader, slows it
/// down for fine adjustment.
class _Fader extends StatefulWidget {
  const _Fader({
    required this.valueDb,
    required this.semantics,
    required this.onChanged,
  });

  final double valueDb;
  final String semantics;
  final ValueChanged<double> onChanged;

  @override
  State<_Fader> createState() => _FaderState();
}

class _FaderState extends State<_Fader> {
  static const _min = RecorderController.minGainDb;
  static const _max = RecorderController.maxGainDb;

  /// Readout resolution.
  static const _stepDb = 0.1;

  /// Sideways distance at which fine mode starts, and how much it slows.
  static const _fineDistance = 56.0;
  static const _fineFactor = 0.1;

  /// One step of the accessibility increase / decrease actions.
  static const _nudgeDb = 1.0;

  // Unrounded value while dragging, so slow drags are not lost to rounding.
  double? _dragDb;
  double _dragStartX = 0;
  bool _fine = false;

  void _emit(double db) {
    final stepped = (db / _stepDb).round() * _stepDb;
    widget.onChanged(stepped.clamp(_min, _max));
  }

  @override
  Widget build(BuildContext context) => Semantics(
    slider: true,
    label: widget.semantics,
    value: formatGainDb(widget.valueDb),
    increasedValue: formatGainDb((widget.valueDb + _nudgeDb).clamp(_min, _max)),
    decreasedValue: formatGainDb((widget.valueDb - _nudgeDb).clamp(_min, _max)),
    onIncrease: () => _emit(widget.valueDb + _nudgeDb),
    onDecrease: () => _emit(widget.valueDb - _nudgeDb),
    child: LayoutBuilder(
      builder: (context, box) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onVerticalDragStart: (d) {
          _dragDb = widget.valueDb;
          _dragStartX = d.localPosition.dx;
        },
        onVerticalDragUpdate: (d) {
          final fine = (d.localPosition.dx - _dragStartX).abs() > _fineDistance;
          if (fine != _fine) setState(() => _fine = fine);
          final travel = box.maxHeight - _FaderPainter.capHeight;
          final perPixel = (_max - _min) / travel * (fine ? _fineFactor : 1);
          _dragDb = (_dragDb! - d.delta.dy * perPixel).clamp(_min, _max);
          _emit(_dragDb!);
        },
        onVerticalDragEnd: (_) => setState(() {
          _dragDb = null;
          _fine = false;
        }),
        onVerticalDragCancel: () => setState(() {
          _dragDb = null;
          _fine = false;
        }),
        onDoubleTap: () => widget.onChanged(0),
        child: CustomPaint(
          painter: _FaderPainter(
            (widget.valueDb - _min) / (_max - _min),
            (0 - _min) / (_max - _min),
            _fine,
          ),
          size: Size.infinite,
        ),
      ),
    ),
  );
}

class _FaderPainter extends CustomPainter {
  _FaderPainter(this.position, this.zero, this.fine);

  /// 0 = bottom, 1 = top.
  final double position;
  final double zero;
  final bool fine;

  static const capHeight = 18.0;
  static const _capWidth = 30.0;

  @override
  void paint(Canvas canvas, Size size) {
    final x = size.width / 2;
    final travel = size.height - capHeight;
    double yOf(double p) => capHeight / 2 + travel * (1 - p);
    final paint = Paint()..color = RecoColors.line;

    // Slot, with a mark at 0 dB.
    canvas.drawRect(
      Rect.fromLTRB(x - 2, capHeight / 2, x + 2, size.height - capHeight / 2),
      paint..color = RecoColors.bg,
    );
    canvas.drawRect(
      Rect.fromCenter(center: Offset(x, yOf(zero)), width: 16, height: 2),
      paint..color = RecoColors.grey,
    );

    // Cap. Blue while in fine mode.
    final width = _capWidth.clamp(0.0, size.width);
    final cap = Rect.fromCenter(
      center: Offset(x, yOf(position)),
      width: width,
      height: capHeight,
    );
    canvas.drawRect(
      cap,
      paint..color = fine ? RecoColors.blue : RecoColors.white,
    );
    canvas.drawRect(
      Rect.fromCenter(center: cap.center, width: width, height: 2),
      paint..color = RecoColors.bg,
    );
  }

  @override
  bool shouldRepaint(_FaderPainter old) =>
      old.position != position || old.fine != fine || old.zero != zero;
}

/// Pan: a short horizontal control with its value written above the track.
/// Drags from where it is; snaps to the centre when close; double tap
/// centres it.
class _PanControl extends StatefulWidget {
  const _PanControl({
    required this.value,
    required this.semantics,
    required this.onChanged,
  });

  final double value;
  final String semantics;
  final ValueChanged<double> onChanged;

  @override
  State<_PanControl> createState() => _PanControlState();
}

class _PanControlState extends State<_PanControl> {
  /// Closer to the centre than this counts as the centre.
  static const _detent = 0.06;
  static const _nudge = 0.1;

  double? _drag;

  void _emit(double pan) {
    final clamped = pan.clamp(-1.0, 1.0);
    widget.onChanged(clamped.abs() < _detent ? 0 : clamped);
  }

  @override
  Widget build(BuildContext context) => Semantics(
    slider: true,
    label: widget.semantics,
    value: formatPan(widget.value),
    increasedValue: formatPan((widget.value + _nudge).clamp(-1.0, 1.0)),
    decreasedValue: formatPan((widget.value - _nudge).clamp(-1.0, 1.0)),
    onIncrease: () => _emit(widget.value + _nudge),
    onDecrease: () => _emit(widget.value - _nudge),
    child: LayoutBuilder(
      builder: (context, box) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onHorizontalDragStart: (_) => _drag = widget.value,
        onHorizontalDragUpdate: (d) {
          // The whole width is the range from hard left to hard right.
          _drag = (_drag! + d.delta.dx / box.maxWidth * 2).clamp(-1.0, 1.0);
          _emit(_drag!);
        },
        onHorizontalDragEnd: (_) => _drag = null,
        onHorizontalDragCancel: () => _drag = null,
        onDoubleTap: () => widget.onChanged(0),
        child: Column(
          children: [
            Expanded(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: ExcludeSemantics(
                  child: Text(formatPan(widget.value), style: RecoText.value),
                ),
              ),
            ),
            SizedBox(
              height: 12,
              width: double.infinity,
              child: CustomPaint(painter: _PanPainter(widget.value)),
            ),
          ],
        ),
      ),
    ),
  );
}

class _PanPainter extends CustomPainter {
  _PanPainter(this.value);
  final double value;

  static const _thumbWidth = 8.0;

  @override
  void paint(Canvas canvas, Size size) {
    final y = size.height / 2;
    final paint = Paint()..color = RecoColors.bg;
    canvas.drawRect(Rect.fromLTRB(0, y - 2, size.width, y + 2), paint);
    // Centre mark.
    canvas.drawRect(
      Rect.fromCenter(
        center: Offset(size.width / 2, y),
        width: 2,
        height: size.height,
      ),
      paint..color = RecoColors.line,
    );
    final x = _thumbWidth / 2 + (size.width - _thumbWidth) * (value + 1) / 2;
    canvas.drawRect(
      Rect.fromCenter(
        center: Offset(x, y),
        width: _thumbWidth,
        height: size.height,
      ),
      paint..color = RecoColors.white,
    );
  }

  @override
  bool shouldRepaint(_PanPainter old) => old.value != value;
}

/// The chain between two neighbouring strips.
class _LinkKey extends StatelessWidget {
  const _LinkKey({
    required this.on,
    required this.semantics,
    required this.onTap,
  });

  final bool on;
  final String semantics;
  final VoidCallback onTap;

  static const width = 40.0;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    toggled: on,
    label: semantics,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: SizedBox(
        width: width,
        height: 24,
        child: Center(
          child: Container(
            width: 28,
            height: 20,
            decoration: BoxDecoration(
              color: on ? RecoColors.white : RecoColors.panelHi,
              border: Border.all(
                color: on ? RecoColors.white : RecoColors.line,
              ),
            ),
            child: Icon(
              on ? Icons.link : Icons.link_off,
              size: 16,
              color: on ? Colors.black : RecoColors.grey,
            ),
          ),
        ),
      ),
    ),
  );
}

class _AddKey extends StatelessWidget {
  const _AddKey({required this.enabled, required this.onTap});
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    enabled: enabled,
    label: 'Add channel',
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: enabled ? onTap : null,
      child: Container(
        decoration: BoxDecoration(border: Border.all(color: RecoColors.line)),
        alignment: Alignment.center,
        child: Icon(
          Icons.add,
          size: 22,
          color: enabled ? RecoColors.white : RecoColors.line,
        ),
      ),
    ),
  );
}

class _ToggleKey extends StatelessWidget {
  const _ToggleKey({
    required this.label,
    required this.semantics,
    required this.on,
    required this.onColor,
    required this.height,
    required this.onTap,
  });

  final String label;
  final String semantics;
  final bool on;
  final Color onColor;
  final double height;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    toggled: on,
    label: semantics,
    child: GestureDetector(
      onTap: onTap,
      child: Container(
        height: height,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: on ? onColor : RecoColors.panelHi,
          border: Border.all(color: on ? onColor : RecoColors.line),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontWeight: FontWeight.w900,
            fontSize: 16,
            color: on ? Colors.black : RecoColors.white,
          ),
        ),
      ),
    ),
  );
}
