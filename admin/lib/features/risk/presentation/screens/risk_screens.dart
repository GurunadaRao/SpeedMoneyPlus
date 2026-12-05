import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/theme/app_tokens.dart';
import '../../../../core/ui/index.dart';

import '../../../auth/presentation/auth_providers.dart';
import '../../../ops_common/ops_common.dart';
import '../../domain/risk_models.dart';
import '../risk_providers.dart';

bool _can(WidgetRef ref, String permission) => opsCan(ref.watch(adminProfileProvider).value?.role, permission);

OpsChip _band(String band) => switch (band) {
      'high' => const OpsChip.bad('High risk'),
      'medium' => const OpsChip.warn('Medium risk'),
      _ => const OpsChip.good('Low risk'),
    };

/// Risk assessment of one loan: score, band and the signals behind it. Embed it in the loan detail page.
class LoanRiskPanel extends ConsumerWidget {
  const LoanRiskPanel({super.key, required this.loanId});
  final String loanId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final value = ref.watch(riskAssessmentProvider(loanId));
    return AppCard(
      child: OpsBody<RiskAssessment?>(
          value: value,
          onRetry: () => ref.invalidate(riskAssessmentProvider(loanId)),
          data: (a) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            OpsSection('Risk check', trailing: a == null ? null : _band(a.band)),
            if (a == null)
              const Text('No risk check has run for this application yet.')
            else ...[
              OpsRow('Score', '${a.score} / 100', bold: true),
              OpsRow('Last checked', stamp(a.assessedAt)),
              if (a.block) const Padding(padding: EdgeInsets.only(top: AppSpacing.xs), child: OpsChip.bad('Blocked: approval is refused')),
              const SizedBox(height: AppSpacing.xs),
              if (a.signals.isEmpty) const Text('No warning signals.'),
              for (final s in a.signals) _SignalRow(s),
            ],
            if (_can(ref, OpsPermission.riskRead))
              Align(
                alignment: Alignment.centerRight,
                child: AppButton(
                  label: 'Run check again',
                  variant: AppButtonVariant.ghost,
                  onPressed: () async {
                    await opsRun(context, () async {
                      await ref.read(riskRepositoryProvider).runAssessment(loanId);
                      ref.invalidate(riskAssessmentProvider(loanId));
                    });
                  },
                ),
              ),
          ]),
      ),
    );
  }
}

class _SignalRow extends StatelessWidget {
  const _SignalRow(this.s);
  final RiskSignal s;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(s.label, style: theme.textTheme.bodyMedium),
            if (s.detail != null) Text(s.detail!, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
          ]),
        ),
        const SizedBox(width: AppSpacing.sm),
        Text('+${s.weight}', style: theme.textTheme.titleSmall),
      ]),
    );
  }
}

/// People and identifiers that are blocked or flagged for review. Raw identifiers are never stored; only a tail.
class WatchlistScreen extends ConsumerWidget {
  const WatchlistScreen({super.key});

  Future<void> _add(BuildContext context, WidgetRef ref) async {
    final done = await showDialog<bool>(context: context, builder: (dialogContext) => const _AddWatchDialog());
    if (done == true) ref.invalidate(watchlistProvider);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final canManage = _can(ref, OpsPermission.riskManage);
    return Scaffold(
      backgroundColor: Colors.transparent,
      floatingActionButton: canManage ? FloatingActionButton.extended(onPressed: () => _add(context, ref), icon: const Icon(Icons.add), label: const Text('Add entry')) : null,
      body: OpsBody<List<WatchEntry>>(
        value: ref.watch(watchlistProvider),
        onRetry: () => ref.invalidate(watchlistProvider),
        data: (list) => list.isEmpty
            ? const Center(child: AppEmptyState(icon: LucideIcons.shieldCheck, title: 'The watchlist is empty.', description: 'Add a phone, PAN or account to flag it at approval.'))
            : ListView(padding: const EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.md, AppSpacing.md, 96), children: [
                for (final e in list)
                  AppCard(
                    margin: const EdgeInsets.only(bottom: AppSpacing.sm),
                    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          e.action == 'block' ? const OpsChip.bad('Block') : const OpsChip.warn('Review'),
                          const SizedBox(height: AppSpacing.xs),
                          Text('${watchKinds[e.kind] ?? e.kind}${e.tail == null ? '' : '  ${e.tail}'}', style: Theme.of(context).textTheme.titleSmall),
                          const SizedBox(height: AppSpacing.xxs),
                          Text(e.reason),
                          Text('Added ${stamp(e.addedAt)}',
                              style: Theme.of(context).textTheme.bodySmall?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
                        ]),
                      ),
                      if (canManage)
                        IconButton(
                          tooltip: 'Remove from watchlist',
                          icon: Icon(Icons.delete_outline, color: Theme.of(context).colorScheme.error),
                          onPressed: () async {
                            final reason = await askReason(context, title: 'Remove from watchlist?', confirm: 'Remove');
                            if (reason == null || !context.mounted) return;
                            final ok = await opsRun(context, () => ref.read(riskRepositoryProvider).removeWatch(e.fp, reason), success: 'Removed');
                            if (ok) ref.invalidate(watchlistProvider);
                          },
                        ),
                    ]),
                  ),
              ]),
      ),
    );
  }
}

class _AddWatchDialog extends ConsumerStatefulWidget {
  const _AddWatchDialog();

  @override
  ConsumerState<_AddWatchDialog> createState() => _AddWatchDialogState();
}

class _AddWatchDialogState extends ConsumerState<_AddWatchDialog> {
  final _value = TextEditingController();
  final _reason = TextEditingController();
  String _kind = 'pan';
  String _action = 'review';
  bool _busy = false;

  bool get _valid => _value.text.trim().length >= 3 && _reason.text.trim().length >= 5;

  Future<void> _save() async {
    setState(() => _busy = true);
    final ok = await opsRun(
      context,
      () => ref.read(riskRepositoryProvider).addWatch(kind: _kind, value: _value.text.trim(), action: _action, reason: _reason.text.trim()),
      success: 'Added to the watchlist',
    );
    if (!mounted) return;
    if (ok) {
      Navigator.pop(context, true);
    } else {
      setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => AppFormDialog(
        title: 'Add to watchlist',
        confirmLabel: 'Add',
        busy: _busy,
        onConfirm: _valid && !_busy ? _save : null,
        content: Column(mainAxisSize: MainAxisSize.min, children: [
            DropdownButtonFormField<String>(
              isExpanded: true,
              initialValue: _kind,
              decoration: const InputDecoration(labelText: 'Identifier type'),
              items: [for (final e in watchKinds.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
              onChanged: (v) => setState(() => _kind = v ?? _kind),
            ),
            const SizedBox(height: AppSpacing.sm),
            AppTextField(label: 'Value', controller: _value, onChanged: (_) => setState(() {})),
            const SizedBox(height: AppSpacing.sm),
            DropdownButtonFormField<String>(
              isExpanded: true,
              initialValue: _action,
              decoration: const InputDecoration(labelText: 'When it matches'),
              items: const [DropdownMenuItem(value: 'review', child: Text('Flag for review')), DropdownMenuItem(value: 'block', child: Text('Block approval'))],
              onChanged: (v) => setState(() => _action = v ?? _action),
            ),
            const SizedBox(height: AppSpacing.sm),
            AppTextField(label: 'Reason', controller: _reason, maxLength: 300, onChanged: (_) => setState(() {})),
          ]),
      );
}

/// Disputed card/UPI payments. Opening one reverses the payment at once; the outcome is recorded when the bank decides.
class ChargebacksScreen extends ConsumerWidget {
  const ChargebacksScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final filter = ref.watch(chargebackFilterProvider);
    final canAct = _can(ref, OpsPermission.paymentsReverse);
    return Column(children: [
      Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Wrap(spacing: AppSpacing.xs, runSpacing: AppSpacing.xs, children: [
          for (final f in const [(null, 'All'), ('open', 'Open'), ('won', 'Won'), ('lost', 'Lost')])
            ChoiceChip(label: Text(f.$2), selected: filter == f.$1, onSelected: (_) => ref.read(chargebackFilterProvider.notifier).set(f.$1)),
        ]),
      ),
      Expanded(
        child: OpsBody<List<Chargeback>>(
          value: ref.watch(chargebacksProvider),
          onRetry: () => ref.invalidate(chargebacksProvider),
          data: (list) => list.isEmpty
              ? const Center(child: AppEmptyState(icon: LucideIcons.receipt, title: 'No chargebacks.', description: 'Disputed payments will appear here.'))
              : ListView(padding: const EdgeInsets.fromLTRB(AppSpacing.md, 0, AppSpacing.md, AppSpacing.lg), children: [for (final c in list) _ChargebackCard(c, canAct)]),
        ),
      ),
    ]);
  }
}

class _ChargebackCard extends ConsumerWidget {
  const _ChargebackCard(this.c, this.canAct);
  final Chargeback c;
  final bool canAct;

  Future<void> _resolve(BuildContext context, WidgetRef ref, String outcome) async {
    final note = await askReason(context, title: outcome == 'won' ? 'Mark as won?' : 'Mark as lost?', hint: 'Note (at least 5 characters)');
    if (note == null || !context.mounted) return;
    final ok = await opsRun(context, () => ref.read(riskRepositoryProvider).resolveChargeback(c.id, outcome: outcome, note: note), success: 'Recorded');
    if (ok) ref.invalidate(chargebacksProvider);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    return AppCard(
      margin: const EdgeInsets.only(bottom: AppSpacing.sm),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: Text('Payment ${c.paymentId}', style: theme.textTheme.titleSmall)),
          const SizedBox(width: AppSpacing.xs),
          switch (c.status) { 'won' => const OpsChip.good('Won'), 'lost' => const OpsChip.bad('Lost'), _ => const OpsChip.warn('Open') },
        ]),
        const SizedBox(height: AppSpacing.xxs),
        Text('Loan ${c.loanId} · ref ${c.reference} · opened ${stamp(c.openedAt)}', style: muted),
        const SizedBox(height: AppSpacing.xxs),
        Text(c.reason),
        if (c.resolution != null) Text('Outcome note: ${c.resolution}', style: muted?.copyWith(fontStyle: FontStyle.italic)),
        if (canAct && c.status == 'open')
          Padding(
            padding: const EdgeInsets.only(top: AppSpacing.sm),
            child: Wrap(alignment: WrapAlignment.end, spacing: AppSpacing.xs, runSpacing: AppSpacing.xs, children: [
              AppButton(label: 'Lost', variant: AppButtonVariant.dangerOutlined, onPressed: () => _resolve(context, ref, 'lost')),
              AppButton(label: 'Won', onPressed: () => _resolve(context, ref, 'won')),
            ]),
          ),
      ]),
    );
  }
}

/// Opens a chargeback for a payment id from a payment row. Returns true when opened.
Future<bool> openChargebackDialog(BuildContext context, WidgetRef ref, String paymentId) async {
  final ref_ = TextEditingController();
  final reason = TextEditingController();
  final ok = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => StatefulBuilder(
      builder: (_, set) => AppFormDialog(
        title: 'Open chargeback',
        confirmLabel: 'Open',
        onConfirm: ref_.text.trim().length >= 3 && reason.text.trim().length >= 5 ? () => Navigator.pop(dialogContext, true) : null,
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('The payment is reversed straight away.'),
          const SizedBox(height: AppSpacing.md),
          AppTextField(label: 'Bank reference', controller: ref_, onChanged: (_) => set(() {})),
          const SizedBox(height: AppSpacing.sm),
          AppTextField(label: 'Reason', controller: reason, maxLength: 300, onChanged: (_) => set(() {})),
        ]),
      ),
    ),
  );
  if (ok != true || !context.mounted) return false;
  final done = await opsRun(context, () => ref.read(riskRepositoryProvider).openChargeback(paymentId, reason: reason.text.trim(), reference: ref_.text.trim()), success: 'Chargeback opened');
  if (done) ref.invalidate(chargebacksProvider);
  return done;
}
