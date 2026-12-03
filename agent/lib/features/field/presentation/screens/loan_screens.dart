import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../../core/format/money.dart';
import '../../../../core/router/app_router.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/ui/agent_ui.dart';
import '../../domain/field_models.dart';
import '../field_providers.dart';

/// The agent's active loans, overdue first.
class LoansScreen extends ConsumerWidget {
  const LoansScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final value = ref.watch(portfolioProvider);
    return TabPage(
      onRefresh: () async => ref.invalidate(portfolioProvider),
      children: [
        AsyncBody<Portfolio>(
          value: value,
          onRetry: () => ref.invalidate(portfolioProvider),
          data: (p) {
            if (p.loans.isEmpty) return const EmptyState('No loans are assigned to you yet.');
            final loans = [...p.loans]..sort((a, b) => (b.overdue ? 1 : 0) - (a.overdue ? 1 : 0));
            return Column(children: [
              for (final l in loans)
                ListRow(
                  title: l.borrowerName.isEmpty ? l.loanId : l.borrowerName,
                  subtitle: '${l.phoneMasked}\nDue ${formatDay(l.nextDueDate)}',
                  trailing: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.end, children: [
                    Text(formatPaise(l.outstandingPaise), style: Theme.of(context).textTheme.titleSmall),
                    if (l.overdue) const Padding(padding: EdgeInsets.only(top: 4), child: StatusChip('Overdue', warn: true)),
                  ]),
                  onTap: () => context.push(AppRoutes.loan(l.loanId)),
                ),
            ]);
          },
        ),
      ],
    );
  }
}

Future<void> _call(BuildContext context, String phone) async {
  final ok = await launchUrl(Uri(scheme: 'tel', path: phone));
  if (!ok && context.mounted) showMessage(context, 'Could not open the dialler.');
}

class _Contact extends StatelessWidget {
  const _Contact(this.label, this.phone);
  final String label;
  final String? phone;

  @override
  Widget build(BuildContext context) {
    if (phone == null) return const SizedBox.shrink();
    final t = Theme.of(context).textTheme;
    return Row(children: [
      Expanded(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, style: t.bodySmall?.copyWith(color: AppColors.textMuted), maxLines: 2, overflow: TextOverflow.ellipsis),
            Text(phone!, style: t.bodyLarge),
          ]),
        ),
      ),
      IconButton.filledTonal(tooltip: 'Call $label', icon: const Icon(Icons.call_outlined), onPressed: () => _call(context, phone!)),
    ]);
  }
}

/// One loan: who to reach, what is owed, the schedule and payments, and the field actions.
class LoanDetailScreen extends ConsumerWidget {
  const LoanDetailScreen({super.key, required this.loanId});
  final String loanId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final value = ref.watch(loanProvider(loanId));
    return ScreenPage(
      title: 'Loan',
      onRefresh: () async => ref.invalidate(loanProvider(loanId)),
      children: [
        AsyncBody<AgentLoan>(
          value: value,
          onRetry: () => ref.invalidate(loanProvider(loanId)),
          data: (l) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Panel(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(l.borrowerName, style: Theme.of(context).textTheme.titleLarge, maxLines: 3, overflow: TextOverflow.ellipsis),
                const SizedBox(height: 4),
                _Contact('Customer', l.borrowerPhone),
                if (l.borrowerAddress.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('Address', style: Theme.of(context).textTheme.bodySmall?.copyWith(color: AppColors.textMuted)),
                      Text(l.borrowerAddress.join('\n'), style: Theme.of(context).textTheme.bodyLarge),
                    ]),
                  ),
                if (l.nomineeName != null) _Contact('Nominee (${l.nomineeName})', l.nomineePhone),
                _Contact('Referrer', l.referralPhone),
              ]),
            ),
            Panel(
              child: Column(children: [
                InfoRow('Outstanding', formatPaise(l.outstandingPaise), emphasize: true),
                InfoRow('Paid so far', formatPaise(l.paidPaise)),
                InfoRow('Next due', formatDay(l.nextDueDate)),
                InfoRow(l.productTitle, '${formatPaise(l.principalPaise)} · ${l.tenureMonths} mo'),
                if (l.overdue) const Padding(padding: EdgeInsets.only(top: 8), child: Align(alignment: Alignment.centerLeft, child: StatusChip('Overdue', warn: true))),
              ]),
            ),
            Row(children: [
              Expanded(child: FilledButton(onPressed: () => context.push(AppRoutes.collect(loanId)), child: const Text('Collect'))),
              const SizedBox(width: 12),
              Expanded(child: OutlinedButton(onPressed: () => context.push(AppRoutes.visit(loanId)), child: const Text('Log visit'))),
            ]),
            const SizedBox(height: 4),
            Center(child: TextButton.icon(icon: const Icon(Icons.history), onPressed: () => context.push(AppRoutes.history(loanId)), label: const Text('Contact history'))),
            const SectionLabel('Schedule'),
            Panel(
              child: Column(children: [
                for (final i in l.instalments)
                  InfoRow('${i.n}. ${formatDay(i.dueDate)}', i.settled ? 'Paid' : '${formatPaise(i.paidPaise)} of ${formatPaise(i.duePaise)}'),
              ]),
            ),
            const SectionLabel('Payments'),
            Panel(
              child: l.payments.isEmpty
                  ? const Text('No payments yet.')
                  : Column(children: [
                      for (final p in l.payments) InfoRow('${formatDay(p.createdAt)} · ${p.channel}${p.status == 'completed' ? '' : ' (${p.status})'}', formatPaise(p.amountPaise)),
                    ]),
            ),
          ]),
        ),
      ],
    );
  }
}

/// Every visit and promise on a loan, newest first.
class HistoryScreen extends ConsumerWidget {
  const HistoryScreen({super.key, required this.loanId});
  final String loanId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final value = ref.watch(historyProvider(loanId));
    return ScreenPage(
      title: 'Contact history',
      onRefresh: () async => ref.invalidate(historyProvider(loanId)),
      children: [
        AsyncBody<ContactHistory>(
          value: value,
          onRetry: () => ref.invalidate(historyProvider(loanId)),
          data: (h) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const SectionLabel('Visits'),
            if (h.visits.isEmpty) const EmptyState('No visits logged yet.'),
            for (final v in h.visits)
              Panel(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(v.outcome.label, style: Theme.of(context).textTheme.titleMedium),
                  Text(formatDay(v.createdAt), style: Theme.of(context).textTheme.bodySmall?.copyWith(color: AppColors.textMuted)),
                  if (v.note != null) Padding(padding: const EdgeInsets.only(top: 4), child: Text(v.note!)),
                ]),
              ),
            if (h.promises.isNotEmpty) const SectionLabel('Promises'),
            for (final p in h.promises)
              Panel(child: InfoRow('${formatPaise(p.amountPaise)} by ${formatDay(p.promiseDate)}', switch (p.status) { 'kept' => 'Kept', 'broken' => 'Broken', _ => 'Open' })),
          ]),
        ),
      ],
    );
  }
}
