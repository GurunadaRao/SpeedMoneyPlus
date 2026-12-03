import 'package:material_ui/material_ui.dart';

/// The app typeface: Google Sans (SIL OFL 1.1, version 14.000), bundled as four static weights under
/// assets/fonts and declared in pubspec.yaml. Latin plus the rupee sign; other scripts use the system fallback.
abstract final class AppFont {
  static const String family = 'GoogleSans';

  /// Monospace for hashes and reference codes (the platform monospace font).
  static TextStyle mono({
    Color? color,
    double? fontSize,
    FontWeight? fontWeight,
    double? letterSpacing,
    double? height,
  }) {
    return TextStyle(
      fontFamily: 'monospace',
      color: color,
      fontSize: fontSize,
      fontWeight: fontWeight,
      letterSpacing: letterSpacing,
      height: height,
    );
  }

  /// Drop-in for the former `GoogleFonts.inter(...)` calls (same named parameters). Used by screens that have
  /// not been migrated to `Theme.of(context).textTheme` yet; new code uses the theme instead.
  static TextStyle style({
    TextStyle? textStyle,
    Color? color,
    Color? backgroundColor,
    double? fontSize,
    FontWeight? fontWeight,
    FontStyle? fontStyle,
    double? letterSpacing,
    double? wordSpacing,
    TextBaseline? textBaseline,
    double? height,
    Locale? locale,
    Paint? foreground,
    Paint? background,
    List<Shadow>? shadows,
    List<FontFeature>? fontFeatures,
    TextDecoration? decoration,
    Color? decorationColor,
    TextDecorationStyle? decorationStyle,
    double? decorationThickness,
  }) {
    return (textStyle ?? const TextStyle()).copyWith(
      fontFamily: family,
      color: color,
      backgroundColor: backgroundColor,
      fontSize: fontSize,
      fontWeight: fontWeight,
      fontStyle: fontStyle,
      letterSpacing: letterSpacing,
      wordSpacing: wordSpacing,
      textBaseline: textBaseline,
      height: height,
      locale: locale,
      foreground: foreground,
      background: background,
      shadows: shadows,
      fontFeatures: fontFeatures,
      decoration: decoration,
      decorationColor: decorationColor,
      decorationStyle: decorationStyle,
      decorationThickness: decorationThickness,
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

/// Material 3 type scale (docs/design-system/design-tokens.md section 2). Departures from stock M3: headline,
/// title and label weights are 600, and `labelSmall` is 12 sp so nothing the user must read is below 12 sp.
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
    labelSmall: _s(12, 16, FontWeight.w500, 0.5, c),
  );
}

/// Money and overline styles, read with `context.textExtras`.
@immutable
class AppTextExtras extends ThemeExtension<AppTextExtras> {
  /// The one headline amount on a screen. Tabular figures so digits do not jump.
  final TextStyle amountHero;

  /// Amounts in rows and lists.
  final TextStyle amount;

  /// Amounts in tables.
  final TextStyle amountSmall;
  final TextStyle overline;

  const AppTextExtras({
    required this.amountHero,
    required this.amount,
    required this.amountSmall,
    required this.overline,
  });

  factory AppTextExtras.from(ColorScheme s) {
    const tabular = [FontFeature.tabularFigures()];
    return AppTextExtras(
      amountHero: _s(32, 40, FontWeight.w700, 0, s.onSurface).copyWith(fontFeatures: tabular),
      amount: _s(16, 24, FontWeight.w600, 0, s.onSurface).copyWith(fontFeatures: tabular),
      amountSmall: _s(14, 20, FontWeight.w600, 0, s.onSurface).copyWith(fontFeatures: tabular),
      overline: _s(12, 16, FontWeight.w500, 0.8, s.onSurfaceVariant),
    );
  }

  @override
  AppTextExtras copyWith({TextStyle? amountHero, TextStyle? amount, TextStyle? amountSmall, TextStyle? overline}) {
    return AppTextExtras(
      amountHero: amountHero ?? this.amountHero,
      amount: amount ?? this.amount,
      amountSmall: amountSmall ?? this.amountSmall,
      overline: overline ?? this.overline,
    );
  }

  @override
  AppTextExtras lerp(ThemeExtension<AppTextExtras>? other, double t) {
    if (other is! AppTextExtras) return this;
    return AppTextExtras(
      amountHero: TextStyle.lerp(amountHero, other.amountHero, t)!,
      amount: TextStyle.lerp(amount, other.amount, t)!,
      amountSmall: TextStyle.lerp(amountSmall, other.amountSmall, t)!,
      overline: TextStyle.lerp(overline, other.overline, t)!,
    );
  }
}

extension AppTextExtrasContext on BuildContext {
  AppTextExtras get textExtras =>
      Theme.of(this).extension<AppTextExtras>() ?? AppTextExtras.from(Theme.of(this).colorScheme);
}
