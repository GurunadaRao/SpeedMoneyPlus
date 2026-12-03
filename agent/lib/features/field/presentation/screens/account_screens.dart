import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/format/money.dart';
import '../../../../core/router/app_router.dart';
import '../../../../core/state/app_state.dart';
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

/// The agent's own details, links to targets and conduct, and sign out.
class ProfileScreen extends ConsumerWidget {
  const ProfileScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final me = ref.watch(agentProfileProvider);
    return TabPage(onRefresh: () async => ref.invalidate(agentProfileProvider), children: [
      AsyncBody<AgentProfile>(
        value: me,
        onRetry: () => ref.invalidate(agentProfileProvider),
        data: (a) => Panel(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(a.name, style: Theme.of(context).textTheme.titleLarge, maxLines: 2, overflow: TextOverflow.ellipsis),
            if (a.email != null) Padding(padding: const EdgeInsets.only(top: 4), child: Text(a.email!, maxLines: 2, overflow: TextOverflow.ellipsis)),
            if (a.phone != null) Padding(padding: const EdgeInsets.only(top: 4), child: Text(a.phone!)),
          ]),
        ),
      ),
      ListRow(leading: Icons.flag_outlined, title: 'Targets & performance', onTap: () => context.push(AppRoutes.performance)),
      ListRow(leading: Icons.event_note_outlined, title: 'Follow-ups', onTap: () => context.push(AppRoutes.followUps)),
      ListRow(leading: Icons.rule_folder_outlined, title: 'Field conduct guidelines', onTap: () => context.push(AppRoutes.conduct)),
      const SizedBox(height: 4),
      OutlinedButton.icon(
        icon: const Icon(Icons.logout),
        label: const Text('Sign out'),
        onPressed: () async {
          // Drop the push token first: logout revokes the session the request authenticates with.
          await ref.read(pushCoordinatorProvider).unregister();
          await ref.read(agentAuthRepositoryProvider).signOut();
          ref.read(appSessionProvider.notifier).signOut();
        },
      ),
    ]);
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
    return ScreenPage(
      title: 'Targets & performance',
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

const conductPoints = [
  'Visit customers only between 8 am and 7 pm unless they ask otherwise.',
  'Identify yourself and SpeedMoney at the start of every visit.',
  'Never threaten, shout at or shame a customer, or contact their employer or neighbours about the debt.',
  'Never collect cash without giving the receipt shown in this app.',
  'Hand all cash to the office promptly and record the handover here.',
  'Keep customer phone numbers and details private. Use them only for this loan.',
];

/// The conduct guidelines, and the agent's acknowledgement of the current version.
class ConductScreen extends ConsumerStatefulWidget {
  const ConductScreen({super.key});

  @override
  ConsumerState<ConductScreen> createState() => _ConductScreenState();
}

class _ConductScreenState extends ConsumerState<ConductScreen> {
  bool _busy = false;

  Future<void> _ack(String version) async {
    setState(() => _busy = true);
    try {
      await ref.read(performanceRepositoryProvider).acknowledgeConduct(version);
      ref.invalidate(conductProvider);
      if (mounted) showMessage(context, 'Thank you. Your acknowledgement is recorded.');
    } catch (e) {
      if (mounted) showMessage(context, errorText(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final value = ref.watch(conductProvider);
    return ScreenPage(
      title: 'Field conduct',
      children: [
        Panel(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [for (final p in conductPoints) Padding(padding: const EdgeInsets.symmetric(vertical: 6), child: Text('• $p', style: Theme.of(context).textTheme.bodyLarge))])),
        AsyncBody<Conduct>(
          value: value,
          onRetry: () => ref.invalidate(conductProvider),
          data: (c) => c.acknowledged
              ? Panel(child: Text('You accepted version ${c.version}${c.ackedAt == null ? '' : ' on ${formatDay(c.ackedAt)}'}.'))
              : FilledButton(onPressed: _busy ? null : () => _ack(c.version), child: _busy ? const ButtonSpinner() : const Text('I have read and accept')),
        ),
      ],
    );
  }
}
