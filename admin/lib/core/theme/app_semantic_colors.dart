import 'package:material_ui/material_ui.dart';

/// Colour roles Material 3 does not define: success and warning (info is the scheme's tertiary), plus the
/// brand green used only for artwork. Read with `context.appColors`.
@immutable
class AppSemanticColors extends ThemeExtension<AppSemanticColors> {
  final Color success;
  final Color onSuccess;
  final Color successContainer;
  final Color onSuccessContainer;
  final Color warning;
  final Color onWarning;
  final Color warningContainer;
  final Color onWarningContainer;

  /// The brand emerald `#00B074`. Never put text on it (2.8:1 with white); logo and illustrations only.
  final Color brandEmerald;

  const AppSemanticColors({
    required this.success,
    required this.onSuccess,
    required this.successContainer,
    required this.onSuccessContainer,
    required this.warning,
    required this.onWarning,
    required this.warningContainer,
    required this.onWarningContainer,
    required this.brandEmerald,
  });

  static const AppSemanticColors light = AppSemanticColors(
    success: Color(0xFF1B7A3A),
    onSuccess: Color(0xFFFFFFFF),
    successContainer: Color(0xFFD6F1DC),
    onSuccessContainer: Color(0xFF0A3317),
    warning: Color(0xFF8A5100),
    onWarning: Color(0xFFFFFFFF),
    warningContainer: Color(0xFFFFE7BF),
    onWarningContainer: Color(0xFF3A2100),
    brandEmerald: Color(0xFF00B074),
  );

  static const AppSemanticColors dark = AppSemanticColors(
    success: Color(0xFF7FD995),
    onSuccess: Color(0xFF00391A),
    successContainer: Color(0xFF0F5128),
    onSuccessContainer: Color(0xFFC5F0CE),
    warning: Color(0xFFF5BE5E),
    onWarning: Color(0xFF3F2700),
    warningContainer: Color(0xFF5A3A00),
    onWarningContainer: Color(0xFFFFE7BF),
    brandEmerald: Color(0xFF00B074),
  );

  @override
  AppSemanticColors copyWith({
    Color? success,
    Color? onSuccess,
    Color? successContainer,
    Color? onSuccessContainer,
    Color? warning,
    Color? onWarning,
    Color? warningContainer,
    Color? onWarningContainer,
    Color? brandEmerald,
  }) {
    return AppSemanticColors(
      success: success ?? this.success,
      onSuccess: onSuccess ?? this.onSuccess,
      successContainer: successContainer ?? this.successContainer,
      onSuccessContainer: onSuccessContainer ?? this.onSuccessContainer,
      warning: warning ?? this.warning,
      onWarning: onWarning ?? this.onWarning,
      warningContainer: warningContainer ?? this.warningContainer,
      onWarningContainer: onWarningContainer ?? this.onWarningContainer,
      brandEmerald: brandEmerald ?? this.brandEmerald,
    );
  }

  @override
  AppSemanticColors lerp(ThemeExtension<AppSemanticColors>? other, double t) {
    if (other is! AppSemanticColors) return this;
    return AppSemanticColors(
      success: Color.lerp(success, other.success, t)!,
      onSuccess: Color.lerp(onSuccess, other.onSuccess, t)!,
      successContainer: Color.lerp(successContainer, other.successContainer, t)!,
      onSuccessContainer: Color.lerp(onSuccessContainer, other.onSuccessContainer, t)!,
      warning: Color.lerp(warning, other.warning, t)!,
      onWarning: Color.lerp(onWarning, other.onWarning, t)!,
      warningContainer: Color.lerp(warningContainer, other.warningContainer, t)!,
      onWarningContainer: Color.lerp(onWarningContainer, other.onWarningContainer, t)!,
      brandEmerald: Color.lerp(brandEmerald, other.brandEmerald, t)!,
    );
  }
}

extension AppSemanticColorsContext on BuildContext {
  /// Success / warning roles for the current theme. Falls back by brightness when the extension is absent
  /// (for example a bare `MaterialApp` in a test).
  AppSemanticColors get appColors {
    final theme = Theme.of(this);
    return theme.extension<AppSemanticColors>() ??
        (theme.brightness == Brightness.dark ? AppSemanticColors.dark : AppSemanticColors.light);
  }
}
