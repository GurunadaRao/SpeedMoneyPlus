import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/format/money.dart';
import '../../../../core/router/app_router.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/ui/agent_ui.dart';
import '../../domain/field_models.dart';
import '../field_providers.dart';
import '../widgets/loan_row_card.dart';

/// The agent's day at a glance: what is outstanding, the month so far, the cash in hand, who to follow up and who is late.
class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  static const _attentionLimit = 5;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final portfolio = ref.watch(portfolioProvider);
    final follow = ref.watch(followUpsProvider);
    final perf = ref.watch(performanceProvider).asData?.value;
    final today = todayIso();

    Future<void> refresh() async {
      ref.invalidate(portfolioProvider);
      ref.invalidate(followUpsProvider);
      ref.invalidate(performanceProvider);
    }

    return TabPage(
      onRefresh: refresh,
      children: [
        AsyncBody<Portfolio>(
          value: portfolio,
          onRetry: () => ref.invalidate(portfolioProvider),
          data: (p) {
            final overdue = p.filter(today: today, bucket: DueBucket.overdue);
            final target = perf?.target;
            return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              _Hero(portfolio: p, overdue: overdue.length),
              const SizedBox(height: 16),
              _pair(
                _Stat('Customers', '${p.loans.length}', Icons.groups_outlined),
                _Stat('Cash in hand', formatPaise(p.cashInHandPaise), Icons.savings_outlined, onTap: () => context.go(AppRoutes.collections)),
              ),
              _pair(
                _Stat('Collected this month', perf == null ? '—' : formatPaise(perf.collectedPaise), Icons.payments_outlined,
                    caption: target?.collectionPct == null ? null : '${target!.collectionPct}% of target', onTap: () => context.go(AppRoutes.performance)),
                _Stat('Visits this month', perf == null ? '—' : '${perf.visits}', Icons.directions_walk,
                    caption: target == null ? null : 'of ${target.visits}', onTap: () => context.go(AppRoutes.performance)),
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
                          FilledButton.tonal(onPressed: () => context.go(AppRoutes.followUps), child: const Text('See the list')),
                        ]),
                ),
              ),
              const SectionLabel('Needs attention'),
              if (overdue.isEmpty) const Panel(child: Text('No overdue customers. Nice work.')),
              for (final l in overdue.take(_attentionLimit)) LoanRowCard(loan: l, today: today),
              if (overdue.length > _attentionLimit)
                TextButton(onPressed: () => context.go(AppRoutes.collectQueue), child: Text('See all ${overdue.length} overdue')),
            ]);
          },
        ),
      ],
    );
  }
}

/// Two cards side by side, each as tall as the taller one's content.
Widget _pair(Widget a, Widget b) => IntrinsicHeight(
      child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [Expanded(child: a), const SizedBox(width: kGap), Expanded(child: b)]),
    );

class _Hero extends StatelessWidget {
  const _Hero({required this.portfolio, required this.overdue});
  final Portfolio portfolio;
  final int overdue;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    const onDark = Colors.white;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: const LinearGradient(colors: [AppColors.primaryDark, AppColors.primary]),
        borderRadius: BorderRadius.circular(AppColors.radiusM),
      ),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Outstanding', style: t.labelLarge?.copyWith(color: onDark.withValues(alpha: 0.75))),
          const SizedBox(height: 4),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(formatPaise(portfolio.outstandingPaise), style: t.headlineMedium?.copyWith(color: onDark, fontWeight: FontWeight.w800)),
          ),
          const SizedBox(height: 4),
          Text('${portfolio.loans.length} customers  •  $overdue overdue', style: t.bodyMedium?.copyWith(color: onDark.withValues(alpha: 0.75))),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: () => context.go(AppRoutes.collectQueue),
            style: FilledButton.styleFrom(backgroundColor: onDark, foregroundColor: AppColors.primaryDark, minimumSize: const Size(0, 44)),
            child: const Text('Start collecting'),
          ),
        ]),
      ),
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat(this.label, this.value, this.icon, {this.caption, this.onTap});
  final String label;
  final String value;
  final IconData icon;
  final String? caption;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Panel(
      onTap: onTap,
      padding: const EdgeInsets.all(14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(icon, size: 16, color: AppColors.primary),
          const SizedBox(width: 6),
          Expanded(child: Text(label, style: t.bodySmall?.copyWith(color: AppColors.textMuted), maxLines: 2, overflow: TextOverflow.ellipsis)),
        ]),
        const SizedBox(height: 6),
        FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Text(value, style: t.titleLarge?.copyWith(fontWeight: FontWeight.w800))),
        if (caption != null) Text(caption!, style: t.bodySmall?.copyWith(color: AppColors.textMuted), maxLines: 1, overflow: TextOverflow.ellipsis),
      ]),
    );
  }
}

/// Promises due and customers to revisit, each opening the loan.
class FollowUpsScreen extends ConsumerWidget {
  const FollowUpsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final value = ref.watch(followUpsProvider);
    return TabPage(
      onRefresh: () async => ref.invalidate(followUpsProvider),
      children: [
        AsyncBody<FollowUps>(
          value: value,
          onRetry: () => ref.invalidate(followUpsProvider),
          data: (f) {
            if (f.count == 0) {
              return const EmptyState('Nothing is due today.', kind: AppStateKind.confirmed);
            }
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
