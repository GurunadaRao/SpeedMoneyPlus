import 'package:material_ui/material_ui.dart';

/// Colour tokens of the SpeedMoney admin console (ported from the original admin app: emerald brand, navy text,
/// cool-grey surfaces). Contrast-checked pairs: white on [primary] 5.5:1, [textMuted] on white 4.8:1.
abstract final class AdminColors {
  static const Color primary = Color(0xFF00785A);
  static const Color primaryDark = Color(0xFF0B2545); // navy, used for titles
  static const Color primaryContainer = Color(0xFFCDF5E4);
  static const Color primarySubtle = Color(0xFFCDF5E4);

  static const Color warningContainer = Color(0xFFFFE7BF);
  static const Color warningText = Color(0xFF3A2100);
  static const Color dangerContainer = Color(0xFFFFDAD6);
  static const Color dangerText = Color(0xFFBA1A1A);
  static const Color error = Color(0xFFBA1A1A);
  static const Color infoContainer = Color(0xFFDCE5F2);
  static const Color infoText = Color(0xFF0B2545);
  static const Color successContainer = Color(0xFFCDF5E4);
  static const Color successText = Color(0xFF00301F);

  static const Color background = Color(0xFFF8FAFC);
  static const Color surfaceContainerLow = Color(0xFFF1F5F9);
  static const Color surfaceContainer = Color(0xFFEAEFF5);
  static const Color border = Color(0xFFCBD5E1);

  static const Color textPrimary = Color(0xFF0B2545);
  static const Color textSecondary = Color(0xFF475569);
  static const Color textMuted = Color(0xFF64748B);

  static const double radiusM = 20;
  static const double radiusPill = 100;
}
