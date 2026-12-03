import 'package:material_ui/material_ui.dart';

import '../../../../core/ui/app_badge.dart';
import '../../domain/loan_models.dart';

/// The five review stages of a loan (archive: HorizontalLoanStagesBar).
enum LoanStage { biodata, kyc, review, bank, payout }

enum StageState { pending, active, done, error }

/// One stage's title and its state for [d]. Pure so the rules can be tested without widgets.
({String title, StageState state, String badge}) stageInfo(LoanDetail d, LoanStage s) {
  final status = d.status;
  final approvedOrLater = status == LoanStatus.approved || status == LoanStatus.active || status == LoanStatus.closed;
  final paidOut = status == LoanStatus.active || status == LoanStatus.closed;
  switch (s) {
    case LoanStage.biodata:
      final done = d.applicant != null;
      return (title: 'Bio-Data', state: done ? StageState.done : StageState.pending, badge: done ? 'COMPLETED' : 'PENDING');
    case LoanStage.kyc:
      if (d.checklist.kycVerified || approvedOrLater) return (title: 'KYC Docs', state: StageState.done, badge: 'VERIFIED');
      if (d.returns.isNotEmpty) return (title: 'KYC Docs', state: StageState.active, badge: 'SENT BACK');
      return d.checklist.documentsSubmitted
          ? (title: 'KYC Docs', state: StageState.done, badge: 'SUBMITTED')
          : (title: 'KYC Docs', state: StageState.pending, badge: 'PENDING');
    case LoanStage.review:
      if (status == LoanStatus.rejected) return (title: 'Credit Review', state: StageState.error, badge: 'REJECTED');
      if (status == LoanStatus.cancelled) return (title: 'Credit Review', state: StageState.error, badge: 'CANCELLED');
      return approvedOrLater
          ? (title: 'Credit Review', state: StageState.done, badge: 'APPROVED')
          : (title: 'Credit Review', state: StageState.active, badge: 'REVIEWING');
    case LoanStage.bank:
      if (d.checklist.bankVerified || paidOut) return (title: 'Bank Details', state: StageState.done, badge: 'VERIFIED');
      return d.checklist.bankSubmitted
          ? (title: 'Bank Details', state: StageState.active, badge: 'TO VERIFY')
          : (title: 'Bank Details', state: StageState.pending, badge: 'PENDING');
    case LoanStage.payout:
      if (paidOut) return (title: 'e-Sign & Payout', state: StageState.done, badge: status == LoanStatus.closed ? 'CLOSED' : 'DISBURSED');
      if (d.checklist.agreementSigned) return (title: 'e-Sign & Payout', state: StageState.active, badge: 'SIGNED');
      return (title: 'e-Sign & Payout', state: StageState.pending, badge: 'PENDING');
  }
}

/// The stage to open first: the earliest one not finished (an error stage counts as where the loan stopped).
LoanStage currentStage(LoanDetail d) =>
    LoanStage.values.firstWhere((s) => stageInfo(d, s).state != StageState.done, orElse: () => LoanStage.payout);

/// Horizontal, scrollable stage pills joined by connectors. Tapping a pill selects that stage.
class LoanStagesBar extends StatelessWidget {
  const LoanStagesBar({super.key, required this.detail, required this.selected, required this.onSelect});

  final LoanDetail detail;
  final LoanStage selected;
  final ValueChanged<LoanStage> onSelect;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Loan application progress, 5 stages',
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(children: [
          for (final (i, s) in LoanStage.values.indexed) ...[
            if (i > 0) _Connector(done: stageInfo(detail, LoanStage.values[i - 1]).state == StageState.done),
            _StagePill(step: i + 1, info: stageInfo(detail, s), selected: s == selected, onTap: () => onSelect(s)),
          ],
        ]),
      ),
    );
  }
}

class _StagePill extends StatelessWidget {
  const _StagePill({required this.step, required this.info, required this.selected, required this.onTap});

  final int step;
  final ({String title, StageState state, String badge}) info;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final done = info.state == StageState.done;
    final error = info.state == StageState.error;
    final border = error ? cs.error : (done ? cs.primary : cs.outlineVariant);
    final bg = error ? cs.errorContainer : (done ? cs.primaryContainer.withValues(alpha: 0.5) : cs.surfaceContainerLowest);
    final tone = switch (info.state) {
      StageState.done => AppBadgeTone.success,
      StageState.error => AppBadgeTone.danger,
      StageState.active => AppBadgeTone.info,
      StageState.pending => AppBadgeTone.neutral,
    };
    final radius = BorderRadius.circular(16);
    return Semantics(
      button: true,
      selected: selected,
      label: 'Stage $step of 5: ${info.title}, ${info.badge.toLowerCase()}',
      excludeSemantics: true,
      child: Material(
        color: bg,
        shape: RoundedRectangleBorder(borderRadius: radius, side: BorderSide(color: selected ? cs.secondary : border, width: selected ? 2 : 1)),
        child: InkWell(
          onTap: onTap,
          customBorder: RoundedRectangleBorder(borderRadius: radius),
          child: Container(
            constraints: const BoxConstraints(minHeight: 56),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              CircleAvatar(
                radius: 12,
                backgroundColor: error ? cs.error : (done ? cs.secondary : cs.onSurfaceVariant),
                child: Text('$step', style: theme.textTheme.labelSmall?.copyWith(color: cs.onPrimary, fontWeight: FontWeight.w700)),
              ),
              const SizedBox(width: 12),
              Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                Text(info.title, style: theme.textTheme.titleSmall),
                const SizedBox(height: 4),
                AppBadge(label: info.badge, tone: tone),
              ]),
            ]),
          ),
        ),
      ),
    );
  }
}

class _Connector extends StatelessWidget {
  const _Connector({required this.done});

  final bool done;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      width: 24,
      height: 2,
      margin: const EdgeInsets.symmetric(horizontal: 6),
      color: done ? cs.primary : cs.outlineVariant,
    );
  }
}