import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/auth/admin_permissions.dart';
import '../../../../core/router/app_routes.dart';
import '../../../../core/theme/app_semantic_colors.dart';
import '../../../../core/widgets/async_view.dart';
import '../../../../core/widgets/permission_gate.dart';
import '../../../../core/widgets/status_pill.dart';
import '../../../auth/presentation/auth_providers.dart';
import '../../../loans/presentation/widgets/loan_dialogs.dart';
import '../../domain/service_models.dart';
import '../service_providers.dart';
import 'grievances_screen.dart';

final _stamp = DateFormat('d MMM y, h:mm a');

/// One complaint with its conversation. Staff can take it, reply (or leave an internal note the customer never sees),
/// resolve it with a written resolution, and close it once resolved.
class GrievanceDetailScreen extends ConsumerStatefulWidget {
  const GrievanceDetailScreen({super.key, required this.grvId});
  final String grvId;

  @override
  ConsumerState<GrievanceDetailScreen> createState() => _GrievanceDetailScreenState();
}

class _GrievanceDetailScreenState extends ConsumerState<GrievanceDetailScreen> {
  final _reply = TextEditingController();
  bool _internal = false;
  bool _busy = false;

  @override
  void dispose() {
    _reply.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action, {String? done}) async {
    setState(() => _busy = true);
    try {
      await action();
      ref.invalidate(grievanceThreadProvider(widget.grvId));
      ref.invalidate(grievancesProvider);
      if (mounted && done != null) showSnack(context, done);
    } catch (e) {
      if (mounted) showSnack(context, errorText(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _send() async {
    final text = _reply.text.trim();
    if (text.isEmpty) return;
    await _run(() async {
      await ref.read(serviceRepositoryProvider).reply(widget.grvId, text, internal: _internal);
      _reply.clear();
    }, done: _internal ? 'Note saved' : 'Reply sent');
  }

  Future<void> _resolve() async {
    final text = await showReasonDialog(context, title: 'Resolve complaint', label: 'Resolution the customer will read', confirmLabel: 'Resolve', minLength: 10);
    if (text == null) return;
    await _run(() => ref.read(serviceRepositoryProvider).resolve(widget.grvId, text), done: 'Complaint resolved');
  }

  @override
  Widget build(BuildContext context) {
    final thread = ref.watch(grievanceThreadProvider(widget.grvId));
    final me = ref.watch(adminProfileProvider).value;
    return PermissionGate(
      permission: AdminPermission.grievancesManage,
      child: AsyncView<GrievanceThread>(
        value: thread,
        onRetry: () => ref.invalidate(grievanceThreadProvider(widget.grvId)),
        data: (t) {
          final g = t.grievance;
          return ListView(padding: const EdgeInsets.all(16), children: [
            Row(children: [
              Expanded(child: Text(g.subject, style: Theme.of(context).textTheme.titleLarge)),
              StatusPill(g.status.label, tone: grievanceTone(g.status)),
            ]),
            const SizedBox(height: 4),
            Text('${g.categoryLabel}${g.createdAt == null ? '' : ' · ${_stamp.format(g.createdAt!)}'}', style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
            if (g.slaDueAt != null) Text('Resolve by ${_stamp.format(g.slaDueAt!)}${g.isOverdue(DateTime.now()) ? ' (overdue)' : ''}', style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: g.isOverdue(DateTime.now()) ? Theme.of(context).colorScheme.error : Theme.of(context).colorScheme.onSurfaceVariant)),
            const SizedBox(height: 12),
            Card(child: Padding(padding: const EdgeInsets.all(16), child: Text(g.description))),
            if (g.loanId != null)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(onPressed: () => context.go(AppRoutes.request(g.loanId!)), child: const Text('Open the loan')),
              ),
            if (g.resolution != null) Card(color: context.appColors.successContainer, child: Padding(padding: const EdgeInsets.all(16), child: Text('Resolution: ${g.resolution}', style: TextStyle(color: context.appColors.onSuccessContainer)))),
            if (g.rating != null) Padding(padding: const EdgeInsets.only(top: 4), child: Text('Customer rating: ${g.rating}/5')),
            const SizedBox(height: 8),
            Wrap(spacing: 8, runSpacing: 8, children: [
              if (g.isWorkable && g.assignedTo != me?.adminId)
                OutlinedButton(onPressed: _busy || me == null ? null : () => _run(() => ref.read(serviceRepositoryProvider).assign(g.id, assignee: me.adminId), done: 'Assigned to you'), child: const Text('Assign to me')),
              if (g.isWorkable) FilledButton(onPressed: _busy ? null : _resolve, child: const Text('Resolve')),
              if (g.status == GrievanceStatus.resolved)
                FilledButton(onPressed: _busy ? null : () => _run(() => ref.read(serviceRepositoryProvider).close(g.id), done: 'Complaint closed'), child: const Text('Close')),
            ]),
            const SizedBox(height: 16),
            Text('Conversation', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            if (t.messages.isEmpty) Text('No messages yet.', style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant)),
            for (final m in t.messages) _Bubble(m),
            if (g.status != GrievanceStatus.closed) ...[
              const SizedBox(height: 12),
              TextField(controller: _reply, minLines: 2, maxLines: 5, maxLength: 2000, decoration: InputDecoration(labelText: _internal ? 'Internal note' : 'Reply to customer')),
              Row(children: [
                Checkbox(value: _internal, onChanged: (v) => setState(() => _internal = v ?? false)),
                const Expanded(child: Text('Internal note (customer cannot see it)')),
                FilledButton(onPressed: _busy ? null : _send, child: Text(_internal ? 'Save note' : 'Send')),
              ]),
            ],
          ]);
        },
      ),
    );
  }
}

class _Bubble extends StatelessWidget {
  const _Bubble(this.m);
  final GrievanceMessage m;

  @override
  Widget build(BuildContext context) {
    final who = m.fromCustomer ? 'Customer' : (m.internal ? 'Staff note (internal)' : 'Staff');
    final cs = Theme.of(context).colorScheme;
    return Align(
      alignment: m.fromCustomer ? Alignment.centerLeft : Alignment.centerRight,
      child: Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.all(12),
        constraints: const BoxConstraints(maxWidth: 520),
        decoration: BoxDecoration(
          color: m.internal ? context.appColors.warningContainer : (m.fromCustomer ? cs.surfaceContainerLow : cs.tertiaryContainer),
          borderRadius: BorderRadius.circular(16),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('$who${m.at == null ? '' : ' · ${_stamp.format(m.at!)}'}', style: Theme.of(context).textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
          const SizedBox(height: 4),
          Text(m.text),
        ]),
      ),
    );
  }
}
