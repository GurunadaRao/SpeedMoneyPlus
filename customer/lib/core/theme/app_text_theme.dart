import 'package:material_ui/material_ui.dart';

import 'app_colors.dart';

/// App typeface: Google Sans (SIL OFL 1.1), bundled as four static weights under `assets/fonts/`.
abstract final class AppFont {
  static const String family = 'GoogleSans';

  static TextStyle style({
    double fontSize = 14,
    FontWeight fontWeight = FontWeight.w400,
    Color color = AppColors.textPrimary,
    double? letterSpacing,
    double? height,
  }) {
    return TextStyle(
      fontFamily: family,
      fontSize: fontSize,
      fontWeight: fontWeight,
      color: color,
      letterSpacing: letterSpacing,
      height: height,
    );
  }
}

TextStyle _s(double size, double line, FontWeight weight, double tracking, Color color) => TextStyle(
      fontFamily: AppFont.family,
      fontSize: size,
      height: line / size,
      fontWeight: weight,
      letterSpacing: tracking,
      color: color,
    );

/// Material 3 type scale using Google Sans (matching the archive `buildTextTheme`).
TextTheme buildTextTheme(ColorScheme s) {
  final c = s.onSurface;
  return TextTheme(
    displayLarge: _s(57, 64, FontWeight.w400, -0.25, c),
    displayMedium: _s(45, 52, FontWeight.w400, 0, c),
    displaySmall: _s(36, 44, FontWeight.w400, 0, c),
    headlineLarge: _s(32, 40, FontWeight.w600, 0, c),
    headlineMedium: _s(28, 36, FontWeight.w600, 0, c),
    headlineSmall: _s(24, 32, FontWeight.w600, 0, c),
    titleLarge: _s(22, 28, FontWeight.w600, 0, c),
    titleMedium: _s(16, 24, FontWeight.w600, 0.15, c),
    titleSmall: _s(14, 20, FontWeight.w600, 0.1, c),
    bodyLarge: _s(16, 24, FontWeight.w400, 0.5, c),
    bodyMedium: _s(14, 20, FontWeight.w400, 0.25, c),
    bodySmall: _s(12, 16, FontWeight.w400, 0.4, c),
    labelLarge: _s(14, 20, FontWeight.w600, 0.1, c),
    labelMedium: _s(12, 16, FontWeight.w600, 0.5, c),
    labelSmall: _s(12, 16, FontWeight.w500, 0.4, c),
  );
}
