/// A loan's account statement as the server builds it (`GET /api/loans/:id/statement`): a ledger of what fell due and
/// what was paid, with the running balance after each line. All money is integer paise.
library;

class StatementLine {
  const StatementLine({required this.date, required this.type, required this.description, required this.debitPaise, required this.creditPaise, required this.balancePaise});
  final String date; // YYYY-MM-DD (India)
  final String type; // disbursed | due | late_fee | payment | reversal
  final String description;
  final int debitPaise;
  final int creditPaise;
  final int balancePaise;

  factory StatementLine.fromJson(Map<String, dynamic> j) => StatementLine(
        date: j['date'] as String? ?? '',
        type: j['type'] as String? ?? '',
        description: j['description'] as String? ?? '',
        debitPaise: (j['debitPaise'] as num?)?.toInt() ?? 0,
        creditPaise: (j['creditPaise'] as num?)?.toInt() ?? 0,
        balancePaise: (j['balancePaise'] as num?)?.toInt() ?? 0,
      );
}

class UpcomingDue {
  const UpcomingDue({required this.n, required this.dueDate, required this.duePaise, required this.paidPaise});
  final int n;
  final String dueDate;
  final int duePaise;
  final int paidPaise;

  factory UpcomingDue.fromJson(Map<String, dynamic> j) => UpcomingDue(
        n: (j['n'] as num).toInt(),
        dueDate: j['dueDate'] as String? ?? '',
        duePaise: (j['duePaise'] as num?)?.toInt() ?? 0,
        paidPaise: (j['paidPaise'] as num?)?.toInt() ?? 0,
      );
}

class LoanStatement {
  const LoanStatement({required this.loanId, required this.asOf, required this.lines, required this.upcoming, required this.paidPaise, required this.balancePaise});
  final String loanId;
  final String asOf;
  final List<StatementLine> lines;
  final List<UpcomingDue> upcoming;
  final int paidPaise;
  final int balancePaise;

  factory LoanStatement.fromJson(Map<String, dynamic> j) {
    final totals = (j['totals'] as Map?)?.cast<String, dynamic>() ?? const {};
    List<Map<String, dynamic>> list(String k) => (j[k] as List? ?? const []).map((e) => (e as Map).cast<String, dynamic>()).toList();
    return LoanStatement(
      loanId: j['loanId'] as String? ?? '',
      asOf: j['asOf'] as String? ?? '',
      lines: list('lines').map(StatementLine.fromJson).toList(),
      upcoming: list('upcoming').map(UpcomingDue.fromJson).toList(),
      paidPaise: (totals['paidPaise'] as num?)?.toInt() ?? 0,
      balancePaise: (totals['balancePaise'] as num?)?.toInt() ?? 0,
    );
  }
}
