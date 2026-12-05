import 'package:material_ui/material_ui.dart';

import '../../../../core/format/money.dart';
import '../../../../core/theme/app_tokens.dart';
import '../../../../core/ui/index.dart';
import '../../domain/finance_ops_models.dart';

/// What the person typed into the "ask for a waiver or write-off" form. A write-off carries no amount.
typedef AdjustmentInput = ({String loanId, AdjustmentKind kind, int? amountPaise, String reason});

/// What the person typed into the refund form. A null amount refunds the whole payment.
typedef RefundInput = ({int? amountPaise, String reason});

final _loanId = RegExp(r'^(SML[0-9A-Z]{9}|ln_[A-Za-z0-9]{6,})$');

Future<AdjustmentInput?> showAdjustmentRequestDialog(BuildContext context, {String? loanId}) =>
    showDialog<AdjustmentInput>(context: context, builder: (dialogContext) => _AdjustmentDialog(loanId: loanId));

Future<RefundInput?> showRefundDialog(BuildContext context, {required String gatewayPaymentId, required int paymentPaise}) =>
    showDialog<RefundInput>(context: context, builder: (dialogContext) => _RefundDialog(gatewayPaymentId: gatewayPaymentId, paymentPaise: paymentPaise));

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
    if (!_loanId.hasMatch(loan)) return setState(() => _error = 'Enter the loan number (starts with SML).');
    if (_kind == AdjustmentKind.waiver) {
      paise = parseRupeesToPaise(_amount.text);
      if (paise == null || paise < 1) return setState(() => _error = 'Enter the amount to waive in rupees.');
    }
    if (reason.length < 10) return setState(() => _error = 'Give a reason of at least 10 characters.');
    Navigator.pop(context, (loanId: loan, kind: _kind, amountPaise: paise, reason: reason));
  }

  @override
  Widget build(BuildContext context) => AppFormDialog(
        title: 'Request a waiver or write-off',
        confirmLabel: 'Send for approval',
        onConfirm: _submit,
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          AppTextField(label: 'Loan id', controller: _loan),
          const SizedBox(height: AppSpacing.sm),
          SegmentedButton<AdjustmentKind>(
            segments: [for (final k in AdjustmentKind.values) ButtonSegment(value: k, label: Text(k.label))],
            selected: {_kind},
            onSelectionChanged: (s) => setState(() => _kind = s.first),
          ),
          const SizedBox(height: AppSpacing.sm),
          if (_kind == AdjustmentKind.waiver)
            AppTextField(label: 'Amount to waive (₹)', controller: _amount, keyboardType: TextInputType.number)
          else
            const Text('A write-off clears whatever is still owed. It is only allowed on a loan that is well overdue.'),
          const SizedBox(height: AppSpacing.sm),
          AppTextField(label: 'Reason', controller: _reason, minLines: 2, maxLines: 4),
          if (_error != null) _ErrorLine(_error!),
        ]),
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
  Widget build(BuildContext context) => AppFormDialog(
        title: 'Refund to customer',
        confirmLabel: 'Refund',
        onConfirm: _submit,
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Payment ${widget.gatewayPaymentId} · ${formatPaise(widget.paymentPaise)}'),
          const SizedBox(height: AppSpacing.md),
          AppTextField(label: 'Amount (₹), empty = full refund', controller: _amount, keyboardType: TextInputType.number),
          const SizedBox(height: AppSpacing.sm),
          AppTextField(label: 'Reason', controller: _reason, minLines: 2, maxLines: 4),
          if (_error != null) _ErrorLine(_error!),
        ]),
      );
}

/// A validation message under a dialog's fields.
class _ErrorLine extends StatelessWidget {
  const _ErrorLine(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: AppSpacing.xs),
        child: Text(text, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: Theme.of(context).colorScheme.error)),
      );
}
