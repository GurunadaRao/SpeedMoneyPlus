/// The Analytics screen's numbers (`GET /api/admin/analytics/overview`). Amounts are paise; dates are India dates.
library;

int _int(Object? v) => (v as num?)?.toInt() ?? 0;
Map<String, dynamic> _map(Object? v) => v is Map ? v.cast<String, dynamic>() : const {};
List<Map<String, dynamic>> _maps(Object? v) => v is List ? v.whereType<Map>().map((m) => m.cast<String, dynamic>()).toList() : const [];

/// Which days to show: a preset relative to today, or a custom range.
enum AnalyticsPreset {
  today('Today'),
  last7('7 days'),
  last30('30 days'),
  thisMonth('This month'),
  lastMonth('Last month'),
  last12Months('12 months');

  const AnalyticsPreset(this.label);
  final String label;

  /// Inclusive [from, to] for [today] (India date at midnight).
  ({DateTime from, DateTime to}) range(DateTime today) => switch (this) {
        AnalyticsPreset.today => (from: today, to: today),
        AnalyticsPreset.last7 => (from: today.subtract(const Duration(days: 6)), to: today),
        AnalyticsPreset.last30 => (from: today.subtract(const Duration(days: 29)), to: today),
        AnalyticsPreset.thisMonth => (from: DateTime(today.year, today.month), to: today),
        AnalyticsPreset.lastMonth => (from: DateTime(today.year, today.month - 1), to: DateTime(today.year, today.month, 0)),
        AnalyticsPreset.last12Months => (from: DateTime(today.year - 1, today.month, today.day + 1), to: today),
      };
}

/// `YYYY-MM-DD`, as the server takes it.
String isoDay(DateTime d) => '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

class MoneyOut {
  const MoneyOut({required this.loansDisbursed, required this.principalPaise, required this.netPaidPaise, required this.chargesPaise, required this.avgTicketPaise});
  factory MoneyOut.fromJson(Object? json) {
    final j = _map(json);
    return MoneyOut(
      loansDisbursed: _int(j['loansDisbursed']),
      principalPaise: _int(j['principalPaise']),
      netPaidPaise: _int(j['netPaidPaise']),
      chargesPaise: _int(j['chargesPaise']),
      avgTicketPaise: _int(j['avgTicketPaise']),
    );
  }
  final int loansDisbursed;
  final int principalPaise;

  /// What reached customers' bank accounts (principal minus upfront charges).
  final int netPaidPaise;
  final int chargesPaise;
  final int avgTicketPaise;
}

class MoneyIn {
  const MoneyIn({required this.collectedPaise, required this.payments, required this.byChannel, required this.interestPaise, required this.principalPaise});
  factory MoneyIn.fromJson(Object? json) {
    final j = _map(json);
    return MoneyIn(
      collectedPaise: _int(j['collectedPaise']),
      payments: _int(j['payments']),
      byChannel: {for (final e in _map(j['byChannel']).entries) e.key: _int(e.value)},
      interestPaise: _int(j['interestPaise']),
      principalPaise: _int(j['principalPaise']),
    );
  }
  final int collectedPaise;
  final int payments;
  final Map<String, int> byChannel;

  /// Estimated split of [collectedPaise] (flat-rate instalments carry interest in each loan's own proportion).
  final int interestPaise;
  final int principalPaise;
}

class SeriesPoint {
  const SeriesPoint({required this.start, required this.netPaidPaise, required this.collectedPaise});
  final String start;
  final int netPaidPaise;
  final int collectedPaise;
}

class ProductRow {
  const ProductRow({required this.productId, required this.title, required this.loansDisbursed, required this.netPaidPaise, required this.collectedPaise, required this.outstandingPaise});
  final String productId;
  final String title;
  final int loansDisbursed;
  final int netPaidPaise;
  final int collectedPaise;
  final int outstandingPaise;
}

class AnalyticsOverview {
  const AnalyticsOverview({
    required this.from,
    required this.to,
    required this.bucket,
    required this.out,
    required this.outPrevious,
    required this.moneyIn,
    required this.inPrevious,
    required this.duePaise,
    required this.duePaidPaise,
    required this.efficiencyBps,
    required this.activeLoans,
    required this.outstandingPaise,
    required this.overdueLoans,
    required this.overdueOutstandingPaise,
    required this.parBps,
    required this.upcoming7Paise,
    required this.upcoming30Paise,
    required this.series,
    required this.byProduct,
  });

  factory AnalyticsOverview.fromJson(Map<String, dynamic> j) {
    final range = _map(j['range']);
    final out = _map(j['out']);
    final inn = _map(j['in']);
    final dues = _map(j['dues']);
    final book = _map(j['book']);
    return AnalyticsOverview(
      from: range['from'] as String? ?? '',
      to: range['to'] as String? ?? '',
      bucket: j['bucket'] as String? ?? 'day',
      out: MoneyOut.fromJson(out),
      outPrevious: MoneyOut.fromJson(out['previous']),
      moneyIn: MoneyIn.fromJson(inn),
      inPrevious: MoneyIn.fromJson(inn['previous']),
      duePaise: _int(dues['duePaise']),
      duePaidPaise: _int(dues['paidPaise']),
      efficiencyBps: (dues['efficiencyBps'] as num?)?.toInt(),
      activeLoans: _int(book['activeLoans']),
      outstandingPaise: _int(book['outstandingPaise']),
      overdueLoans: _int(book['overdueLoans']),
      overdueOutstandingPaise: _int(book['overdueOutstandingPaise']),
      parBps: _int(book['parBps']),
      upcoming7Paise: _int(book['upcoming7Paise']),
      upcoming30Paise: _int(book['upcoming30Paise']),
      series: [
        for (final s in _maps(j['series'])) SeriesPoint(start: s['start'] as String? ?? '', netPaidPaise: _int(s['netPaidPaise']), collectedPaise: _int(s['collectedPaise'])),
      ],
      byProduct: [
        for (final p in _maps(j['byProduct']))
          ProductRow(
            productId: p['productId'] as String? ?? '',
            title: p['title'] as String? ?? 'Product',
            loansDisbursed: _int(p['loansDisbursed']),
            netPaidPaise: _int(p['netPaidPaise']),
            collectedPaise: _int(p['collectedPaise']),
            outstandingPaise: _int(p['outstandingPaise']),
          ),
      ],
    );
  }

  final String from;
  final String to;

  /// `day` | `week` | `month`: what one bar in [series] covers.
  final String bucket;
  final MoneyOut out;
  final MoneyOut outPrevious;
  final MoneyIn moneyIn;
  final MoneyIn inPrevious;

  /// Instalments that fell due in the range (up to today) and what was paid on them.
  final int duePaise;
  final int duePaidPaise;

  /// Collected ÷ due on those instalments; null when nothing fell due.
  final int? efficiencyBps;
  final int activeLoans;
  final int outstandingPaise;
  final int overdueLoans;
  final int overdueOutstandingPaise;
  final int parBps;
  final int upcoming7Paise;
  final int upcoming30Paise;
  final List<SeriesPoint> series;
  final List<ProductRow> byProduct;

  /// Money in minus money out over the range.
  int get netCashFlowPaise => moneyIn.collectedPaise - out.netPaidPaise;
}

/// Change vs the previous period, in percent; null when there is nothing to compare with.
double? changePercent(int now, int before) => before == 0 ? null : (now - before) * 100 / before;

/// Readable channel names for the split.
const channelLabels = {
  'online': 'Online (Razorpay)',
  'cash': 'Agent cash',
  'agent_online': 'Agent online',
  'bank_transfer': 'Bank transfer',
  'upi': 'UPI',
  'cash_deposit': 'Cash deposit',
  'mandate': 'Auto-debit',
};
