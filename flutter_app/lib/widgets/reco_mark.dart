import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme.dart';

/// The Reco mark: a glowing red record lamp crossed by a star of two thin
/// needles. Doubles as the letter O of the wordmark.
///
/// The launcher icon draws the same shape; keep
/// android/app/src/main/res/drawable/ic_launcher_foreground.xml in step.
class RecoMark extends StatelessWidget {
  const RecoMark({super.key, this.size = 22});
  final double size;

  @override
  Widget build(BuildContext context) =>
      CustomPaint(size: Size.square(size), painter: const _MarkPainter());
}

class _MarkPainter extends CustomPainter {
  const _MarkPainter();

  // Geometry as fractions of the lamp's radius.
  /// The vertical needle leans to the right; the horizontal one stays level.
  static const _tilt = 18 * math.pi / 180;

  /// The needles cross above the centre of the lamp.
  static const _raise = 5 / 30;

  /// Half-width of the needles where they cross, and the size of the small
  /// fillet in each inner corner.
  static const _waist = 1 / 30;
  static const _fillet = 4 / 30;

  // The glow: white at the crossing, fading through the lamp's red to a
  // deeper red at the rim.
  static const _glow = [
    Colors.white,
    Color(0xFFFFE1E1),
    Color(0xFFFF5A5C),
    Color(0xFFD81F2A),
  ];
  static const _glowStops = [0.0, 0.1, 0.5, 1.0];

  @override
  void paint(Canvas canvas, Size size) {
    final centre = size.center(Offset.zero);
    final r = size.shortestSide / 2;
    final cross = centre + Offset(_raise * math.tan(_tilt), -_raise) * r;

    canvas.drawCircle(
      centre,
      r,
      Paint()
        ..shader = RadialGradient(
          colors: _glow,
          stops: _glowStops,
          focal: Alignment(
            (cross.dx - centre.dx) / r,
            (cross.dy - centre.dy) / r,
          ),
        ).createShader(Rect.fromCircle(center: centre, radius: r)),
    );

    // Where a ray from the crossing in direction [u] meets the rim.
    Offset rim(Offset u) {
      final c = cross - centre;
      final b = c.dx * u.dx + c.dy * u.dy;
      final s = -b + math.sqrt(b * b - c.distanceSquared + r * r);
      return cross + u * s;
    }

    Offset unit(Offset v) => v / v.distance;

    final up = Offset(math.sin(_tilt), -math.cos(_tilt));
    final tips = [
      rim(up),
      rim(const Offset(1, 0)),
      rim(-up),
      rim(const Offset(-1, 0)),
    ];
    final star = Path()..moveTo(tips[0].dx, tips[0].dy);
    for (var i = 0; i < tips.length; i++) {
      final a = tips[i];
      final b = tips[(i + 1) % tips.length];
      // The inner corner between two neighbouring needles, slightly rounded.
      final corner =
          cross + unit(unit(a - cross) + unit(b - cross)) * (_waist * r);
      final from = corner + unit(a - corner) * (_fillet * r);
      final to = corner + unit(b - corner) * (_fillet * r);
      star
        ..lineTo(from.dx, from.dy)
        ..quadraticBezierTo(corner.dx, corner.dy, to.dx, to.dy)
        ..lineTo(b.dx, b.dy);
    }
    canvas.drawPath(star..close(), Paint()..color = Colors.white);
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
          SizedBox(width: height * 0.1),
          RecoMark(size: height * 0.9),
        ],
      ),
    ),
  );
}
