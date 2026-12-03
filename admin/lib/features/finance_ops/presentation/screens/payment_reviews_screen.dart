import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/auth/admin_permissions.dart';
import '../../../../core/format/money.dart';
import '../../../../core/router/app_routes.dart';
import '../../../../core/widgets/async_view.dart';
import '../../../../core/widgets/permission_gate.dart';
import '../../../loans/presentation/widgets/loan_dialogs.dart';
import '../../domain/finance_ops_models.dart';
import '../finance_ops_providers.dart';
import '../widgets/finance_dialogs.dart';

final _day = DateFormat('d MMM y, h:mm a');

/// Gateway payments that need a person: money received that could not be matched to a loan (refund it or mark it
/// handled), and recorded payments whose gateway record disagrees with ours.
class PaymentReviewsScreen extends ConsumerWidget {
  const PaymentReviewsScreen({super.key});

  Future<void> _refund(BuildContext context, WidgetRef ref, ParkedPayment p) async {
    final input = await showRefundDialog(context, gatewayPaymentId: p.gatewayPaymentId, paymentPaise: p.amountPaise);
    if (input == null || !context.mounted) return;
    await _act(context, ref, () => ref.read(financeOpsRepositoryProvider).refund(gatewayPaymentId: p.gatewayPaymentId, amountPaise: input.amountPaise, reason: input.reason), 'Refund sent');
  }

  Future<void> _resolve(BuildContext context, WidgetRef ref, ParkedPayment p) async {
    final note = await showReasonDialog(context, title: 'Mark as handled', label: 'What was done about this payment?', confirmLabel: 'Mark handled');
    if (note == null || !context.mounted) return;
    await _act(context, ref, () => ref.read(financeOpsRepositoryProvider).resolveParked(p.eventId, note: note), 'Marked as handled');
  }

  Future<void> _act(BuildContext context, WidgetRef ref, Future<void> Function() action, String done) async {
    try {
      await action();
      ref.invalidate(paymentReviewsProvider);
      if (context.mounted) showSnack(context, done);
    } catch (e) {
      if (context.mounted) showSnack(context, errorText(e));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) => PermissionGate(
        permission: AdminPermission.paymentsReverse,
        child: AsyncView<PaymentReviews>(
          value: ref.watch(paymentReviewsProvider),
          onRetry: () => ref.invalidate(paymentReviewsProvider),
          data: (r) => RefreshableList(
            onRefresh: () async {
              ref.invalidate(paymentReviewsProvider);
              await ref.read(paymentReviewsProvider.future);
            },
            emptyText: 'Nothing needs a person right now.',
            children: [
              if (r.parked.isNotEmpty) Padding(padding: const EdgeInsets.only(bottom: 8), child: Text('Unmatched payments', style: Theme.of(context).textTheme.titleMedium)),
              for (final p in r.parked)
                Card(
                  margin: const EdgeInsets.only(bottom: 8),
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(formatPaise(p.amountPaise), style: Theme.of(context).textTheme.titleSmall),
                      Text('${p.gatewayPaymentId}${p.createdAt == null ? '' : ' · ${_day.format(p.createdAt!)}'}', style: Theme.of(context).textTheme.bodySmall?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
                      const SizedBox(height: 4),
                      Text('Why it was parked: ${p.reason}'),
                      const SizedBox(height: 8),
                      Wrap(spacing: 8, children: [
                        FilledButton(onPressed: () => _refund(context, ref, p), child: const Text('Refund')),
                        OutlinedButton(onPressed: () => _resolve(context, ref, p), child: const Text('Mark handled')),
                      ]),
                    ]),
                  ),
                ),
              if (r.mismatches.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8, bottom: 8), child: Text('Mismatches to investigate', style: Theme.of(context).textTheme.titleMedium)),
              for (final m in r.mismatches)
                Card(
                  margin: const EdgeInsets.only(bottom: 8),
                  child: ListTile(
                    title: Text('${formatPaise(m.amountPaise)} · ${m.reason}'),
                    subtitle: Text('${m.gatewayPaymentId} · loan ${m.loanId}'),
                    trailing: TextButton(onPressed: () => context.go(AppRoutes.request(m.loanId)), child: const Text('Open loan')),
                  ),
                ),
            ],
          ),
        ),
      );
}
