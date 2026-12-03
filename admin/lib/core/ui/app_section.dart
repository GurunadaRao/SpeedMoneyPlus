import 'package:material_ui/material_ui.dart';

import '../theme/app_text_theme.dart';
import '../theme/app_tokens.dart';

/// A titled group on a page, without a card: `titleMedium` heading, optional trailing action, then the
/// children. Use `AppCard` only when the content needs a visible boundary.
class AppSection extends StatelessWidget {
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final List<Widget> children;

  const AppSection({
    super.key,
    required this.title,
    this.subtitle,
    this.trailing,
    required this.children,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Semantics(header: true, child: Text(title, style: theme.textTheme.titleMedium)),
            ),
            ?trailing,
          ],
        ),
        if (subtitle != null) ...[
          const SizedBox(height: AppSpacing.xxs),
          Text(
            subtitle!,
            style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
        ],
        const SizedBox(height: AppSpacing.sm),
        ...children,
      ],
    );
  }
}

/// The one headline figure of a card or screen (outstanding amount, next EMI): label above, value in the
/// hero amount style (tabular figures), optional caption below.
class AppKeyValue extends StatelessWidget {
  final String label;
  final String value;
  final String? caption;

  const AppKeyValue({super.key, required this.label, required this.value, this.caption});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    return MergeSemantics(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: theme.textTheme.bodyMedium?.copyWith(color: muted)),
          const SizedBox(height: AppSpacing.xxs),
          Text(value, style: context.textExtras.amountHero),
          if (caption != null) ...[
            const SizedBox(height: AppSpacing.xxs),
            Text(caption!, style: theme.textTheme.bodySmall?.copyWith(color: muted)),
          ],
        ],
      ),
    );
  }
}
