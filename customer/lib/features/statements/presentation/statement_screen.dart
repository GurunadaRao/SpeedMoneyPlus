import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/format/money.dart';
import '../../../core/network/api_client.dart';
import '../../../core/router/app_router.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/app_state_view.dart';
import '../../loans/presentation/widgets/loan_ui.dart';
import '../data/statement_api_repository.dart';
import '../domain/statement_models.dart';
import '../domain/statement_repository.dart';

final statementRepositoryProvider = Provider<StatementRepository>((ref) => StatementApiRepository(ref.watch(apiClientProvider)));
final statementProvider =
    FutureProvider.autoDispose.family<LoanStatement, String>((ref, loanId) => ref.watch(statementRepositoryProvider).statement(loanId));

String _date(String iso) {
  final d = DateTime.tryParse(iso);
  return d == null ? iso : DateFormat('d MMM y').format(d);
}

class StatementScreen extends ConsumerWidget {
  const StatementScreen({super.key, required this.loanId});
  final String loanId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final value = ref.watch(statementProvider(loanId));
    return FlowScaffold(
      title: 'Account statement',
      subtitle: value.asData == null ? null : 'Up to ${_date(value.asData!.value.asOf)}',
      onBack: () => context.canPop() ? context.pop() : context.go(AppRoutes.loan(loanId)),
      children: [
        AsyncBody<LoanStatement>(
          value: value,
          onRetry: () => ref.invalidate(statementProvider(loanId)),
          data: (s) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Panel(
              child: Column(children: [
                InfoRow('Paid so far', formatPaise(s.paidPaise)),
                InfoRow('Due now', formatPaise(s.balancePaise < 0 ? 0 : s.balancePaise)),
              ]),
            ),
            const SectionLabel('Transactions'),
            if (s.lines.isEmpty)
              const EmptyState(icon: LucideIcons.receipt, kind: AppStateKind.emptyDocuments, title: 'Nothing yet', message: 'Your statement fills in once your loan is paid out.')
            else
              Panel(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                child: Column(children: [
                  for (final (i, l) in s.lines.reversed.indexed) ...[
                    if (i > 0) const Divider(height: 1, color: LoanStyle.line),
                    _Line(l),
                  ],
                ]),
              ),
            if (s.upcoming.isNotEmpty) ...[
              const SectionLabel('Coming up'),
              Panel(
                child: Column(children: [
                  for (final u in s.upcoming) InfoRow('Instalment ${u.n} · ${_date(u.dueDate)}', formatPaise(u.duePaise - u.paidPaise)),
                ]),
              ),
            ],
          ]),
        ),
      ],
    );
  }
}

class _Line extends StatelessWidget {
  const _Line(this.l);
  final StatementLine l;

  @override
  Widget build(BuildContext context) {
    final credit = l.creditPaise > 0;
    final amount = credit ? l.creditPaise : l.debitPaise;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(l.description, style: LoanStyle.value),
            const SizedBox(height: 2),
            Text(_date(l.date), style: LoanStyle.body),
          ]),
        ),
        Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
          if (amount > 0)
            Text('${credit ? '−' : '+'}${formatPaise(amount)}',
                style: LoanStyle.value.copyWith(color: credit ? AppColors.primary : AppColors.textPrimary, fontWeight: FontWeight.w700)),
          const SizedBox(height: 2),
          Text('Balance ${formatPaise(l.balancePaise)}', style: LoanStyle.body.copyWith(fontSize: 11)),
        ]),
      ]),
    );
  }
}
