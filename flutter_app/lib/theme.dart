import 'package:flutter/material.dart';

/// Typefaces offered under Settings → Font. [family] null is the system font.
enum AppFont {
  inter('Inter', 'Inter'),
  plex('IBM Plex', 'IBMPlexSans'),
  mono('JetBrains Mono', 'JetBrainsMono'),
  system('System', null);

  const AppFont(this.label, this.family);
  final String label;
  final String? family;
}

/// Palette from docs/spec.md §7: graphite, white, one red accent, warm amber.
/// Blue is solo and scratch, green is tape, amber is for warnings.
abstract final class RecoColors {
  static const bg = Color(0xFF0B0E12);
  static const panel = Color(0xFF141A23);
  static const panelHi = Color(0xFF1E2733);
  static const line = Color(0xFF2A3442);
  static const red = Color(0xFFFF4D4F);
  static const warm = Color(0xFFFFB86B);
  static const blue = Color(0xFF4DA3FF);
  static const green = Color(0xFF4CD08A);
  static const grey = Color(0xFFA8B3C0);
  static const white = Color(0xFFF2F5F8);
}

/// System monospace, for file paths only. Numbers are set in the chosen
/// typeface with [tabularFigures], so digits do not jump while they change.
const monoFont = 'monospace';
const tabularFigures = [FontFeature.tabularFigures()];

/// Type scale. Words are set in the system sans in sentence case; capitals
/// are kept for the wordmark, the transport status and single-letter keys.
/// Numbers use [value].
abstract final class RecoText {
  /// Screen titles.
  static const title = TextStyle(
    fontSize: 22,
    height: 1.2,
    fontWeight: FontWeight.w600,
    letterSpacing: -0.2,
    color: RecoColors.white,
  );

  /// Names of things: a take, a channel.
  static const name = TextStyle(
    fontSize: 16,
    height: 1.25,
    fontWeight: FontWeight.w600,
    color: RecoColors.white,
  );

  /// Captions above or beside a control.
  static const label = TextStyle(
    fontSize: 12,
    height: 1.3,
    fontWeight: FontWeight.w500,
    letterSpacing: 0.2,
    color: RecoColors.grey,
  );

  /// Text on keys and buttons.
  static const key = TextStyle(
    fontSize: 14,
    height: 1.2,
    fontWeight: FontWeight.w600,
    letterSpacing: 0.1,
    color: RecoColors.white,
  );

  /// Explanations under a control.
  static const hint = TextStyle(
    fontSize: 13,
    height: 1.4,
    color: RecoColors.grey,
  );

  /// Numeric readouts.
  static const value = TextStyle(
    fontFeatures: tabularFigures,
    fontSize: 12,
    height: 1.3,
    fontWeight: FontWeight.w500,
    color: RecoColors.grey,
  );
}

/// Spacing steps; everything on screen sits on this 4 px grid.
abstract final class RecoSpace {
  static const xs = 4.0;
  static const s = 8.0;
  static const m = 12.0;

  /// Screen edge padding.
  static const l = 16.0;

  /// Between sections.
  static const xl = 24.0;
}

ThemeData buildRecoTheme([AppFont font = AppFont.inter]) {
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
    fontFamily: font.family,
    colorScheme: scheme,
    scaffoldBackgroundColor: RecoColors.bg,
    dividerColor: RecoColors.line,
    dialogTheme: const DialogThemeData(backgroundColor: RecoColors.panel),
    popupMenuTheme: const PopupMenuThemeData(
      color: RecoColors.panelHi,
      shape: RoundedRectangleBorder(),
    ),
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
