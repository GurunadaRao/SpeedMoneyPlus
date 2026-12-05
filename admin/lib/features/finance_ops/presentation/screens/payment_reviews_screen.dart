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
import '../../../loans/presentation/widgets/loan_dialogs.dart';
import '../../domain/finance_ops_models.dart';
import '../finance_ops_providers.dart';
import '../widgets/finance_dialogs.dart';

final _day = DateFormat('d MMM y, h:mm a');

TextStyle? _muted(BuildContext context) =>
    Theme.of(context).textTheme.bodySmall?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant);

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
              if (r.parked.isNotEmpty) Padding(padding: const EdgeInsets.only(bottom: AppSpacing.xs), child: Text('Unmatched payments', style: Theme.of(context).textTheme.titleMedium)),
              for (final p in r.parked)
                AppCard(
                  margin: const EdgeInsets.only(bottom: AppSpacing.xs),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(formatPaise(p.amountPaise), style: Theme.of(context).textTheme.titleSmall),
                    Text('${p.gatewayPaymentId}${p.createdAt == null ? '' : ' · ${_day.format(p.createdAt!)}'}', style: _muted(context)),
                    const SizedBox(height: AppSpacing.xxs),
                    Text('Why it was parked: ${p.reason}'),
                    const SizedBox(height: AppSpacing.xs),
                    Wrap(spacing: AppSpacing.xs, runSpacing: AppSpacing.xs, children: [
                      AppButton(label: 'Refund', onPressed: () => _refund(context, ref, p)),
                      AppButton(label: 'Mark handled', variant: AppButtonVariant.secondary, onPressed: () => _resolve(context, ref, p)),
                    ]),
                  ]),
                ),
              if (r.mismatches.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
                  child: Text('Mismatches to investigate', style: Theme.of(context).textTheme.titleMedium),
                ),
              for (final m in r.mismatches)
                AppCard(
                  margin: const EdgeInsets.only(bottom: AppSpacing.xs),
                  child: Row(children: [
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text('${formatPaise(m.amountPaise)} · ${m.reason}', style: Theme.of(context).textTheme.titleSmall),
                        Text('${m.gatewayPaymentId} · loan ${m.loanId}', style: _muted(context)),
                      ]),
                    ),
                    const SizedBox(width: AppSpacing.xs),
                    AppButton(label: 'Open loan', variant: AppButtonVariant.ghost, onPressed: () => context.go(AppRoutes.request(m.loanId))),
                  ]),
                ),
            ],
          ),
        ),
      );
}
