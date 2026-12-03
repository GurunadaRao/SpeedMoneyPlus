import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/format/money.dart';
import '../../../../core/router/app_router.dart';
import '../../../../core/ui/agent_ui.dart';
import '../../domain/field_models.dart';
import '../field_providers.dart';

/// Today's work: cash in hand, what needs a follow-up now, the month so far, and the conduct reminder.
class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final portfolio = ref.watch(portfolioProvider);
    final follow = ref.watch(followUpsProvider);
    final perf = ref.watch(performanceProvider);
    final conduct = ref.watch(conductProvider);

    Future<void> refresh() async {
      ref.invalidate(portfolioProvider);
      ref.invalidate(followUpsProvider);
      ref.invalidate(performanceProvider);
      ref.invalidate(conductProvider);
    }

    return TabPage(
      onRefresh: refresh,
      children: [
        if (conduct.asData?.value case final c? when !c.acknowledged)
          Panel(
            child: Row(children: [
              const Icon(Icons.rule_folder_outlined),
              const SizedBox(width: 12),
              const Expanded(child: Text('Please read and accept the field conduct guidelines.')),
              const SizedBox(width: 4),
              TextButton(onPressed: () => context.push(AppRoutes.conduct), child: const Text('Read')),
            ]),
          ),
        const SectionLabel('My portfolio'),
        AsyncBody<Portfolio>(
          value: portfolio,
          onRetry: () => ref.invalidate(portfolioProvider),
          data: (p) {
            final overdue = p.loans.where((l) => l.overdue).length;
            return Panel(
              child: Column(children: [
                InfoRow('Loans assigned', '${p.loans.length}'),
                InfoRow('Overdue', '$overdue'),
                InfoRow('Cash in hand', formatPaise(p.cashInHandPaise), emphasize: true),
              ]),
            );
          },
        ),
        const SectionLabel('Follow up today'),
        AsyncBody<FollowUps>(
          value: follow,
          onRetry: () => ref.invalidate(followUpsProvider),
          data: (f) => Panel(
            child: f.count == 0
                ? const Text('Nothing is due. Nice work.')
                : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    InfoRow('Promises to collect', '${f.promises.length}'),
                    InfoRow('Customers to revisit', '${f.followUps.length}'),
                    const SizedBox(height: 8),
                    FilledButton.tonal(onPressed: () => context.push(AppRoutes.followUps), child: const Text('See the list')),
                  ]),
          ),
        ),
        const SectionLabel('This month'),
        AsyncBody<Performance>(
          value: perf,
          onRetry: () => ref.invalidate(performanceProvider),
          data: (p) => Panel(
            child: Column(children: [
              InfoRow('Collected', formatPaise(p.collectedPaise), emphasize: true),
              InfoRow('Visits', '${p.visits}'),
              if (p.target?.collectionPct != null) InfoRow('Collection target', '${p.target!.collectionPct}%'),
              TextButton(onPressed: () => context.push(AppRoutes.performance), child: const Text('Targets & performance')),
            ]),
          ),
        ),
      ],
    );
  }
}

/// Promises due and customers to revisit, each opening the loan.
class FollowUpsScreen extends ConsumerWidget {
  const FollowUpsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final value = ref.watch(followUpsProvider);
    return ScreenPage(
      title: 'Follow-ups',
      onRefresh: () async => ref.invalidate(followUpsProvider),
      children: [
        AsyncBody<FollowUps>(
          value: value,
          onRetry: () => ref.invalidate(followUpsProvider),
          data: (f) {
            if (f.count == 0) return const EmptyState('Nothing is due today.');
            return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (f.promises.isNotEmpty) const SectionLabel('Promised to pay'),
              for (final p in f.promises)
                ListRow(
                  title: formatPaise(p.amountPaise),
                  subtitle: 'Promised for ${formatDay(p.promiseDate)} · ${p.loanId}',
                  onTap: () => context.push(AppRoutes.loan(p.loanId)),
                ),
              if (f.followUps.isNotEmpty) const SectionLabel('Visit again'),
              for (final v in f.followUps)
                ListRow(
                  title: v.outcome.label,
                  subtitle: 'Follow up ${formatDay(v.followUpOn)} · ${v.loanId}${v.note == null ? '' : '\n${v.note}'}',
                  onTap: () => context.push(AppRoutes.loan(v.loanId)),
                ),
            ]);
          },
        ),
      ],
    );
  }
}
