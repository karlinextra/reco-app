import 'package:flutter/material.dart';

import '../state/recorder_controller.dart';
import '../theme.dart';

/// LED-style segmented level meter. Reads its value straight from [Meters]
/// on every repaint, so it updates at meter rate without rebuilding widgets.
///
/// [channel] null draws the master level.
class SegmentMeter extends StatelessWidget {
  const SegmentMeter({
    super.key,
    required this.meters,
    this.channel,
    this.axis = Axis.vertical,
    this.segments = 30,
    this.active = true,
  });

  final Meters meters;
  final int? channel;
  final Axis axis;
  final int segments;

  /// False dims the lit segments (muted channel).
  final bool active;

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: CustomPaint(
      painter: _SegmentMeterPainter(meters, channel, axis, segments, active),
      size: Size.infinite,
    ),
  );
}

class _SegmentMeterPainter extends CustomPainter {
  _SegmentMeterPainter(
    this.meters,
    this.channel,
    this.axis,
    this.segments,
    this.active,
  ) : super(repaint: meters);

  final Meters meters;
  final int? channel;
  final Axis axis;
  final int segments;
  final bool active;

  static const _gap = 2.0;

  @override
  void paint(Canvas canvas, Size size) {
    final ch = channel;
    final hasChannel = ch != null && ch < meters.levelDb.length;
    final level = ch == null
        ? meters.masterDb
        : (hasChannel ? meters.levelDb[ch] : Meters.minDb);
    final hold = hasChannel ? meters.holdDb[ch] : Meters.minDb;

    final vertical = axis == Axis.vertical;
    final length = vertical ? size.height : size.width;
    final segLength = (length - _gap * (segments - 1)) / segments;
    final paint = Paint();

    for (var i = 0; i < segments; i++) {
      // dB at the lower edge of segment i.
      final db = Meters.minDb * (1 - i / segments);
      final lit = level > db;
      final isHold =
          hold > Meters.minDb &&
          hold > db &&
          hold <= db - Meters.minDb / segments;
      final base = db >= -3
          ? RecoColors.red
          : (db >= -12 ? RecoColors.warm : RecoColors.white);
      paint.color = lit || isHold
          ? (active ? base : base.withValues(alpha: 0.35))
          : RecoColors.line.withValues(alpha: 0.6);
      final start = i * (segLength + _gap);
      canvas.drawRect(
        vertical
            ? Rect.fromLTWH(
                0,
                size.height - start - segLength,
                size.width,
                segLength,
              )
            : Rect.fromLTWH(start, 0, segLength, size.height),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_SegmentMeterPainter old) =>
      old.channel != channel ||
      old.active != active ||
      old.segments != segments ||
      old.axis != axis;
}
