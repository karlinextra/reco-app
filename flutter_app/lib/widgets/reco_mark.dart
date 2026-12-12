import 'package:flutter/material.dart';

import '../theme.dart';

/// The Reco mark: a red record lamp with a narrow four-pointed star in it.
/// Doubles as the letter O of the wordmark.
class RecoMark extends StatelessWidget {
  const RecoMark({super.key, this.size = 22});
  final double size;

  @override
  Widget build(BuildContext context) =>
      CustomPaint(size: Size.square(size), painter: const _MarkPainter());
}

class _MarkPainter extends CustomPainter {
  const _MarkPainter();

  // Star geometry as fractions of the circle radius: long thin points on the
  // axes, a tight waist on the diagonals.
  static const _tip = 0.80;
  static const _waist = 0.085;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.shortestSide / 2;
    canvas.drawCircle(c, r, Paint()..color = RecoColors.red);

    final t = r * _tip;
    final w = r * _waist;
    final star = Path()
      ..moveTo(c.dx, c.dy - t)
      ..lineTo(c.dx + w, c.dy - w)
      ..lineTo(c.dx + t, c.dy)
      ..lineTo(c.dx + w, c.dy + w)
      ..lineTo(c.dx, c.dy + t)
      ..lineTo(c.dx - w, c.dy + w)
      ..lineTo(c.dx - t, c.dy)
      ..lineTo(c.dx - w, c.dy - w)
      ..close();
    canvas.drawPath(star, Paint()..color = Colors.white);
  }

  @override
  bool shouldRepaint(_MarkPainter old) => false;
}

/// "REC" followed by the mark standing in for the O.
class RecoWordmark extends StatelessWidget {
  const RecoWordmark({super.key, this.height = 22});
  final double height;

  @override
  Widget build(BuildContext context) => Semantics(
    label: 'Reco',
    child: ExcludeSemantics(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            'REC',
            style: TextStyle(
              fontSize: height * 1.05,
              height: 1,
              fontWeight: FontWeight.w900,
              letterSpacing: height * 0.08,
              color: RecoColors.white,
            ),
          ),
          SizedBox(width: height * 0.12),
          RecoMark(size: height * 0.82),
        ],
      ),
    ),
  );
}
