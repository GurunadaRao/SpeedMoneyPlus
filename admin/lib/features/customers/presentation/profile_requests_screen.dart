import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/router/app_routes.dart';
import '../../../core/ui/index.dart';
import '../../../core/widgets/async_view.dart';
import '../../loans/presentation/widgets/loan_dialogs.dart' show showReasonDialog;
import '../data/customers_repository.dart';
import '../domain/customer_models.dart';

final _when = DateFormat('d MMM, h:mm a');

/// "Profile Edit Requests" (archive: AdminProfileRequestsScreen). Customers' profiles lock after onboarding; a request
/// asks to change named fields. Approve = a time-limited grant (the server caps it); reject needs a note.
class ProfileRequestsScreen extends ConsumerStatefulWidget {
  const ProfileRequestsScreen({super.key});

  @override
  ConsumerState<ProfileRequestsScreen> createState() => _ProfileRequestsScreenState();
}

class _ProfileRequestsScreenState extends ConsumerState<ProfileRequestsScreen> {
  String? _status = 'pending';
  bool _busy = false;

  static const _filters = {'pending': 'Pending', 'approved': 'Approved', 'rejected': 'Rejected', 'expired': 'Expired', null: 'All'};

  Future<void> _decide(EditRequest r, {required bool approve}) async {
    final repo = ref.read(customersRepositoryProvider);
    Future<void> Function() op;
    if (approve) {
      final hours = await _pickHours();
      if (hours == null) return;
      op = () => repo.approveEdit(r.requestId, until: DateTime.now().add(Duration(hours: hours)));
    } else {
      final note = await showReasonDialog(context, title: 'Reject this request?', label: 'Note for the customer', confirmLabel: 'Reject', destructive: true);
      if (note == null) return;
      op = () => repo.rejectEdit(r.requestId, note: note);
    }
    setState(() => _busy = true);
    try {
      await op();
      ref.invalidate(editRequestsProvider);
      if (mounted) AppToast.success(context, approve ? 'Access granted.' : 'Request rejected.');
    } catch (e) {
      if (mounted) AppToast.error(context, errorText(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<int?> _pickHours() => showDialog<int>(
        context: context,
        builder: (ctx) => SimpleDialog(
          title: const Text('Allow changes for'),
          children: [
            for (final h in const [2, 24, 72])
              SimpleDialogOption(onPressed: () => Navigator.pop(ctx, h), child: Text(h < 24 ? '$h hours' : '${h ~/ 24} day${h == 24 ? '' : 's'}')),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    final requests = ref.watch(editRequestsProvider(_status));
    return Column(children: [
      Container(
        color: Theme.of(context).colorScheme.surfaceContainerLowest,
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        child: SizedBox(
          height: 44,
          child: ListView(scrollDirection: Axis.horizontal, children: [
            for (final e in _filters.entries)
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: ChoiceChip(
                  label: Text(e.value),
                  selected: _status == e.key,
                  showCheckmark: false,
                  selectedColor: Theme.of(context).colorScheme.primaryContainer,
                  onSelected: (_) => setState(() => _status = e.key),
                ),
              ),
          ]),
        ),
      ),
      if (_busy) const LinearProgressIndicator(minHeight: 3),
      Expanded(
        child: AsyncView<List<EditRequest>>(
          value: requests,
          onRetry: () => ref.invalidate(editRequestsProvider(_status)),
          data: (list) => list.isEmpty
              ? const Center(child: AppEmptyState(icon: LucideIcons.inbox, title: 'No requests here.', description: 'Profile change requests will appear here.'))
              : ListView.separated(
                  padding: const EdgeInsets.all(16),
                  itemCount: list.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 12),
                  itemBuilder: (context, i) => _RequestCard(
                    r: list[i],
                    busy: _busy,
                    onApprove: () => _decide(list[i], approve: true),
                    onReject: () => _decide(list[i], approve: false),
                    onCustomer: () => context.go(AppRoutes.customer(list[i].uid)),
                  ),
                ),
        ),
      ),
    ]);
  }
}

class _RequestCard extends StatelessWidget {
  const _RequestCard({required this.r, required this.busy, required this.onApprove, required this.onReject, required this.onCustomer});

  final EditRequest r;
  final bool busy;
  final VoidCallback onApprove;
  final VoidCallback onReject;
  final VoidCallback onCustomer;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final pending = r.status == 'pending';
    return AppCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(LucideIcons.userPen, size: 18, color: cs.primary),
          const SizedBox(width: 8),
          Expanded(
            child: Text(r.fields.map((f) => profileFieldLabels[f] ?? humanize(f)).join(', '), style: theme.textTheme.titleSmall),
          ),
          const SizedBox(width: 8),
          AppBadge(
            label: r.status.toUpperCase(),
            tone: pending ? AppBadgeTone.warning : (r.status == 'approved' ? AppBadgeTone.success : AppBadgeTone.neutral),
          ),
        ]),
        const SizedBox(height: 8),
        Text('${humanize(r.category)} · ${r.createdAt == null ? '' : _when.format(r.createdAt!)}',
            style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
        const SizedBox(height: 8),
        Text('"${r.reason}"', style: theme.textTheme.bodyMedium),
        if (r.grantedUntil != null) ...[
          const SizedBox(height: 8),
          Text('Allowed until ${_when.format(r.grantedUntil!)}', style: theme.textTheme.bodySmall?.copyWith(fontWeight: FontWeight.w600, color: cs.primary)),
        ],
        if (r.decisionNote != null) ...[
          const SizedBox(height: 8),
          Text('Note: ${r.decisionNote}', style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
        ],
        const SizedBox(height: 12),
        Wrap(spacing: 8, runSpacing: 8, children: [
          AppButton(label: 'Open customer', icon: LucideIcons.user, variant: AppButtonVariant.ghost, onPressed: onCustomer),
          if (pending) ...[
            AppButton(label: 'Reject', variant: AppButtonVariant.dangerOutlined, onPressed: busy ? null : onReject),
            AppButton(label: 'Approve', onPressed: busy ? null : onApprove),
          ],
        ]),
      ]),
    );
  }
}