import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/format/money.dart';
import '../../../../core/network/api_client.dart';
import '../../../../core/router/app_routes.dart';
import '../../../../core/ui/index.dart';
import '../../domain/loan_models.dart';
import '../loans_providers.dart';
import '../widgets/loan_status_chip.dart';

final _date = DateFormat('d MMM yyyy, h:mm a');

/// Loan applications (archive: AdminOverviewScreen). Search toolbar, status chips on "All Applications", and the
/// application cards (initial avatar, applicant, date, amount, product · tenure, status, flags, assigned agent).
/// With a fixed [status] it is one stage of the journey (a nav page). Tapping a card opens the loan.
class LoansQueueScreen extends ConsumerStatefulWidget {
  const LoansQueueScreen({super.key, this.status});

  final LoanStatus? status;

  @override
  ConsumerState<LoansQueueScreen> createState() => _LoansQueueScreenState();
}

class _LoansQueueScreenState extends ConsumerState<LoansQueueScreen> {
  LoanStatus? _filter;
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final fixed = widget.status != null;
    final status = fixed ? widget.status : _filter;
    final provider = loanQueueProvider(status);
    final queue = ref.watch(provider);
    final query = _search.text;

    final cs = Theme.of(context).colorScheme;
    return Material(
      color: cs.surface,
      child: Column(children: [
        Container(
          decoration: BoxDecoration(color: cs.surfaceContainerLowest, border: Border(bottom: BorderSide(color: cs.outlineVariant))),
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          child: Column(children: [
            TextField(
              controller: _search,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                hintText: 'Search name, mobile, loan ID or agent',
                prefixIcon: const Icon(LucideIcons.search, size: 18),
                suffixIcon: query.isEmpty
                    ? null
                    : IconButton(
                        icon: const Icon(LucideIcons.x, size: 16),
                        tooltip: 'Clear search',
                        onPressed: () => setState(_search.clear),
                      ),
              ),
            ),
            if (!fixed) ...[
              const SizedBox(height: 12),
              SizedBox(
                height: 44,
                child: ListView(scrollDirection: Axis.horizontal, children: [
                  _chip('All', null),
                  for (final s in LoanStatus.values) _chip(s.label, s),
                ]),
              ),
            ],
          ]),
        ),
        Expanded(
          child: queue.when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (e, _) => AppErrorState(
              title: 'Could not load loan applications',
              description: e is ApiException ? e.message : 'Please try again.',
              onRetry: () => ref.invalidate(provider),
              retryLabel: 'Retry',
            ),
            data: (state) {
              final items = state.items.where((i) => i.matches(query)).toList();
              return RefreshIndicator(
                color: cs.primary,
                onRefresh: () async {
                  ref.invalidate(provider);
                  await ref.read(provider.future);
                },
                child: items.isEmpty
                    ? ListView(physics: const AlwaysScrollableScrollPhysics(), children: [
                        AppEmptyState(
                          icon: LucideIcons.fileSearch,
                          title: query.isNotEmpty ? 'No Matching Applications' : 'No Loan Applications Found',
                          description: query.isNotEmpty ? 'Try another name, number or loan ID.' : 'Applications in this stage will appear here.',
                          actionLabel: query.isNotEmpty ? 'Clear Search' : null,
                          onAction: query.isNotEmpty ? () => setState(_search.clear) : null,
                        ),
                      ])
                    : ListView.builder(
                        physics: const AlwaysScrollableScrollPhysics(),
                        padding: const EdgeInsets.all(16),
                        itemCount: items.length + (state.hasMore ? 1 : 0),
                        itemBuilder: (context, i) {
                          if (i == items.length) return _LoadMore(state: state, onTap: () => ref.read(provider.notifier).loadMore());
                          return ApplicationCard(item: items[i], onTap: () => context.go(AppRoutes.request(items[i].loanId)));
                        },
                      ),
              );
            },
          ),
        ),
      ]),
    );
  }

  Widget _chip(String label, LoanStatus? value) => Padding(
        padding: const EdgeInsets.only(right: 8),
        child: ChoiceChip(
          label: Text(label),
          selected: _filter == value,
          showCheckmark: false,
          selectedColor: Theme.of(context).colorScheme.primaryContainer,
          onSelected: (_) => setState(() => _filter = value),
        ),
      );
}

/// One application (archive: _ApplicationCard). Public so the customer dossier can reuse it.
class ApplicationCard extends StatelessWidget {
  const ApplicationCard({super.key, required this.item, required this.onTap});

  final LoanListItem item;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final name = (item.applicantName?.isNotEmpty ?? false) ? item.applicantName! : 'Applicant';
    final needsReview = item.status == LoanStatus.underReview && item.checklist.documentsSubmitted && item.openReturns == 0;
    final product = '${item.productTitle.isEmpty ? 'Loan' : item.productTitle} • ${item.tenureMonths}m';
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final muted = cs.onSurfaceVariant;
    final avatar = Container(
      width: 40,
      height: 40,
      decoration: BoxDecoration(color: cs.secondary, borderRadius: BorderRadius.circular(12)),
      alignment: Alignment.center,
      child: Text(name[0].toUpperCase(), style: theme.textTheme.titleSmall?.copyWith(color: cs.onSecondary)),
    );
    final date = Row(mainAxisSize: MainAxisSize.min, children: [
      Icon(LucideIcons.calendar, size: 12, color: muted),
      const SizedBox(width: 4),
      Flexible(
        child: Text(item.createdAt == null ? '' : _date.format(item.createdAt!),
            maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall?.copyWith(color: muted)),
      ),
    ]);
    final flags = [
      LoanStatusChip(item.status),
      if (needsReview) const AppBadge(label: 'Needs review', tone: AppBadgeTone.warning),
      if (item.openReturns > 0) AppBadge(label: '${item.openReturns} sent back', tone: AppBadgeTone.info),
      if (item.overdue) const AppBadge(label: 'Overdue', tone: AppBadgeTone.danger),
      if (item.outstandingPaise != null && item.status == LoanStatus.active)
        AppBadge(label: '${formatPaise(item.outstandingPaise!)} owed', tone: AppBadgeTone.neutral),
    ];

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: AppCard(
        onTap: onTap,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            avatar,
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleSmall),
                const SizedBox(height: 3),
                if (item.applicantPhoneMasked != null)
                  Text(item.applicantPhoneMasked!, style: theme.textTheme.bodySmall?.copyWith(color: muted))
                else
                  date,
              ]),
            ),
            const SizedBox(width: 12),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 130),
              child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                Text(formatPaise(item.principalPaise),
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleMedium?.copyWith(color: cs.primary)),
                const SizedBox(height: 2),
                Text(product, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall?.copyWith(color: muted)),
              ]),
            ),
            const SizedBox(width: 8),
            Icon(LucideIcons.chevronRight, size: 18, color: muted),
          ]),
          const SizedBox(height: 12),
          Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
            ...flags,
            if (item.applicantPhoneMasked != null) Padding(padding: const EdgeInsets.only(left: 4), child: date),
          ]),
          if (item.agentName != null) ...[
            const SizedBox(height: 12),
            const Divider(),
            const SizedBox(height: 12),
            Row(children: [
              Icon(LucideIcons.userCheck, size: 14, color: cs.tertiary),
              const SizedBox(width: 6),
              Expanded(
                child: Text('Agent: ${item.agentName}',
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall?.copyWith(color: cs.tertiary, fontWeight: FontWeight.w600)),
              ),
            ]),
          ],
        ]),
      ),
    );
  }
}
class _LoadMore extends StatelessWidget {
  const _LoadMore({required this.state, required this.onTap});

  final LoanQueueState state;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: state.loadingMore
            ? const Center(child: CircularProgressIndicator())
            : AppButton(label: state.loadMoreFailed ? 'Could not load more — try again' : 'Load more', variant: AppButtonVariant.secondary, onPressed: onTap),
      );
}
