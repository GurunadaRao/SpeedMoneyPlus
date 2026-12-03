import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/router/app_router.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_text_theme.dart';

/// Wording for the one-open-application rule: an application still in review/approval vs. a running loan.
({String title, String message, String goLabel}) openApplicationCopy({required bool isActiveLoan, required String productTitle}) => isActiveLoan
    ? (
        title: 'You have an active loan',
        message: 'Your $productTitle is running. You can apply for a new loan once it is closed. Until then, feel free to keep exploring.',
        goLabel: 'Go to my loan',
      )
    : (
        title: 'Application in progress',
        message: 'Your $productTitle application is still in progress. Only one application can be open at a time — finish or close it before starting a new one.',
        goLabel: 'Go to my application',
      );

/// One open application per customer (the server enforces it too): explain, and offer to keep exploring or jump to it.
Future<void> showOpenApplicationDialog(BuildContext context, {required String loanId, required String productTitle, required bool isActiveLoan}) {
  final copy = openApplicationCopy(isActiveLoan: isActiveLoan, productTitle: productTitle);
  return showDialog<void>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      contentPadding: const EdgeInsets.fromLTRB(24, 24, 24, 16),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        Container(
          width: 56,
          height: 56,
          decoration: const BoxDecoration(color: AppColors.primarySubtle, shape: BoxShape.circle),
          child: const Icon(LucideIcons.fileClock, color: AppColors.primary, size: 28),
        ),
        const SizedBox(height: 16),
        Text(copy.title, textAlign: TextAlign.center, style: AppFont.style(fontSize: 18, fontWeight: FontWeight.w800, color: AppColors.primaryDark)),
        const SizedBox(height: 10),
        Text(copy.message, textAlign: TextAlign.center, style: AppFont.style(fontSize: 13, height: 1.4, color: AppColors.textSecondary)),
        const SizedBox(height: 20),
        SizedBox(
          width: double.infinity,
          child: ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.primary,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 13),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              elevation: 0,
            ),
            onPressed: () {
              Navigator.of(dialogContext).pop();
              context.push(AppRoutes.loan(loanId));
            },
            child: Text(copy.goLabel, style: AppFont.style(fontSize: 14, fontWeight: FontWeight.w700)),
          ),
        ),
        const SizedBox(height: 6),
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(),
          child: Text('Keep exploring', style: AppFont.style(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.textSecondary)),
        ),
      ]),
    ),
  );
}
