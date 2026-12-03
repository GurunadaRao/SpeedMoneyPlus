import 'package:material_ui/material_ui.dart';

import '../../../../core/format/money.dart';
import '../../domain/finance_ops_models.dart';

/// What the person typed into the "ask for a waiver or write-off" form. A write-off carries no amount.
typedef AdjustmentInput = ({String loanId, AdjustmentKind kind, int? amountPaise, String reason});

/// What the person typed into the refund form. A null amount refunds the whole payment.
typedef RefundInput = ({int? amountPaise, String reason});

final _loanId = RegExp(r'^ln_[A-Za-z0-9]{6,}$');

Future<AdjustmentInput?> showAdjustmentRequestDialog(BuildContext context, {String? loanId}) =>
    showDialog<AdjustmentInput>(context: context, builder: (_) => _AdjustmentDialog(loanId: loanId));

Future<RefundInput?> showRefundDialog(BuildContext context, {required String gatewayPaymentId, required int paymentPaise}) =>
    showDialog<RefundInput>(context: context, builder: (_) => _RefundDialog(gatewayPaymentId: gatewayPaymentId, paymentPaise: paymentPaise));

class _AdjustmentDialog extends StatefulWidget {
  const _AdjustmentDialog({this.loanId});
  final String? loanId;

  @override
  State<_AdjustmentDialog> createState() => _AdjustmentDialogState();
}

class _AdjustmentDialogState extends State<_AdjustmentDialog> {
  late final _loan = TextEditingController(text: widget.loanId);
  final _amount = TextEditingController();
  final _reason = TextEditingController();
  AdjustmentKind _kind = AdjustmentKind.waiver;
  String? _error;

  @override
  void dispose() {
    _loan.dispose();
    _amount.dispose();
    _reason.dispose();
    super.dispose();
  }

  void _submit() {
    final loan = _loan.text.trim();
    final reason = _reason.text.trim();
    int? paise;
    if (!_loanId.hasMatch(loan)) return setState(() => _error = 'Enter the loan id (starts with ln_).');
    if (_kind == AdjustmentKind.waiver) {
      paise = parseRupeesToPaise(_amount.text);
      if (paise == null || paise < 1) return setState(() => _error = 'Enter the amount to waive in rupees.');
    }
    if (reason.length < 10) return setState(() => _error = 'Give a reason of at least 10 characters.');
    Navigator.pop(context, (loanId: loan, kind: _kind, amountPaise: paise, reason: reason));
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Request a waiver or write-off'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            TextField(controller: _loan, decoration: const InputDecoration(labelText: 'Loan id', border: OutlineInputBorder())),
            const SizedBox(height: 12),
            SegmentedButton<AdjustmentKind>(
              segments: [for (final k in AdjustmentKind.values) ButtonSegment(value: k, label: Text(k.label))],
              selected: {_kind},
              onSelectionChanged: (s) => setState(() => _kind = s.first),
            ),
            const SizedBox(height: 12),
            if (_kind == AdjustmentKind.waiver)
              TextField(controller: _amount, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Amount to waive (₹)', border: OutlineInputBorder()))
            else
              const Text('A write-off clears whatever is still owed. It is only allowed on a loan that is well overdue.'),
            const SizedBox(height: 12),
            TextField(controller: _reason, minLines: 2, maxLines: 4, decoration: const InputDecoration(labelText: 'Reason', border: OutlineInputBorder())),
            if (_error != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error))),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(onPressed: _submit, child: const Text('Send for approval')),
        ],
      );
}

class _RefundDialog extends StatefulWidget {
  const _RefundDialog({required this.gatewayPaymentId, required this.paymentPaise});
  final String gatewayPaymentId;
  final int paymentPaise;

  @override
  State<_RefundDialog> createState() => _RefundDialogState();
}

class _RefundDialogState extends State<_RefundDialog> {
  final _amount = TextEditingController();
  final _reason = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _amount.dispose();
    _reason.dispose();
    super.dispose();
  }

  void _submit() {
    final reason = _reason.text.trim();
    int? paise;
    if (_amount.text.trim().isNotEmpty) {
      paise = parseRupeesToPaise(_amount.text);
      if (paise == null || paise < 1 || paise > widget.paymentPaise) return setState(() => _error = 'Enter an amount up to ${formatPaise(widget.paymentPaise)}, or leave it empty for a full refund.');
    }
    if (reason.length < 5) return setState(() => _error = 'Give a reason of at least 5 characters.');
    Navigator.pop(context, (amountPaise: paise, reason: reason));
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Refund to customer'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Payment ${widget.gatewayPaymentId} · ${formatPaise(widget.paymentPaise)}'),
            const SizedBox(height: 12),
            TextField(controller: _amount, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Amount (₹), empty = full refund', border: OutlineInputBorder())),
            const SizedBox(height: 12),
            TextField(controller: _reason, minLines: 2, maxLines: 4, decoration: const InputDecoration(labelText: 'Reason', border: OutlineInputBorder())),
            if (_error != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error))),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(onPressed: _submit, child: const Text('Refund')),
        ],
      );
}
