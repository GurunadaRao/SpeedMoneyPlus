import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/auth/admin_permissions.dart';
import '../../../../core/widgets/async_view.dart';
import '../../../../core/widgets/permission_gate.dart';
import '../../../../core/widgets/status_pill.dart';
import '../../../loans/presentation/widgets/loan_dialogs.dart';
import '../../domain/service_models.dart';
import '../service_providers.dart';

final _day = DateFormat('d MMM y');

/// Customers' data-rights requests (copy, correction, erasure). Each must be answered by its due date. Approving an
/// erasure really erases the customer's data, so it asks for a written reason first.
class DataRequestsScreen extends ConsumerStatefulWidget {
  const DataRequestsScreen({super.key});

  @override
  ConsumerState<DataRequestsScreen> createState() => _DataRequestsScreenState();
}

class _DataRequestsScreenState extends ConsumerState<DataRequestsScreen> {
  String? _status = 'pending';

  Widget _chip(String label, String? value) => Padding(
        padding: const EdgeInsets.only(right: 8),
        child: ChoiceChip(label: Text(label), selected: _status == value, onSelected: (_) => setState(() => _status = value)),
      );

  Future<void> _decide(DataRequest r, {required bool approve}) async {
    final erasure = approve && r.type == 'erasure';
    final note = await showReasonDialog(
      context,
      title: approve ? (erasure ? 'Approve and erase data' : 'Approve request') : 'Decline request',
      label: 'Note for the record (min 5 characters)',
      confirmLabel: approve ? (erasure ? 'Erase' : 'Approve') : 'Decline',
      destructive: erasure || !approve,
    );
    if (note == null) return;
    try {
      await ref.read(serviceRepositoryProvider).decideDataRequest(r.id, approve: approve, note: note);
      ref.invalidate(dataRequestsProvider);
      if (mounted) showSnack(context, approve ? 'Request approved' : 'Request declined');
    } catch (e) {
      if (mounted) showSnack(context, errorText(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final provider = dataRequestsProvider(_status);
    return PermissionGate(
      permission: AdminPermission.usersManage,
      child: Column(children: [
        SizedBox(
          height: 56,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            children: [_chip('Pending', 'pending'), _chip('Completed', 'completed'), _chip('Declined', 'rejected'), _chip('All', null)],
          ),
        ),
        Expanded(
          child: AsyncView<List<DataRequest>>(
            value: ref.watch(provider),
            onRetry: () => ref.invalidate(provider),
            data: (list) => RefreshableList(
              onRefresh: () async {
                ref.invalidate(provider);
                await ref.read(provider.future);
              },
              emptyText: 'No requests here.',
              children: [for (final r in list) _RequestCard(r, onDecide: (approve) => _decide(r, approve: approve))],
            ),
          ),
        ),
      ]),
    );
  }
}

class _RequestCard extends StatelessWidget {
  const _RequestCard(this.r, {required this.onDecide});
  final DataRequest r;
  final void Function(bool approve) onDecide;

  @override
  Widget build(BuildContext context) {
    final late = r.isPending && r.dueAt != null && r.dueAt!.isBefore(DateTime.now());
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Text(r.typeLabel, style: Theme.of(context).textTheme.titleSmall)),
            StatusPill(r.statusLabel, tone: r.isPending ? PillTone.warn : (r.status == 'completed' ? PillTone.good : PillTone.neutral)),
          ]),
          const SizedBox(height: 4),
          Text('Customer ${r.uid}', style: Theme.of(context).textTheme.bodySmall?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
          if (r.createdAt != null) Text('Asked ${_day.format(r.createdAt!)}', style: Theme.of(context).textTheme.bodySmall?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
          if (r.isPending && r.dueAt != null)
            Text('Due ${_day.format(r.dueAt!)}${late ? ' (overdue)' : ''}', style: Theme.of(context).textTheme.bodySmall?.copyWith(color: late ? Theme.of(context).colorScheme.error : Theme.of(context).colorScheme.onSurfaceVariant)),
          if (r.details != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(r.details!)),
          if (r.decisionNote != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text('Decision: ${r.decisionNote}', style: const TextStyle(fontStyle: FontStyle.italic))),
          if (r.isPending)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Wrap(spacing: 8, children: [
                FilledButton(onPressed: () => onDecide(true), child: Text(r.type == 'erasure' ? 'Approve and erase' : 'Approve')),
                OutlinedButton(onPressed: () => onDecide(false), child: const Text('Decline')),
              ]),
            ),
        ]),
      ),
    );
  }
}
