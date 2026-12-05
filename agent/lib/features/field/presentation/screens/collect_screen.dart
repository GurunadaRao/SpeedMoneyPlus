import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/format/money.dart';
import '../../../../core/network/api_client.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/ui/agent_ui.dart';
import '../../domain/collect_plan.dart';
import '../../domain/field_models.dart';
import '../field_providers.dart';

/// Collect the current EMI, in full or partly (the rest moves to the next EMI), by cash, online (Razorpay checkout on this phone), or both.
class CollectScreen extends ConsumerStatefulWidget {
  const CollectScreen({super.key, required this.loanId});
  final String loanId;

  @override
  ConsumerState<CollectScreen> createState() => _CollectScreenState();
}

class _CollectScreenState extends ConsumerState<CollectScreen> {
  final _partial = TextEditingController();
  final _cash = TextEditingController();
  CollectAmount _amount = CollectAmount.full;
  CollectMethod _method = CollectMethod.cash;
  bool _busy = false;
  String? _error;
  Collection? _result;
  bool _paying = false; // checkout open / status check running
  String? _payNotice; // why the online part is still waiting

  String? _key; // same while the entries are unchanged: a retry never takes the cash twice
  String? _keyFor;

  @override
  void dispose() {
    _partial.dispose();
    _cash.dispose();
    super.dispose();
  }

  int? _paise(TextEditingController c) => parseRupeesToPaise(c.text);

  ({CollectionDraft? draft, String? error}) _plan(CollectTarget t) =>
      t.plan(amount: _amount, method: _method, partialPaise: _paise(_partial), cashPaise: _paise(_cash));

  Future<void> _submit(CollectTarget t) async {
    if (_busy) return;
    final (:draft, :error) = _plan(t);
    if (draft == null) return setState(() => _error = error);
    setState(() => _error = null);
    if (!await _confirm(t, draft) || !mounted) return;
    final fingerprint = jsonEncode(draft.toJson());
    if (_keyFor != fingerprint) {
      _key = ApiClient.newIdempotencyKey();
      _keyFor = fingerprint;
    }
    setState(() => _busy = true);
    try {
      final c = await ref.read(collectionRepositoryProvider).collect(draft, idempotencyKey: _key!);
      _invalidate();
      if (mounted) setState(() => _result = c);
    } catch (e) {
      if (mounted) setState(() => _error = errorText(e));
      return;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (mounted) await _openPayment();
  }

  /// Opens Razorpay checkout for the online part. On success the server is asked once whether the order was paid.
  Future<void> _openPayment() async {
    final c = _result;
    final o = c?.online;
    if (_paying || c == null || o == null || !c.awaitingOnline || !o.canOpenCheckout) return;
    setState(() {
      _paying = true;
      _payNotice = null;
    });
    var paid = false;
    try {
      paid = await ref.read(onlineCheckoutProvider).open(
            keyId: o.keyId!,
            gatewayOrderId: o.gatewayOrderId!,
            amountPaise: o.amountPaise,
            description: 'EMI collection ${c.collectionId}',
          );
      if (!paid && mounted) setState(() => _payNotice = 'Payment was not completed. Open payment again, or check payment if the customer already paid.');
    } catch (e) {
      if (mounted) setState(() => _payNotice = errorText(e));
    } finally {
      if (mounted) setState(() => _paying = false);
    }
    if (paid && mounted) await _refreshStatus();
  }

  Future<bool> _confirm(CollectTarget t, CollectionDraft d) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Record this collection?'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            InfoRow('EMI ${t.current.n}${d.carryForward ? ' (partial)' : ''}', formatPaise(d.cashPaise + d.onlinePaise), emphasize: true),
            if (d.cashPaise > 0) InfoRow('Cash now', formatPaise(d.cashPaise)),
            if (d.onlinePaise > 0) InfoRow('Online (UPI / card)', formatPaise(d.onlinePaise)),
            if (d.carryForward) InfoRow('Moves to next EMI', formatPaise(t.carryPaise(d.cashPaise + d.onlinePaise))),
            if (d.onlinePaise > 0) const _Hint('The customer will pay the online part on this phone, by UPI, card or netbanking.'),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Cancel')),
          FilledButton(style: FilledButton.styleFrom(minimumSize: const Size(96, 48)), onPressed: () => Navigator.pop(dialogContext, true), child: const Text('Record')),
        ],
      ),
    );
    return ok == true;
  }

  void _invalidate() {
    ref.invalidate(loanProvider(widget.loanId));
    ref.invalidate(portfolioProvider);
  }

  Future<void> _refreshStatus() async {
    final c = _result;
    if (c == null || _paying) return;
    setState(() => _paying = true);
    try {
      final next = await ref.read(collectionRepositoryProvider).collection(c.collectionId);
      _invalidate();
      if (mounted) setState(() => _result = next);
    } catch (e) {
      if (mounted) showMessage(context, errorText(e));
    } finally {
      if (mounted) setState(() => _paying = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final r = _result;
    if (r != null) return _Receipt(collection: r, notice: _payNotice, busy: _paying, onPay: _openPayment, onRefresh: _refreshStatus);
    final loan = ref.watch(loanProvider(widget.loanId));
    final target = loan.value == null ? null : CollectTarget.of(loan.value!);
    return ScreenPage(
      title: 'Collect',
      bottom: target == null
          ? null
          : FilledButton(
              onPressed: _busy ? null : () => _submit(target),
              child: _busy ? const ButtonSpinner() : const Text('Record collection'),
            ),
      children: [
        AsyncBody<AgentLoan>(
          value: loan,
          onRetry: () => ref.invalidate(loanProvider(widget.loanId)),
          data: (_) => target == null
              ? const EmptyState('Nothing is left to collect on this loan.', kind: AppStateKind.confirmed)
              : _form(context, target),
        ),
      ],
    );
  }

  Widget _form(BuildContext context, CollectTarget t) {
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _TargetPanel(target: t),
      const SectionLabel('Amount'),
      SegmentedButton<CollectAmount>(
        segments: [
          const ButtonSegment(value: CollectAmount.full, label: Text('Full instalment')),
          ButtonSegment(value: CollectAmount.partial, label: const Text('Partial'), enabled: t.canPartial),
        ],
        selected: {_amount},
        onSelectionChanged: (s) => setState(() => _amount = s.single),
      ),
      if (!t.canPartial) const _Hint('This is the last EMI, so it must be paid in full: there is no next EMI to move the rest to.'),
      const SizedBox(height: 12),
      if (_amount == CollectAmount.full)
        InfoRow('Collecting', formatPaise(t.leftPaise), emphasize: true)
      else ...[
        TextField(controller: _partial, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Amount paid now (₹)'), onChanged: (_) => setState(() {})),
        _CarryPreview(target: t, paidPaise: _paise(_partial)),
      ],
      const SectionLabel('Payment method'),
      SegmentedButton<CollectMethod>(
        segments: [for (final m in CollectMethod.values) ButtonSegment(value: m, label: Text(m.label))],
        selected: {_method},
        onSelectionChanged: (s) => setState(() => _method = s.single),
      ),
      if (_method == CollectMethod.both) ...[
        const SizedBox(height: 12),
        TextField(controller: _cash, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Cash part (₹)'), onChanged: (_) => setState(() {})),
        _OnlineRemainder(total: _amount == CollectAmount.full ? t.leftPaise : _paise(_partial), cashPaise: _paise(_cash)),
      ],
      if (_method != CollectMethod.cash) const _Hint('The customer pays the online part on this phone (UPI, card or netbanking). The EMI updates once the payment is confirmed.'),
      if (_error != null) ErrorText(_error!),
    ]);
  }
}

class _TargetPanel extends StatelessWidget {
  const _TargetPanel({required this.target});
  final CollectTarget target;

  @override
  Widget build(BuildContext context) => Panel(
        child: Column(children: [
          InfoRow('EMI ${target.current.n}', 'Due ${formatDay(target.current.dueDate)}'),
          InfoRow('Left on this EMI', formatPaise(target.leftPaise), emphasize: true),
          InfoRow('Total outstanding', formatPaise(target.outstandingPaise)),
        ]),
      );
}

class _CarryPreview extends StatelessWidget {
  const _CarryPreview({required this.target, required this.paidPaise});
  final CollectTarget target;
  final int? paidPaise;

  @override
  Widget build(BuildContext context) {
    final paid = paidPaise;
    final next = target.next;
    if (paid == null || next == null || paid <= 0 || paid >= target.leftPaise) {
      return _Hint('Enter more than ₹0 and less than ${formatPaise(target.leftPaise)}.');
    }
    return _Hint('${formatPaise(target.carryPaise(paid))} will move to the next EMI (due ${formatDay(next.dueDate)}).');
  }
}

class _OnlineRemainder extends StatelessWidget {
  const _OnlineRemainder({required this.total, required this.cashPaise});
  final int? total;
  final int? cashPaise;

  @override
  Widget build(BuildContext context) {
    final t = total;
    final cash = cashPaise;
    if (t == null || cash == null || cash <= 0 || cash >= t) return const _Hint('Online part: the rest, after the cash part.');
    return InfoRow('Online part (UPI / card)', formatPaise(t - cash));
  }
}

class _Hint extends StatelessWidget {
  const _Hint(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(padding: const EdgeInsets.only(top: 8), child: Text(text, style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: AppColors.textSecondary)));
}

class _Receipt extends StatelessWidget {
  const _Receipt({required this.collection, required this.notice, required this.busy, required this.onPay, required this.onRefresh});
  final Collection collection;
  final String? notice;
  final bool busy;
  final VoidCallback onPay;
  final VoidCallback onRefresh;

  @override
  Widget build(BuildContext context) {
    final c = collection;
    final online = c.online;
    final qr = online?.qrImageUrl;
    return ScreenPage(
      title: c.awaitingOnline ? 'Waiting for payment' : 'Collected',
      children: [
        Panel(
          child: Column(children: [
            if (c.cashPaise > 0) InfoRow('Cash received', formatPaise(c.cashPaise)),
            if (c.receiptNo != null) InfoRow('EMI invoice', c.receiptNo!),
            if (c.onlinePaise > 0) InfoRow('Online', '${formatPaise(c.onlinePaise)} · ${c.awaitingOnline ? 'Waiting' : 'Paid'}'),
            InfoRow('Still owed', formatPaise(c.outstandingPaise), emphasize: true),
          ]),
        ),
        if (c.awaitingOnline) ...[
          if (notice != null) _Hint(notice!),
          if (qr != null) ...[
            const SectionLabel('Ask the customer to scan'),
            Center(child: Image.network(qr, width: 240, height: 240, errorBuilder: (_, _, _) => const Text('QR could not be loaded. Tap check payment.'))),
          ],
          const SizedBox(height: 12),
          if (online?.canOpenCheckout ?? false)
            FilledButton(onPressed: busy ? null : onPay, child: busy ? const ButtonSpinner() : const Text('Open payment again')),
          const SizedBox(height: 8),
          OutlinedButton(onPressed: busy ? null : onRefresh, child: const Text('Check payment')),
        ] else
          const Align(alignment: Alignment.centerLeft, child: StatusChip('Complete')),
      ],
    );
  }
}
