import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/format/money.dart';
import '../../../ops_common/ops_common.dart';
import '../../domain/config_models.dart';
import '../config_providers.dart';

const _apps = ['customer', 'agent', 'admin'];
final _flagName = RegExp(r'^[a-z][a-z0-9_]{2,40}$');
final _version = RegExp(r'^\d{1,3}\.\d{1,3}\.\d{1,3}$');

/// Feature flags, minimum app versions, the grievance officer, late-fee rules and background-job health.
/// Super admin only. Flags are public: never put a secret or a customer-specific rule in one.
class ConfigScreen extends ConsumerWidget {
  const ConfigScreen({super.key});

  Future<void> _flag(BuildContext context, WidgetRef ref, String name, bool enabled) async {
    final reason = await askReason(context, title: '${enabled ? 'Turn on' : 'Turn off'} "$name"?');
    if (reason == null || !context.mounted) return;
    final ok = await opsRun(context, () => ref.read(configRepositoryProvider).setFlag(name, enabled: enabled, reason: reason), success: 'Saved');
    if (ok) ref.invalidate(appConfigProvider);
  }

  Future<void> _newFlag(BuildContext context, WidgetRef ref) async {
    final c = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: const Text('New flag'),
          content: TextField(controller: c, decoration: const InputDecoration(labelText: 'Name (lower_case_with_underscores)'), onChanged: (_) => set(() {})),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            FilledButton(onPressed: _flagName.hasMatch(c.text.trim()) ? () => Navigator.pop(ctx, c.text.trim()) : null, child: const Text('Create')),
          ],
        ),
      ),
    );
    if (name != null && context.mounted) await _flag(context, ref, name, true);
  }

  Future<void> _minVersion(BuildContext context, WidgetRef ref, String app, String? current) async {
    final c = TextEditingController(text: current);
    final version = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: Text('Minimum $app app version'),
          content: TextField(controller: c, decoration: const InputDecoration(labelText: 'Version, e.g. 1.4.0'), onChanged: (_) => set(() {})),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            FilledButton(onPressed: _version.hasMatch(c.text.trim()) ? () => Navigator.pop(ctx, c.text.trim()) : null, child: const Text('Next')),
          ],
        ),
      ),
    );
    if (version == null || !context.mounted) return;
    final reason = await askReason(context, title: 'Require $app $version or newer?');
    if (reason == null || !context.mounted) return;
    final ok = await opsRun(context, () => ref.read(configRepositoryProvider).setMinVersion(app, version, reason), success: 'Saved');
    if (ok) ref.invalidate(appConfigProvider);
  }

  Future<void> _officer(BuildContext context, WidgetRef ref, OfficerInfo? o) async {
    final done = await showDialog<bool>(context: context, builder: (_) => _OfficerDialog(o));
    if (done == true) ref.invalidate(appConfigProvider);
  }

  Future<void> _lateFee(BuildContext context, WidgetRef ref, LendingPolicy p) async {
    final done = await showDialog<bool>(context: context, builder: (_) => _LateFeeDialog(p));
    if (done == true) ref.invalidate(lendingPolicyProvider);
  }

  Future<void> _emiDates(BuildContext context, WidgetRef ref, LendingPolicy p) async {
    final done = await showDialog<bool>(context: context, builder: (_) => _EmiDatesDialog(p));
    if (done == true) ref.invalidate(lendingPolicyProvider);
  }

  static String _day(int n) => '$n${n % 100 >= 11 && n % 100 <= 13 ? 'th' : const {1: 'st', 2: 'nd', 3: 'rd'}[n % 10] ?? 'th'}';

  @override
  Widget build(BuildContext context, WidgetRef ref) => ListView(padding: const EdgeInsets.all(16), children: [
        OpsBody<AppConfigState>(
          value: ref.watch(appConfigProvider),
          onRetry: () => ref.invalidate(appConfigProvider),
          data: (c) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            OpsSection('Feature flags', trailing: TextButton(onPressed: () => _newFlag(context, ref), child: const Text('New flag'))),
            if (c.flags.isEmpty) const Text('No flags set. "maintenance" puts the apps into maintenance mode.'),
            for (final e in c.flags.entries)
              SwitchListTile(contentPadding: EdgeInsets.zero, title: Text(e.key), value: e.value, onChanged: (v) => _flag(context, ref, e.key, v)),
            const OpsSection('Minimum app versions'),
            for (final a in _apps)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(a),
                trailing: Text(c.minVersions[a] ?? 'Not set'),
                onTap: () => _minVersion(context, ref, a, c.minVersions[a]),
              ),
            OpsSection('Grievance officer', trailing: TextButton(onPressed: () => _officer(context, ref, c.officer), child: Text(c.officer == null ? 'Set' : 'Edit'))),
            if (c.officer == null)
              const Text('Not set. Required for the apps and documents.')
            else ...[
              OpsRow('Name', c.officer!.name),
              OpsRow('Email', c.officer!.email),
              OpsRow('Phone', c.officer!.phone),
              OpsRow('Address', c.officer!.address),
            ],
          ]),
        ),
        OpsBody<LendingPolicy>(
          value: ref.watch(lendingPolicyProvider),
          onRetry: () => ref.invalidate(lendingPolicyProvider),
          data: (p) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            OpsSection('EMI dates', trailing: TextButton(onPressed: () => _emiDates(context, ref, p), child: const Text('Edit'))),
            OpsRow('Monthly loans', 'the ${_day(p.monthlyEmiDay)} of every month'),
            OpsRow('Every-15-days loans', 'the ${_day(p.biweeklyEmiDays[0])} and ${_day(p.biweeklyEmiDays[1])}'),
            const Padding(
              padding: EdgeInsets.only(top: 4, bottom: 8),
              child: Text('Customers choose before signing whether EMIs start this month (if the date is still ahead when the money arrives) or next month. A change applies to loans signed after it.'),
            ),
            OpsSection('Late fee', trailing: TextButton(onPressed: () => _lateFee(context, ref, p), child: const Text('Edit'))),
            OpsRow('Charged', p.lateFeeEnabled ? 'Yes' : 'No (off)'),
            OpsRow('Grace period', '${p.graceDays} days'),
            OpsRow('Fee per overdue instalment', formatPaise(p.flatPaise)),
            OpsRow('Cap', formatPaise(p.capPaise)),
            const OpsSection('Prepayment'),
            OpsRow('Allowed', p.prepaymentEnabled ? 'Yes' : 'No'),
            OpsRow('Interest rebate', formatBps(p.rebateBps)),
            OpsRow('Fee on remaining principal', formatBps(p.feeBps)),
          ]),
        ),
        const OpsSection('Background jobs'),
        OpsBody<List<JobState>>(
          value: ref.watch(jobsProvider),
          onRetry: () => ref.invalidate(jobsProvider),
          data: (jobs) => Column(children: [
            for (final j in jobs)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(j.name),
                subtitle: Text(j.lastError ?? 'Last success ${stamp(j.lastSuccessAt)}'),
                trailing: switch (j.state) { 'healthy' => const OpsChip.good('Healthy'), 'never_ran' => const OpsChip('Not run yet'), 'stale' => const OpsChip.warn('Stale'), _ => const OpsChip.bad('Failing') },
              ),
          ]),
        ),
      ]);
}

class _OfficerDialog extends ConsumerStatefulWidget {
  const _OfficerDialog(this.current);
  final OfficerInfo? current;

  @override
  ConsumerState<_OfficerDialog> createState() => _OfficerDialogState();
}

class _OfficerDialogState extends ConsumerState<_OfficerDialog> {
  late final _name = TextEditingController(text: widget.current?.name);
  late final _email = TextEditingController(text: widget.current?.email);
  late final _phone = TextEditingController(text: widget.current?.phone);
  late final _address = TextEditingController(text: widget.current?.address);
  late final _hours = TextEditingController(text: widget.current?.hours);
  bool _busy = false;

  bool get _valid =>
      _name.text.trim().length >= 3 && _email.text.contains('@') && RegExp(r'^\d{10}$').hasMatch(_phone.text.trim()) && _address.text.trim().length >= 10;

  Future<void> _save() async {
    final reason = await askReason(context, title: 'Save grievance officer?');
    if (reason == null || !mounted) return;
    setState(() => _busy = true);
    final o = OfficerInfo(name: _name.text.trim(), email: _email.text.trim(), phone: _phone.text.trim(), address: _address.text.trim(), hours: _hours.text.trim());
    final ok = await opsRun(context, () => ref.read(configRepositoryProvider).setOfficer(o, reason), success: 'Saved');
    if (!mounted) return;
    if (ok) {
      Navigator.pop(context, true);
    } else {
      setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    Widget f(String label, TextEditingController c, {TextInputType? type}) =>
        TextField(controller: c, keyboardType: type, decoration: InputDecoration(labelText: label), onChanged: (_) => setState(() {}));
    return AlertDialog(
      title: const Text('Grievance officer'),
      content: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          f('Name', _name),
          f('Email', _email, type: TextInputType.emailAddress),
          f('Phone (10 digits)', _phone, type: TextInputType.phone),
          f('Address', _address),
          f('Hours (optional)', _hours),
        ]),
      ),
      actions: [
        TextButton(onPressed: _busy ? null : () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(onPressed: _valid && !_busy ? _save : null, child: const Text('Save')),
      ],
    );
  }
}

class _EmiDatesDialog extends ConsumerStatefulWidget {
  const _EmiDatesDialog(this.p);
  final LendingPolicy p;

  @override
  ConsumerState<_EmiDatesDialog> createState() => _EmiDatesDialogState();
}

class _EmiDatesDialogState extends ConsumerState<_EmiDatesDialog> {
  late final _monthly = TextEditingController(text: '${widget.p.monthlyEmiDay}');
  late final _first = TextEditingController(text: '${widget.p.biweeklyEmiDays[0]}');
  late final _second = TextEditingController(text: '${widget.p.biweeklyEmiDays[1]}');
  bool _busy = false;

  @override
  void dispose() {
    for (final c in [_monthly, _first, _second]) {
      c.dispose();
    }
    super.dispose();
  }

  int? _n(TextEditingController c) => int.tryParse(c.text.trim());
  String? get _error => emiDatesError(monthlyDay: _n(_monthly), first: _n(_first), second: _n(_second));

  Future<void> _save() async {
    final reason = await askReason(context, title: 'Change the EMI dates?');
    if (reason == null || !mounted) return;
    setState(() => _busy = true);
    final ok = await opsRun(
      context,
      () => ref.read(configRepositoryProvider).setEmiDates(monthlyDay: _n(_monthly)!, biweeklyDays: [_n(_first)!, _n(_second)!], reason: reason),
      success: 'Saved',
    );
    if (!mounted) return;
    if (ok) {
      Navigator.pop(context, true);
    } else {
      setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    Widget f(String label, TextEditingController c) =>
        TextField(controller: c, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: label), onChanged: (_) => setState(() {}));
    final error = _error;
    return AlertDialog(
      title: const Text('EMI dates'),
      content: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          f('Monthly loans: EMI day (1–28)', _monthly),
          const SizedBox(height: 8),
          Row(children: [
            Expanded(child: f('Every 15 days: first day', _first)),
            const SizedBox(width: 12),
            Expanded(child: f('Second day', _second)),
          ]),
          if (error != null) Padding(padding: const EdgeInsets.only(top: 10), child: Text(error, style: TextStyle(color: Theme.of(context).colorScheme.error))),
        ]),
      ),
      actions: [
        TextButton(onPressed: _busy ? null : () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(onPressed: error == null && !_busy ? _save : null, child: const Text('Save')),
      ],
    );
  }
}

class _LateFeeDialog extends ConsumerStatefulWidget {
  const _LateFeeDialog(this.p);
  final LendingPolicy p;

  @override
  ConsumerState<_LateFeeDialog> createState() => _LateFeeDialogState();
}

class _LateFeeDialogState extends ConsumerState<_LateFeeDialog> {
  late bool _enabled = widget.p.lateFeeEnabled;
  late final _grace = TextEditingController(text: '${widget.p.graceDays}');
  late final _flat = TextEditingController(text: '${widget.p.flatPaise ~/ 100}');
  late final _cap = TextEditingController(text: '${widget.p.capPaise ~/ 100}');
  bool _busy = false;

  int? get _graceDays => int.tryParse(_grace.text.trim());
  int? get _flatPaise => parseRupeesToPaise(_flat.text);
  int? get _capPaise => parseRupeesToPaise(_cap.text);
  bool get _valid => (_graceDays ?? -1) >= 0 && _graceDays! <= 30 && _flatPaise != null && _capPaise != null && _flatPaise! <= 1000000 && _capPaise! <= 1000000;

  Future<void> _save() async {
    final reason = await askReason(context, title: 'Change late-fee rules?');
    if (reason == null || !mounted) return;
    setState(() => _busy = true);
    final ok = await opsRun(
      context,
      () => ref.read(configRepositoryProvider).setLateFee(enabled: _enabled, graceDays: _graceDays!, flatPaise: _flatPaise!, capPaise: _capPaise!, reason: reason),
      success: 'Saved',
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
        title: const Text('Late fee'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Charge late fees'), value: _enabled, onChanged: (v) => setState(() => _enabled = v)),
            TextField(controller: _grace, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Grace days (0–30)'), onChanged: (_) => setState(() {})),
            TextField(controller: _flat, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Fee per overdue instalment (₹)'), onChanged: (_) => setState(() {})),
            TextField(controller: _cap, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Cap (₹)'), onChanged: (_) => setState(() {})),
          ]),
        ),
        actions: [
          TextButton(onPressed: _busy ? null : () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(onPressed: _valid && !_busy ? _save : null, child: const Text('Save')),
        ],
      );
}
