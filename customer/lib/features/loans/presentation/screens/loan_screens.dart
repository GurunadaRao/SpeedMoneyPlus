import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../../core/format/money.dart';
import '../../../../core/network/api_client.dart';
import '../../../../core/router/app_router.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_text_theme.dart';
import '../../../../core/widgets/app_toast.dart';
import '../../../../core/widgets/primary_pill_button.dart';
import '../../domain/loan_journey.dart';
import '../../domain/loan_models.dart';
import '../loan_providers.dart';
import '../widgets/loan_ui.dart';
import '../widgets/open_application_dialog.dart';

final _day = DateFormat('d MMM yyyy');
final _dayShort = DateFormat('d MMM');

/// Where the next-step action for a loan leads, or null when there is nothing for the customer to do.
String? actionRoute(Loan l) => switch (nextStepFor(l)) {
      NextStep.uploadDocuments => AppRoutes.loanKyc(l.loanId),
      NextStep.fixReturns => AppRoutes.loanFix(l.loanId),
      NextStep.addBank => AppRoutes.loanBank(l.loanId),
      NextStep.signAgreement => AppRoutes.loanAgreement(l.loanId),
      NextStep.repaying => AppRoutes.repayments,
      _ => null,
    };

String _actionLabel(NextStep s) => switch (s) {
      NextStep.uploadDocuments => 'Upload documents',
      NextStep.fixReturns => 'Update details',
      NextStep.addBank => 'Add bank account',
      NextStep.signAgreement => 'Review and sign',
      NextStep.repaying => 'View repayments',
      _ => 'Continue',
    };

void _goAction(BuildContext context, String route) => route == AppRoutes.repayments ? context.go(route) : context.push(route);

/// Page body for the shell tabs (the shell provides the chrome).
class _TabPage extends StatelessWidget {
  const _TabPage({required this.title, required this.children, this.onRefresh, this.subtitle});
  final String title;
  final String? subtitle;
  final List<Widget> children;
  final Future<void> Function()? onRefresh;

  @override
  Widget build(BuildContext context) {
    final list = ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 32),
      children: [
        Text(title, style: LoanStyle.title),
        if (subtitle != null) ...[const SizedBox(height: 6), Text(subtitle!, style: LoanStyle.body)],
        const SizedBox(height: 20),
        ...children,
      ],
    );
    return ColoredBox(
      color: AppColors.background,
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: onRefresh == null ? list : RefreshIndicator(color: AppColors.primary, onRefresh: onRefresh!, child: list),
        ),
      ),
    );
  }
}

// ════════════════════════════ Products ════════════════════════════

class ProductsScreen extends ConsumerWidget {
  const ProductsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final products = ref.watch(loanProductsProvider);
    final current = ref.watch(currentLoanProvider).asData?.value;
    return _TabPage(
      title: 'Loans for you',
      subtitle: 'Clear pricing. Every charge is shown before you apply.',
      onRefresh: () async {
        ref.invalidate(loanProductsProvider);
        refreshLoans(ref);
      },
      children: [
        if (current != null) ...[
          Notice(
            title: 'You have an open loan',
            message: 'You can apply for another once your ${current.productTitle} is closed.',
            action: TextButton(onPressed: () => context.push(AppRoutes.loan(current.loanId)), child: const Text('View loan')),
          ),
          const SizedBox(height: 16),
        ],
        AsyncBody<List<LoanProduct>>(
          value: products,
          onRetry: () => ref.invalidate(loanProductsProvider),
          data: (list) => list.isEmpty
              ? const EmptyState(icon: LucideIcons.package, title: 'No loans available right now', message: 'Please check back soon.')
              : Column(children: [
                  for (final p in list) ...[
                    ProductCard(
                      product: p,
                      locked: current != null,
                      onApply: current == null
                          ? () => context.push(AppRoutes.apply(p.productId))
                          : () => showOpenApplicationDialog(context, loanId: current.loanId, productTitle: current.productTitle, isActiveLoan: current.status == LoanStatus.active),
                    ),
                    const SizedBox(height: 14),
                  ],
                ]),
        ),
      ],
    );
  }
}

class ProductCard extends StatelessWidget {
  const ProductCard({super.key, required this.product, required this.onApply, this.locked = false});
  final LoanProduct product;
  final VoidCallback? onApply;

  /// An application is already open: the card still opens (to explain why), but looks unavailable.
  final bool locked;

  @override
  Widget build(BuildContext context) {
    final p = product;
    final rates = p.tiers.map((t) => t.flatRateBps).toList()..sort();
    return Panel(
      onTap: onApply,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: Text(p.title, style: LoanStyle.heading.copyWith(fontSize: 18))),
          Icon(LucideIcons.arrowUpRight, size: 20, color: onApply == null || locked ? AppColors.border : AppColors.primary),
        ]),
        if (p.description.isNotEmpty) ...[const SizedBox(height: 4), Text(p.description, style: LoanStyle.body, maxLines: 2, overflow: TextOverflow.ellipsis)],
        const SizedBox(height: 16),
        Text('Up to', style: LoanStyle.label),
        Text(formatPaise(p.maxAmountPaise), style: LoanStyle.figure(28)),
        const SizedBox(height: 14),
        Row(children: [
          _Fact(label: 'From', value: formatPaiseShort(p.minAmountPaise)),
          _Fact(label: 'Tenure', value: p.tiers.length <= 1 ? '${p.longestTenure} months' : '${p.tiers.first.tenureMonths}–${p.longestTenure} months'),
          _Fact(label: 'Interest', value: rates.isEmpty ? '—' : rates.first == rates.last ? formatBps(rates.first) : 'from ${formatBps(rates.first)}'),
        ]),
      ]),
    );
  }
}

class _Fact extends StatelessWidget {
  const _Fact({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label, style: LoanStyle.label.copyWith(fontSize: 12)),
          const SizedBox(height: 2),
          Text(value, style: LoanStyle.value),
        ]),
      );
}

// ════════════════════════════ My loans ════════════════════════════

class MyLoansScreen extends ConsumerWidget {
  const MyLoansScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final loans = ref.watch(myLoansProvider);
    return _TabPage(
      title: 'My loans',
      onRefresh: () async => refreshLoans(ref),
      children: [
        AsyncBody<List<Loan>>(
          value: loans,
          onRetry: () => ref.invalidate(myLoansProvider),
          data: (list) {
            if (list.isEmpty) {
              return EmptyState(
                icon: LucideIcons.wallet,
                title: 'No loans yet',
                message: 'Pick a loan to see your exact payout and instalments before you apply.',
                action: PrimaryPillButton(label: 'Explore loans', onPressed: () => context.go(AppRoutes.products)),
              );
            }
            final open = list.where((l) => l.status.isOpen).toList();
            final past = list.where((l) => !l.status.isOpen).toList();
            return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              for (final l in open) ...[CurrentLoanCard(loan: l), const SizedBox(height: 14)],
              if (open.isEmpty)
                Panel(
                  onTap: () => context.go(AppRoutes.products),
                  child: Row(children: [
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text('Need funds again?', style: LoanStyle.heading),
                        const SizedBox(height: 4),
                        Text('Start a new application in minutes.', style: LoanStyle.body),
                      ]),
                    ),
                    const Icon(LucideIcons.arrowRight, color: AppColors.primary),
                  ]),
                ),
              if (past.isNotEmpty) ...[
                const SectionLabel('History'),
                Panel(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Column(children: [
                    for (var i = 0; i < past.length; i++) ...[
                      if (i > 0) const Divider(height: 1, indent: 20, endIndent: 20, color: LoanStyle.line),
                      _LoanRow(loan: past[i]),
                    ],
                  ]),
                ),
              ],
            ]);
          },
        ),
      ],
    );
  }
}

/// The open loan, front and centre: amount, where it is in the journey, and the one thing to do next.
class CurrentLoanCard extends StatelessWidget {
  const CurrentLoanCard({super.key, required this.loan});
  final Loan loan;

  @override
  Widget build(BuildContext context) {
    final step = nextStepFor(loan);
    final route = actionRoute(loan);
    final s = loan.summary;
    return Panel(
      onTap: () => context.push(AppRoutes.loan(loan.loanId)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: Text(loan.productTitle, style: LoanStyle.label)),
          StatusBadge.loan(loan.status),
        ]),
        const SizedBox(height: 8),
        if (loan.status == LoanStatus.active && s != null) ...[
          Text('Outstanding', style: LoanStyle.label),
          Text(formatPaise(s.outstandingPaise), style: LoanStyle.figure(30)),
          const SizedBox(height: 12),
          _Progress(value: s.progress),
          const SizedBox(height: 8),
          Text(
            s.nextDueDate == null ? '${formatPaise(s.paidPaise)} repaid' : '${s.overdue ? 'Overdue since' : 'Next due'} ${_day.format(s.nextDueDate!)}',
            style: s.overdue ? LoanStyle.label.copyWith(color: AppColors.error) : LoanStyle.label,
          ),
        ] else ...[
          Text(formatPaise(loan.principalPaise), style: LoanStyle.figure(30)),
          const SizedBox(height: 16),
          JourneyTracker(done: milestonesDone(loan)),
        ],
        const HairlineDivider(),
        Text(step.title, style: LoanStyle.heading),
        const SizedBox(height: 2),
        Text(step.subtitle, style: LoanStyle.body),
        if (route != null) ...[
          const SizedBox(height: 14),
          PrimaryPillButton(label: _actionLabel(step), onPressed: () => _goAction(context, route)),
        ],
      ]),
    );
  }
}

class _Progress extends StatelessWidget {
  const _Progress({required this.value});
  final double value;

  @override
  Widget build(BuildContext context) => ClipRRect(
        borderRadius: BorderRadius.circular(99),
        child: LinearProgressIndicator(value: value, minHeight: 6, color: AppColors.primary, backgroundColor: LoanStyle.line),
      );
}

class _LoanRow extends StatelessWidget {
  const _LoanRow({required this.loan});
  final Loan loan;

  @override
  Widget build(BuildContext context) => InkWell(
        onTap: () => context.push(AppRoutes.loan(loan.loanId)),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
          child: Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(formatPaise(loan.principalPaise), style: LoanStyle.value.copyWith(fontSize: 15)),
                const SizedBox(height: 2),
                Text('${loan.productTitle}${loan.createdAt == null ? '' : ' · ${_day.format(loan.createdAt!)}'}', style: LoanStyle.label),
              ]),
            ),
            StatusBadge.loan(loan.status),
          ]),
        ),
      );
}

// ════════════════════════════ Loan detail ════════════════════════════

class LoanDetailScreen extends ConsumerWidget {
  const LoanDetailScreen({super.key, required this.loanId});
  final String loanId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final loan = ref.watch(loanProvider(loanId));
    final l = loan.asData?.value;
    final step = l == null ? null : nextStepFor(l);
    final route = l == null ? null : actionRoute(l);
    return FlowScaffold(
      title: l?.productTitle ?? 'Loan',
      subtitle: l == null ? null : 'Ref ${l.reference}',
      onBack: () => context.canPop() ? context.pop() : context.go(AppRoutes.loans),
      bottom: step != null && route != null ? PrimaryPillButton(label: _actionLabel(step), onPressed: () => _goAction(context, route)) : null,
      children: [
        AsyncBody<Loan>(value: loan, onRetry: () => ref.invalidate(loanProvider(loanId)), data: (l) => _LoanBody(loan: l)),
      ],
    );
  }
}

Tone _toneFor(NextStep s) => switch (s) {
      NextStep.rejected => Tone.negative,
      NextStep.fixReturns => Tone.warning,
      NextStep.closed || NextStep.cancelled => Tone.neutral,
      NextStep.repaying || NextStep.payout => Tone.positive,
      _ => Tone.info,
    };

IconData _iconFor(NextStep s) => switch (s) {
      NextStep.inReview || NextStep.bankInReview || NextStep.payout => LucideIcons.clock,
      NextStep.rejected || NextStep.cancelled => LucideIcons.circleX,
      NextStep.closed || NextStep.repaying => LucideIcons.circleCheck,
      _ => LucideIcons.arrowRight,
    };

class _LoanBody extends ConsumerWidget {
  const _LoanBody({required this.loan});
  final Loan loan;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = loan;
    final step = nextStepFor(l);
    final q = l.quote;
    final halted = l.status == LoanStatus.rejected || l.status == LoanStatus.cancelled;
    final timeline = ref.watch(loanTimelineProvider(l.loanId));
    final reason = l.rejectionReason ?? '';
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Panel(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [Text('Loan amount', style: LoanStyle.label), const Spacer(), StatusBadge.loan(l.status)]),
          const SizedBox(height: 6),
          Text(formatPaise(l.principalPaise), style: LoanStyle.figure(34)),
          const SizedBox(height: 18),
          JourneyTracker(done: milestonesDone(l), halted: halted),
        ]),
      ),
      const SizedBox(height: 14),
      Notice(
        title: step.title,
        message: step == NextStep.rejected && reason.isNotEmpty ? reason : step.subtitle,
        tone: _toneFor(step),
        icon: _iconFor(step),
      ),
      if (l.returns.isNotEmpty) ...[
        const SizedBox(height: 10),
        for (final r in l.returns) Padding(padding: const EdgeInsets.only(left: 4, top: 4), child: Text('• ${r.label}: ${r.reason}', style: LoanStyle.body)),
      ],
      const SectionLabel('Terms'),
      Panel(
        child: Column(children: [
          InfoRow('Tenure', '${l.tenureMonths} months · ${l.frequency.label.toLowerCase()}'),
          InfoRow('Total interest (flat)', formatBps(l.flatRateBps)),
          InfoRow('${q.instalments.length} instalments of', formatPaise(q.instalmentPaise)),
          for (final c in q.charges) InfoRow(c.label, '− ${formatPaise(c.amountPaise)}'),
          const HairlineDivider(),
          InfoRow(l.disbursedPaise != null ? 'Paid out' : 'You receive', formatPaise(l.disbursedPaise ?? q.netDisbursalPaise), emphasize: true, valueColor: AppColors.primary),
          InfoRow('Total to repay', formatPaise(q.totalPayablePaise), emphasize: true),
        ]),
      ),
      if (l.bank != null || l.nominee != null || l.aadhaarMasked != null) ...[
        const SectionLabel('Your details'),
        Panel(
          child: Column(children: [
            if (l.bank != null) InfoRow('Bank', '${l.bank!.accountMasked} · ${l.bank!.ifsc}'),
            if (l.aadhaarMasked != null) InfoRow('Aadhaar', l.aadhaarMasked!),
            if (l.panMasked != null) InfoRow('PAN', l.panMasked!),
            if (l.nominee != null) InfoRow('Nominee', l.nominee!.name),
          ]),
        ),
      ],
      if (l.checklist.agreementSigned)
        Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Wrap(spacing: 4, children: [
            TextButton.icon(
              onPressed: () => context.push(AppRoutes.loanAgreement(l.loanId)),
              icon: const Icon(LucideIcons.fileText, size: 18),
              label: const Text('View signed sanction letter'),
            ),
            // Agreement PDF, payout certificate, receipts — available from signing on, not only once repaying.
            TextButton.icon(
              onPressed: () => context.push(AppRoutes.loanDocuments(l.loanId)),
              icon: const Icon(LucideIcons.folderOpen, size: 18),
              label: const Text('Documents'),
            ),
            if (l.payoutProofMime != null)
              TextButton.icon(
                onPressed: () => openPayoutProof(context, ref, l.loanId),
                icon: const Icon(LucideIcons.receipt, size: 18),
                label: const Text('Payout proof'),
              ),
          ]),
        ),
      const SectionLabel('Activity'),
      Panel(
        child: AsyncBody<List<TimelineEvent>>(
          value: timeline,
          onRetry: () => ref.invalidate(loanTimelineProvider(l.loanId)),
          data: (events) => events.isEmpty ? Text('No activity yet.', style: LoanStyle.body) : _Timeline(events: events),
        ),
      ),
    ]);
  }
}

class _Timeline extends StatelessWidget {
  const _Timeline({required this.events});
  final List<TimelineEvent> events;

  static final _stamp = DateFormat('d MMM yyyy, h:mm a');

  @override
  Widget build(BuildContext context) {
    final sorted = [...events]..sort((a, b) => b.at.compareTo(a.at));
    return Column(children: [
      for (var i = 0; i < sorted.length; i++)
        IntrinsicHeight(
          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            SizedBox(
              width: 16,
              child: Column(children: [
                const SizedBox(height: 5),
                Container(width: 8, height: 8, decoration: BoxDecoration(shape: BoxShape.circle, color: i == 0 ? AppColors.primary : AppColors.border)),
                if (i < sorted.length - 1) const Expanded(child: VerticalDivider(width: 8, thickness: 1, color: LoanStyle.line)),
              ]),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Padding(
                padding: EdgeInsets.only(bottom: i < sorted.length - 1 ? 16 : 0),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(sorted[i].title, style: LoanStyle.value),
                  const SizedBox(height: 2),
                  Text(_stamp.format(sorted[i].at), style: LoanStyle.label.copyWith(fontSize: 12)),
                ]),
              ),
            ),
          ]),
        ),
    ]);
  }
}

// ════════════════════════════ Repayments ════════════════════════════

class RepaymentsScreen extends ConsumerWidget {
  const RepaymentsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final loans = ref.watch(myLoansProvider);
    final active = loans.asData?.value.where((l) => l.status == LoanStatus.active).firstOrNull;
    return _TabPage(
      title: 'Repayments',
      onRefresh: () async => refreshLoans(ref, active?.loanId),
      children: [
        AsyncBody<List<Loan>>(
          value: loans,
          onRetry: () => ref.invalidate(myLoansProvider),
          data: (_) => active == null
              ? const EmptyState(icon: LucideIcons.calendarCheck, title: 'Nothing to repay', message: 'Your instalments will appear here once a loan is paid out.')
              : _RepaymentBody(loan: active),
        ),
      ],
    );
  }
}

class _RepaymentBody extends ConsumerStatefulWidget {
  const _RepaymentBody({required this.loan});
  final Loan loan;

  @override
  ConsumerState<_RepaymentBody> createState() => _RepaymentBodyState();
}

class _RepaymentBodyState extends ConsumerState<_RepaymentBody> {
  bool _paying = false;

  Future<void> _pay(int amountPaise) async {
    setState(() => _paying = true);
    try {
      final order = await ref.read(loanRepositoryProvider).createPaymentOrder(widget.loan.loanId, amountPaise: amountPaise);
      final paid = await ref.read(paymentCheckoutProvider).open(order, loanId: widget.loan.loanId, description: '${widget.loan.productTitle} · Ref ${widget.loan.reference}');
      if (paid) {
        AppToast.success('Payment received. It may take a minute to show.');
        refreshLoans(ref, widget.loan.loanId);
      }
    } on ApiException catch (e) {
      AppToast.error(e.message);
    } finally {
      if (mounted) setState(() => _paying = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final id = widget.loan.loanId;
    final schedule = ref.watch(scheduleProvider(id));
    final payments = ref.watch(paymentsProvider(id));
    return AsyncBody<RepaymentSchedule>(
      value: schedule,
      onRetry: () => ref.invalidate(scheduleProvider(id)),
      data: (sch) {
        final s = sch.summary ?? widget.loan.summary;
        final paid = s?.paidPaise ?? 0;
        final outstanding = s?.outstandingPaise ?? 0;
        final next = sch.installments.where((i) => !i.isPaid).firstOrNull;
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Panel(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [Text('Outstanding', style: LoanStyle.label), const Spacer(), if (s?.overdue ?? false) const StatusBadge('Overdue', tone: Tone.negative)]),
              const SizedBox(height: 4),
              Text(formatPaise(outstanding), style: LoanStyle.figure(34)),
              const SizedBox(height: 14),
              _Progress(value: s?.progress ?? 0),
              const SizedBox(height: 8),
              Text('${formatPaise(paid)} repaid of ${formatPaise(paid + outstanding)}', style: LoanStyle.label),
              if (next != null) ...[
                const HairlineDivider(),
                Text('Instalment ${next.n} · due ${_day.format(next.dueDate)}', style: LoanStyle.label),
                const SizedBox(height: 2),
                Text(formatPaise(next.remainingPaise), style: LoanStyle.figure(20)),
                const SizedBox(height: 14),
                PrimaryPillButton(label: 'Pay ${formatPaise(next.remainingPaise)}', loading: _paying, onPressed: () => _pay(next.remainingPaise)),
              ],
            ]),
          ),
          const SectionLabel('Schedule'),
          Panel(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(children: [
              for (var i = 0; i < sch.installments.length; i++) ...[
                if (i > 0) const Divider(height: 1, indent: 20, endIndent: 20, color: LoanStyle.line),
                _InstallmentRow(item: sch.installments[i], isNext: sch.installments[i].n == next?.n),
              ],
            ]),
          ),
          const SectionLabel('Payments'),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () => context.push(AppRoutes.loanStatement(id)),
              icon: const Icon(LucideIcons.fileText, size: 18),
              label: const Text('View account statement'),
            ),
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () => context.push(AppRoutes.loanDocuments(id)),
              icon: const Icon(LucideIcons.folderOpen, size: 18),
              label: const Text('Documents'),
            ),
          ),
          Panel(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: AsyncBody<List<LoanPayment>>(
              value: payments,
              onRetry: () => ref.invalidate(paymentsProvider(id)),
              data: (list) => list.isEmpty
                  ? Padding(padding: const EdgeInsets.all(20), child: Text('No payments yet.', style: LoanStyle.body))
                  : Column(children: [
                      for (var i = 0; i < list.length; i++) ...[
                        if (i > 0) const Divider(height: 1, indent: 20, endIndent: 20, color: LoanStyle.line),
                        _PaymentRow(payment: list[i]),
                      ],
                    ]),
            ),
          ),
        ]);
      },
    );
  }
}

class _InstallmentRow extends StatelessWidget {
  const _InstallmentRow({required this.item, required this.isNext});
  final Installment item;
  final bool isNext;

  @override
  Widget build(BuildContext context) {
    final (label, tone) = switch (item.status) {
      'paid' => ('Paid', Tone.positive),
      'partial' => ('Part paid', Tone.warning),
      _ => (isNext ? 'Next' : 'Upcoming', isNext ? Tone.info : Tone.neutral),
    };
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
      child: Row(children: [
        SizedBox(width: 28, child: Text('${item.n}', style: LoanStyle.label)),
        Expanded(child: Text(_dayShort.format(item.dueDate), style: LoanStyle.value)),
        Text(formatPaise(item.duePaise), style: LoanStyle.value.copyWith(fontFeatures: const [FontFeature.tabularFigures()], color: item.isPaid ? AppColors.textMuted : null)),
        const SizedBox(width: 12),
        SizedBox(width: 84, child: Align(alignment: Alignment.centerRight, child: StatusBadge(label, tone: tone))),
      ]),
    );
  }
}

class _PaymentRow extends StatelessWidget {
  const _PaymentRow({required this.payment});
  final LoanPayment payment;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
        child: Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(payment.channelLabel, style: LoanStyle.value),
              Text([if (payment.createdAt != null) _day.format(payment.createdAt!), if (payment.receiptNo.isNotEmpty) payment.receiptNo].join(' · '), style: LoanStyle.label.copyWith(fontSize: 12)),
            ]),
          ),
          Text(
            formatPaise(payment.amountPaise),
            style: AppFont.style(fontSize: 14, fontWeight: FontWeight.w700, color: payment.reversed ? AppColors.textMuted : AppColors.textPrimary)
                .copyWith(decoration: payment.reversed ? TextDecoration.lineThrough : null),
          ),
        ]),
      );
}

/// The office's proof that the loan amount was sent (a transfer screenshot opens here, zoomable; a PDF bank advice
/// opens in the phone's PDF viewer). The link is short-lived and only works for the loan's owner.
Future<void> openPayoutProof(BuildContext context, WidgetRef ref, String loanId) async {
  try {
    final proof = await ref.read(loanRepositoryProvider).payoutProof(loanId);
    if (!context.mounted) return;
    if (!proof.mime.startsWith('image/')) {
      if (!await launchUrl(proof.url, mode: LaunchMode.externalApplication)) AppToast.error('Could not open the payout proof.');
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => Dialog(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Padding(padding: const EdgeInsets.fromLTRB(16, 16, 16, 8), child: Text('Payout proof', style: LoanStyle.label)),
          Flexible(
            child: InteractiveViewer(
              maxScale: 5,
              child: Image.network(
                proof.url.toString(),
                errorBuilder: (_, _, _) => const Padding(padding: EdgeInsets.all(24), child: Text('Could not load the picture.')),
              ),
            ),
          ),
          TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Close')),
        ]),
      ),
    );
  } on ApiException catch (e) {
    AppToast.error(e.message);
  }
}
