import 'package:material_ui/material_ui.dart';

/// LEGACY colour constants, kept so existing screens compile while they migrate to the Material 3 theme.
///
/// Every value now points at the new design tokens (docs/design-system/design-tokens.md section 1.6), so screens
/// that still use this class pick up the accessible palette without edits. New code must NOT use this class:
/// read `Theme.of(context).colorScheme`, `context.appColors` and the `AppSpacing` / `AppRadius` tokens instead.
/// These constants are light-theme values only; a screen that uses them does not follow the dark theme.
class AppColors {
  AppColors._();

  // Primary: deeper emerald so white labels reach 5.5:1 (brand emerald #00B074 lives in AppSemanticColors).
  static const Color primary = Color(0xFF00785A);
  static const Color primaryDark = Color(0xFF0B2545); // navy voice
  static const Color primaryLight = Color(0xFF5ED6A4);
  static const Color primaryContainer = Color(0xFFCDF5E4);
  static const Color onPrimaryContainer = Color(0xFF00301F);
  static const Color primarySubtle = Color(0xFFCDF5E4);

  // Secondary: navy.
  static const Color secondary = Color(0xFF0B2545);
  static const Color secondaryDark = Color(0xFF031127);
  static const Color secondaryLight = Color(0xFF1E3A5F);
  static const Color secondaryContainer = Color(0xFFDCE5F2);
  static const Color onSecondaryContainer = Color(0xFF0B2545);
  static const Color secondarySubtle = Color(0xFFEAEFF5);

  // Former neon accent: now the brand emerald, for artwork only (never behind text).
  static const Color accent = Color(0xFF00B074);
  static const Color accentDark = Color(0xFF00785A);
  static const Color accentLight = Color(0xFF5ED6A4);
  static const Color accentContainer = Color(0xFFCDF5E4);
  static const Color onAccentContainer = Color(0xFF00301F);
  static const Color accentSubtle = Color(0xFFCDF5E4);

  // Semantic status tones.
  static const Color warning = Color(0xFF8A5100);
  static const Color warningLight = Color(0xFFFFE7BF);
  static const Color warningContainer = Color(0xFFFFE7BF);
  static const Color warningText = Color(0xFF3A2100);

  static const Color danger = Color(0xFFBA1A1A);
  static const Color dangerLight = Color(0xFFFFDAD6);
  static const Color dangerContainer = Color(0xFFFFDAD6);
  static const Color dangerText = Color(0xFFBA1A1A);
  static const Color error = danger;
  static const Color errorLight = dangerLight;

  // Surfaces. `surface` stays white (cards, fields); the page background is `background`.
  static const Color surface = Color(0xFFFFFFFF);
  static const Color surfaceDim = Color(0xFFEAEFF5);
  static const Color surfaceBright = Color(0xFFFFFFFF);
  static const Color surfaceMuted = Color(0xFFF1F5F9);
  static const Color surfaceContainerLowest = Color(0xFFFFFFFF);
  static const Color surfaceContainerLow = Color(0xFFF1F5F9);
  static const Color surfaceContainer = Color(0xFFEAEFF5);
  static const Color surfaceContainerHigh = Color(0xFFE2E8F0);
  static const Color surfaceContainerHighest = Color(0xFFD9E0EA);
  static const Color surfaceVariant = Color(0xFFEAEFF5);

  static const Color background = Color(0xFFF8FAFC);
  static const Color blackStrips = Color(0xFFE2E8F0);
  static const Color gridLines = Colors.transparent;
  static const Color border = Color(0xFFCBD5E1);
  static const Color borderStrong = Color(0xFF64748B);
  static const Color scrim = Color(0x52000000);

  // Shape tokens collapsed onto the Material 3 scale (see AppRadius): 8 / 12 / 28 / stadium.
  static const double radiusXS = 8;
  static const double radiusS = 12;
  static const double radiusM = 20;
  static const double radiusL = 20;
  static const double radiusXL = 28;
  static const double radiusPill = 100;

  // Text tones. `textMuted` is 4.8:1 on white (was 2.6:1).
  static const Color textPrimary = Color(0xFF0B2545);
  static const Color textSecondary = Color(0xFF475569);
  static const Color textMuted = Color(0xFF64748B);
  static const Color textOnDark = Color(0xFFFFFFFF);

  // Admin-only status roles (tables keep "in progress" blue distinct from "success" green).
  static const Color success = Color(0xFF00785A);
  static const Color successLight = Color(0xFFE6F8F2);
  static const Color successContainer = Color(0xFFE6F8F2);
  static const Color successText = Color(0xFF003823);
  static const Color info = Color(0xFF1A73E8);
  static const Color infoContainer = Color(0xFFE8F0FE);
  static const Color infoLight = Color(0xFFE8F0FE);
  static const Color infoText = Color(0xFF174EA6);
  static const Color infoBorder = Color(0xFFD2E3FC);
}
