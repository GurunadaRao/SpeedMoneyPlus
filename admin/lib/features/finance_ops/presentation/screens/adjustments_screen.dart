import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/auth/admin_permissions.dart';
import '../../../../core/format/money.dart';
import '../../../../core/router/app_routes.dart';
import '../../../../core/widgets/async_view.dart';
import '../../../../core/widgets/permission_gate.dart';
import '../../../../core/widgets/status_pill.dart';
import '../../../auth/presentation/auth_providers.dart';
import '../../../loans/presentation/widgets/loan_dialogs.dart';
import '../../domain/finance_ops_models.dart';
import '../finance_ops_providers.dart';
import '../widgets/finance_dialogs.dart';

final _day = DateFormat('d MMM y');

/// Waivers and write-offs. One person asks, a different person approves (four-eyes, enforced by the server).
/// Asking needs `adjustments.request`; deciding needs `adjustments.approve`.
class AdjustmentsScreen extends ConsumerStatefulWidget {
  const AdjustmentsScreen({super.key});

  @override
  ConsumerState<AdjustmentsScreen> createState() => _AdjustmentsScreenState();
}

class _AdjustmentsScreenState extends ConsumerState<AdjustmentsScreen> {
  String? _status = 'pending';

  Widget _chip(String label, String? value) => Padding(
        padding: const EdgeInsets.only(right: 8),
        child: ChoiceChip(label: Text(label), selected: _status == value, onSelected: (_) => setState(() => _status = value)),
      );

  Future<void> _request() async {
    final input = await showAdjustmentRequestDialog(context);
    if (input == null) return;
    try {
      await ref.read(financeOpsRepositoryProvider).requestAdjustment(input.loanId, kind: input.kind, amountPaise: input.amountPaise, reason: input.reason);
      ref.invalidate(adjustmentsProvider);
      if (mounted) showSnack(context, 'Sent for approval');
    } catch (e) {
      if (mounted) showSnack(context, errorText(e));
    }
  }

  Future<void> _decide(Adjustment a, {required bool approve}) async {
    final note = await showReasonDialog(
      context,
      title: approve ? 'Approve ${a.kind.label.toLowerCase()}' : 'Reject ${a.kind.label.toLowerCase()}',
      label: 'Note for the record',
      confirmLabel: approve ? 'Approve' : 'Reject',
      minLength: 3,
      destructive: !approve,
    );
    if (note == null) return;
    try {
      await ref.read(financeOpsRepositoryProvider).decideAdjustment(a.id, approve: approve, note: note);
      ref.invalidate(adjustmentsProvider);
      if (mounted) showSnack(context, approve ? 'Approved' : 'Rejected');
    } catch (e) {
      if (mounted) showSnack(context, errorText(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final provider = adjustmentsProvider(_status);
    final me = ref.watch(adminProfileProvider).value;
    final canRequest = roleCan(me?.role, AdminPermission.adjustmentsRequest);
    final canDecide = roleCan(me?.role, AdminPermission.adjustmentsApprove);
    return PermissionGate(
      permission: AdminPermission.loansRead,
      child: Column(children: [
        SizedBox(
          height: 64,
          child: Row(children: [
            Expanded(
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                children: [_chip('Pending', 'pending'), _chip('Approved', 'approved'), _chip('Rejected', 'rejected'), _chip('All', null)],
              ),
            ),
            if (canRequest) Padding(padding: const EdgeInsets.only(right: 12), child: FilledButton.icon(onPressed: _request, icon: const Icon(Icons.add), label: const Text('New request'))),
          ]),
        ),
        Expanded(
          child: AsyncView<List<Adjustment>>(
            value: ref.watch(provider),
            onRetry: () => ref.invalidate(provider),
            data: (list) => RefreshableList(
              onRefresh: () async {
                ref.invalidate(provider);
                await ref.read(provider.future);
              },
              emptyText: 'No requests here.',
              children: [
                for (final a in list)
                  _AdjustmentCard(
                    a,
                    // The server also refuses deciding your own request; hiding the buttons just avoids the dead end.
                    onDecide: canDecide && a.isPending && a.requestedBy != me?.adminId ? (approve) => _decide(a, approve: approve) : null,
                  ),
              ],
            ),
          ),
        ),
      ]),
    );
  }
}

class _AdjustmentCard extends StatelessWidget {
  const _AdjustmentCard(this.a, {required this.onDecide});
  final Adjustment a;
  final void Function(bool approve)? onDecide;

  @override
  Widget build(BuildContext context) {
    final tone = a.isPending ? PillTone.warn : (a.status == 'approved' ? PillTone.good : PillTone.bad);
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Text('${a.kind.label}${a.amountPaise == null ? '' : ' · ${formatPaise(a.amountPaise!)}'}', style: Theme.of(context).textTheme.titleSmall)),
            StatusPill(a.status == 'pending' ? 'Pending' : (a.status == 'approved' ? 'Approved' : 'Rejected'), tone: tone),
          ]),
          const SizedBox(height: 4),
          Text(a.reason),
          const SizedBox(height: 4),
          Text('Asked by ${a.requestedBy}${a.createdAt == null ? '' : ' · ${_day.format(a.createdAt!)}'}', style: Theme.of(context).textTheme.bodySmall?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
          if (a.decisionNote != null) Text('Decision: ${a.decisionNote}', style: const TextStyle(fontStyle: FontStyle.italic, fontSize: 12)),
          Align(alignment: Alignment.centerLeft, child: TextButton(onPressed: () => context.go(AppRoutes.request(a.loanId)), child: const Text('Open the loan'))),
          if (onDecide != null)
            Wrap(spacing: 8, children: [
              FilledButton(onPressed: () => onDecide!(true), child: const Text('Approve')),
              OutlinedButton(onPressed: () => onDecide!(false), child: const Text('Reject')),
            ]),
        ]),
      ),
    );
  }
}
