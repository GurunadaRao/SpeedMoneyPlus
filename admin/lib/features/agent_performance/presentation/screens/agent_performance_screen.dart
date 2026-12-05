import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/format/money.dart';
import '../../../../core/theme/app_tokens.dart';
import '../../../../core/ui/index.dart';
import '../../../auth/presentation/auth_providers.dart';
import '../../../ops_common/ops_common.dart';
import '../../domain/agent_performance_models.dart';
import '../agent_performance_providers.dart';

final _monthFmt = DateFormat('yyyy-MM');
String _pct(int? p) => p == null ? '—' : '$p%';

/// Pick an agent and a month: what they collected, visits made, promises kept, and progress against the target.
class AgentPerformanceScreen extends ConsumerStatefulWidget {
  const AgentPerformanceScreen({super.key});

  @override
  ConsumerState<AgentPerformanceScreen> createState() => _AgentPerformanceScreenState();
}

class _AgentPerformanceScreenState extends ConsumerState<AgentPerformanceScreen> {
  String? _agentId;
  DateTime _month = DateTime(DateTime.now().year, DateTime.now().month);

  String get _monthKey => _monthFmt.format(_month);
  void _shift(int by) => setState(() => _month = DateTime(_month.year, _month.month + by));

  @override
  Widget build(BuildContext context) {
    final canSetTarget = opsCan(ref.watch(adminProfileProvider).value?.role, OpsPermission.agentsManage);
    return OpsBody<List<AgentRef>>(
      value: ref.watch(agentListProvider),
      onRetry: () => ref.invalidate(agentListProvider),
      data: (agents) => ListView(padding: const EdgeInsets.all(AppSpacing.md), children: [
        DropdownButtonFormField<String>(
          isExpanded: true,
          initialValue: _agentId,
          decoration: const InputDecoration(labelText: 'Agent'),
          items: [for (final a in agents) DropdownMenuItem(value: a.id, child: Text(a.name))],
          onChanged: (v) => setState(() => _agentId = v),
        ),
        Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          IconButton(tooltip: 'Previous month', onPressed: () => _shift(-1), icon: const Icon(Icons.chevron_left)),
          Flexible(child: Text(DateFormat('MMMM y').format(_month), maxLines: 1, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.titleSmall)),
          IconButton(tooltip: 'Next month', onPressed: () => _shift(1), icon: const Icon(Icons.chevron_right)),
        ]),
        if (_agentId == null)
          const AppEmptyState(icon: Icons.person_search_outlined, title: 'Choose an agent.', description: 'Pick an agent above to see the month.')
        else
          OpsBody<AgentPerformance>(
            value: ref.watch(agentPerformanceProvider((_agentId!, _monthKey))),
            onRetry: () => ref.invalidate(agentPerformanceProvider((_agentId!, _monthKey))),
            data: (p) => AppCard(child: _Detail(p, canSetTarget: canSetTarget, onTarget: () => _editTarget(p))),
          ),
      ]),
    );
  }

  Future<void> _editTarget(AgentPerformance p) async {
    final saved = await showDialog<bool>(context: context, builder: (dialogContext) => _TargetDialog(agentId: p.agentId, month: p.month, current: p.target));
    if (saved == true) ref.invalidate(agentPerformanceProvider((p.agentId, p.month)));
  }
}

class _Detail extends StatelessWidget {
  const _Detail(this.p, {required this.canSetTarget, required this.onTarget});
  final AgentPerformance p;
  final bool canSetTarget;
  final VoidCallback onTarget;

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const OpsSection('This month'),
        OpsRow('Collected', formatPaise(p.collectedPaise), bold: true),
        OpsRow('Visits', '${p.visits}'),
        OpsRow('Promises made', '${p.promisesMade}'),
        OpsRow('Kept / broken / open', '${p.promisesKept} / ${p.promisesBroken} / ${p.promisesOpen}'),
        OpsRow('Promises kept', _pct(p.promiseKeptPct)),
        OpsSection('Target', trailing: canSetTarget ? AppButton(label: p.target == null ? 'Set target' : 'Change', variant: AppButtonVariant.ghost, onPressed: onTarget) : null),
        if (p.target == null)
          const Text('No target set for this month.')
        else ...[
          OpsRow('Collection target', formatPaise(p.target!.collectionPaise)),
          OpsRow('Collection achieved', _pct(p.target!.collectionPct)),
          OpsRow('Visit target', '${p.target!.visits}'),
          OpsRow('Visits achieved', _pct(p.target!.visitsPct)),
        ],
      ]);
}

class _TargetDialog extends ConsumerStatefulWidget {
  const _TargetDialog({required this.agentId, required this.month, this.current});
  final String agentId;
  final String month;
  final AgentTarget? current;

  @override
  ConsumerState<_TargetDialog> createState() => _TargetDialogState();
}

class _TargetDialogState extends ConsumerState<_TargetDialog> {
  late final _amount = TextEditingController(text: widget.current == null ? '' : '${widget.current!.collectionPaise ~/ 100}');
  late final _visits = TextEditingController(text: widget.current == null ? '' : '${widget.current!.visits}');
  bool _busy = false;

  int? get _paise => parseRupeesToPaise(_amount.text);
  int? get _visitCount => int.tryParse(_visits.text.trim());
  bool get _valid => _paise != null && _visitCount != null && _visitCount! >= 0 && _visitCount! <= 10000;

  Future<void> _save() async {
    setState(() => _busy = true);
    final ok = await opsRun(
      context,
      () => ref.read(agentPerformanceRepositoryProvider).setTarget(widget.agentId, month: widget.month, collectionPaise: _paise!, visits: _visitCount!),
      success: 'Target saved',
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
        title: 'Target for ${widget.month}',
        confirmLabel: 'Save',
        busy: _busy,
        onConfirm: _valid && !_busy ? _save : null,
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          AppTextField(label: 'Collection target (₹)', controller: _amount, keyboardType: TextInputType.number, onChanged: (_) => setState(() {})),
          const SizedBox(height: AppSpacing.sm),
          AppTextField(label: 'Visits target', controller: _visits, keyboardType: TextInputType.number, onChanged: (_) => setState(() {})),
        ]),
      );
}
