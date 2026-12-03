/// Console-wide data from `/api/admin/overview` and `/api/admin/notifications`: navigation badges, the home overview
/// cards and the notification bell. Read-only views of what the server counted.
library;

int _int(Object? v) => (v as num?)?.toInt() ?? 0;

class AdminOverview {
  const AdminOverview({
    required this.byStatus,
    required this.awaitingReview,
    required this.bankToVerify,
    required this.readyForPayout,
    required this.overdue,
    required this.payoutSeparation,
  });

  factory AdminOverview.fromJson(Map<String, dynamic> j) => AdminOverview(
        byStatus: {for (final e in ((j['byStatus'] as Map?) ?? const {}).entries) e.key as String: _int(e.value)},
        awaitingReview: _int(j['awaitingReview']),
        bankToVerify: _int(j['bankToVerify']),
        readyForPayout: _int(j['readyForPayout']),
        overdue: _int(j['overdue']),
        payoutSeparation: ((j['policy'] as Map?) ?? const {})['payoutSeparation'] == true,
      );

  final Map<String, int> byStatus;
  final int awaitingReview;
  final int bankToVerify;
  final int readyForPayout;
  final int overdue;

  /// When true the server refuses a payout confirmation by the person who started it (or verified the bank details).
  final bool payoutSeparation;

  int count(String status) => byStatus[status] ?? 0;
}

class AdminNotification {
  const AdminNotification({required this.id, required this.type, required this.title, required this.body, required this.read, this.loanId, this.createdAt});

  factory AdminNotification.fromJson(Map<String, dynamic> j) => AdminNotification(
        id: j['id'] as String,
        type: j['type'] as String? ?? '',
        title: j['title'] as String? ?? '',
        body: j['body'] as String? ?? '',
        read: j['read'] == true,
        loanId: j['loanId'] as String?,
        createdAt: j['createdAt'] is String ? DateTime.tryParse(j['createdAt'] as String)?.toLocal() : null,
      );

  final String id;
  final String type;
  final String title;
  final String body;
  final bool read;
  final String? loanId;
  final DateTime? createdAt;
}

class NotificationFeed {
  const NotificationFeed({required this.unread, required this.items});

  factory NotificationFeed.fromJson(Map<String, dynamic> j) => NotificationFeed(
        unread: _int(j['unread']),
        items: ((j['notifications'] as List?) ?? const []).map((n) => AdminNotification.fromJson((n as Map).cast<String, dynamic>())).toList(),
      );

  final int unread;
  final List<AdminNotification> items;
}

/// Money and activity figures for the home dashboard (`/api/admin/analytics/kpis`). Amounts are paise.
class AdminKpis {
  const AdminKpis({
    required this.activeLoans,
    required this.disbursedPaise,
    required this.outstandingPaise,
    required this.collectedPaise,
    required this.overdueLoans,
    required this.overdueOutstandingPaise,
    required this.parBps,
    required this.newApplicationsToday,
    required this.paymentsToday,
    required this.collectedTodayPaise,
    required this.activeAgents,
    required this.cashInHandPaise,
    required this.pendingHandovers,
    required this.recentPayments,
  });

  factory AdminKpis.fromJson(Map<String, dynamic> j) {
    Map<String, dynamic> m(String k) => ((j[k] as Map?) ?? const {}).cast<String, dynamic>();
    final p = m('portfolio'), t = m('today'), f = m('field');
    return AdminKpis(
      activeLoans: _int(p['activeLoans']),
      disbursedPaise: _int(p['disbursedPaise']),
      outstandingPaise: _int(p['outstandingPaise']),
      collectedPaise: _int(p['collectedPaise']),
      overdueLoans: _int(p['overdueLoans']),
      overdueOutstandingPaise: _int(p['overdueOutstandingPaise']),
      parBps: _int(p['parBps']),
      newApplicationsToday: _int(t['newApplications']),
      paymentsToday: _int(t['payments']),
      collectedTodayPaise: _int(t['collectedPaise']),
      activeAgents: _int(f['activeAgents']),
      cashInHandPaise: _int(f['cashInHandPaise']),
      pendingHandovers: _int(f['pendingHandovers']),
      recentPayments: [
        for (final r in (j['recentPayments'] as List? ?? const []))
          if (r is Map) RecentPayment.fromJson(r.cast<String, dynamic>()),
      ],
    );
  }

  final int activeLoans;
  final int disbursedPaise;
  final int outstandingPaise;
  final int collectedPaise;
  final int overdueLoans;
  final int overdueOutstandingPaise;

  /// Portfolio at risk: overdue outstanding as a share of all outstanding, in basis points.
  final int parBps;
  final int newApplicationsToday;
  final int paymentsToday;
  final int collectedTodayPaise;
  final int activeAgents;
  final int cashInHandPaise;
  final int pendingHandovers;
  final List<RecentPayment> recentPayments;

  /// Share of the money lent out that has come back (0–100), for the collection-efficiency card.
  double get recoveryPercent => disbursedPaise == 0 ? 0 : (collectedPaise * 100 / disbursedPaise).clamp(0, 100).toDouble();
}

class RecentPayment {
  const RecentPayment({required this.paymentId, required this.loanId, required this.amountPaise, required this.channel, this.receiptNo, this.at});

  factory RecentPayment.fromJson(Map<String, dynamic> j) => RecentPayment(
        paymentId: j['paymentId'] as String? ?? '',
        loanId: j['loanId'] as String? ?? '',
        amountPaise: _int(j['amountPaise']),
        channel: j['channel'] as String? ?? '',
        receiptNo: j['receiptNo'] as String?,
        at: DateTime.tryParse(j['at'] as String? ?? '')?.toLocal(),
      );

  final String paymentId;
  final String loanId;
  final int amountPaise;
  final String channel;
  final String? receiptNo;
  final DateTime? at;
}
