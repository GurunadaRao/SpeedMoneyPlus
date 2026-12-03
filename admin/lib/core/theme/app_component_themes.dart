import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'app_tokens.dart';

/// Material 3 component themes for SpeedMoney, derived from a [ColorScheme] and [TextTheme] so the light and
/// dark themes stay in step (docs/design-system/component-library.md). Screens never restyle these widgets;
/// they use the Material widget (or its `App*` wrapper) and get this look.
abstract final class AppComponentThemes {
  /// Surface for dialogs, sheets and menus: white on light, the "high" container on dark so overlays stay
  /// lighter than the page in both themes.
  static Color overlaySurface(ColorScheme s) =>
      s.brightness == Brightness.light ? s.surfaceContainerLowest : s.surfaceContainerHigh;

  static Color _disabledContent(ColorScheme s) => s.onSurface.withValues(alpha: 0.38);
  static Color _disabledContainer(ColorScheme s) => s.onSurface.withValues(alpha: 0.12);

  static AppBarTheme appBar(ColorScheme s, TextTheme t) => AppBarTheme(
        backgroundColor: s.surface,
        foregroundColor: s.onSurface,
        surfaceTintColor: Colors.transparent,
        elevation: AppElevation.level0,
        scrolledUnderElevation: AppElevation.level1,
        shadowColor: Colors.transparent,
        centerTitle: false,
        toolbarHeight: AppSizes.appBar,
        titleTextStyle: t.titleLarge,
        iconTheme: IconThemeData(color: s.onSurface, size: AppIconSize.lg),
        actionsIconTheme: IconThemeData(color: s.onSurfaceVariant, size: AppIconSize.lg),
        systemOverlayStyle: s.brightness == Brightness.light
            ? SystemUiOverlayStyle.dark.copyWith(statusBarColor: Colors.transparent)
            : SystemUiOverlayStyle.light.copyWith(statusBarColor: Colors.transparent),
      );

  // ── Buttons ───────────────────────────────────────────────────────────────
  static ButtonStyle _buttonBase(ColorScheme s, TextTheme t) => ButtonStyle(
        minimumSize: const WidgetStatePropertyAll(Size(64, AppSizes.touch)),
        padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: AppSpacing.lg, vertical: AppSpacing.sm)),
        shape: const WidgetStatePropertyAll(AppRadius.full),
        textStyle: WidgetStatePropertyAll(t.labelLarge),
        iconSize: const WidgetStatePropertyAll(AppIconSize.md),
        elevation: const WidgetStatePropertyAll(0),
        shadowColor: const WidgetStatePropertyAll(Colors.transparent),
        surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
      );

  /// Colours are left to Material 3's defaults (primary / onPrimary, and secondaryContainer for `.tonal`),
  /// which already resolve to this scheme's roles.
  static FilledButtonThemeData filledButton(ColorScheme s, TextTheme t) =>
      FilledButtonThemeData(style: _buttonBase(s, t));

  /// Unmigrated screens still use `ElevatedButton`; it renders exactly like the filled primary button.
  static ElevatedButtonThemeData elevatedButton(ColorScheme s, TextTheme t) => ElevatedButtonThemeData(
        style: _buttonBase(s, t).copyWith(
          backgroundColor: WidgetStateProperty.resolveWith(
              (states) => states.contains(WidgetState.disabled) ? _disabledContainer(s) : s.primary),
          foregroundColor: WidgetStateProperty.resolveWith(
              (states) => states.contains(WidgetState.disabled) ? _disabledContent(s) : s.onPrimary),
        ),
      );

  static OutlinedButtonThemeData outlinedButton(ColorScheme s, TextTheme t) => OutlinedButtonThemeData(
        style: _buttonBase(s, t).copyWith(
          foregroundColor: WidgetStateProperty.resolveWith(
              (states) => states.contains(WidgetState.disabled) ? _disabledContent(s) : s.primary),
          side: WidgetStateProperty.resolveWith((states) => BorderSide(
              color: states.contains(WidgetState.disabled) ? _disabledContainer(s) : s.outline)),
        ),
      );

  static TextButtonThemeData textButton(ColorScheme s, TextTheme t) => TextButtonThemeData(
        style: _buttonBase(s, t).copyWith(
          padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: AppSpacing.sm)),
          foregroundColor: WidgetStateProperty.resolveWith(
              (states) => states.contains(WidgetState.disabled) ? _disabledContent(s) : s.primary),
        ),
      );

  static IconButtonThemeData iconButton(ColorScheme s) => IconButtonThemeData(
        style: ButtonStyle(
          minimumSize: const WidgetStatePropertyAll(Size(AppSizes.touch, AppSizes.touch)),
          iconSize: const WidgetStatePropertyAll(AppIconSize.lg),
          foregroundColor: WidgetStateProperty.resolveWith(
              (states) => states.contains(WidgetState.disabled) ? _disabledContent(s) : s.onSurfaceVariant),
        ),
      );

  static SegmentedButtonThemeData segmentedButton(ColorScheme s, TextTheme t) => SegmentedButtonThemeData(
        style: ButtonStyle(
          minimumSize: const WidgetStatePropertyAll(Size(48, AppSizes.touch)),
          textStyle: WidgetStatePropertyAll(t.labelLarge),
          shape: const WidgetStatePropertyAll(AppRadius.full),
          side: WidgetStatePropertyAll(BorderSide(color: s.outline)),
          backgroundColor: WidgetStateProperty.resolveWith(
              (states) => states.contains(WidgetState.selected) ? s.secondaryContainer : Colors.transparent),
          foregroundColor: WidgetStateProperty.resolveWith((states) =>
              states.contains(WidgetState.selected) ? s.onSecondaryContainer : s.onSurface),
        ),
      );

  // ── Inputs ────────────────────────────────────────────────────────────────
  static OutlineInputBorder _border(Color color, double width) => OutlineInputBorder(
        borderRadius: AppRadius.fieldAll,
        borderSide: BorderSide(color: color, width: width),
      );

  static InputDecorationTheme inputDecoration(ColorScheme s, TextTheme t) => InputDecorationTheme(
        filled: true,
        fillColor: s.surfaceContainerLowest,
        isDense: false,
        contentPadding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: AppSpacing.md),
        constraints: const BoxConstraints(minHeight: AppSizes.field),
        border: _border(s.outline, 1),
        enabledBorder: _border(s.outline, 1),
        focusedBorder: _border(s.primary, 2),
        errorBorder: _border(s.error, 2),
        focusedErrorBorder: _border(s.error, 2),
        disabledBorder: _border(_disabledContainer(s), 1),
        labelStyle: t.bodyLarge?.copyWith(color: s.onSurfaceVariant),
        floatingLabelStyle: t.bodySmall?.copyWith(color: s.onSurfaceVariant),
        hintStyle: t.bodyLarge?.copyWith(color: s.onSurfaceVariant),
        helperStyle: t.bodySmall?.copyWith(color: s.onSurfaceVariant),
        helperMaxLines: 2,
        errorStyle: t.bodySmall?.copyWith(color: s.error),
        errorMaxLines: 2,
        prefixIconColor: s.onSurfaceVariant,
        suffixIconColor: s.onSurfaceVariant,
        counterStyle: t.bodySmall?.copyWith(color: s.onSurfaceVariant),
      );

  static DropdownMenuThemeData dropdownMenu(ColorScheme s, TextTheme t) => DropdownMenuThemeData(
        textStyle: t.bodyLarge,
        inputDecorationTheme: inputDecoration(s, t),
        menuStyle: MenuStyle(
          backgroundColor: WidgetStatePropertyAll(overlaySurface(s)),
          surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
          shape: const WidgetStatePropertyAll(RoundedRectangleBorder(borderRadius: AppRadius.mdAll)),
          elevation: const WidgetStatePropertyAll(AppElevation.level2),
        ),
      );

  static PopupMenuThemeData popupMenu(ColorScheme s, TextTheme t) => PopupMenuThemeData(
        color: overlaySurface(s),
        surfaceTintColor: Colors.transparent,
        elevation: AppElevation.level2,
        shape: const RoundedRectangleBorder(borderRadius: AppRadius.mdAll),
        textStyle: t.bodyLarge,
      );

  // ── Containers ────────────────────────────────────────────────────────────
  static CardThemeData card(ColorScheme s) => CardThemeData(
        color: s.surfaceContainerLowest,
        elevation: AppElevation.level0,
        shadowColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        margin: EdgeInsets.zero,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: AppRadius.cardAll,
          side: BorderSide(color: s.outlineVariant.withValues(alpha: 0.7)),
        ),
      );

  static ListTileThemeData listTile(ColorScheme s, TextTheme t) => ListTileThemeData(
        contentPadding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
        minVerticalPadding: AppSpacing.sm,
        iconColor: s.onSurfaceVariant,
        textColor: s.onSurface,
        titleTextStyle: t.bodyLarge,
        subtitleTextStyle: t.bodyMedium?.copyWith(color: s.onSurfaceVariant),
        leadingAndTrailingTextStyle: t.labelLarge?.copyWith(color: s.onSurfaceVariant),
      );

  static ExpansionTileThemeData expansionTile(ColorScheme s) => ExpansionTileThemeData(
        backgroundColor: Colors.transparent,
        collapsedBackgroundColor: Colors.transparent,
        iconColor: s.onSurfaceVariant,
        collapsedIconColor: s.onSurfaceVariant,
        textColor: s.onSurface,
        collapsedTextColor: s.onSurface,
        tilePadding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
        shape: const Border(),
        collapsedShape: const Border(),
      );

  static DividerThemeData divider(ColorScheme s) =>
      DividerThemeData(color: s.outlineVariant, thickness: 1, space: 1);

  static ChipThemeData chip(ColorScheme s, TextTheme t) => ChipThemeData(
        backgroundColor: Colors.transparent,
        selectedColor: s.secondaryContainer,
        disabledColor: _disabledContainer(s),
        side: BorderSide(color: s.outline),
        shape: const StadiumBorder(),
        labelStyle: t.labelLarge?.copyWith(color: s.onSurfaceVariant),
        secondaryLabelStyle: t.labelLarge?.copyWith(color: s.onSecondaryContainer),
        checkmarkColor: s.onSecondaryContainer,
        iconTheme: IconThemeData(color: s.onSurfaceVariant, size: AppIconSize.md),
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xxs, vertical: AppSpacing.xs),
        showCheckmark: true,
      );

  // ── Overlays and feedback ─────────────────────────────────────────────────
  static DialogThemeData dialog(ColorScheme s, TextTheme t) => DialogThemeData(
        backgroundColor: overlaySurface(s),
        surfaceTintColor: Colors.transparent,
        elevation: AppElevation.level3,
        shape: const RoundedRectangleBorder(borderRadius: AppRadius.xlAll),
        titleTextStyle: t.headlineSmall,
        contentTextStyle: t.bodyMedium?.copyWith(color: s.onSurfaceVariant),
        iconColor: s.secondary,
        actionsPadding: const EdgeInsets.fromLTRB(AppSpacing.lg, 0, AppSpacing.lg, AppSpacing.lg),
      );

  static BottomSheetThemeData bottomSheet(ColorScheme s) => BottomSheetThemeData(
        backgroundColor: overlaySurface(s),
        surfaceTintColor: Colors.transparent,
        modalBackgroundColor: overlaySurface(s),
        elevation: AppElevation.level1,
        modalElevation: AppElevation.level3,
        shape: const RoundedRectangleBorder(borderRadius: AppRadius.xlTop),
        showDragHandle: true,
        dragHandleColor: s.onSurfaceVariant.withValues(alpha: 0.4),
        dragHandleSize: const Size(32, 4),
        clipBehavior: Clip.antiAlias,
        constraints: const BoxConstraints(maxWidth: AppSizes.contentForm),
      );

  static SnackBarThemeData snackBar(ColorScheme s, TextTheme t) => SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: s.inverseSurface,
        contentTextStyle: t.bodyMedium?.copyWith(color: s.onInverseSurface),
        actionTextColor: s.inversePrimary,
        disabledActionTextColor: s.onInverseSurface.withValues(alpha: 0.38),
        elevation: AppElevation.level2,
        shape: const RoundedRectangleBorder(borderRadius: AppRadius.mdAll),
        insetPadding: const EdgeInsets.all(AppSpacing.md),
        closeIconColor: s.onInverseSurface,
      );

  static TooltipThemeData tooltip(ColorScheme s, TextTheme t) => TooltipThemeData(
        decoration: BoxDecoration(color: s.inverseSurface, borderRadius: AppRadius.xsAll),
        textStyle: t.bodySmall?.copyWith(color: s.onInverseSurface),
        waitDuration: const Duration(milliseconds: 500),
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm, vertical: AppSpacing.xs),
      );

  static BadgeThemeData badge(ColorScheme s, TextTheme t) => BadgeThemeData(
        backgroundColor: s.error,
        textColor: s.onError,
        smallSize: 8,
        largeSize: 16,
        textStyle: t.labelSmall,
      );

  static ProgressIndicatorThemeData progress(ColorScheme s) => ProgressIndicatorThemeData(
        color: s.primary,
        linearTrackColor: s.surfaceContainerHighest,
        circularTrackColor: Colors.transparent,
        linearMinHeight: AppSizes.progressLinear,
      );

  // ── Navigation ────────────────────────────────────────────────────────────
  static NavigationBarThemeData navigationBar(ColorScheme s, TextTheme t) => NavigationBarThemeData(
        height: AppSizes.navBar,
        backgroundColor: s.surfaceContainer,
        surfaceTintColor: Colors.transparent,
        shadowColor: Colors.transparent,
        elevation: AppElevation.level0,
        indicatorColor: s.primaryContainer,
        indicatorShape: AppRadius.full,
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
        iconTheme: WidgetStateProperty.resolveWith((states) => IconThemeData(
              size: AppIconSize.lg,
              color: states.contains(WidgetState.selected) ? s.onPrimaryContainer : s.onSurfaceVariant,
            )),
        labelTextStyle: WidgetStateProperty.resolveWith((states) => t.labelMedium?.copyWith(
              color: states.contains(WidgetState.selected) ? s.onSurface : s.onSurfaceVariant,
            )),
      );

  static NavigationRailThemeData navigationRail(ColorScheme s, TextTheme t) => NavigationRailThemeData(
        backgroundColor: s.surface,
        indicatorColor: s.primaryContainer,
        labelType: NavigationRailLabelType.all,
        selectedIconTheme: IconThemeData(size: AppIconSize.lg, color: s.onPrimaryContainer),
        unselectedIconTheme: IconThemeData(size: AppIconSize.lg, color: s.onSurfaceVariant),
        selectedLabelTextStyle: t.labelMedium?.copyWith(color: s.onSurface),
        unselectedLabelTextStyle: t.labelMedium?.copyWith(color: s.onSurfaceVariant),
      );

  static TabBarThemeData tabBar(ColorScheme s, TextTheme t) => TabBarThemeData(
        labelColor: s.primary,
        unselectedLabelColor: s.onSurfaceVariant,
        labelStyle: t.titleSmall,
        unselectedLabelStyle: t.titleSmall,
        indicatorColor: s.primary,
        indicatorSize: TabBarIndicatorSize.label,
        dividerColor: s.outlineVariant,
        overlayColor: WidgetStatePropertyAll(s.primary.withValues(alpha: 0.08)),
      );

  // ── Selection controls ────────────────────────────────────────────────────
  static SwitchThemeData switchTheme(ColorScheme s) => SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.disabled)) return s.onSurface.withValues(alpha: 0.38);
          return states.contains(WidgetState.selected) ? s.onPrimary : s.outline;
        }),
        trackColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.disabled)) return _disabledContainer(s);
          return states.contains(WidgetState.selected) ? s.primary : s.surfaceContainerHighest;
        }),
        trackOutlineColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.selected) ? Colors.transparent : s.outline),
      );

  static CheckboxThemeData checkbox(ColorScheme s) => CheckboxThemeData(
        fillColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.disabled)) return _disabledContainer(s);
          return states.contains(WidgetState.selected) ? s.primary : Colors.transparent;
        }),
        checkColor: WidgetStatePropertyAll(s.onPrimary),
        side: WidgetStateBorderSide.resolveWith((states) => BorderSide(
            width: 2, color: states.contains(WidgetState.selected) ? s.primary : s.outline)),
      );

  static RadioThemeData radio(ColorScheme s) => RadioThemeData(
        fillColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.selected) ? s.primary : s.outline),
      );

  static SliderThemeData slider(ColorScheme s, TextTheme t) => SliderThemeData(
        activeTrackColor: s.primary,
        inactiveTrackColor: s.surfaceContainerHighest,
        thumbColor: s.primary,
        overlayColor: s.primary.withValues(alpha: 0.12),
        trackHeight: 6,
        valueIndicatorColor: s.inverseSurface,
        valueIndicatorTextStyle: t.labelMedium?.copyWith(color: s.onInverseSurface),
      );

  static TextSelectionThemeData textSelection(ColorScheme s) => TextSelectionThemeData(
        cursorColor: s.primary,
        selectionColor: s.primary.withValues(alpha: 0.3),
        selectionHandleColor: s.primary,
      );

  static ScrollbarThemeData scrollbar(ColorScheme s) => ScrollbarThemeData(
        thumbColor: WidgetStatePropertyAll(s.outline.withValues(alpha: 0.7)),
        radius: const Radius.circular(AppSpacing.xs),
        thickness: const WidgetStatePropertyAll(6),
        minThumbLength: AppSizes.touch,
      );
}
