import 'package:material_ui/material_ui.dart';

import '../theme/app_tokens.dart';

/// A label and its value. Long values wrap, and the two stack on a narrow row or with large text, so a
/// detail list never overflows on a small phone. Read by screen readers as one item ("label, value").
class AppDetailRow extends StatelessWidget {
  final String label;
  final String value;

  const AppDetailRow({super.key, required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final labelStyle = theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final valueStyle = theme.textTheme.bodyMedium?.copyWith(
      color: theme.colorScheme.onSurface,
      fontWeight: FontWeight.w600,
    );
    return MergeSemantics(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final largeText = MediaQuery.textScalerOf(context).scale(1) > 1.3;
            if (constraints.maxWidth < 300 || largeText) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label, style: labelStyle),
                  const SizedBox(height: AppSpacing.xxs / 2),
                  Text(value, style: valueStyle),
                ],
              );
            }
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(flex: 4, child: Text(label, style: labelStyle)),
                const SizedBox(width: AppSpacing.sm),
                Expanded(flex: 6, child: Text(value, textAlign: TextAlign.right, style: valueStyle)),
              ],
            );
          },
        ),
      ),
    );
  }
}
