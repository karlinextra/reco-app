import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../theme.dart';

/// A compact cassette. Its reels turn with [position] and the tape moves from
/// the left reel to the right one as the take plays. Dragging sideways winds
/// the tape by hand; the owner turns that into audio movement.
class CassetteDeck extends StatefulWidget {
  const CassetteDeck({
    super.key,
    required this.position,
    required this.length,
    required this.framesPerTurn,
    required this.label,
    required this.onGrab,
    required this.onWind,
    required this.onRelease,
  });

  /// Position in frames, and the length of the loaded audio (0 = unknown).
  final ValueListenable<double> position;
  final int length;
  final double framesPerTurn;

  /// Written on the cassette's label.
  final String label;

  final VoidCallback onGrab;

  /// The finger moved sideways by this fraction of the cassette's width
  /// (right positive) since the previous call.
  final ValueChanged<double> onWind;
  final VoidCallback onRelease;

  @override
  State<CassetteDeck> createState() => _CassetteDeckState();
}

class _CassetteDeckState extends State<CassetteDeck> {
  // Kept in the state: the parent rebuilds mid-gesture when playback starts.
  double? _lastX;

  static const _aspect = 1.58; // a compact cassette is 100 x 63.5 mm

  @override
  Widget build(BuildContext context) => Semantics(
    label: 'Cassette. Drag sideways to wind the tape.',
    child: AspectRatio(
      aspectRatio: _aspect,
      child: LayoutBuilder(
        builder: (context, box) => RawGestureDetector(
          // Claims the touch at once so the list around it does not scroll.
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
              _lastX = e.localPosition.dx;
              widget.onGrab();
            },
            onPointerMove: (e) {
              final previous = _lastX;
              if (previous == null) return;
              _lastX = e.localPosition.dx;
              widget.onWind((e.localPosition.dx - previous) / box.maxWidth);
            },
            onPointerUp: (_) {
              _lastX = null;
              widget.onRelease();
            },
            onPointerCancel: (_) {
              _lastX = null;
              widget.onRelease();
            },
            child: Stack(
              fit: StackFit.expand,
              children: [
                RepaintBoundary(
                  child: CustomPaint(
                    painter: _CassettePainter(
                      widget.position,
                      widget.length,
                      widget.framesPerTurn,
                    ),
                  ),
                ),
                // The handwritten-label line of the cassette.
                Align(
                  alignment: const Alignment(0, -0.74),
                  child: FractionallySizedBox(
                    widthFactor: 0.78,
                    child: ExcludeSemantics(
                      child: Text(
                        widget.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: RecoText.key.copyWith(color: Colors.black),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

class _CassettePainter extends CustomPainter {
  _CassettePainter(this.position, this.length, this.framesPerTurn)
    : super(repaint: position);

  final ValueListenable<double> position;
  final int length;
  final double framesPerTurn;

  static const _spokes = 6;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final fill = Paint();
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..color = RecoColors.line;

    // Shell.
    final shell = Rect.fromLTWH(0, 0, w, h);
    canvas.drawRect(shell, fill..color = RecoColors.panel);
    canvas.drawRect(shell.deflate(1), line);

    // Label with a writing line.
    final label = Rect.fromLTRB(w * 0.07, h * 0.08, w * 0.93, h * 0.72);
    canvas.drawRect(label, fill..color = RecoColors.green);
    canvas.drawRect(
      Rect.fromLTRB(label.left, h * 0.24, label.right, h * 0.25),
      fill..color = Colors.black26,
    );

    // Window onto the reels.
    final window = Rect.fromLTRB(w * 0.2, h * 0.32, w * 0.8, h * 0.64);
    canvas.drawRect(window, fill..color = RecoColors.bg);

    // How far through the tape we are decides how full each reel is.
    final progress = length > 0
        ? (position.value / length).clamp(0.0, 1.0)
        : 0.0;
    final angle = framesPerTurn <= 0
        ? 0.0
        : position.value / framesPerTurn * 2 * math.pi;
    final hub = h * 0.075;
    final full = h * 0.15;
    final cy = window.center.dy;
    final leftCentre = Offset(w * 0.33, cy);
    final rightCentre = Offset(w * 0.67, cy);

    canvas.save();
    canvas.clipRect(window);
    void reel(Offset centre, double amount) {
      // Area, not radius, grows evenly as tape winds on.
      final pack = math.sqrt(hub * hub + (full * full - hub * hub) * amount);
      canvas.drawCircle(centre, pack, fill..color = RecoColors.panelHi);
      canvas.drawCircle(centre, hub, fill..color = RecoColors.white);
      canvas.drawCircle(centre, hub * 0.45, fill..color = RecoColors.bg);
      final spoke = Paint()
        ..color = RecoColors.bg
        ..strokeWidth = 2;
      for (var i = 0; i < _spokes; i++) {
        final a = angle + i * 2 * math.pi / _spokes;
        final dir = Offset(math.cos(a), math.sin(a));
        canvas.drawLine(centre + dir * hub * 0.45, centre + dir * hub, spoke);
      }
    }

    reel(leftCentre, 1 - progress);
    reel(rightCentre, progress);
    canvas.restore();
    canvas.drawRect(window, line..strokeWidth = 1);

    // Head opening and the two screws next to it.
    final opening = Path()
      ..moveTo(w * 0.22, h - 1)
      ..lineTo(w * 0.27, h * 0.78)
      ..lineTo(w * 0.73, h * 0.78)
      ..lineTo(w * 0.78, h - 1);
    canvas.drawPath(opening, line..strokeWidth = 2);
    for (final x in [0.4, 0.6]) {
      canvas.drawCircle(
        Offset(w * x, h * 0.89),
        h * 0.022,
        fill..color = RecoColors.line,
      );
    }
  }

  @override
  bool shouldRepaint(_CassettePainter old) =>
      old.position != position ||
      old.length != length ||
      old.framesPerTurn != framesPerTurn;
}
