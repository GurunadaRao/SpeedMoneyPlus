import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/format/money.dart';
import '../../../../core/router/app_router.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/ui/agent_ui.dart';
import '../../domain/field_models.dart';

/// Colours per queue: (accent, tint).
const _bucketColors = <DueBucket, (Color, Color)>{
  DueBucket.overdue: (Color(0xFFDC2626), Color(0xFFFEE2E2)),
  DueBucket.dueNow: (Color(0xFFB45309), Color(0xFFFEF3C7)),
  DueBucket.upcoming: (Color(0xFF0F766E), Color(0xFFCCFBF1)),
};

/// One customer's loan in a list: who, how late, what is outstanding, with open and collect actions.
class LoanRowCard extends StatelessWidget {
  const LoanRowCard({super.key, required this.loan, required this.today});
  final PortfolioLoan loan;
  final String today;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final bucket = loan.bucketOn(today);
    final (accent, tint) = _bucketColors[bucket]!;
    final chip = switch (bucket) {
      DueBucket.upcoming when loan.nextDueDate != null => 'Due ${formatDay(loan.nextDueDate)}',
      _ => bucket.label,
    };
    final radius = BorderRadius.circular(AppColors.radiusM);

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: AppColors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: BorderSide(color: bucket == DueBucket.overdue ? tint : AppColors.border.withValues(alpha: 0.6)),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => context.push(AppRoutes.loan(loan.loanId)),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                CircleAvatar(
                  radius: 22,
                  backgroundColor: tint,
                  child: Text(initialOf(loan.displayName), style: t.titleMedium?.copyWith(color: accent)),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(loan.displayName, style: t.titleMedium, maxLines: 1, overflow: TextOverflow.ellipsis),
                    Text(
                      [loan.loanId, if (loan.phoneMasked.isNotEmpty) loan.phoneMasked].join('  •  '),
                      style: t.bodySmall?.copyWith(color: AppColors.textMuted),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ]),
                ),
                const SizedBox(width: 8),
                DecoratedBox(
                  decoration: BoxDecoration(color: tint, borderRadius: BorderRadius.circular(AppColors.radiusPill)),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    child: Text(chip, style: t.labelSmall?.copyWith(color: accent, fontWeight: FontWeight.w700)),
                  ),
                ),
              ]),
              const SizedBox(height: 12),
              DecoratedBox(
                decoration: BoxDecoration(color: AppColors.background, borderRadius: BorderRadius.circular(AppColors.radiusS)),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
                  child: Row(children: [
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text('OUTSTANDING', style: t.labelSmall?.copyWith(color: AppColors.textMuted, letterSpacing: 0.5)),
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Text(
                            formatPaise(loan.outstandingPaise),
                            style: t.titleMedium?.copyWith(fontWeight: FontWeight.w800, color: bucket == DueBucket.overdue ? accent : null),
                          ),
                        ),
                      ]),
                    ),
                    FilledButton.icon(
                      onPressed: () => context.push(AppRoutes.collect(loan.loanId)),
                      style: FilledButton.styleFrom(minimumSize: const Size(0, 40), padding: const EdgeInsets.symmetric(horizontal: 16)),
                      icon: const Icon(Icons.currency_rupee, size: 18),
                      label: const Text('Collect'),
                    ),
                  ]),
                ),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

/// Today's date (`YYYY-MM-DD`) on this phone, for [PortfolioLoanBucket.bucketOn].
String todayIso() => apiDay(DateTime.now());
