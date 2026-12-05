import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/format/money.dart';
import '../../../../core/theme/app_tokens.dart';
import '../../../../core/ui/index.dart';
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
      builder: (dialogContext) => StatefulBuilder(
        builder: (_, set) => AppFormDialog(
          title: 'New flag',
          confirmLabel: 'Create',
          onConfirm: _flagName.hasMatch(c.text.trim()) ? () => Navigator.pop(dialogContext, c.text.trim()) : null,
          content: AppTextField(label: 'Name (lower_case_with_underscores)', controller: c, onChanged: (_) => set(() {})),
        ),
      ),
    );
    if (name != null && context.mounted) await _flag(context, ref, name, true);
  }

  Future<void> _minVersion(BuildContext context, WidgetRef ref, String app, String? current) async {
    final c = TextEditingController(text: current);
    final version = await showDialog<String>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (_, set) => AppFormDialog(
          title: 'Minimum $app app version',
          confirmLabel: 'Next',
          onConfirm: _version.hasMatch(c.text.trim()) ? () => Navigator.pop(dialogContext, c.text.trim()) : null,
          content: AppTextField(label: 'Version, e.g. 1.4.0', controller: c, onChanged: (_) => set(() {})),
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
    final done = await showDialog<bool>(context: context, builder: (dialogContext) => _OfficerDialog(o));
    if (done == true) ref.invalidate(appConfigProvider);
  }

  Future<void> _lateFee(BuildContext context, WidgetRef ref, LendingPolicy p) async {
    final done = await showDialog<bool>(context: context, builder: (dialogContext) => _LateFeeDialog(p));
    if (done == true) ref.invalidate(lendingPolicyProvider);
  }

  Future<void> _emiDates(BuildContext context, WidgetRef ref, LendingPolicy p) async {
    final done = await showDialog<bool>(context: context, builder: (dialogContext) => _EmiDatesDialog(p));
    if (done == true) ref.invalidate(lendingPolicyProvider);
  }

  static String _day(int n) => '$n${n % 100 >= 11 && n % 100 <= 13 ? 'th' : const {1: 'st', 2: 'nd', 3: 'rd'}[n % 10] ?? 'th'}';

  @override
  Widget build(BuildContext context, WidgetRef ref) => ListView(padding: const EdgeInsets.all(AppSpacing.md), children: [
        OpsBody<AppConfigState>(
          value: ref.watch(appConfigProvider),
          onRetry: () => ref.invalidate(appConfigProvider),
          data: (c) => AppCard(
            margin: const EdgeInsets.only(bottom: AppSpacing.sm),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            OpsSection('Feature flags', trailing: AppButton(label: 'New flag', variant: AppButtonVariant.ghost, onPressed: () => _newFlag(context, ref))),
            if (c.flags.isEmpty) const Text('No flags set. "maintenance" puts the apps into maintenance mode.'),
            for (final e in c.flags.entries)
              SwitchListTile(contentPadding: EdgeInsets.zero, title: Text(e.key), value: e.value, onChanged: (v) => _flag(context, ref, e.key, v)),
            const OpsSection('Minimum app versions'),
            for (final a in _apps) _VersionRow(app: a, version: c.minVersions[a], onTap: () => _minVersion(context, ref, a, c.minVersions[a])),
            OpsSection('Grievance officer',
                trailing: AppButton(label: c.officer == null ? 'Set' : 'Edit', variant: AppButtonVariant.ghost, onPressed: () => _officer(context, ref, c.officer))),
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
        ),
        OpsBody<LendingPolicy>(
          value: ref.watch(lendingPolicyProvider),
          onRetry: () => ref.invalidate(lendingPolicyProvider),
          data: (p) => AppCard(
            margin: const EdgeInsets.only(bottom: AppSpacing.sm),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            OpsSection('EMI dates', trailing: AppButton(label: 'Edit', variant: AppButtonVariant.ghost, onPressed: () => _emiDates(context, ref, p))),
            OpsRow('Monthly loans', 'the ${_day(p.monthlyEmiDay)} of every month'),
            OpsRow('Every-15-days loans', 'the ${_day(p.biweeklyEmiDays[0])} and ${_day(p.biweeklyEmiDays[1])}'),
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.xxs, bottom: AppSpacing.xs),
              child: Text(
                'Customers choose before signing whether EMIs start this month (if the date is still ahead when the money arrives) or next month. A change applies to loans signed after it.',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
              ),
            ),
            OpsSection('Late fee', trailing: AppButton(label: 'Edit', variant: AppButtonVariant.ghost, onPressed: () => _lateFee(context, ref, p))),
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
        ),
        OpsBody<List<JobState>>(
          value: ref.watch(jobsProvider),
          onRetry: () => ref.invalidate(jobsProvider),
          data: (jobs) => AppCard(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const OpsSection('Background jobs'),
              if (jobs.isEmpty) const Text('No background jobs have reported yet.'),
              for (final j in jobs) _JobRow(j),
            ]),
          ),
        ),
      ]);
}

class _VersionRow extends StatelessWidget {
  const _VersionRow({required this.app, required this.version, required this.onTap});
  final String app;
  final String? version;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return InkWell(
      onTap: onTap,
      borderRadius: AppRadius.smAll,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: AppSizes.touch),
        child: Row(children: [
          Expanded(child: Text(app, style: theme.textTheme.bodyLarge)),
          Text(version ?? 'Not set', style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
          const SizedBox(width: AppSpacing.xxs),
          Icon(Icons.chevron_right, size: AppIconSize.md, color: theme.colorScheme.onSurfaceVariant),
        ]),
      ),
    );
  }
}

class _JobRow extends StatelessWidget {
  const _JobRow(this.j);
  final JobState j;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
      child: Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(j.name, style: theme.textTheme.bodyLarge),
            Text(j.lastError ?? 'Last success ${stamp(j.lastSuccessAt)}',
                style: theme.textTheme.bodySmall?.copyWith(color: j.lastError == null ? theme.colorScheme.onSurfaceVariant : theme.colorScheme.error)),
          ]),
        ),
        const SizedBox(width: AppSpacing.xs),
        switch (j.state) { 'healthy' => const OpsChip.good('Healthy'), 'never_ran' => const OpsChip('Not run yet'), 'stale' => const OpsChip.warn('Stale'), _ => const OpsChip.bad('Failing') },
      ]),
    );
  }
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
    Widget f(String label, TextEditingController c, {TextInputType? type}) => Padding(
          padding: const EdgeInsets.only(bottom: AppSpacing.sm),
          child: AppTextField(label: label, controller: c, keyboardType: type, onChanged: (_) => setState(() {})),
        );
    return AppFormDialog(
      title: 'Grievance officer',
      confirmLabel: 'Save',
      busy: _busy,
      onConfirm: _valid && !_busy ? _save : null,
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        f('Name', _name),
        f('Email', _email, type: TextInputType.emailAddress),
        f('Phone (10 digits)', _phone, type: TextInputType.phone),
        f('Address', _address),
        f('Hours (optional)', _hours),
      ]),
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
        AppTextField(label: label, controller: c, keyboardType: TextInputType.number, onChanged: (_) => setState(() {}));
    final error = _error;
    return AppFormDialog(
      title: 'EMI dates',
      confirmLabel: 'Save',
      busy: _busy,
      onConfirm: error == null && !_busy ? _save : null,
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        f('Monthly loans: EMI day (1–28)', _monthly),
        const SizedBox(height: AppSpacing.sm),
        Row(children: [
          Expanded(child: f('Every 15 days: first day', _first)),
          const SizedBox(width: AppSpacing.sm),
          Expanded(child: f('Second day', _second)),
        ]),
        if (error != null)
          Padding(
            padding: const EdgeInsets.only(top: AppSpacing.xs),
            child: Text(error, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: Theme.of(context).colorScheme.error)),
          ),
      ]),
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
  Widget build(BuildContext context) => AppFormDialog(
        title: 'Late fee',
        confirmLabel: 'Save',
        busy: _busy,
        onConfirm: _valid && !_busy ? _save : null,
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Charge late fees'), value: _enabled, onChanged: (v) => setState(() => _enabled = v)),
          const SizedBox(height: AppSpacing.xs),
          AppTextField(label: 'Grace days (0–30)', controller: _grace, keyboardType: TextInputType.number, onChanged: (_) => setState(() {})),
          const SizedBox(height: AppSpacing.sm),
          AppTextField(label: 'Fee per overdue instalment (₹)', controller: _flat, keyboardType: TextInputType.number, onChanged: (_) => setState(() {})),
          const SizedBox(height: AppSpacing.sm),
          AppTextField(label: 'Cap (₹)', controller: _cap, keyboardType: TextInputType.number, onChanged: (_) => setState(() {})),
        ]),
      );
}
