/// The customer's in-app notifications, loan documents and referral rewards, as the server returns them.
/// All money is integer paise. The server owns every rule; these types only carry what it sends.
library;

DateTime? _date(Object? v) => v is String ? DateTime.tryParse(v)?.toLocal() : null;

class AppNotification {
  const AppNotification({required this.id, required this.title, required this.body, required this.read, this.createdAt, this.loanId});
  final String id;
  final String title;
  final String body;
  final bool read;
  final DateTime? createdAt;
  final String? loanId;

  factory AppNotification.fromJson(Map<String, dynamic> j) => AppNotification(
        id: j['id'] as String,
        title: j['title'] as String? ?? '',
        body: j['body'] as String? ?? '',
        read: j['read'] == true,
        createdAt: _date(j['createdAt']),
        loanId: j['requestId'] as String?,
      );
}

class NotificationFeed {
  const NotificationFeed({required this.unread, required this.items});
  final int unread;
  final List<AppNotification> items;

  factory NotificationFeed.fromJson(Map<String, dynamic> j) => NotificationFeed(
        unread: (j['unread'] as num?)?.toInt() ?? 0,
        items: (j['notifications'] as List? ?? const []).map((e) => AppNotification.fromJson((e as Map).cast<String, dynamic>())).toList(),
      );
}

class LoanDocument {
  const LoanDocument({required this.docId, required this.title, required this.status, this.type = '', this.serial, this.generatedAt});
  final String docId;

  /// agreement | disbursement_letter | emi_invoice | noc (older loans: disbursement_certificate, receipt, closure_certificate)
  final String type;
  final String title;
  final String status; // active | revoked | preparing
  final String? serial;
  final DateTime? generatedAt;

  bool get canOpen => status == 'active';

  factory LoanDocument.fromJson(Map<String, dynamic> j) => LoanDocument(
        docId: j['docId'] as String,
        type: j['type'] as String? ?? '',
        title: j['title'] as String? ?? 'Document',
        status: j['status'] as String? ?? 'preparing',
        serial: j['serial'] as String?,
        generatedAt: _date(j['generatedAt']),
      );
}

class Reward {
  const Reward({required this.id, required this.amountPaise, required this.status, this.createdAt, this.paidAt});
  final String id;
  final int amountPaise;
  final String status; // pending | paid
  final DateTime? createdAt;
  final DateTime? paidAt;

  factory Reward.fromJson(Map<String, dynamic> j) => Reward(
        id: j['rwdId'] as String,
        amountPaise: (j['amountPaise'] as num?)?.toInt() ?? 0,
        status: j['status'] as String? ?? 'pending',
        createdAt: _date(j['createdAt']),
        paidAt: _date(j['paidAt']),
      );
}

class RewardsSummary {
  const RewardsSummary({required this.rewards, required this.pendingPaise, required this.paidPaise});
  final List<Reward> rewards;
  final int pendingPaise;
  final int paidPaise;

  factory RewardsSummary.fromJson(Map<String, dynamic> j) {
    final totals = (j['totals'] as Map?)?.cast<String, dynamic>() ?? const {};
    return RewardsSummary(
      rewards: (j['rewards'] as List? ?? const []).map((e) => Reward.fromJson((e as Map).cast<String, dynamic>())).toList(),
      pendingPaise: (totals['pendingPaise'] as num?)?.toInt() ?? 0,
      paidPaise: (totals['paidPaise'] as num?)?.toInt() ?? 0,
    );
  }
}

abstract interface class InboxRepository {
  Future<NotificationFeed> notifications();
  Future<void> markAllRead();
  Future<List<LoanDocument>> documents(String loanId);

  /// A short-lived signed link for [docId]; throws `ApiException` (e.g. `DOCUMENT_REVOKED`) when it cannot be opened.
  Future<Uri> documentLink(String docId);
  Future<RewardsSummary> rewards();
}
