import 'package:material_ui/material_ui.dart';

import '../theme/app_tokens.dart';
import 'app_button.dart';

/// Decision or irreversible-action dialog (sign out, remove a document, cancel a payment, discard changes).
/// Returns true only if the user confirmed. State the consequence in [message]. Not for success or info
/// messages (use `AppToast`) and not for forms (use a page or `showAppSheet`).
Future<bool> showAppConfirmDialog(
  BuildContext context, {
  required String title,
  required String message,
  String confirmLabel = 'Confirm',
  String cancelLabel = 'Cancel',
  bool destructive = false,
  IconData? icon,
}) async {
  final result = await showDialog<bool>(
    context: context,
    useRootNavigator: true,
    builder: (ctx) {
      final cs = Theme.of(ctx).colorScheme;
      return AlertDialog(
        icon: icon == null ? null : Icon(icon, color: destructive ? cs.error : null),
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            style: TextButton.styleFrom(foregroundColor: cs.onSurfaceVariant),
            child: Text(cancelLabel),
          ),
          destructive
              ? TextButton(
                  onPressed: () => Navigator.of(ctx).pop(true),
                  style: TextButton.styleFrom(foregroundColor: cs.error),
                  child: Text(confirmLabel),
                )
              : FilledButton(
                  onPressed: () => Navigator.of(ctx).pop(true),
                  child: Text(confirmLabel),
                ),
        ],
      );
    },
  );
  return result ?? false;
}

/// Modal bottom sheet with the app's rules: safe area, drag handle (from the theme), keyboard-aware padding,
/// scrollable content. Pass `dismissible: false` while an irreversible operation (payment check, upload,
/// e-sign) is running, so a swipe, a scrim tap or the back gesture cannot close it.
Future<T?> showAppSheet<T>(
  BuildContext context, {
  required WidgetBuilder builder,
  String? title,
  bool dismissible = true,
}) {
  return showModalBottomSheet<T>(
    context: context,
    useRootNavigator: true,
    useSafeArea: true,
    isScrollControlled: true,
    isDismissible: dismissible,
    enableDrag: dismissible,
    builder: (ctx) {
      final theme = Theme.of(ctx);
      return PopScope(
        canPop: dismissible,
        child: Padding(
          padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (title != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.xxs, AppSpacing.lg, AppSpacing.sm),
                  child: Semantics(header: true, child: Text(title, style: theme.textTheme.titleLarge)),
                ),
              Flexible(child: builder(ctx)),
            ],
          ),
        ),
      );
    },
  );
}

/// The console's form dialog: title, scrollable [content] up to [width] wide, a ghost Cancel and one kit
/// [AppButton] confirm. Put it directly in a `showDialog` builder. Cancel pops with this widget's own context,
/// which lives inside the dialog route, so it can never pop the page underneath (that blanked the console once).
/// [onConfirm] null disables the confirm; [busy] shows its spinner and disables Cancel; [cancelLabel] null
/// hides Cancel (a dialog with a single action).
class AppFormDialog extends StatelessWidget {
  const AppFormDialog({
    super.key,
    required this.title,
    required this.content,
    required this.confirmLabel,
    required this.onConfirm,
    this.cancelLabel = 'Cancel',
    this.destructive = false,
    this.busy = false,
    this.width = 420,
  });

  final String title;
  final Widget content;
  final String confirmLabel;
  final VoidCallback? onConfirm;
  final String? cancelLabel;
  final bool destructive;
  final bool busy;
  final double width;

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(title),
        contentPadding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.md, AppSpacing.lg, AppSpacing.lg),
        content: SizedBox(width: width, child: SingleChildScrollView(child: content)),
        actions: [
          if (cancelLabel != null)
            AppButton(label: cancelLabel!, variant: AppButtonVariant.ghost, onPressed: busy ? null : () => Navigator.pop(context)),
          AppButton(
            label: confirmLabel,
            variant: destructive ? AppButtonVariant.danger : AppButtonVariant.primary,
            isLoading: busy,
            onPressed: onConfirm,
          ),
        ],
      );
}
