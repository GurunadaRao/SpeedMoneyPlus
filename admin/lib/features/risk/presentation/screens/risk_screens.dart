import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/ui/app_empty_state.dart';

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
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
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
              if (a.block) const Padding(padding: EdgeInsets.only(top: 8), child: OpsChip.bad('Blocked: approval is refused')),
              const SizedBox(height: 8),
              if (a.signals.isEmpty) const Text('No warning signals.'),
              for (final s in a.signals)
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: Text(s.label),
                  subtitle: s.detail == null ? null : Text(s.detail!),
                  trailing: Text('+${s.weight}'),
                ),
            ],
            if (_can(ref, OpsPermission.riskRead))
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: () async {
                    await opsRun(context, () async {
                      await ref.read(riskRepositoryProvider).runAssessment(loanId);
                      ref.invalidate(riskAssessmentProvider(loanId));
                    });
                  },
                  child: const Text('Run check again'),
                ),
              ),
          ]),
        ),
      ),
    );
  }
}

/// People and identifiers that are blocked or flagged for review. Raw identifiers are never stored; only a tail.
class WatchlistScreen extends ConsumerWidget {
  const WatchlistScreen({super.key});

  Future<void> _add(BuildContext context, WidgetRef ref) async {
    final done = await showDialog<bool>(context: context, builder: (_) => const _AddWatchDialog());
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
            : ListView(padding: const EdgeInsets.fromLTRB(16, 16, 16, 96), children: [
                for (final e in list)
                  Card(
                    child: ListTile(
                      title: Text('${watchKinds[e.kind] ?? e.kind}${e.tail == null ? '' : '  ${e.tail}'}'),
                      subtitle: Text('${e.reason}\nAdded ${stamp(e.addedAt)}'),
                      isThreeLine: true,
                      leading: e.action == 'block' ? const OpsChip.bad('Block') : const OpsChip.warn('Review'),
                      trailing: canManage
                          ? IconButton(
                              tooltip: 'Remove from watchlist',
                              icon: const Icon(Icons.delete_outline),
                              onPressed: () async {
                                final reason = await askReason(context, title: 'Remove from watchlist?', confirm: 'Remove');
                                if (reason == null || !context.mounted) return;
                                final ok = await opsRun(context, () => ref.read(riskRepositoryProvider).removeWatch(e.fp, reason), success: 'Removed');
                                if (ok) ref.invalidate(watchlistProvider);
                              },
                            )
                          : null,
                    ),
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
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Add to watchlist'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            DropdownButtonFormField<String>(
              isExpanded: true,
              initialValue: _kind,
              decoration: const InputDecoration(labelText: 'Identifier type'),
              items: [for (final e in watchKinds.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
              onChanged: (v) => setState(() => _kind = v ?? _kind),
            ),
            TextField(controller: _value, decoration: const InputDecoration(labelText: 'Value'), onChanged: (_) => setState(() {})),
            DropdownButtonFormField<String>(
              isExpanded: true,
              initialValue: _action,
              decoration: const InputDecoration(labelText: 'When it matches'),
              items: const [DropdownMenuItem(value: 'review', child: Text('Flag for review')), DropdownMenuItem(value: 'block', child: Text('Block approval'))],
              onChanged: (v) => setState(() => _action = v ?? _action),
            ),
            TextField(controller: _reason, maxLength: 300, decoration: const InputDecoration(labelText: 'Reason'), onChanged: (_) => setState(() {})),
          ]),
        ),
        actions: [
          TextButton(onPressed: _busy ? null : () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(onPressed: _valid && !_busy ? _save : null, child: const Text('Add')),
        ],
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
        padding: const EdgeInsets.all(16),
        child: Wrap(spacing: 8, children: [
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
              : ListView(padding: const EdgeInsets.fromLTRB(16, 0, 16, 24), children: [for (final c in list) _ChargebackCard(c, canAct)]),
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
  Widget build(BuildContext context, WidgetRef ref) => Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(child: Text('Payment ${c.paymentId}', style: const TextStyle(fontWeight: FontWeight.w700))),
              switch (c.status) { 'won' => const OpsChip.good('Won'), 'lost' => const OpsChip.bad('Lost'), _ => const OpsChip.warn('Open') },
            ]),
            const SizedBox(height: 4),
            Text('Loan ${c.loanId} · ref ${c.reference} · opened ${stamp(c.openedAt)}'),
            Text(c.reason),
            if (c.resolution != null) Text('Outcome note: ${c.resolution}'),
            if (canAct && c.status == 'open')
              Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                TextButton(onPressed: () => _resolve(context, ref, 'lost'), child: const Text('Lost')),
                FilledButton(onPressed: () => _resolve(context, ref, 'won'), child: const Text('Won')),
              ]),
          ]),
        ),
      );
}

/// Opens a chargeback for a payment id from a payment row. Returns true when opened.
Future<bool> openChargebackDialog(BuildContext context, WidgetRef ref, String paymentId) async {
  final ref_ = TextEditingController();
  final reason = TextEditingController();
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, set) => AlertDialog(
        title: const Text('Open chargeback'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          const Text('The payment is reversed straight away.'),
          TextField(controller: ref_, decoration: const InputDecoration(labelText: 'Bank reference'), onChanged: (_) => set(() {})),
          TextField(controller: reason, maxLength: 300, decoration: const InputDecoration(labelText: 'Reason'), onChanged: (_) => set(() {})),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: ref_.text.trim().length >= 3 && reason.text.trim().length >= 5 ? () => Navigator.pop(ctx, true) : null, child: const Text('Open')),
        ],
      ),
    ),
  );
  if (ok != true || !context.mounted) return false;
  final done = await opsRun(context, () => ref.read(riskRepositoryProvider).openChargeback(paymentId, reason: reason.text.trim(), reference: ref_.text.trim()), success: 'Chargeback opened');
  if (done) ref.invalidate(chargebacksProvider);
  return done;
}
