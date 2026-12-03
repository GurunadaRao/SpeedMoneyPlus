import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/auth/admin_permissions.dart';
import '../../../../core/format/money.dart';
import '../../../../core/network/api_client.dart';
import '../../../../core/ui/index.dart';
import '../../../../core/widgets/async_view.dart';
import '../../../auth/presentation/auth_providers.dart';
import '../../domain/catalog_models.dart';
import '../catalog_providers.dart';

/// Fees deducted from every loan payout (platform charge, service charge…). Stored on the server, never hardcoded:
/// changing one affects NEW quotes only — loans already applied for keep the charges they were quoted with.
class ChargesScreen extends ConsumerWidget {
  const ChargesScreen({super.key});

  static String describe(LoanCharge c) => c.type == 'percent' ? '${formatBps(c.value)} of the amount' : formatPaise(c.value);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final charges = ref.watch(chargesProvider);
    final canWrite = roleCan(ref.watch(adminProfileProvider).value?.role, AdminPermission.chargesWrite);

    Future<void> edit([LoanCharge? existing]) async {
      final saved = await showDialog<bool>(context: context, builder: (_) => _ChargeDialog(existing: existing));
      if (saved == true) ref.invalidate(chargesProvider);
    }

    return Stack(children: [
      AsyncView<List<LoanCharge>>(
        value: charges,
        onRetry: () => ref.invalidate(chargesProvider),
        data: (list) => ListView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
          children: [
            for (final c in list)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: AppCard(
                  onTap: canWrite ? () => edit(c) : null,
                  child: Row(children: [
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(c.label, style: Theme.of(context).textTheme.titleSmall),
                        const SizedBox(height: 2),
                        Text('${describe(c)}  ·  ${c.code}',
                            style: Theme.of(context).textTheme.bodySmall?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
                      ]),
                    ),
                    const SizedBox(width: 12),
                    AppBadge(label: c.active ? 'Active' : 'Off', tone: c.active ? AppBadgeTone.success : AppBadgeTone.neutral),
                  ]),
                ),
              ),
            if (list.isEmpty)
              const AppEmptyState(icon: LucideIcons.receipt, title: 'No charges configured.', description: 'Add a charge to deduct from loan payouts.'),
          ],
        ),
      ),
      if (canWrite) Positioned(right: 16, bottom: 16, child: FloatingActionButton.extended(onPressed: edit, icon: const Icon(Icons.add), label: const Text('New charge'))),
    ]);
  }
}

class _ChargeDialog extends ConsumerStatefulWidget {
  const _ChargeDialog({this.existing});

  final LoanCharge? existing;

  @override
  ConsumerState<_ChargeDialog> createState() => _ChargeDialogState();
}

class _ChargeDialogState extends ConsumerState<_ChargeDialog> {
  late final _code = TextEditingController(text: widget.existing?.code);
  late final _label = TextEditingController(text: widget.existing?.label);
  late final _value = TextEditingController(
    text: widget.existing == null ? '' : widget.existing!.type == 'percent' ? (widget.existing!.value / 100).toString() : (widget.existing!.value / 100).toString().replaceAll(RegExp(r'\.0+$'), ''),
  );
  late String _type = widget.existing?.type ?? 'fixed';
  late bool _active = widget.existing?.active ?? true;
  String? _error;
  bool _saving = false;

  @override
  void dispose() {
    _code.dispose();
    _label.dispose();
    _value.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final code = _code.text.trim();
    final value = _type == 'percent' ? parsePercentToBps(_value.text) : parseRupeesToPaise(_value.text);
    if (!RegExp(r'^[a-z][a-z0-9_]{2,39}$').hasMatch(code)) return setState(() => _error = 'Code: lowercase letters, digits and _ (3–40 characters).');
    if (_label.text.trim().length < 2) return setState(() => _error = 'Give the charge a name.');
    if (value == null) return setState(() => _error = _type == 'percent' ? 'Enter a percentage.' : 'Enter an amount in rupees.');
    setState(() {
      _error = null;
      _saving = true;
    });
    try {
      await ref.read(catalogRepositoryProvider).saveCharge(code, label: _label.text.trim(), type: _type, value: value, active: _active, expectedVersion: widget.existing?.version);
      if (mounted) Navigator.pop(context, true);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(widget.existing == null ? 'New charge' : 'Edit charge'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: _code, enabled: widget.existing == null, decoration: const InputDecoration(labelText: 'Code (e.g. platform_charge)')),
            const SizedBox(height: 8),
            TextField(controller: _label, decoration: const InputDecoration(labelText: 'Name shown to customers')),
            const SizedBox(height: 8),
            DropdownButtonFormField<String>(
              isExpanded: true,
              initialValue: _type,
              decoration: const InputDecoration(labelText: 'Type'),
              items: const [DropdownMenuItem(value: 'fixed', child: Text('Fixed amount (₹)')), DropdownMenuItem(value: 'percent', child: Text('Percent of the loan amount'))],
              onChanged: (v) => setState(() => _type = v ?? _type),
            ),
            const SizedBox(height: 8),
            TextField(controller: _value, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: InputDecoration(labelText: _type == 'percent' ? 'Percent' : 'Amount (₹)')),
            SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Active'), value: _active, onChanged: (v) => setState(() => _active = v)),
            if (_error != null) Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
          ]),
        ),
        actions: [
          TextButton(onPressed: _saving ? null : () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(style: FilledButton.styleFrom(minimumSize: const Size(0, 48)), onPressed: _saving ? null : _save, child: const Text('Save')),
        ],
      );
}
