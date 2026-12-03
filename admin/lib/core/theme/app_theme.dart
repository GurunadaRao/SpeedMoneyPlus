import 'package:material_ui/material_ui.dart';

import 'app_color_scheme.dart';
import 'app_component_themes.dart';
import 'app_semantic_colors.dart';
import 'app_text_theme.dart';

/// Central Material 3 theme (docs/design-system). Tokens live in `app_color_scheme.dart`,
/// `app_semantic_colors.dart`, `app_text_theme.dart`, `app_tokens.dart`; component looks in
/// `app_component_themes.dart`. This file only assembles them.
class AppTheme {
  AppTheme._();

  /// Kept so existing references keep working.
  static final ThemeData lightTheme = light();

  static ThemeData light() => _build(lightScheme, AppSemanticColors.light);

  static ThemeData dark() => _build(darkScheme, AppSemanticColors.dark);

  static ThemeData _build(ColorScheme s, AppSemanticColors semantic) {
    final text = buildTextTheme(s);
    return ThemeData(
      useMaterial3: true,
      brightness: s.brightness,
      colorScheme: s,
      fontFamily: AppFont.family,
      textTheme: text,
      scaffoldBackgroundColor: s.surface,
      canvasColor: s.surface,
      visualDensity: VisualDensity.standard,
      materialTapTargetSize: MaterialTapTargetSize.padded,
      applyElevationOverlayColor: false,
      iconTheme: IconThemeData(color: s.onSurfaceVariant, size: 24),
      extensions: <ThemeExtension<dynamic>>[semantic, AppTextExtras.from(s)],
      appBarTheme: AppComponentThemes.appBar(s, text),
      filledButtonTheme: AppComponentThemes.filledButton(s, text),
      elevatedButtonTheme: AppComponentThemes.elevatedButton(s, text),
      outlinedButtonTheme: AppComponentThemes.outlinedButton(s, text),
      textButtonTheme: AppComponentThemes.textButton(s, text),
      iconButtonTheme: AppComponentThemes.iconButton(s),
      segmentedButtonTheme: AppComponentThemes.segmentedButton(s, text),
      inputDecorationTheme: AppComponentThemes.inputDecoration(s, text),
      dropdownMenuTheme: AppComponentThemes.dropdownMenu(s, text),
      popupMenuTheme: AppComponentThemes.popupMenu(s, text),
      cardTheme: AppComponentThemes.card(s),
      listTileTheme: AppComponentThemes.listTile(s, text),
      expansionTileTheme: AppComponentThemes.expansionTile(s),
      dividerTheme: AppComponentThemes.divider(s),
      chipTheme: AppComponentThemes.chip(s, text),
      dialogTheme: AppComponentThemes.dialog(s, text),
      bottomSheetTheme: AppComponentThemes.bottomSheet(s),
      snackBarTheme: AppComponentThemes.snackBar(s, text),
      tooltipTheme: AppComponentThemes.tooltip(s, text),
      badgeTheme: AppComponentThemes.badge(s, text),
      progressIndicatorTheme: AppComponentThemes.progress(s),
      navigationBarTheme: AppComponentThemes.navigationBar(s, text),
      navigationRailTheme: AppComponentThemes.navigationRail(s, text),
      tabBarTheme: AppComponentThemes.tabBar(s, text),
      switchTheme: AppComponentThemes.switchTheme(s),
      checkboxTheme: AppComponentThemes.checkbox(s),
      radioTheme: AppComponentThemes.radio(s),
      sliderTheme: AppComponentThemes.slider(s, text),
      textSelectionTheme: AppComponentThemes.textSelection(s),
      scrollbarTheme: AppComponentThemes.scrollbar(s),
      dataTableTheme: DataTableThemeData(
        headingRowColor: WidgetStatePropertyAll(s.surfaceContainerLow),
        headingTextStyle: text.labelLarge?.copyWith(fontWeight: FontWeight.w600, color: s.onSurfaceVariant),
        dataTextStyle: text.bodyMedium?.copyWith(color: s.onSurface),
        dividerThickness: 1,
        horizontalMargin: 16,
        columnSpacing: 24,
        dataRowMinHeight: 52,
        dataRowMaxHeight: 72,
      ),
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.android: PredictiveBackPageTransitionsBuilder(),
        },
      ),
    );
  }
}
