import 'package:material_ui/material_ui.dart';

import '../theme/app_tokens.dart';
import 'app_button.dart';

/// Sticky primary action for step and form screens. Use as `Scaffold.bottomNavigationBar`: the content scrolls
/// above it and the bar respects the system navigation inset. One filled button, an optional text button and an
/// optional one-line caption such as "2 of 4 documents uploaded".
class AppBottomActionBar extends StatelessWidget {
  final String primaryLabel;
  final VoidCallback? onPrimary;
  final IconData? primaryIcon;
  final bool isLoading;
  final String? secondaryLabel;
  final VoidCallback? onSecondary;
  final String? caption;

  const AppBottomActionBar({
    super.key,
    required this.primaryLabel,
    required this.onPrimary,
    this.primaryIcon,
    this.isLoading = false,
    this.secondaryLabel,
    this.onSecondary,
    this.caption,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: cs.surface,
        border: Border(top: BorderSide(color: cs.outlineVariant)),
      ),
      child: SafeArea(
        top: false,
        child: Center(
          heightFactor: 1,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: AppSizes.contentForm),
            child: Padding(
              padding: const EdgeInsets.all(AppSpacing.md),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (caption != null) ...[
                    Text(
                      caption!,
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                    ),
                    const SizedBox(height: AppSpacing.xs),
                  ],
                  AppButton(
                    label: primaryLabel,
                    icon: primaryIcon,
                    onPressed: onPrimary,
                    isLoading: isLoading,
                    size: AppButtonSize.lg,
                    expanded: true,
                  ),
                  if (secondaryLabel != null) ...[
                    const SizedBox(height: AppSpacing.xxs),
                    AppButton(
                      label: secondaryLabel!,
                      variant: AppButtonVariant.ghost,
                      onPressed: onSecondary,
                      expanded: true,
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
