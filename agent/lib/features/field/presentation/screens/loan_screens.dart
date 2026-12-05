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
import '../widgets/loan_row_card.dart';

class _SearchBox extends StatelessWidget {
  const _SearchBox(this.onChanged);
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(kPagePadding, 12, kPagePadding, 8),
        child: TextField(
          onChanged: onChanged,
          decoration: const InputDecoration(hintText: 'Search name, phone or loan id', prefixIcon: Icon(Icons.search), isDense: true),
        ),
      );
}

/// Pull-to-refresh list of loan cards, or [empty] when there are none.
class _LoanList extends ConsumerWidget {
  const _LoanList(this.loans, {required this.today, required this.empty});
  final List<PortfolioLoan> loans;
  final String today;
  final String empty;

  @override
  Widget build(BuildContext context, WidgetRef ref) => RefreshIndicator(
        onRefresh: () async => ref.invalidate(portfolioProvider),
        child: ListView.builder(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(kPagePadding, 8, kPagePadding, 32),
          itemCount: loans.isEmpty ? 1 : loans.length,
          itemBuilder: (_, i) => loans.isEmpty ? EmptyState(empty) : LoanRowCard(loan: loans[i], today: today),
        ),
      );
}

const _queueEmpty = {
  DueBucket.overdue: 'No customer is behind on a payment.',
  DueBucket.dueNow: 'Nothing falls due today.',
  DueBucket.upcoming: 'No upcoming payments to show.',
};

/// The collection queues: overdue, due now and upcoming, each card with a Collect action.
class CollectQueueScreen extends ConsumerStatefulWidget {
  const CollectQueueScreen({super.key});

  @override
  ConsumerState<CollectQueueScreen> createState() => _CollectQueueScreenState();
}

class _CollectQueueScreenState extends ConsumerState<CollectQueueScreen> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final today = todayIso();
    return AsyncBody<Portfolio>(
      value: ref.watch(portfolioProvider),
      onRetry: () => ref.invalidate(portfolioProvider),
      data: (p) => DefaultTabController(
        length: DueBucket.values.length,
        child: Column(children: [
          _SearchBox((v) => setState(() => _query = v)),
          TabBar(tabs: [
            for (final b in DueBucket.values) Tab(text: '${b.label} (${p.filter(today: today, bucket: b, query: _query).length})'),
          ]),
          Expanded(
            child: TabBarView(children: [
              for (final b in DueBucket.values)
                _LoanList(p.filter(today: today, bucket: b, query: _query), today: today, empty: _query.isEmpty ? _queueEmpty[b]! : 'No matches.'),
            ]),
          ),
        ]),
      ),
    );
  }
}

/// Every customer assigned to the agent, searchable, filtered by how late they are.
class CustomersScreen extends ConsumerStatefulWidget {
  const CustomersScreen({super.key});

  @override
  ConsumerState<CustomersScreen> createState() => _CustomersScreenState();
}

class _CustomersScreenState extends ConsumerState<CustomersScreen> {
  String _query = '';
  DueBucket? _bucket;

  @override
  Widget build(BuildContext context) {
    final today = todayIso();
    return AsyncBody<Portfolio>(
      value: ref.watch(portfolioProvider),
      onRetry: () => ref.invalidate(portfolioProvider),
      data: (p) => Column(children: [
        _SearchBox((v) => setState(() => _query = v)),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: kPagePadding),
          child: Row(children: [
            for (final b in [null, ...DueBucket.values])
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: ChoiceChip(
                  label: Text('${b?.label ?? 'All'} (${p.filter(today: today, bucket: b, query: _query).length})'),
                  selected: _bucket == b,
                  onSelected: (_) => setState(() => _bucket = b),
                ),
              ),
          ]),
        ),
        Expanded(
          child: _LoanList(
            p.filter(today: today, bucket: _bucket, query: _query),
            today: today,
            empty: p.loans.isEmpty ? 'Customers assigned to you appear here once their loan is paid out.' : 'No customers match.',
          ),
        ),
      ]),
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
            if (h.visits.isEmpty)
              const EmptyState('No visits logged yet.', kind: AppStateKind.emptyDocuments, compact: true),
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
