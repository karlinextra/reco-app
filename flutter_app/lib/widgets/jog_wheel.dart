import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../theme.dart';

/// A record platter. It turns with [position] (frames; one full turn is
/// [framesPerTurn]) and reports finger movement as angles in radians, so the
/// owner can drag the audio along with it.
class JogWheel extends StatefulWidget {
  const JogWheel({
    super.key,
    required this.position,
    required this.framesPerTurn,
    required this.onGrab,
    required this.onTurn,
    required this.onRelease,
    this.size = 232,
  });

  final ValueListenable<double> position;
  final double framesPerTurn;

  /// A finger landed on the platter.
  final VoidCallback onGrab;

  /// The finger moved by this many radians (clockwise positive) around the
  /// centre since the previous call.
  final ValueChanged<double> onTurn;
  final VoidCallback onRelease;
  final double size;

  @override
  State<JogWheel> createState() => _JogWheelState();
}

class _JogWheelState extends State<JogWheel> {
  // Kept in the state: the parent rebuilds mid-gesture when playback starts.
  double? _lastAngle;

  @override
  Widget build(BuildContext context) {
    final size = widget.size;
    double angleOf(Offset p) => math.atan2(p.dy - size / 2, p.dx - size / 2);

    return Semantics(
      label: 'Jog wheel. Drag around the centre to scratch.',
      child: SizedBox(
        width: size,
        height: size,
        // Claims the touch at once: the wheel sits inside a scrolling list,
        // and a vertical stroke must turn the platter, not scroll the page.
        child: RawGestureDetector(
          gestures: {
            EagerGestureRecognizer:
                GestureRecognizerFactoryWithHandlers<EagerGestureRecognizer>(
                  EagerGestureRecognizer.new,
                  (_) {},
                ),
          },
          child: Listener(
            behavior: HitTestBehavior.opaque,
            onPointerDown: (e) {
              _lastAngle = angleOf(e.localPosition);
              widget.onGrab();
            },
            onPointerMove: (e) {
              final previous = _lastAngle;
              if (previous == null) return;
              final angle = angleOf(e.localPosition);
              // Shortest way round, so crossing the 180° seam is not a jump.
              var delta = angle - previous;
              if (delta > math.pi) delta -= 2 * math.pi;
              if (delta < -math.pi) delta += 2 * math.pi;
              _lastAngle = angle;
              widget.onTurn(delta);
            },
            onPointerUp: (_) {
              _lastAngle = null;
              widget.onRelease();
            },
            onPointerCancel: (_) {
              _lastAngle = null;
              widget.onRelease();
            },
            child: RepaintBoundary(
              child: CustomPaint(
                painter: _PlatterPainter(widget.position, widget.framesPerTurn),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PlatterPainter extends CustomPainter {
  _PlatterPainter(this.position, this.framesPerTurn) : super(repaint: position);

  final ValueListenable<double> position;
  final double framesPerTurn;

  static const _grooves = 5;

  @override
  void paint(Canvas canvas, Size size) {
    final centre = size.center(Offset.zero);
    final radius = size.shortestSide / 2;
    final angle = framesPerTurn <= 0
        ? 0.0
        : position.value / framesPerTurn * 2 * math.pi;

    canvas.drawCircle(centre, radius, Paint()..color = RecoColors.panel);
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = RecoColors.line;
    canvas.drawCircle(centre, radius - 0.5, line..strokeWidth = 2);
    line.strokeWidth = 1;
    for (var i = 1; i <= _grooves; i++) {
      canvas.drawCircle(centre, radius * (0.38 + 0.1 * i), line);
    }

    // Everything below turns with the record.
    canvas.save();
    canvas.translate(centre.dx, centre.dy);
    canvas.rotate(angle);
    // Position marker: without it a spinning disc looks still.
    canvas.drawLine(
      Offset(0, -radius * 0.36),
      Offset(0, -radius + 6),
      Paint()
        ..color = RecoColors.white
        ..strokeWidth = 3,
    );
    canvas.drawCircle(
      Offset.zero,
      radius * 0.3,
      Paint()..color = RecoColors.red,
    );
    canvas.drawRect(
      Rect.fromCenter(
        center: Offset(0, -radius * 0.17),
        width: 3,
        height: radius * 0.14,
      ),
      Paint()..color = Colors.white,
    );
    canvas.restore();
    canvas.drawCircle(centre, 4, Paint()..color = RecoColors.bg);
  }

  @override
  bool shouldRepaint(_PlatterPainter old) =>
      old.position != position || old.framesPerTurn != framesPerTurn;
}
