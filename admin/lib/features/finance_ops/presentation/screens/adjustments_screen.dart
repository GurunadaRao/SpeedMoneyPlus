import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/auth/admin_permissions.dart';
import '../../../../core/format/money.dart';
import '../../../../core/router/app_routes.dart';
import '../../../../core/theme/app_tokens.dart';
import '../../../../core/ui/index.dart';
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
        padding: const EdgeInsets.only(right: AppSpacing.xs),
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
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm, vertical: AppSpacing.xs),
                children: [_chip('Pending', 'pending'), _chip('Approved', 'approved'), _chip('Rejected', 'rejected'), _chip('All', null)],
              ),
            ),
            if (canRequest)
              Padding(padding: const EdgeInsets.only(right: AppSpacing.sm), child: AppButton(label: 'New request', icon: Icons.add, onPressed: _request)),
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
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    return AppCard(
      margin: const EdgeInsets.only(bottom: AppSpacing.sm),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: Text('${a.kind.label}${a.amountPaise == null ? '' : ' · ${formatPaise(a.amountPaise!)}'}', style: theme.textTheme.titleSmall)),
          const SizedBox(width: AppSpacing.xs),
          StatusPill(a.status == 'pending' ? 'Pending' : (a.status == 'approved' ? 'Approved' : 'Rejected'), tone: tone),
        ]),
        const SizedBox(height: AppSpacing.xxs),
        Text(a.reason),
        const SizedBox(height: AppSpacing.xxs),
        Text('Asked by ${a.requestedBy}${a.createdAt == null ? '' : ' · ${_day.format(a.createdAt!)}'}', style: muted),
        if (a.decisionNote != null) Text('Decision: ${a.decisionNote}', style: muted?.copyWith(fontStyle: FontStyle.italic)),
        const SizedBox(height: AppSpacing.xs),
        Wrap(spacing: AppSpacing.xs, runSpacing: AppSpacing.xs, children: [
          if (onDecide != null) ...[
            AppButton(label: 'Approve', onPressed: () => onDecide!(true)),
            AppButton(label: 'Reject', variant: AppButtonVariant.dangerOutlined, onPressed: () => onDecide!(false)),
          ],
          AppButton(label: 'Open the loan', variant: AppButtonVariant.ghost, onPressed: () => context.go(AppRoutes.request(a.loanId))),
        ]),
      ]),
    );
  }
}
