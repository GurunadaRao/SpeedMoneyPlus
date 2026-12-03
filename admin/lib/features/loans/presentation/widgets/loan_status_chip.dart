import 'package:material_ui/material_ui.dart';

import '../../../../core/ui/app_badge.dart';
import '../../domain/loan_models.dart';

/// The loan's status as a shared [AppBadge]. Colour is never the only signal: the text always says the status.
class LoanStatusChip extends StatelessWidget {
  const LoanStatusChip(this.status, {super.key});

  final LoanStatus status;

  @override
  Widget build(BuildContext context) => AppBadge(
        label: status.label,
        tone: switch (status) {
          LoanStatus.underReview => AppBadgeTone.warning,
          LoanStatus.approved => AppBadgeTone.info,
          LoanStatus.active => AppBadgeTone.success,
          LoanStatus.rejected => AppBadgeTone.danger,
          LoanStatus.closed || LoanStatus.cancelled => AppBadgeTone.neutral,
        },
      );
}
