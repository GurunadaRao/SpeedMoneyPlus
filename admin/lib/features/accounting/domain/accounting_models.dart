int _i(Object? v) => (v as num?)?.toInt() ?? 0;
List<Map<String, dynamic>> _maps(Object? v) => (v as List? ?? const []).map((e) => (e as Map).cast<String, dynamic>()).toList();

class TrialLine {
  const TrialLine({required this.code, required this.name, required this.debitPaise, required this.creditPaise});
  final String code;
  final String name;
  final int debitPaise;
  final int creditPaise;
}

class TrialBalance {
  const TrialBalance({required this.date, required this.lines, required this.totalDebitPaise, required this.totalCreditPaise});
  final String date;
  final List<TrialLine> lines;
  final int totalDebitPaise;
  final int totalCreditPaise;
  bool get balanced => totalDebitPaise == totalCreditPaise;

  factory TrialBalance.fromJson(Map<String, dynamic> j) => TrialBalance(
        date: j['date'] as String? ?? '',
        lines: _maps(j['lines']).map((l) => TrialLine(code: l['code'] as String? ?? '', name: l['name'] as String? ?? '', debitPaise: _i(l['debitPaise']), creditPaise: _i(l['creditPaise']))).toList(),
        totalDebitPaise: _i(j['totalDebitPaise']),
        totalCreditPaise: _i(j['totalCreditPaise']),
      );
}

/// One named amount (an account line on the P&L or balance sheet).
class AmountLine {
  const AmountLine(this.code, this.name, this.amountPaise);
  final String code;
  final String name;
  final int amountPaise;
  static List<AmountLine> list(Object? v) => _maps(v).map((l) => AmountLine(l['code'] as String? ?? '', l['name'] as String? ?? '', _i(l['amountPaise']))).toList();
}

class ProfitAndLoss {
  const ProfitAndLoss({required this.from, required this.to, required this.income, required this.expenses, required this.totalIncomePaise, required this.totalExpensesPaise, required this.netProfitPaise});
  final String from;
  final String to;
  final List<AmountLine> income;
  final List<AmountLine> expenses;
  final int totalIncomePaise;
  final int totalExpensesPaise;
  final int netProfitPaise;

  factory ProfitAndLoss.fromJson(Map<String, dynamic> j) => ProfitAndLoss(
        from: j['from'] as String? ?? '',
        to: j['to'] as String? ?? '',
        income: AmountLine.list(j['income']),
        expenses: AmountLine.list(j['expenses']),
        totalIncomePaise: _i(j['totalIncomePaise']),
        totalExpensesPaise: _i(j['totalExpensesPaise']),
        netProfitPaise: _i(j['netProfitPaise']),
      );
}

class BalanceSheet {
  const BalanceSheet({required this.date, required this.assets, required this.liabilities, required this.equity, required this.totalAssetsPaise, required this.totalLiabilitiesAndEquityPaise});
  final String date;
  final List<AmountLine> assets;
  final List<AmountLine> liabilities;
  final List<AmountLine> equity;
  final int totalAssetsPaise;
  final int totalLiabilitiesAndEquityPaise;

  factory BalanceSheet.fromJson(Map<String, dynamic> j) => BalanceSheet(
        date: j['date'] as String? ?? '',
        assets: AmountLine.list(j['assets']),
        liabilities: AmountLine.list(j['liabilities']),
        equity: AmountLine.list(j['equity']),
        totalAssetsPaise: _i(j['totalAssetsPaise']),
        totalLiabilitiesAndEquityPaise: _i(j['totalLiabilitiesAndEquityPaise']),
      );
}

class InvestorReport {
  const InvestorReport({
    required this.date, required this.aumPaise, required this.activeLoans, required this.disbursedPaise, required this.collectedPaise,
    required this.collectionEfficiencyBps, required this.par30Bps, required this.par60Bps, required this.par90Bps, required this.grossNpaBps,
    required this.provisionPaise, required this.provisionCoverageBps, required this.writtenOffPaise,
  });
  final String date;
  final int aumPaise, activeLoans, disbursedPaise, collectedPaise;
  final int collectionEfficiencyBps, par30Bps, par60Bps, par90Bps, grossNpaBps;
  final int provisionPaise, provisionCoverageBps, writtenOffPaise;

  factory InvestorReport.fromJson(Map<String, dynamic> j) {
    final par = (j['parBps'] as Map?)?.cast<String, dynamic>() ?? const {};
    return InvestorReport(
      date: j['date'] as String? ?? '',
      aumPaise: _i(j['aumPaise']),
      activeLoans: _i(j['activeLoans']),
      disbursedPaise: _i(j['disbursedPaise']),
      collectedPaise: _i(j['collectedPaise']),
      collectionEfficiencyBps: _i(j['collectionEfficiencyBps']),
      par30Bps: _i(par['par30']),
      par60Bps: _i(par['par60']),
      par90Bps: _i(par['par90']),
      grossNpaBps: _i(j['grossNpaBps']),
      provisionPaise: _i(j['provisionPaise']),
      provisionCoverageBps: _i(j['provisionCoverageBps']),
      writtenOffPaise: _i(j['writtenOffPaise']),
    );
  }
}

/// Derived management accounts (`/api/admin/accounting/*`). Dates are `YYYY-MM-DD` (India).
abstract interface class AccountingRepository {
  Future<TrialBalance> trialBalance(String? date);
  Future<ProfitAndLoss> pnl({String? from, String? to});
  Future<BalanceSheet> balanceSheet(String? date);
  Future<InvestorReport> investorReport(String? date);
  Future<void> runSnapshot({String? date});
  Future<String> npaRegisterCsv();
  Future<String> loanBookCsv();
}
