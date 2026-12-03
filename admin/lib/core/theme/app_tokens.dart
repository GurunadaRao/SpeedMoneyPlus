import 'package:material_ui/material_ui.dart';

/// Layout and shape tokens for the SpeedMoney design system (docs/design-system/design-tokens.md).
/// Colours live in the [ColorScheme] / `AppSemanticColors`, text in the [TextTheme] / `AppTextExtras`.

/// 4 dp spacing scale.
abstract final class AppSpacing {
  static const double xxs = 4;
  static const double xs = 8;
  static const double sm = 12;
  static const double md = 16;
  static const double lg = 24;
  static const double xl = 32;
  static const double xxl = 48;

  /// Horizontal page margin per window size class (compact 16, medium and expanded 24).
  static double pageMargin(double width) => width < 600 ? md : lg;
}

/// Material 3 shape scale (the stadium shape is [AppRadius.full]).
abstract final class AppRadius {
  static const double xs = 4;
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 28;

  /// Cards and panels (the customer app's 20 dp cards); form fields use [field].
  static const double card = 20;
  static const double field = 16;

  static const BorderRadius cardAll = BorderRadius.all(Radius.circular(card));
  static const BorderRadius fieldAll = BorderRadius.all(Radius.circular(field));
  static const BorderRadius xsAll = BorderRadius.all(Radius.circular(xs));
  static const BorderRadius smAll = BorderRadius.all(Radius.circular(sm));
  static const BorderRadius mdAll = BorderRadius.all(Radius.circular(md));
  static const BorderRadius lgAll = BorderRadius.all(Radius.circular(lg));
  static const BorderRadius xlAll = BorderRadius.all(Radius.circular(xl));
  static const BorderRadius xlTop = BorderRadius.vertical(top: Radius.circular(xl));

  /// Buttons, navigation indicator, segmented buttons, switches.
  static const StadiumBorder full = StadiumBorder();
}

/// Component dimensions.
abstract final class AppSizes {
  /// Minimum touch target.
  static const double touch = 48;

  /// Full-width sticky primary action.
  static const double buttonCta = 56;
  static const double field = 56;
  static const double appBar = 64;
  static const double navBar = 80;
  static const double progressLinear = 4;

  /// Maximum content width for forms and detail pages / for lists and the dashboard.
  static const double contentForm = 640;
  static const double contentList = 840;
}

/// Icon sizes (one family, six sizes at most).
abstract final class AppIconSize {
  static const double sm = 16;
  static const double md = 20;
  static const double lg = 24;
  static const double xl = 32;
  static const double hero = 48;
}

/// Elevation levels used by the app; everything else is 0.
abstract final class AppElevation {
  static const double level0 = 0;
  static const double level1 = 1;
  static const double level2 = 3;
  static const double level3 = 6;
}

/// Material window size classes.
enum WindowSizeClass {
  compact,
  medium,
  expanded;

  static WindowSizeClass fromWidth(double width) {
    if (width < 600) return WindowSizeClass.compact;
    if (width < 840) return WindowSizeClass.medium;
    return WindowSizeClass.expanded;
  }

  static WindowSizeClass of(BuildContext context) =>
      fromWidth(MediaQuery.sizeOf(context).width);
}
