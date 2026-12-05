import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/format/money.dart';
import '../../../../core/router/app_routes.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/ui/index.dart';
import '../../domain/console_models.dart';
import '../console_providers.dart';

/// Home dashboard (archive: AdminHomeScreen "Financial Flow & Collections"): KPI cards, collection efficiency, the work
/// queues that need a person, the live repayment stream and quick operations. Every tile opens the page behind it.
class OverviewScreen extends ConsumerWidget {
  const OverviewScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final overview = ref.watch(overviewProvider);
    final kpis = ref.watch(kpisProvider);
    final isMobile = MediaQuery.sizeOf(context).width < 700;
    final loading = overview.isLoading || kpis.isLoading;

    return RefreshIndicator(
      onRefresh: () async => refreshConsole(ref),
      child: ListView(
        padding: EdgeInsets.all(isMobile ? 16 : 24),
        children: [
          _Header(loading: loading, onSync: () => refreshConsole(ref)),
          const SizedBox(height: 18),
          if (kpis.hasError)
            _ErrorCard(message: consoleError(kpis.error!), onRetry: () => ref.invalidate(kpisProvider))
          else if (kpis.value != null) ...[
            _KpiGrid(k: kpis.value!, isMobile: isMobile),
            const SizedBox(height: 16),
            _EfficiencyCard(k: kpis.value!),
            const SizedBox(height: 16),
          ],
          overview.when(
            loading: () => const Padding(padding: EdgeInsets.all(32), child: Center(child: CircularProgressIndicator())),
            error: (e, _) => _ErrorCard(message: consoleError(e), onRetry: () => ref.invalidate(overviewProvider)),
            data: (o) => _WorkQueues(o: o, isMobile: isMobile),
          ),
          if (kpis.value != null) ...[
            const SizedBox(height: 16),
            _RepaymentStream(payments: kpis.value!.recentPayments),
          ],
          const SizedBox(height: 16),
          const _QuickOperations(),
        ],
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.loading, required this.onSync});

  final bool loading;
  final VoidCallback onSync;

  @override
  Widget build(BuildContext context) {
    return Row(children: [
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Financial Flow & Collections', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 2),
          Text('Updated ${DateFormat('d MMM, h:mm a').format(DateTime.now())}',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
        ]),
      ),
      AppButton(
        label: 'Sync',
        icon: LucideIcons.refreshCw,
        variant: AppButtonVariant.secondary,
        isLoading: loading,
        onPressed: loading ? null : onSync,
      ),
    ]);
  }
}

class _KpiGrid extends StatelessWidget {
  const _KpiGrid({required this.k, required this.isMobile});

  final AdminKpis k;
  final bool isMobile;

  @override
  Widget build(BuildContext context) {
    final cards = [
      _KpiCard(
        title: 'OUTSTANDING PORTFOLIO',
        value: formatPaise(k.outstandingPaise),
        subtitle: '${k.activeLoans} active loans',
        icon: LucideIcons.wallet,
        color: AppColors.secondary,
        bg: AppColors.secondaryContainer,
        onTap: () => context.go(AppRoutes.active),
      ),
      _KpiCard(
        title: 'COLLECTED TODAY',
        value: formatPaise(k.collectedTodayPaise),
        subtitle: '${k.paymentsToday} payments',
        icon: LucideIcons.circleCheck,
        color: AppColors.primary,
        bg: AppColors.primaryContainer,
        onTap: () => context.go(AppRoutes.active),
      ),
      _KpiCard(
        title: 'NEW APPLICATIONS',
        value: '${k.newApplicationsToday}',
        subtitle: 'Started today',
        icon: LucideIcons.fileText,
        color: AppColors.warning,
        bg: AppColors.warningContainer,
        onTap: () => context.go(AppRoutes.requests),
      ),
      _KpiCard(
        title: 'OVERDUE / AT RISK',
        value: formatPaise(k.overdueOutstandingPaise),
        subtitle: '${k.overdueLoans} loans · PAR ${formatBps(k.parBps)}',
        icon: LucideIcons.triangleAlert,
        color: AppColors.danger,
        bg: AppColors.dangerContainer,
        onTap: () => context.go(AppRoutes.active),
      ),
    ];
    return AppTileGrid(children: cards);
  }
}

class _KpiCard extends StatelessWidget {
  const _KpiCard({required this.title, required this.value, required this.subtitle, required this.icon, required this.color, required this.bg, required this.onTap});

  final String title;
  final String value;
  final String subtitle;
  final IconData icon;
  final Color color;
  final Color bg;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    return Semantics(
      button: true,
      label: '$title $value, $subtitle',
      excludeSemantics: true,
      child: AppCard(
        onTap: onTap,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(10)),
              child: Icon(icon, size: 16, color: color),
            ),
            Icon(LucideIcons.chevronRight, size: 14, color: muted),
          ]),
          const Spacer(),
          Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.labelSmall?.copyWith(color: muted, letterSpacing: 0.6)),
          const SizedBox(height: 4),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(value, style: theme.textTheme.titleLarge?.copyWith(color: color)),
          ),
          const SizedBox(height: 4),
          Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall?.copyWith(color: muted)),
        ]),
      ),
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({required this.title, required this.icon, required this.child, this.trailing});

  final String title;
  final IconData icon;
  final Widget child;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) =>
      AppPanel(title: title, icon: icon, trailing: trailing, margin: EdgeInsets.zero, child: child);
}
class _EfficiencyCard extends StatelessWidget {
  const _EfficiencyCard({required this.k});

  final AdminKpis k;

  @override
  Widget build(BuildContext context) {
    final pct = k.recoveryPercent;
    return _Card(
      title: 'Collection Efficiency',
      icon: LucideIcons.chartLine,
      trailing: Text('${pct.toStringAsFixed(1)}%', style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700, color: Theme.of(context).colorScheme.primary)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: LinearProgressIndicator(value: pct / 100, minHeight: 8, backgroundColor: AppColors.surfaceContainer, color: AppColors.primary),
        ),
        const SizedBox(height: 12),
        Wrap(spacing: 20, runSpacing: 8, children: [
          _Figure('Lent out', formatPaise(k.disbursedPaise)),
          _Figure('Collected', formatPaise(k.collectedPaise)),
          _Figure('Cash with agents', formatPaise(k.cashInHandPaise)),
          _Figure('Handovers to confirm', '${k.pendingHandovers}'),
        ]),
      ]),
    );
  }
}

class _Figure extends StatelessWidget {
  const _Figure(this.label, this.value);

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
        const SizedBox(height: 2),
        Text(value, style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
      ]);
}

/// What needs a person right now, from the loan counts. Each row opens the matching queue.
class _WorkQueues extends StatelessWidget {
  const _WorkQueues({required this.o, required this.isMobile});

  final AdminOverview o;
  final bool isMobile;

  @override
  Widget build(BuildContext context) {
    final rows = [
      ('Awaiting review', 'Documents submitted, decision needed', o.awaitingReview, LucideIcons.clock, AppColors.warning, AppRoutes.underReview),
      ('Bank to verify', 'Approved, bank details to check', o.bankToVerify, LucideIcons.landmark, AppColors.secondary, AppRoutes.approved),
      ('Ready for payout', 'Signed, waiting for disbursement', o.readyForPayout, LucideIcons.banknote, AppColors.primary, AppRoutes.approved),
      ('Overdue', 'Active loans past their due date', o.overdue, LucideIcons.triangleAlert, AppColors.danger, AppRoutes.active),
    ];
    return _Card(
      title: 'Work Queues',
      icon: LucideIcons.listChecks,
      child: Column(children: [
        for (final (i, r) in rows.indexed) ...[
          if (i > 0) const Divider(height: 16),
          Semantics(
            button: true,
            label: '${r.$1}: ${r.$3}',
            excludeSemantics: true,
            child: InkWell(
              onTap: () => context.go(r.$6),
              borderRadius: BorderRadius.circular(10),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(color: r.$5.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(10)),
                    child: Icon(r.$4, size: 16, color: r.$5),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(r.$1, style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                      Text(r.$2, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
                    ]),
                  ),
                  Text('${r.$3}', style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700, color: r.$3 > 0 ? r.$5 : Theme.of(context).colorScheme.onSurfaceVariant)),
                  const SizedBox(width: 6),
                  const Icon(LucideIcons.chevronRight, size: 14, color: AppColors.textSecondary),
                ]),
              ),
            ),
          ),
        ],
      ]),
    );
  }
}

class _RepaymentStream extends StatelessWidget {
  const _RepaymentStream({required this.payments});

  final List<RecentPayment> payments;

  static const _channels = {'upi': 'UPI', 'cash': 'Cash', 'card': 'Card', 'netbanking': 'Net banking', 'bank_transfer': 'Bank transfer', 'nach': 'Auto-debit'};

  @override
  Widget build(BuildContext context) {
    return _Card(
      title: 'Live Repayment Stream',
      icon: LucideIcons.activity,
      child: payments.isEmpty
          ? Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Center(child: Text('No repayment transactions recorded yet', style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant))),
            )
          : Column(children: [
              for (final (i, p) in payments.indexed) ...[
                if (i > 0) const Divider(height: 16),
                InkWell(
                  onTap: p.loanId.isEmpty ? null : () => context.go(AppRoutes.request(p.loanId)),
                  child: Row(children: [
                    const CircleAvatar(radius: 16, backgroundColor: AppColors.primaryContainer, child: Icon(LucideIcons.arrowDownLeft, size: 15, color: AppColors.primary)),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(p.receiptNo ?? 'Payment', maxLines: 1, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                        Text(
                          '${_channels[p.channel] ?? p.channel} · ${p.at == null ? '' : DateFormat('d MMM, h:mm a').format(p.at!)}',
                          style: Theme.of(context).textTheme.bodySmall?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
                        ),
                      ]),
                    ),
                    Text('+${formatPaise(p.amountPaise)}', style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700, color: Theme.of(context).colorScheme.primary)),
                  ]),
                ),
              ],
            ]),
    );
  }
}

class _QuickOperations extends StatelessWidget {
  const _QuickOperations();

  @override
  Widget build(BuildContext context) {
    final ops = [
      ('Applications', LucideIcons.fileStack, AppRoutes.requests),
      ('Loan Products', LucideIcons.package, AppRoutes.products),
      ('Home Banners', LucideIcons.images, AppRoutes.banners),
      ('Audit Ledger', LucideIcons.history, AppRoutes.audit),
    ];
    return _Card(
      title: 'Financial Operations',
      icon: LucideIcons.zap,
      child: Wrap(spacing: 10, runSpacing: 10, children: [
        for (final (label, icon, route) in ops)
          ActionChip(
            avatar: Icon(icon, size: 15, color: AppColors.primary),
            label: Text(label, style: Theme.of(context).textTheme.labelMedium),
            onPressed: () => context.go(route),
          ),
      ]),
    );
  }
}

class _ErrorCard extends StatelessWidget {
  const _ErrorCard({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => AppAlert(
        title: message,
        tone: AppAlertTone.danger,
        action: TextButton(onPressed: onRetry, child: const Text('Retry')),
      );
}