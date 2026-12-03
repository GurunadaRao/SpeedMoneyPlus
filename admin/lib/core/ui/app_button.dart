import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../theme/app_tokens.dart';

/// `primary` filled, `secondary` outlined, `tonal` filled-tonal, `ghost` text, `danger` filled error,
/// `dangerOutlined` outlined in the error colour (a reversible-looking destructive choice such as Reject).
/// `accent` is retired and renders as `primary`.
enum AppButtonVariant { primary, secondary, tonal, ghost, danger, dangerOutlined, accent }

enum AppButtonSize { sm, md, lg }

/// The project's button API over the Material 3 buttons (`FilledButton`, `OutlinedButton`, `TextButton`).
/// Look, shape (stadium), minimum size and disabled colours come from the theme; this widget adds the project
/// behaviour: a loading state that keeps the button's width, a light haptic tap, and wrapping labels.
class AppButton extends StatelessWidget {
  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final IconData? trailingIcon;
  final AppButtonVariant variant;
  final AppButtonSize size;
  final bool isLoading;
  final bool expanded;
  final String? semanticsLabel;

  const AppButton({
    super.key,
    required this.label,
    this.onPressed,
    this.icon,
    this.trailingIcon,
    this.variant = AppButtonVariant.primary,
    this.size = AppButtonSize.md,
    this.isLoading = false,
    this.expanded = false,
    this.semanticsLabel,
  });

  const AppButton.primary({
    super.key,
    required this.label,
    this.onPressed,
    this.icon,
    this.trailingIcon,
    this.size = AppButtonSize.md,
    this.isLoading = false,
    this.expanded = false,
    this.semanticsLabel,
  }) : variant = AppButtonVariant.primary;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final disabled = onPressed == null;
    final blocked = disabled || isLoading;

    final Color fg = switch (variant) {
      AppButtonVariant.primary || AppButtonVariant.accent => cs.onPrimary,
      AppButtonVariant.danger => cs.onError,
      AppButtonVariant.tonal => cs.onSecondaryContainer,
      AppButtonVariant.secondary || AppButtonVariant.ghost => cs.primary,
      AppButtonVariant.dangerOutlined => cs.error,
    };

    final Size minSize = switch (size) {
      AppButtonSize.sm => const Size(48, 44),
      AppButtonSize.md => const Size(64, AppSizes.touch),
      AppButtonSize.lg => const Size(64, AppSizes.buttonCta),
    };
    final double iconSize = size == AppButtonSize.sm ? AppIconSize.sm : AppIconSize.md;

    final content = Row(
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        if (icon != null) ...[
          Icon(icon, size: iconSize),
          const SizedBox(width: AppSpacing.xs),
        ],
        Flexible(
          child: Text(
            label,
            textAlign: TextAlign.center,
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        if (trailingIcon != null) ...[
          const SizedBox(width: AppSpacing.xs),
          Icon(trailingIcon, size: iconSize),
        ],
      ],
    );

    // While loading the label is hidden but keeps its space, so the button does not change width.
    final child = isLoading
        ? Stack(
            alignment: Alignment.center,
            children: [
              Visibility(
                visible: false,
                maintainSize: true,
                maintainAnimation: true,
                maintainState: true,
                child: content,
              ),
              SizedBox(
                width: AppIconSize.md,
                height: AppIconSize.md,
                child: CircularProgressIndicator(strokeWidth: 2, color: fg),
              ),
            ],
          )
        : content;

    final VoidCallback? callback = disabled
        ? null
        : () {
            if (isLoading) return;
            HapticFeedback.lightImpact();
            onPressed!.call();
          };

    final sizeStyle = ButtonStyle(minimumSize: WidgetStatePropertyAll(minSize));

    final Widget button = switch (variant) {
      AppButtonVariant.primary || AppButtonVariant.accent =>
        FilledButton(onPressed: callback, style: sizeStyle, child: child),
      AppButtonVariant.tonal => FilledButton.tonal(onPressed: callback, style: sizeStyle, child: child),
      AppButtonVariant.secondary => OutlinedButton(onPressed: callback, style: sizeStyle, child: child),
      AppButtonVariant.dangerOutlined => OutlinedButton(
          onPressed: callback,
          style: sizeStyle.copyWith(
            foregroundColor: WidgetStateProperty.resolveWith(
                (states) => states.contains(WidgetState.disabled) ? cs.onSurface.withValues(alpha: 0.38) : cs.error),
            side: WidgetStateProperty.resolveWith((states) =>
                BorderSide(color: states.contains(WidgetState.disabled) ? cs.onSurface.withValues(alpha: 0.12) : cs.error)),
          ),
          child: child,
        ),
      AppButtonVariant.ghost => TextButton(onPressed: callback, style: sizeStyle, child: child),
      AppButtonVariant.danger => FilledButton(
          onPressed: callback,
          style: sizeStyle.copyWith(
            backgroundColor: WidgetStateProperty.resolveWith((states) =>
                states.contains(WidgetState.disabled) ? cs.onSurface.withValues(alpha: 0.12) : cs.error),
            foregroundColor: WidgetStateProperty.resolveWith((states) =>
                states.contains(WidgetState.disabled) ? cs.onSurface.withValues(alpha: 0.38) : cs.onError),
          ),
          child: child,
        ),
    };

    Widget result = semanticsLabel == null
        ? button
        : Semantics(
            button: true,
            enabled: !blocked,
            label: semanticsLabel,
            excludeSemantics: true,
            child: button,
          );
    if (expanded) result = SizedBox(width: double.infinity, child: result);
    return result;
  }
}
