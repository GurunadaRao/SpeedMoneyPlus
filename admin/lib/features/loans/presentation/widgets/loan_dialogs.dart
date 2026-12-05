import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/format/money.dart';
import '../../../../core/network/api_client.dart';
import '../../../../core/theme/app_tokens.dart';
import '../../../../core/ui/index.dart';
import '../../../agents/agents_data.dart';
import '../../../notary/domain/notary_models.dart' show NotaryFile, formatFileSize, notaryMaxBytes;
import '../../domain/loan_models.dart';

/// Small input dialogs for loan actions. Each validates before returning, so the server only sees well-formed
/// requests (it validates again). They return `null` when cancelled.

final _utr = RegExp(r'^[A-Za-z0-9]{8,30}$');
final _reference = RegExp(r'^[A-Za-z0-9_-]{8,60}$');

/// Each dialog below is an [AppFormDialog] (or builds one), so it closes with a context inside the dialog route.
Future<T?> _show<T>(BuildContext context, Widget dialog) => showDialog<T>(context: context, builder: (dialogContext) => dialog);

Widget _errorLine(BuildContext context, String text) => Padding(
      padding: const EdgeInsets.only(top: AppSpacing.xs),
      child: Text(text, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: Theme.of(context).colorScheme.error)),
    );

/// A free-text reason (e.g. rejection remarks). Returns the trimmed text.
Future<String?> showReasonDialog(
  BuildContext context, {
  required String title,
  required String label,
  required String confirmLabel,
  int minLength = 5,
  bool destructive = false,
}) =>
    _show(context, _ReasonDialog(title: title, label: label, confirmLabel: confirmLabel, minLength: minLength, destructive: destructive));

class _ReasonDialog extends StatefulWidget {
  const _ReasonDialog({required this.title, required this.label, required this.confirmLabel, required this.minLength, required this.destructive});
  final String title;
  final String label;
  final String confirmLabel;
  final int minLength;
  final bool destructive;

  @override
  State<_ReasonDialog> createState() => _ReasonDialogState();
}

class _ReasonDialogState extends State<_ReasonDialog> {
  final _controller = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final text = _controller.text.trim();
    if (text.length < widget.minLength) return setState(() => _error = 'Enter at least ${widget.minLength} characters.');
    Navigator.pop(context, text);
  }

  @override
  Widget build(BuildContext context) => AppFormDialog(
        title: widget.title,
        confirmLabel: widget.confirmLabel,
        destructive: widget.destructive,
        onConfirm: _submit,
        content: AppTextField(
          label: widget.label,
          controller: _controller,
          autofocus: true,
          maxLines: 3,
          maxLength: 500,
          errorText: _error,
          onChanged: (_) => _error == null ? null : setState(() => _error = null),
        ),
      );
}

Future<bool> showConfirmDialog(BuildContext context, {required String title, required String message, required String confirmLabel}) async {
  // Close with the DIALOG's context. The screen's context belongs to the shell's nested navigator: popping it would
  // remove the page under the dialog (the console went black) and leave the dialog open.
  final ok = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(title),
      content: Text(message),
      actions: [
        AppButton(label: 'Cancel', variant: AppButtonVariant.ghost, onPressed: () => Navigator.pop(dialogContext, false)),
        AppButton(label: confirmLabel, onPressed: () => Navigator.pop(dialogContext, true)),
      ],
    ),
  );
  return ok ?? false;
}

class ReturnRequest {
  const ReturnRequest({required this.fields, required this.reason, this.note});
  final List<String> fields;
  final String reason;
  final String? note;
}

/// Choose which items to send back and why. [fields] are the ones that can still be returned.
Future<ReturnRequest?> showReturnDialog(BuildContext context, {required List<String> fields}) => _show(context, _ReturnDialog(fields: fields));

class _ReturnDialog extends StatefulWidget {
  const _ReturnDialog({required this.fields});
  final List<String> fields;

  @override
  State<_ReturnDialog> createState() => _ReturnDialogState();
}

class _ReturnDialogState extends State<_ReturnDialog> {
  final _selected = <String>{};
  final _reason = TextEditingController();
  final _note = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _reason.dispose();
    _note.dispose();
    super.dispose();
  }

  void _submit() {
    if (_selected.isEmpty) return setState(() => _error = 'Choose at least one item.');
    if (_reason.text.trim().length < 5) return setState(() => _error = 'Give the customer a reason (at least 5 characters).');
    Navigator.pop(context, ReturnRequest(fields: widget.fields.where(_selected.contains).toList(), reason: _reason.text.trim(), note: _note.text.trim().isEmpty ? null : _note.text.trim()));
  }

  @override
  Widget build(BuildContext context) => AppFormDialog(
        title: 'Send back for correction',
        confirmLabel: 'Send back',
        onConfirm: _submit,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final f in widget.fields)
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: _selected.contains(f),
                title: Text(fieldLabel(f)),
                onChanged: (v) => setState(() {
                  v == true ? _selected.add(f) : _selected.remove(f);
                  _error = null;
                }),
              ),
            const SizedBox(height: AppSpacing.sm),
            AppTextField(label: 'Reason (shown to the customer)', controller: _reason, maxLength: 300),
            const SizedBox(height: AppSpacing.sm),
            AppTextField(label: 'Note (optional)', controller: _note, maxLength: 300),
            if (_error != null) _errorLine(context, _error!),
          ],
        ),
      );
}

class PayoutRequest {
  const PayoutRequest({required this.utr, required this.proof, this.remarks});
  final String utr;
  final String? remarks;

  /// Screenshot / bank advice of the transfer. The customer sees it on their loan.
  final NotaryFile proof;
}

/// Local check of a payout proof file; null when fine.
String? payoutProofProblem(NotaryFile? f) {
  if (f == null) return 'Add a screenshot of the transfer as proof.';
  if (f.mime == null) return 'Only JPG, PNG or PDF files are allowed.';
  if (f.size == 0) return 'That file is empty.';
  if (f.size > notaryMaxBytes) return 'That file is larger than 5 MB.';
  return null;
}

/// Confirm the payout: the amount is fixed by the signed agreement and shown read-only; staff enter the bank UTR and
/// attach proof of the transfer (required here; the server also accepts a payout without it).
Future<PayoutRequest?> showPayoutDialog(BuildContext context, {required int netPaise, required Future<NotaryFile?> Function() pickProof}) =>
    _show(context, _PayoutDialog(netPaise: netPaise, pickProof: pickProof));

class _PayoutDialog extends StatefulWidget {
  const _PayoutDialog({required this.netPaise, required this.pickProof});
  final int netPaise;
  final Future<NotaryFile?> Function() pickProof;

  @override
  State<_PayoutDialog> createState() => _PayoutDialogState();
}

class _PayoutDialogState extends State<_PayoutDialog> {
  final _utrCtl = TextEditingController();
  final _remarks = TextEditingController();
  NotaryFile? _proof;
  String? _error;
  String? _proofError;

  @override
  void dispose() {
    _utrCtl.dispose();
    _remarks.dispose();
    super.dispose();
  }

  Future<void> _pick() async {
    try {
      final f = await widget.pickProof();
      if (f == null || !mounted) return;
      setState(() {
        _proof = f;
        _proofError = payoutProofProblem(f);
      });
    } catch (_) {
      if (mounted) setState(() => _proofError = 'Could not open the file picker.');
    }
  }

  void _submit() {
    final utr = _utrCtl.text.trim().toUpperCase();
    final utrOk = _utr.hasMatch(utr);
    final proofProblem = payoutProofProblem(_proof);
    setState(() {
      _error = utrOk ? null : 'UTR must be 8–30 letters or digits.';
      _proofError = proofProblem;
    });
    if (!utrOk || proofProblem != null) return;
    Navigator.pop(context, PayoutRequest(utr: utr, proof: _proof!, remarks: _remarks.text.trim().isEmpty ? null : _remarks.text.trim()));
  }

  @override
  Widget build(BuildContext context) => AppFormDialog(
        title: 'Confirm payout',
        confirmLabel: 'Confirm payout',
        onConfirm: _submit,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Amount sent to the customer: ${formatPaise(widget.netPaise)}', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: AppSpacing.xxs),
            Text('This is the net payout in the signed sanction letter (principal minus charges).', style: Theme.of(context).textTheme.bodySmall),
            const SizedBox(height: AppSpacing.md),
            AppTextField(label: 'Bank UTR', controller: _utrCtl, autofocus: true, textCapitalization: TextCapitalization.characters, errorText: _error),
            const SizedBox(height: AppSpacing.sm),
            OutlinedButton.icon(
              onPressed: _pick,
              icon: const Icon(Icons.attach_file, size: 18),
              label: Text(_proof == null ? 'Add payment screenshot (JPG, PNG, PDF)' : 'Change screenshot'),
            ),
            if (_proof != null)
              Padding(
                padding: const EdgeInsets.only(top: AppSpacing.xxs),
                child: Text('${_proof!.name} · ${formatFileSize(_proof!.size)}', maxLines: 2, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.bodySmall),
              ),
            Text('The customer will see this proof on their loan.', style: Theme.of(context).textTheme.bodySmall),
            if (_proofError != null) _errorLine(context, _proofError!),
            const SizedBox(height: AppSpacing.sm),
            AppTextField(label: 'Remarks (optional)', controller: _remarks, maxLength: 200),
          ],
        ),
      );
}

class PaymentRequest {
  const PaymentRequest({required this.amountPaise, required this.channel, required this.reference});
  final int amountPaise;
  final String channel;
  final String reference;
}

const paymentChannels = {'bank_transfer': 'Bank transfer', 'upi': 'UPI', 'cash_deposit': 'Cash deposit'};

/// Record a payment received outside the app. The amount cannot exceed what is still owed.
Future<PaymentRequest?> showPaymentDialog(BuildContext context, {required int outstandingPaise}) => _show(context, _PaymentDialog(outstandingPaise: outstandingPaise));

class _PaymentDialog extends StatefulWidget {
  const _PaymentDialog({required this.outstandingPaise});
  final int outstandingPaise;

  @override
  State<_PaymentDialog> createState() => _PaymentDialogState();
}

class _PaymentDialogState extends State<_PaymentDialog> {
  final _amount = TextEditingController();
  final _ref = TextEditingController();
  String _channel = 'bank_transfer';
  String? _amountError;
  String? _refError;

  @override
  void dispose() {
    _amount.dispose();
    _ref.dispose();
    super.dispose();
  }

  void _submit() {
    final paise = parseRupeesToPaise(_amount.text);
    final ref = _ref.text.trim();
    setState(() {
      _amountError = paise == null || paise < 1
          ? 'Enter an amount in rupees.'
          : paise > widget.outstandingPaise
              ? 'More than the ${formatPaise(widget.outstandingPaise)} still owed.'
              : null;
      _refError = _reference.hasMatch(ref) ? null : 'Bank reference: 8–60 letters, digits, - or _.';
    });
    if (_amountError == null && _refError == null) Navigator.pop(context, PaymentRequest(amountPaise: paise!, channel: _channel, reference: ref));
  }

  @override
  Widget build(BuildContext context) => AppFormDialog(
        title: 'Record a payment',
        confirmLabel: 'Record',
        onConfirm: _submit,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Align(alignment: Alignment.centerLeft, child: Text('Still owed: ${formatPaise(widget.outstandingPaise)}')),
            const SizedBox(height: AppSpacing.md),
            AppTextField(
              label: 'Amount (₹)',
              controller: _amount,
              autofocus: true,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              errorText: _amountError,
            ),
            const SizedBox(height: AppSpacing.sm),
            DropdownButtonFormField<String>(
              isExpanded: true,
              initialValue: _channel,
              decoration: const InputDecoration(labelText: 'Received by'),
              items: [for (final e in paymentChannels.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
              onChanged: (v) => setState(() => _channel = v ?? _channel),
            ),
            const SizedBox(height: AppSpacing.sm),
            AppTextField(label: 'Bank reference / receipt no.', controller: _ref, errorText: _refError),
          ],
        ),
      );
}

/// Pick the field agent who collects on this loan. Returns the agent id, or an empty string to unassign; null = cancelled.
Future<String?> showAgentDialog(BuildContext context, {String? current}) => _show(context, _AgentDialog(current: current));

/// A list of the active field agents (name, masked phone, current workload) instead of typing an id; "Unassigned"
/// removes the agent. Suspended agents are not offered (the server would refuse them).
class _AgentDialog extends ConsumerStatefulWidget {
  const _AgentDialog({this.current});
  final String? current;

  @override
  ConsumerState<_AgentDialog> createState() => _AgentDialogState();
}

class _AgentDialogState extends ConsumerState<_AgentDialog> {
  late String _selected = widget.current ?? '';

  @override
  Widget build(BuildContext context) {
    final agents = ref.watch(agentsProvider);
    return AppFormDialog(
      title: 'Assign field agent',
      confirmLabel: _selected.isEmpty ? 'Unassign' : 'Assign',
      onConfirm: _selected == (widget.current ?? '') ? null : () => Navigator.pop(context, _selected),
      content: agents.when(
          loading: () => const Padding(padding: EdgeInsets.all(AppSpacing.lg), child: Center(child: CircularProgressIndicator())),
          error: (e, _) => AppErrorState(
            description: e is ApiException ? e.message : 'Could not load the agents.',
            retryLabel: 'Retry',
            onRetry: () => ref.invalidate(agentsProvider),
          ),
          data: (all) {
            final active = all.where((a) => a.active || a.agentId == widget.current).toList()..sort((a, b) => a.name.compareTo(b.name));
            if (active.isEmpty) return const Text('There are no active field agents yet. Create one under Agents first.');
            return DropdownButtonFormField<String>(
              initialValue: active.any((a) => a.agentId == _selected) ? _selected : '',
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Field agent'),
              items: [
                const DropdownMenuItem(value: '', child: Text('Unassigned')),
                for (final a in active)
                  DropdownMenuItem(
                    value: a.agentId,
                    child: Text(
                      '${a.name}${a.phoneMasked == null ? '' : ' · ${a.phoneMasked}'} · ${a.activeAssignments} customers${a.active ? '' : ' (suspended)'}',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
              onChanged: (v) => setState(() => _selected = v ?? ''),
            );
          },
        ),
    );
  }
}

/// Shows the customer's full Aadhaar, PAN and account number. Loading them is an audited action on the server, and the
/// values live only in this dialog's state: closing it discards them.
Future<void> showIdentityDialog(BuildContext context, {required Future<SensitiveIdentity> Function() load}) => _show<void>(context, _IdentityDialog(load: load));

class _IdentityDialog extends StatefulWidget {
  const _IdentityDialog({required this.load});
  final Future<SensitiveIdentity> Function() load;

  @override
  State<_IdentityDialog> createState() => _IdentityDialogState();
}

class _IdentityDialogState extends State<_IdentityDialog> {
  late final Future<SensitiveIdentity> _future = widget.load();

  static String _spaced(String s, int group) => RegExp('.{1,$group}').allMatches(s).map((m) => m[0]).join(' ');

  @override
  Widget build(BuildContext context) => AppFormDialog(
        title: 'Identity details',
        cancelLabel: null,
        confirmLabel: 'Close',
        onConfirm: () => Navigator.pop(context),
        content: FutureBuilder<SensitiveIdentity>(
          future: _future,
          builder: (context, snap) {
            if (snap.connectionState != ConnectionState.done) return const SizedBox(height: 72, child: Center(child: CircularProgressIndicator()));
            final error = snap.error;
            if (error != null) return Text(error is ApiException ? error.message : 'Could not load the details.');
            final id = snap.data!;
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (id.aadhaarNumber != null) _row(context, 'Aadhaar', _spaced(id.aadhaarNumber!, 4)),
                if (id.panNumber != null) _row(context, 'PAN', id.panNumber!),
                if (id.bankAccountNumber != null) _row(context, 'Bank account', id.bankAccountNumber!),
                const SizedBox(height: AppSpacing.xs),
                Text('Viewing these details is recorded in the audit log.', style: Theme.of(context).textTheme.bodySmall),
              ],
            );
          },
        ),
      );

  Widget _row(BuildContext context, String label, String value) => Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.xxs),
        child: Row(children: [
          SizedBox(width: 110, child: Text(label, style: Theme.of(context).textTheme.bodySmall)),
          Flexible(child: Text(value, style: Theme.of(context).textTheme.titleMedium?.copyWith(letterSpacing: 1))),
        ]),
      );
}
