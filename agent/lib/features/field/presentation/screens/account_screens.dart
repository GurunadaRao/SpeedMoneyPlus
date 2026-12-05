import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/format/money.dart';
import '../../../../core/router/app_router.dart';
import '../../../../core/state/app_state.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/ui/agent_ui.dart';
import '../../../push/presentation/push_coordinator.dart';
import '../../domain/field_models.dart';
import '../field_providers.dart';

/// Cash in hand and the handovers to the office.
class HandoversScreen extends ConsumerStatefulWidget {
  const HandoversScreen({super.key});

  @override
  ConsumerState<HandoversScreen> createState() => _HandoversScreenState();
}

class _HandoversScreenState extends ConsumerState<HandoversScreen> {
  final _amount = TextEditingController();
  final _note = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final paise = parseRupeesToPaise(_amount.text);
    if (paise == null || paise < 100) return setState(() => _error = 'Enter the cash amount you are handing over.');
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(collectionRepositoryProvider).submitHandover(paise, note: _note.text.trim());
      _amount.clear();
      _note.clear();
      ref.invalidate(handoversProvider);
      ref.invalidate(portfolioProvider);
      if (mounted) showMessage(context, 'Handover sent. The office will confirm receipt.');
    } catch (e) {
      if (mounted) setState(() => _error = errorText(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cash = ref.watch(portfolioProvider);
    final list = ref.watch(handoversProvider);
    return TabPage(
      onRefresh: () async {
        ref.invalidate(handoversProvider);
        ref.invalidate(portfolioProvider);
      },
      children: [
        Panel(child: InfoRow('Cash in hand', cash.asData == null ? '…' : formatPaise(cash.asData!.value.cashInHandPaise), emphasize: true)),
        const SectionLabel('Hand cash to the office'),
        Panel(
          child: Column(children: [
            TextField(controller: _amount, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Amount (₹)')),
            const SizedBox(height: 12),
            TextField(controller: _note, maxLength: 200, decoration: const InputDecoration(labelText: 'Note (optional)')),
            if (_error != null) Align(alignment: Alignment.centerLeft, child: ErrorText(_error!)),
            const SizedBox(height: 16),
            SizedBox(width: double.infinity, child: FilledButton(onPressed: _busy ? null : _submit, child: _busy ? const ButtonSpinner() : const Text('Send handover'))),
          ]),
        ),
        const SectionLabel('Handovers'),
        AsyncBody<List<Handover>>(
          value: list,
          onRetry: () => ref.invalidate(handoversProvider),
          data: (items) => items.isEmpty
              ? const EmptyState('No handovers yet.')
              : Column(children: [
                  for (final h in items)
                    ListRow(
                      title: formatPaise(h.amountPaise),
                      subtitle: '${formatDay(h.createdAt)}${h.note == null ? '' : ' · ${h.note}'}',
                      trailing: StatusChip(h.status == 'received' ? 'Received' : 'Waiting', warn: h.status != 'received'),
                    ),
                ]),
        ),
      ],
    );
  }
}

/// Who is signed in, the cash they are holding, and sign-out.
class ProfileScreen extends ConsumerWidget {
  const ProfileScreen({super.key});

  Future<void> _signOut(BuildContext context, WidgetRef ref) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Sign out'),
        content: const Text('Are you sure you want to sign out of SpeedMoney Agent?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Sign out')),
        ],
      ),
    );
    if (ok != true) return;
    // Drop the push token first: logout revokes the session the request authenticates with.
    await ref.read(pushCoordinatorProvider).unregister();
    await ref.read(agentAuthRepositoryProvider).signOut();
    ref.read(appSessionProvider.notifier).signOut();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Theme.of(context).textTheme;
    final me = ref.watch(agentProfileProvider);
    final cash = ref.watch(portfolioProvider).asData?.value.cashInHandPaise;
    return TabPage(
      onRefresh: () async {
        ref.invalidate(agentProfileProvider);
        ref.invalidate(portfolioProvider);
      },
      children: [
        AsyncBody<AgentProfile>(
          value: me,
          onRetry: () => ref.invalidate(agentProfileProvider),
          data: (a) => Panel(
            child: Row(children: [
              CircleAvatar(
                radius: 28,
                backgroundColor: AppColors.primaryContainer,
                child: Text(initialOf(a.name), style: t.titleLarge?.copyWith(color: AppColors.primaryDark)),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(a.name, style: t.titleLarge, maxLines: 2, overflow: TextOverflow.ellipsis),
                  if (a.email != null) Text(a.email!, style: t.bodyMedium?.copyWith(color: AppColors.textSecondary), maxLines: 2, overflow: TextOverflow.ellipsis),
                  if (a.phone != null) Text(a.phone!, style: t.bodyMedium?.copyWith(color: AppColors.textSecondary)),
                  const SizedBox(height: 6),
                  const StatusChip('Field agent'),
                ]),
              ),
            ]),
          ),
        ),
        Panel(
          onTap: () => context.go(AppRoutes.collections),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Cash in hand', style: t.labelLarge?.copyWith(color: AppColors.textMuted)),
            Text(cash == null ? '…' : formatPaise(cash), style: t.headlineSmall?.copyWith(fontWeight: FontWeight.w800)),
            const SizedBox(height: 4),
            Text('Hand cash to the office', style: t.bodySmall?.copyWith(color: AppColors.primary)),
          ]),
        ),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          icon: const Icon(Icons.logout),
          label: const Text('Sign out'),
          style: OutlinedButton.styleFrom(foregroundColor: AppColors.error),
          onPressed: () => _signOut(context, ref),
        ),
      ],
    );
  }
}

class _Meter extends StatelessWidget {
  const _Meter(this.label, this.value, this.pct);
  final String label;
  final String value;
  final int? pct;

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        InfoRow(label, value),
        if (pct != null) LinearProgressIndicator(value: (pct! / 100).clamp(0, 1).toDouble()),
        const SizedBox(height: 12),
      ]);
}

/// This month's collections, visits and promises against the target the office set.
class PerformanceScreen extends ConsumerWidget {
  const PerformanceScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final value = ref.watch(performanceProvider);
    return TabPage(
      onRefresh: () async => ref.invalidate(performanceProvider),
      children: [
        AsyncBody<Performance>(
          value: value,
          onRetry: () => ref.invalidate(performanceProvider),
          data: (p) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SectionLabel(p.month),
            Panel(
              child: Column(children: [
                _Meter('Collected', p.target == null ? formatPaise(p.collectedPaise) : '${formatPaise(p.collectedPaise)} of ${formatPaise(p.target!.collectionPaise)}', p.target?.collectionPct),
                _Meter('Visits', p.target == null ? '${p.visits}' : '${p.visits} of ${p.target!.visits}', p.target?.visitsPct),
                if (p.target == null) const Text('No target has been set for this month.'),
              ]),
            ),
            const SectionLabel('Promises to pay'),
            Panel(
              child: Column(children: [
                InfoRow('Made', '${p.promisesMade}'),
                InfoRow('Kept', '${p.promisesKept}'),
                InfoRow('Broken', '${p.promisesBroken}'),
                InfoRow('Still open', '${p.promisesOpen}'),
                if (p.promiseKeptPct != null) InfoRow('Kept rate', '${p.promiseKeptPct}%', emphasize: true),
              ]),
            ),
          ]),
        ),
      ],
    );
  }
}
