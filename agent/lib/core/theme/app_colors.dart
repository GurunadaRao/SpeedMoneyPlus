import 'package:material_ui/material_ui.dart';

/// Design tokens shared by every screen. Values come from the source UI; tokens the
/// source referenced but never defined (secondary*, radii) are marked as assumptions.
abstract final class AppColors {
  static const Color primary = Color(0xFF00B074);
  static const Color onPrimary = Color(0xFFFFFFFF);
  static const Color primarySubtle = Color(0xFFE6F8F2);
  static const Color primaryContainer = Color(0xFFCDF5E4);
  static const Color primaryDark = Color(0xFF0B2545);

  static const Color background = Color(0xFFF8FAFC);
  static const Color surface = Color(0xFFFFFFFF);
  static const Color surfaceContainerLow = Color(0xFFF1F5F9);
  static const Color border = Color(0xFFCBD5E1);
  static const Color error = Color(0xFFBA1A1A);
  static const Color danger = error;

  static const Color textPrimary = Color(0xFF0B2545);
  static const Color textSecondary = Color(0xFF475569);
  static const Color textMuted = Color(0xFF64748B);

  // Assumed: the source used these without defining them.
  static const Color secondary = Color(0xFF0B2545);
  static const Color secondarySubtle = Color(0xFFE8EDF4);

  static const double radiusXS = 12;
  static const double radiusS = 12;
  static const double radiusM = 20;
  static const double radiusL = 20;
  static const double radiusPill = 30;
}
