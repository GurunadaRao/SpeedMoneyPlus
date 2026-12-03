import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/auth/admin_permissions.dart';
import '../../core/format/money.dart';
import '../../core/router/app_routes.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text_theme.dart';
import '../../core/ui/index.dart';
import '../../core/widgets/async_view.dart';
import '../auth/presentation/auth_providers.dart';
import '../loans/presentation/widgets/loan_dialogs.dart' show showReasonDialog;
import 'agents_data.dart';

final _when = DateFormat('d MMM, h:mm a');
bool _canManage(WidgetRef ref) => roleCan(
  ref.watch(adminProfileProvider).value?.role,
  AdminPermission.agentsManage,
);

/// "Agents & Customer Allocation" (archive: AdminAgentsScreen).
class AgentsScreen extends ConsumerWidget {
  const AgentsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final agents = ref.watch(agentsProvider);
    final canManage = _canManage(ref);
    return AsyncView<List<AgentItem>>(
      value: agents,
      onRetry: () => ref.invalidate(agentsProvider),
      data: (list) => RefreshIndicator(
        onRefresh: () => ref.refresh(agentsProvider.future),
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              runSpacing: 8,
              children: [
                Text(
                  'FIELD AGENTS (${list.length})',
                  style: AppFont.style(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.8,
                    color: AppColors.textMuted,
                  ),
                ),
                Wrap(
                  spacing: 8,
                  children: [
                    AppButton(
                      label: 'Cash handovers',
                      icon: LucideIcons.handCoins,
                      variant: AppButtonVariant.ghost,
                      onPressed: () => context.go(AppRoutes.handovers),
                    ),
                    if (canManage)
                      AppButton(
                        label: 'New agent',
                        icon: LucideIcons.userPlus,
                        onPressed: () => context.go(AppRoutes.agentCreate),
                      ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 14),
            if (list.isEmpty)
              const Padding(
                padding: EdgeInsets.only(top: 40),
                child: AppEmptyState(
                  icon: LucideIcons.users,
                  title: 'No field agents yet',
                  description: 'Create an agent so loans can be assigned for field collection.',
                ),
              )
            else
              for (final a in list)
                _AgentCard(
                  a: a,
                  onTap: () => context.go(AppRoutes.agent(a.agentId)),
                ),
          ],
        ),
      ),
    );
  }
}

class _AgentCard extends StatelessWidget {
  const _AgentCard({required this.a, required this.onTap});

  final AgentItem a;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: AppCard(
        onTap: onTap,
        child: Row(
          children: [
            CircleAvatar(
              radius: 22,
              backgroundColor: a.active ? cs.secondary : cs.outline,
              child: Text(a.name[0].toUpperCase(), style: theme.textTheme.titleSmall?.copyWith(color: cs.onSecondary)),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(a.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleSmall),
                  Text(
                    [a.phoneMasked, a.email].whereType<String>().join('  ·  '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '${a.activeAssignments} customers · ${formatPaise(a.cashInHandPaise)} cash in hand',
                    style: theme.textTheme.bodySmall?.copyWith(fontWeight: FontWeight.w600, color: cs.primary),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            _Pill(a.active ? 'ACTIVE' : 'SUSPENDED', a.active),
            const SizedBox(width: 4),
            Icon(LucideIcons.chevronRight, size: 16, color: cs.onSurfaceVariant),
          ],
        ),
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill(this.text, this.good);

  final String text;
  final bool good;

  @override
  Widget build(BuildContext context) =>
      AppBadge(label: text, tone: good ? AppBadgeTone.success : AppBadgeTone.danger);
}

/// "Agent Workspace" (archive: AdminAgentDetailScreen): today's figures, customers, collections, account actions.
class AgentWorkspaceScreen extends ConsumerStatefulWidget {
  const AgentWorkspaceScreen({super.key, required this.agentId});

  final String agentId;

  @override
  ConsumerState<AgentWorkspaceScreen> createState() =>
      _AgentWorkspaceScreenState();
}

class _AgentWorkspaceScreenState extends ConsumerState<AgentWorkspaceScreen> {
  bool _busy = false;
  int _tab = 0;

  Future<void> _run(Future<void> Function() op, String done) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await op();
      ref.invalidate(agentOverviewProvider(widget.agentId));
      ref.invalidate(agentsProvider);
      if (mounted) AppToast.success(context, done);
    } catch (e) {
      if (mounted) AppToast.error(context, errorText(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final overview = ref.watch(agentOverviewProvider(widget.agentId));
    final canManage = _canManage(ref);
    final repo = ref.read(agentsRepositoryProvider);
    return AsyncView<AgentOverview>(
      value: overview,
      onRetry: () => ref.invalidate(agentOverviewProvider(widget.agentId)),
      data: (o) => ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (_busy) const LinearProgressIndicator(minHeight: 3),
          _Box(
            child: Row(
              children: [
                CircleAvatar(
                  radius: 26,
                  backgroundColor: AppColors.secondary,
                  child: Text(
                    o.agent.name[0].toUpperCase(),
                    style: AppFont.style(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      color: Theme.of(context).colorScheme.onSecondary,
                    ),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        o.agent.name,
                        style: AppFont.style(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                          color: AppColors.primaryDark,
                        ),
                      ),
                      Text(
                        [
                          o.agent.phoneMasked,
                          o.agent.email,
                        ].whereType<String>().join('  ·  '),
                        style: AppFont.style(
                          fontSize: 12.5,
                          color: AppColors.textSecondary,
                        ),
                      ),
                      if (o.agent.lastLoginAt != null)
                        Text(
                          'Last signed in ${_when.format(o.agent.lastLoginAt!)}',
                          style: AppFont.style(
                            fontSize: 11.5,
                            color: AppColors.textMuted,
                          ),
                        ),
                    ],
                  ),
                ),
                _Pill(o.agent.active ? 'ACTIVE' : 'SUSPENDED', o.agent.active),
              ],
            ),
          ),
          AppTileGrid(
            children: [
              _Tile(
                'Collected today',
                formatPaise(o.todayTotalPaise),
                '${o.todayCollections} payments',
              ),
              _Tile(
                'Cash in hand',
                formatPaise(o.agent.cashInHandPaise),
                'Handover due ${formatPaise(o.pendingHandoverPaise)}',
              ),
              _Tile('Customers', '${o.activeAssignments}', 'Assigned loans'),
              _Tile('Overdue', '${o.overdueLoans}', 'Need a visit'),
            ],
          ),
          const SizedBox(height: 12),
          SegmentedButton<int>(
            segments: const [
              ButtonSegment(value: 0, label: Text('Customers')),
              ButtonSegment(value: 1, label: Text('Collections')),
            ],
            selected: {_tab},
            onSelectionChanged: (s) => setState(() => _tab = s.first),
          ),
          const SizedBox(height: 12),
          if (_tab == 0)
            _CustomersList(agentId: widget.agentId)
          else
            _CollectionsList(agentId: widget.agentId),
          if (canManage)
            _Box(
              title: 'Account Control',
              child: Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  AppButton(
                    variant: AppButtonVariant.secondary,
                    onPressed: _busy
                        ? null
                        : () async {
                            final reason = await showReasonDialog(
                              context,
                              title: o.agent.active
                                  ? 'Suspend this agent?'
                                  : 'Reactivate this agent?',
                              label: 'Reason (kept in the audit trail)',
                              confirmLabel: o.agent.active
                                  ? 'Suspend'
                                  : 'Reactivate',
                              destructive: o.agent.active,
                            );
                            if (reason == null) return;
                            await _run(
                              () => repo.setStatus(
                                widget.agentId,
                                active: !o.agent.active,
                                reason: reason,
                              ),
                              o.agent.active
                                  ? 'Agent suspended.'
                                  : 'Agent reactivated.',
                            );
                          },
                    icon: o.agent.active ? LucideIcons.userX : LucideIcons.userCheck,
                    label: o.agent.active ? 'Suspend' : 'Reactivate',
                  ),
                  AppButton(
                    variant: AppButtonVariant.secondary,
                    onPressed: _busy
                        ? null
                        : () async {
                            final pw = await showNewPasswordDialog(context);
                            if (pw == null) return;
                            await _run(
                              () => repo.setPassword(widget.agentId, pw),
                              'Password changed. The agent is signed out everywhere.',
                            );
                          },
                    icon: LucideIcons.keyRound,
                    label: 'Reset password',
                  ),
                  AppButton(
                    variant: AppButtonVariant.ghost,
                    onPressed: () => context.go(AppRoutes.agentPerformance),
                    icon: LucideIcons.chartLine,
                    label: 'Performance & targets',
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _CustomersList extends ConsumerWidget {
  const _CustomersList({required this.agentId});

  final String agentId;

  @override
  Widget build(
    BuildContext context,
    WidgetRef ref,
  ) => AsyncView<List<AgentCustomer>>(
    value: ref.watch(agentCustomersProvider(agentId)),
    onRetry: () => ref.invalidate(agentCustomersProvider(agentId)),
    data: (list) => _Box(
      title: 'Assigned customers (${list.length})',
      child: list.isEmpty
          ? Text(
              'No customers assigned.',
              style: AppFont.style(fontSize: 13, color: AppColors.textMuted),
            )
          : Column(
              children: [
                for (final c in list)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    onTap: () => context.go(AppRoutes.request(c.loanId)),
                    title: Text(
                      c.name,
                      style: AppFont.style(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: AppColors.primaryDark,
                      ),
                    ),
                    subtitle: Text(
                      '${c.phoneMasked ?? ''}${c.nextDueDate == null ? '' : '  ·  next due ${c.nextDueDate}'}',
                      style: AppFont.style(
                        fontSize: 12,
                        color: AppColors.textSecondary,
                      ),
                    ),
                    trailing: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        if (c.outstandingPaise != null)
                          Text(
                            formatPaise(c.outstandingPaise!),
                            style: AppFont.style(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w800,
                              color: AppColors.primaryDark,
                            ),
                          ),
                        if (c.overdue) const _Pill('OVERDUE', false),
                      ],
                    ),
                  ),
              ],
            ),
    ),
  );
}

class _CollectionsList extends ConsumerWidget {
  const _CollectionsList({required this.agentId});

  final String agentId;

  @override
  Widget build(
    BuildContext context,
    WidgetRef ref,
  ) => AsyncView<List<AgentCollection>>(
    value: ref.watch(agentCollectionsProvider(agentId)),
    onRetry: () => ref.invalidate(agentCollectionsProvider(agentId)),
    data: (list) => _Box(
      title: 'Collections (${list.length})',
      child: list.isEmpty
          ? Text(
              'No collections yet.',
              style: AppFont.style(fontSize: 13, color: AppColors.textMuted),
            )
          : Column(
              children: [
                for (final p in list)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    onTap: p.loanId.isEmpty
                        ? null
                        : () => context.go(AppRoutes.request(p.loanId)),
                    title: Text(
                      p.receiptNo ?? 'Payment',
                      style: AppFont.style(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: AppColors.primaryDark,
                      ),
                    ),
                    subtitle: Text(
                      '${p.channel} · ${p.status}${p.createdAt == null ? '' : ' · ${_when.format(p.createdAt!)}'}',
                      style: AppFont.style(
                        fontSize: 12,
                        color: AppColors.textSecondary,
                      ),
                    ),
                    trailing: Text(
                      formatPaise(p.amountPaise),
                      style: AppFont.style(
                        fontSize: 14,
                        fontWeight: FontWeight.w800,
                        color: p.status == 'completed'
                            ? AppColors.primary
                            : AppColors.textMuted,
                      ),
                    ),
                  ),
              ],
            ),
    ),
  );
}

/// Same rules as the server's staff password policy (lib/passwordHasher.policyViolation): 12–128 characters, upper and
/// lower case and a digit, and not containing the person's name parts or email name (3+ letters). Null when fine.
String? staffPasswordError(String pw, {String name = '', String email = ''}) {
  if (pw.length < 12) return 'Use at least 12 characters';
  if (pw.length > 128) return 'Use at most 128 characters';
  if (!RegExp('[a-z]').hasMatch(pw) ||
      !RegExp('[A-Z]').hasMatch(pw) ||
      !RegExp(r'\d').hasMatch(pw)) {
    return 'Use upper and lower case letters and a digit';
  }
  final lower = pw.toLowerCase();
  final parts = [
    email.trim().split('@').first,
    ...name.trim().split(RegExp(r'\s+')),
  ].where((p) => p.length >= 3);
  if (parts.any((p) => lower.contains(p.toLowerCase()))) {
    return 'Do not use the agent’s name or email in the password';
  }
  return null;
}

/// A new password with confirmation. The server applies the staff password policy.
Future<String?> showNewPasswordDialog(BuildContext context) =>
    showDialog<String>(
      context: context,
      builder: (ctx) {
        final a = TextEditingController();
        final b = TextEditingController();
        return StatefulBuilder(
          builder: (ctx, setState) {
            final problem = a.text.isEmpty ? null : staffPasswordError(a.text);
            final ok = a.text.isNotEmpty && problem == null && a.text == b.text;
            return AlertDialog(
              title: const Text('Set a new password'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: a,
                    obscureText: true,
                    onChanged: (_) => setState(() {}),
                    decoration: InputDecoration(
                      labelText: 'New password',
                      helperText:
                          '12+ characters, upper and lower case and a digit',
                      errorText: problem,
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: b,
                    obscureText: true,
                    onChanged: (_) => setState(() {}),
                    decoration: const InputDecoration(
                      labelText: 'Confirm password',
                    ),
                  ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('Cancel'),
                ),
                FilledButton(
                  onPressed: ok ? () => Navigator.pop(ctx, a.text) : null,
                  child: const Text('Save'),
                ),
              ],
            );
          },
        );
      },
    );

/// "Create Field Agent" (archive: AdminCreateAgentScreen).
class CreateAgentScreen extends ConsumerStatefulWidget {
  const CreateAgentScreen({super.key});

  @override
  ConsumerState<CreateAgentScreen> createState() => _CreateAgentScreenState();
}

class _CreateAgentScreenState extends ConsumerState<CreateAgentScreen> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _email = TextEditingController();
  final _phone = TextEditingController();
  final _pw = TextEditingController();
  bool _busy = false;

  @override
  void dispose() {
    for (final c in [_name, _email, _phone, _pw]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (!(_form.currentState?.validate() ?? false) || _busy) return;
    setState(() => _busy = true);
    try {
      final a = await ref
          .read(agentsRepositoryProvider)
          .create(
            name: _name.text.trim(),
            email: _email.text.trim(),
            phone: _phone.text.trim(),
            password: _pw.text,
          );
      ref.invalidate(agentsProvider);
      if (!mounted) return;
      AppToast.success(context, 'Agent ${a.name} created.');
      context.go(AppRoutes.agent(a.agentId));
    } catch (e) {
      if (mounted) AppToast.error(context, errorText(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Center(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 640),
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _Box(
            title: 'Agent details',
            child: Form(
              key: _form,
              child: Column(
                children: [
                  TextFormField(
                    controller: _name,
                    decoration: const InputDecoration(labelText: 'Full name'),
                    validator: (v) => (v ?? '').trim().length < 2
                        ? "Enter the agent's name"
                        : null,
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _email,
                    keyboardType: TextInputType.emailAddress,
                    decoration: const InputDecoration(
                      labelText: 'Work email (used to sign in)',
                    ),
                    validator: (v) =>
                        RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$')
                            .hasMatch((v ?? '').trim())
                        ? null
                        : 'Enter a valid email',
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _phone,
                    keyboardType: TextInputType.phone,
                    inputFormatters: [
                      FilteringTextInputFormatter.digitsOnly,
                      LengthLimitingTextInputFormatter(10),
                    ],
                    decoration: const InputDecoration(
                      labelText: 'Mobile number',
                      prefixText: '+91 ',
                    ),
                    validator: (v) => RegExp(r'^[6-9]\d{9}$').hasMatch(v ?? '')
                        ? null
                        : 'Enter a 10-digit mobile number',
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _pw,
                    obscureText: true,
                    decoration: const InputDecoration(
                      labelText: 'Temporary password',
                      helperText: '12+ characters, upper and lower case and a digit; not the name or email',
                      helperMaxLines: 2,
                    ),
                    validator: (v) => staffPasswordError(
                      v ?? '',
                      name: _name.text,
                      email: _email.text,
                    ),
                  ),
                  const SizedBox(height: 20),
                  AppButton(
                    label: 'Create agent',
                    size: AppButtonSize.lg,
                    expanded: true,
                    isLoading: _busy,
                    onPressed: _busy ? null : _save,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

/// Cash handovers from agents, waiting to be confirmed as received.
class HandoversScreen extends ConsumerStatefulWidget {
  const HandoversScreen({super.key});

  @override
  ConsumerState<HandoversScreen> createState() => _HandoversScreenState();
}

class _HandoversScreenState extends ConsumerState<HandoversScreen> {
  bool _busy = false;

  Future<void> _confirm(CashHandover h) async {
    setState(() => _busy = true);
    try {
      await ref.read(agentsRepositoryProvider).confirmHandover(h.handoverId);
      ref.invalidate(handoversProvider);
      ref.invalidate(agentsProvider);
      if (mounted) AppToast.success(context, 'Cash received.');
    } catch (e) {
      if (mounted) AppToast.error(context, errorText(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final canConfirm = roleCan(
      ref.watch(adminProfileProvider).value?.role,
      AdminPermission.paymentsRecord,
    );
    final names = {
      for (final a in ref.watch(agentsProvider).value ?? const <AgentItem>[])
        a.agentId: a.name,
    };
    return AsyncView<List<CashHandover>>(
      value: ref.watch(handoversProvider(null)),
      onRetry: () => ref.invalidate(handoversProvider),
      data: (list) => list.isEmpty
          ? const Center(
              child: AppEmptyState(
                icon: LucideIcons.handCoins,
                title: 'No cash handovers yet.',
                description: 'Handovers submitted by agents appear here.',
              ),
            )
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                if (_busy) const LinearProgressIndicator(minHeight: 3),
                for (final h in list)
                  _Box(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Icon(
                              LucideIcons.handCoins,
                              color: AppColors.primary,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    formatPaise(h.amountPaise),
                                    style: AppFont.style(
                                      fontSize: 16,
                                      fontWeight: FontWeight.w800,
                                      color: AppColors.primaryDark,
                                    ),
                                  ),
                                  Text(
                                    '${names[h.agentId] ?? h.agentId}${h.createdAt == null ? '' : ' · ${_when.format(h.createdAt!)}'}',
                                    style: AppFont.style(
                                      fontSize: 12,
                                      color: AppColors.textSecondary,
                                    ),
                                  ),
                                  if (h.note?.isNotEmpty ?? false)
                                    Text(
                                      h.note!,
                                      style: AppFont.style(
                                        fontSize: 12,
                                        color: AppColors.textMuted,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                            if (!(h.status == 'submitted' && canConfirm)) ...[
                              const SizedBox(width: 8),
                              _Pill(
                                h.status.toUpperCase(),
                                h.status != 'submitted',
                              ),
                            ],
                          ],
                        ),
                        if (h.status == 'submitted' && canConfirm) ...[
                          const SizedBox(height: 12),
                          Align(
                            alignment: Alignment.centerRight,
                            child: AppButton(
                              label: 'Confirm received',
                              onPressed: _busy ? null : () => _confirm(h),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
              ],
            ),
    );
  }
}

class _Box extends StatelessWidget {
  const _Box({this.title, required this.child});

  final String? title;
  final Widget child;

  @override
  Widget build(BuildContext context) => AppPanel(title: title, child: child);
}

class _Tile extends StatelessWidget {
  const _Tile(this.label, this.value, this.sub);

  final String label;
  final String value;
  final String sub;

  @override
  Widget build(BuildContext context) => AppStatTile(label: label, value: value, caption: sub);
}