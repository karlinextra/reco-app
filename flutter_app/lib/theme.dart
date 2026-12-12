import 'package:flutter/material.dart';

/// Palette from docs/spec.md §7: graphite, white, one red accent, warm amber.
abstract final class RecoColors {
  static const bg = Color(0xFF0B0E12);
  static const panel = Color(0xFF141A23);
  static const panelHi = Color(0xFF1E2733);
  static const line = Color(0xFF2A3442);
  static const red = Color(0xFFFF4D4F);
  static const warm = Color(0xFFFFB86B);
  static const grey = Color(0xFFA8B3C0);
  static const white = Color(0xFFF2F5F8);
}

/// System monospace; gives timers and labels the hardware-recorder look
/// without bundling a font.
const monoFont = 'monospace';

const monoLabel = TextStyle(
  fontFamily: monoFont,
  fontSize: 11,
  letterSpacing: 1.2,
  fontWeight: FontWeight.w700,
  color: RecoColors.grey,
);

ThemeData buildRecoTheme() {
  const scheme = ColorScheme.dark(
    primary: RecoColors.red,
    onPrimary: Colors.white,
    secondary: RecoColors.warm,
    onSecondary: Colors.black,
    surface: RecoColors.panel,
    onSurface: RecoColors.white,
    error: RecoColors.red,
  );
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: RecoColors.bg,
    dividerColor: RecoColors.line,
    dialogTheme: const DialogThemeData(backgroundColor: RecoColors.panel),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: RecoColors.panel,
    ),
    snackBarTheme: const SnackBarThemeData(
      backgroundColor: RecoColors.panelHi,
      contentTextStyle: TextStyle(color: RecoColors.white),
    ),
    sliderTheme: const SliderThemeData(
      activeTrackColor: RecoColors.white,
      inactiveTrackColor: RecoColors.line,
      thumbColor: RecoColors.white,
      overlayColor: Color(0x22FFFFFF),
      trackHeight: 3,
    ),
  );
}

String formatDuration(Duration d) {
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(d.inHours)}:${two(d.inMinutes.remainder(60))}:${two(d.inSeconds.remainder(60))}';
}
