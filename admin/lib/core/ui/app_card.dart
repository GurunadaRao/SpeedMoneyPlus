import 'package:material_ui/material_ui.dart';

import '../theme/app_tokens.dart';

/// Flat outlined card (Material 3): `surfaceContainerLowest`, 1 dp `outlineVariant`, radius 12, no shadow, no
/// hover or scale effect. With [onTap] it ripples and is announced as a button. One card level per section:
/// do not nest cards.
class AppCard extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry? padding;
  final EdgeInsetsGeometry? margin;
  final double? radius;
  final Color? color;
  final VoidCallback? onTap;
  final String? semanticsLabel;
  final bool showBorder;
  final bool showShadow;

  const AppCard({
    super.key,
    required this.child,
    this.padding,
    this.margin,
    this.radius,
    this.color,
    this.onTap,
    this.semanticsLabel,
    this.showBorder = true,
    this.showShadow = false,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final r = radius ?? AppRadius.card;

    Widget content = Padding(
      padding: padding ?? const EdgeInsets.all(AppSpacing.md),
      child: child,
    );
    if (onTap != null) content = InkWell(onTap: onTap, child: content);

    Widget card = Container(
      decoration: BoxDecoration(
        color: color ?? cs.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(r),
        border: showBorder ? Border.all(color: cs.outlineVariant.withValues(alpha: 0.7)) : null,
        boxShadow: showShadow
            ? [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.04),
                  blurRadius: 10,
                  offset: const Offset(0, 4),
                ),
              ]
            : null,
      ),
      child: Material(
        color: Colors.transparent,
        clipBehavior: Clip.antiAlias,
        borderRadius: BorderRadius.circular(r),
        child: content,
      ),
    );
    if (margin != null) card = Padding(padding: margin!, child: card);

    if (onTap != null) {
      return Semantics(button: true, label: semanticsLabel, child: card);
    }
    if (semanticsLabel != null) {
      return Semantics(label: semanticsLabel, child: card);
    }
    return card;
  }
}

/// A card with a titled header and a divider. Prefer `AppSection` (no card) for page sections; this stays for
/// screens that already use it.
class AppSectionCard extends StatelessWidget {
  final String title;
  final String? subtitle;
  final IconData? icon;
  final Widget child;
  final Widget? trailing;

  const AppSectionCard({
    super.key,
    required this.title,
    this.subtitle,
    this.icon,
    required this.child,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              if (icon != null) ...[
                Icon(icon, size: AppIconSize.lg, color: cs.primary),
                const SizedBox(width: AppSpacing.sm),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: theme.textTheme.titleMedium),
                    if (subtitle != null) ...[
                      const SizedBox(height: AppSpacing.xxs),
                      Text(
                        subtitle!,
                        style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                      ),
                    ],
                  ],
                ),
              ),
              ?trailing,
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          const Divider(),
          const SizedBox(height: AppSpacing.sm),
          child,
        ],
      ),
    );
  }
}

/// The one panel used on detail pages: an [AppCard] with an optional title row (icon, title, trailing) over a
/// divider, then [child]. Own Material layer so list rows inside keep their tap ripple. [margin] defaults to a
/// 12 dp gap below so panels stack without `SizedBox`es.
class AppPanel extends StatelessWidget {
  final String? title;
  final IconData? icon;
  final Widget? trailing;
  final Widget child;
  final EdgeInsetsGeometry margin;
  final Color? color;

  const AppPanel({
    super.key,
    this.title,
    this.icon,
    this.trailing,
    required this.child,
    this.margin = const EdgeInsets.only(bottom: AppSpacing.sm),
    this.color,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: margin,
      child: AppCard(
        color: color,
        child: Material(
          type: MaterialType.transparency,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (title != null) ...[
                Row(children: [
                  if (icon != null) ...[
                    Icon(icon, size: AppIconSize.md, color: theme.colorScheme.primary),
                    const SizedBox(width: AppSpacing.xs),
                  ],
                  Expanded(child: Text(title!, style: theme.textTheme.titleMedium)),
                  if (trailing != null) ...[const SizedBox(width: AppSpacing.xs), Flexible(child: trailing!)],
                ]),
                const SizedBox(height: AppSpacing.xs),
                const Divider(),
                const SizedBox(height: AppSpacing.xs),
              ],
              child,
            ],
          ),
        ),
      ),
    );
  }
}

/// A small headline figure: caps label, value (scales down rather than overflow), optional caption. Pass
/// [onTap] to make it a tappable tile; [valueColor] tints the figure.
class AppStatTile extends StatelessWidget {
  final String label;
  final String value;
  final String? caption;
  final IconData? icon;
  final Color? valueColor;
  final VoidCallback? onTap;

  const AppStatTile({super.key, required this.label, required this.value, this.caption, this.icon, this.valueColor, this.onTap});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    return Semantics(
      container: true,
      label: [label, value, ?caption].join(', '),
      excludeSemantics: true,
      child: AppCard(
        onTap: onTap,
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: AppSpacing.sm),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Row(children: [
              if (icon != null) ...[Icon(icon, size: AppIconSize.sm, color: muted), const SizedBox(width: AppSpacing.xxs)],
              Expanded(
                child: Text(label.toUpperCase(),
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.labelSmall?.copyWith(color: muted, letterSpacing: 0.6)),
              ),
            ]),
            const SizedBox(height: AppSpacing.xxs),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(value, style: theme.textTheme.titleLarge?.copyWith(color: valueColor)),
            ),
            if (caption != null) ...[
              const SizedBox(height: 2),
              Text(caption!, maxLines: 2, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall?.copyWith(color: muted)),
            ],
          ],
        ),
      ),
    );
  }
}
