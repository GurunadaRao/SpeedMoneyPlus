import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/format/money.dart';
import '../../../../core/network/api_client.dart';
import '../../../../core/ui/agent_ui.dart';
import '../../domain/field_models.dart';
import '../field_providers.dart';

/// Log a visit. A "promised to pay" outcome also records the promise; any visit may set a follow-up date.
class VisitScreen extends ConsumerStatefulWidget {
  const VisitScreen({super.key, required this.loanId});
  final String loanId;

  @override
  ConsumerState<VisitScreen> createState() => _VisitScreenState();
}

class _VisitScreenState extends ConsumerState<VisitScreen> {
  VisitOutcome _outcome = VisitOutcome.metPaid;
  final _note = TextEditingController();
  final _amount = TextEditingController();
  DateTime? _promiseDate;
  DateTime? _followUp;
  bool _busy = false;
  String? _error;

  // Same key while the entries are unchanged, so a retry after a dropped connection never logs the visit twice.
  String? _key;
  String? _keyFor;

  @override
  void dispose() {
    _note.dispose();
    _amount.dispose();
    super.dispose();
  }

  bool get _promised => _outcome == VisitOutcome.metPromised;

  Future<DateTime?> _pick(int maxDays) {
    final now = DateTime.now();
    return showDatePicker(context: context, initialDate: now, firstDate: now, lastDate: now.add(Duration(days: maxDays)));
  }

  VisitDraft? _draft() {
    int? promisePaise;
    if (_promised) {
      promisePaise = parseRupeesToPaise(_amount.text);
      if (promisePaise == null || promisePaise < 100) {
        setState(() => _error = 'Enter the amount the customer promised.');
        return null;
      }
      if (_promiseDate == null) {
        setState(() => _error = 'Choose the date the customer promised to pay.');
        return null;
      }
    }
    return VisitDraft(
      loanId: widget.loanId,
      outcome: _outcome,
      note: _note.text.trim(),
      promiseAmountPaise: promisePaise,
      promiseDate: _promised ? apiDay(_promiseDate!) : null,
      followUpOn: _followUp == null ? null : apiDay(_followUp!),
    );
  }

  Future<void> _save() async {
    if (_busy) return;
    final draft = _draft();
    if (draft == null) return;
    final fingerprint = jsonEncode(draft.toJson());
    if (_keyFor != fingerprint) {
      _key = ApiClient.newIdempotencyKey();
      _keyFor = fingerprint;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(fieldRepositoryProvider).logVisit(draft, idempotencyKey: _key!);
      ref.invalidate(followUpsProvider);
      ref.invalidate(historyProvider(widget.loanId));
      ref.invalidate(performanceProvider);
      if (!mounted) return;
      showMessage(context, 'Visit saved');
      context.pop();
    } catch (e) {
      if (mounted) setState(() => _error = errorText(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ScreenPage(
      title: 'Log visit',
      bottom: FilledButton(onPressed: _busy ? null : _save, child: _busy ? const ButtonSpinner() : const Text('Save visit')),
      children: [
        DropdownButtonFormField<VisitOutcome>(
          initialValue: _outcome,
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'What happened?'),
          items: [for (final o in VisitOutcome.values) DropdownMenuItem(value: o, child: Text(o.label))],
          onChanged: (v) => setState(() => _outcome = v ?? _outcome),
        ),
        const SizedBox(height: 12),
        if (_promised) ...[
          TextField(controller: _amount, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Promised amount (₹)')),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            icon: const Icon(Icons.event_outlined),
            label: Text(_promiseDate == null ? 'Promised date' : 'Promised for ${formatDay(apiDay(_promiseDate!))}'),
            onPressed: () async {
              final d = await _pick(30);
              if (d != null) setState(() => _promiseDate = d);
            },
          ),
          const SizedBox(height: 12),
        ],
        TextField(controller: _note, maxLines: 3, maxLength: 500, decoration: const InputDecoration(labelText: 'Note (optional)')),
        const SizedBox(height: 4),
        if (!_promised)
          OutlinedButton.icon(
            icon: const Icon(Icons.event_repeat_outlined),
            label: Text(_followUp == null ? 'Set a follow-up date (optional)' : 'Follow up on ${formatDay(apiDay(_followUp!))}'),
            onPressed: () async {
              final d = await _pick(60);
              if (d != null) setState(() => _followUp = d);
            },
          ),
        if (_error != null) ErrorText(_error!),
      ],
    );
  }
}
