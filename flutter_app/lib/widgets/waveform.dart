import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme.dart';

/// Mirrored bar waveform of linear peaks (0..1).
///
/// Live view: pass [repaint] (the meters) and the list that is mutated in
/// place. Static view: pass a fixed list and optionally [progress] (0..1) to
/// tint the part already played.
class WaveformView extends StatelessWidget {
  const WaveformView({
    super.key,
    required this.peaks,
    this.repaint,
    this.progress,
    this.color = RecoColors.white,
    this.playedColor = RecoColors.red,
  });

  final List<double> peaks;
  final Listenable? repaint;
  final double? progress;
  final Color color;
  final Color playedColor;

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: CustomPaint(
      painter: _WaveformPainter(peaks, repaint, progress, color, playedColor),
      size: Size.infinite,
    ),
  );
}

class _WaveformPainter extends CustomPainter {
  _WaveformPainter(
    this.peaks,
    Listenable? repaint,
    this.progress,
    this.color,
    this.playedColor,
  ) : super(repaint: repaint);

  final List<double> peaks;
  final double? progress;
  final Color color;
  final Color playedColor;

  /// One bar per 3 px; each bar shows the loudest peak that falls into it.
  static const _pitch = 3.0;

  @override
  void paint(Canvas canvas, Size size) {
    final mid = size.height / 2;
    final paint = Paint()..color = RecoColors.line;
    canvas.drawRect(Rect.fromLTWH(0, mid - 0.5, size.width, 1), paint);
    if (peaks.isEmpty) return;

    final bars = (size.width / _pitch).floor();
    for (var b = 0; b < bars; b++) {
      final from = b * peaks.length ~/ bars;
      final to = ((b + 1) * peaks.length ~/ bars).clamp(from + 1, peaks.length);
      var peak = 0.0;
      for (var i = from; i < to && i < peaks.length; i++) {
        peak = math.max(peak, peaks[i]);
      }
      // Square root makes quiet material visible without a full dB scale.
      final h = (mid - 1) * math.sqrt(peak.clamp(0.0, 1.0));
      final played = progress != null && b / bars < progress!;
      paint.color = played ? playedColor : color;
      canvas.drawRect(
        Rect.fromLTWH(b * _pitch, mid - h - 0.5, _pitch - 1, h * 2 + 1),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_WaveformPainter old) =>
      old.peaks != peaks || old.progress != progress || old.color != color;
}
