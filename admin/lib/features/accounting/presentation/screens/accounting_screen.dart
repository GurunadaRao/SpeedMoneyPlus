import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/format/money.dart';
import '../../../auth/presentation/auth_providers.dart';
import '../../../ops_common/ops_common.dart';
import '../../domain/accounting_models.dart';
import '../accounting_providers.dart';

/// Management accounts derived from the loan book. They are NOT audited statements: provision rates and the GST rate
/// are defaults to confirm with the auditor.
class AccountingScreen extends ConsumerWidget {
  const AccountingScreen({super.key});

  void _refresh(WidgetRef ref) {
    ref.invalidate(trialBalanceProvider);
    ref.invalidate(pnlProvider);
    ref.invalidate(balanceSheetProvider);
    ref.invalidate(investorReportProvider);
  }

  Future<void> _pickDate(BuildContext context, WidgetRef ref) async {
    final now = DateTime.now();
    final d = await showDatePicker(context: context, initialDate: now, firstDate: DateTime(2024), lastDate: now);
    if (d != null) ref.read(reportDateProvider.notifier).set(ymd(d));
  }

  Future<void> _export(BuildContext context, WidgetRef ref, String title, Future<String> Function(AccountingRepository) read) async {
    try {
      final csv = await read(ref.read(accountingRepositoryProvider));
      if (context.mounted) await showCsvDialog(context, title, csv);
    } catch (e) {
      if (context.mounted) opsToast(context, opsError(e));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final date = ref.watch(reportDateProvider);
    final role = ref.watch(adminProfileProvider).value?.role;
    final canManage = opsCan(role, OpsPermission.accountingManage);
    return DefaultTabController(
      length: 4,
      child: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
          child: Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
            OutlinedButton.icon(onPressed: () => _pickDate(context, ref), icon: const Icon(Icons.event), label: Text(date == null ? 'Latest' : 'As of $date')),
            if (date != null) TextButton(onPressed: () => ref.read(reportDateProvider.notifier).set(null), child: const Text('Use latest')),
            if (canManage)
              OutlinedButton.icon(
                onPressed: () async {
                  final ok = await opsRun(context, () => ref.read(accountingRepositoryProvider).runSnapshot(date: date), success: 'Snapshot saved');
                  if (ok) _refresh(ref);
                },
                icon: const Icon(Icons.camera_alt_outlined),
                label: const Text('Run snapshot'),
              ),
            OutlinedButton.icon(onPressed: () => _export(context, ref, 'NPA register (CSV)', (r) => r.npaRegisterCsv()), icon: const Icon(Icons.download), label: const Text('NPA register')),
            OutlinedButton.icon(onPressed: () => _export(context, ref, 'Loan book (CSV)', (r) => r.loanBookCsv()), icon: const Icon(Icons.download), label: const Text('Loan book')),
          ]),
        ),
        const TabBar(isScrollable: true, tabs: [Tab(text: 'Trial balance'), Tab(text: 'Profit & loss'), Tab(text: 'Balance sheet'), Tab(text: 'Investor report')]),
        Expanded(
          child: TabBarView(children: [
            OpsBody<TrialBalance>(value: ref.watch(trialBalanceProvider), onRetry: () => ref.invalidate(trialBalanceProvider), data: (t) => _TrialTab(t)),
            OpsBody<ProfitAndLoss>(value: ref.watch(pnlProvider), onRetry: () => ref.invalidate(pnlProvider), data: (p) => _PnlTab(p)),
            OpsBody<BalanceSheet>(value: ref.watch(balanceSheetProvider), onRetry: () => ref.invalidate(balanceSheetProvider), data: (b) => _BalanceTab(b)),
            OpsBody<InvestorReport>(value: ref.watch(investorReportProvider), onRetry: () => ref.invalidate(investorReportProvider), data: (r) => _InvestorTab(r)),
          ]),
        ),
      ]),
    );
  }
}

Widget _lines(String title, List<AmountLine> lines) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      OpsSection(title),
      for (final l in lines) OpsRow('${l.code} · ${l.name}', formatPaise(l.amountPaise)),
    ]);

class _TrialTab extends StatelessWidget {
  const _TrialTab(this.t);
  final TrialBalance t;

  @override
  Widget build(BuildContext context) => ListView(padding: const EdgeInsets.all(16), children: [
        Row(children: [Expanded(child: Text('As of ${t.date}')), t.balanced ? const OpsChip.good('Balanced') : const OpsChip.bad('Out of balance')]),
        const SizedBox(height: 8),
        for (final l in t.lines)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(children: [
              Expanded(flex: 3, child: Text('${l.code} · ${l.name}')),
              Expanded(child: Text(l.debitPaise == 0 ? '' : formatPaise(l.debitPaise), textAlign: TextAlign.end)),
              Expanded(child: Text(l.creditPaise == 0 ? '' : formatPaise(l.creditPaise), textAlign: TextAlign.end)),
            ]),
          ),
        const Divider(),
        Row(children: [
          const Expanded(flex: 3, child: Text('Total', style: TextStyle(fontWeight: FontWeight.w700))),
          Expanded(child: Text(formatPaise(t.totalDebitPaise), textAlign: TextAlign.end, style: const TextStyle(fontWeight: FontWeight.w700))),
          Expanded(child: Text(formatPaise(t.totalCreditPaise), textAlign: TextAlign.end, style: const TextStyle(fontWeight: FontWeight.w700))),
        ]),
        const SizedBox(height: 4),
        const Text('Debit, then credit.', style: TextStyle(fontSize: 12)),
      ]);
}

class _PnlTab extends StatelessWidget {
  const _PnlTab(this.p);
  final ProfitAndLoss p;

  @override
  Widget build(BuildContext context) => ListView(padding: const EdgeInsets.all(16), children: [
        Text('${p.from} to ${p.to}'),
        _lines('Income', p.income),
        OpsRow('Total income', formatPaise(p.totalIncomePaise), bold: true),
        _lines('Expenses', p.expenses),
        OpsRow('Total expenses', formatPaise(p.totalExpensesPaise), bold: true),
        const Divider(),
        OpsRow(p.netProfitPaise >= 0 ? 'Net profit' : 'Net loss', formatPaise(p.netProfitPaise.abs()), bold: true),
      ]);
}

class _BalanceTab extends StatelessWidget {
  const _BalanceTab(this.b);
  final BalanceSheet b;

  @override
  Widget build(BuildContext context) => ListView(padding: const EdgeInsets.all(16), children: [
        Text('As of ${b.date}'),
        _lines('Assets', b.assets),
        OpsRow('Total assets', formatPaise(b.totalAssetsPaise), bold: true),
        _lines('Liabilities', b.liabilities),
        _lines('Equity', b.equity),
        OpsRow('Total liabilities and equity', formatPaise(b.totalLiabilitiesAndEquityPaise), bold: true),
      ]);
}

class _InvestorTab extends StatelessWidget {
  const _InvestorTab(this.r);
  final InvestorReport r;

  @override
  Widget build(BuildContext context) => ListView(padding: const EdgeInsets.all(16), children: [
        Text('As of ${r.date}'),
        const OpsSection('Portfolio'),
        OpsRow('Assets under management', formatPaise(r.aumPaise), bold: true),
        OpsRow('Active loans', '${r.activeLoans}'),
        OpsRow('Disbursed to date', formatPaise(r.disbursedPaise)),
        OpsRow('Collected to date', formatPaise(r.collectedPaise)),
        OpsRow('Collection efficiency', formatBps(r.collectionEfficiencyBps)),
        const OpsSection('Portfolio at risk'),
        OpsRow('30+ days', formatBps(r.par30Bps)),
        OpsRow('60+ days', formatBps(r.par60Bps)),
        OpsRow('90+ days', formatBps(r.par90Bps)),
        OpsRow('Gross NPA', formatBps(r.grossNpaBps)),
        const OpsSection('Provisions'),
        OpsRow('Provision held', formatPaise(r.provisionPaise)),
        OpsRow('Provision coverage', formatBps(r.provisionCoverageBps)),
        OpsRow('Written off', formatPaise(r.writtenOffPaise)),
      ]);
}
