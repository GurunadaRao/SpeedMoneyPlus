/// Admin-side views of customer grievances and data-rights requests (`/api/admin/grievances`, `/api/admin/data-requests`).
/// They only read what the server sends; the server stays the source of truth for every rule.
library;

DateTime? _date(Object? v) => v is String ? DateTime.tryParse(v)?.toLocal() : null;

enum GrievanceStatus {
  open('open', 'Open'),
  inProgress('in_progress', 'In progress'),
  escalated('escalated', 'Escalated'),
  resolved('resolved', 'Resolved'),
  closed('closed', 'Closed');

  const GrievanceStatus(this.wire, this.label);
  final String wire;
  final String label;

  static GrievanceStatus parse(String? v) => values.firstWhere((s) => s.wire == v, orElse: () => open);
}

const grievanceCategoryLabels = {
  'payment': 'Payments',
  'loan_terms': 'Loan terms',
  'agent_conduct': 'Agent conduct',
  'privacy': 'Privacy',
  'disbursement': 'Loan payout',
  'other': 'Something else',
};

class Grievance {
  const Grievance({
    required this.id,
    required this.uid,
    required this.category,
    required this.subject,
    required this.description,
    required this.status,
    this.loanId,
    this.assignedTo,
    this.slaDueAt,
    this.resolution,
    this.rating,
    this.createdAt,
  });

  final String id;
  final String uid;
  final String category;
  final String subject;
  final String description;
  final GrievanceStatus status;
  final String? loanId;
  final String? assignedTo;
  final DateTime? slaDueAt;
  final String? resolution;
  final int? rating;
  final DateTime? createdAt;

  String get categoryLabel => grievanceCategoryLabels[category] ?? category;

  bool get isWorkable => status == GrievanceStatus.open || status == GrievanceStatus.inProgress || status == GrievanceStatus.escalated;

  /// Still needs work and past its deadline.
  bool isOverdue(DateTime now) => isWorkable && slaDueAt != null && slaDueAt!.isBefore(now);

  factory Grievance.fromJson(Map<String, dynamic> j) => Grievance(
        id: j['grvId'] as String,
        uid: j['uid'] as String? ?? '',
        category: j['category'] as String? ?? 'other',
        subject: j['subject'] as String? ?? '',
        description: j['description'] as String? ?? '',
        status: GrievanceStatus.parse(j['status'] as String?),
        loanId: j['loanId'] as String?,
        assignedTo: j['assignedTo'] as String?,
        slaDueAt: _date(j['slaDueAt']),
        resolution: j['resolution'] as String?,
        rating: (j['rating'] as num?)?.toInt(),
        createdAt: _date(j['createdAt']),
      );
}

class GrievanceMessage {
  const GrievanceMessage({required this.fromCustomer, required this.text, required this.internal, this.at});
  final bool fromCustomer;
  final String text;
  final bool internal; // a staff note the customer never sees
  final DateTime? at;

  factory GrievanceMessage.fromJson(Map<String, dynamic> j) =>
      GrievanceMessage(fromCustomer: j['by'] == 'customer', text: j['text'] as String? ?? '', internal: j['internal'] == true, at: _date(j['at']));
}

class GrievanceThread {
  const GrievanceThread({required this.grievance, required this.messages});
  final Grievance grievance;
  final List<GrievanceMessage> messages;

  factory GrievanceThread.fromJson(Map<String, dynamic> j) => GrievanceThread(
        grievance: Grievance.fromJson((j['grievance'] as Map).cast<String, dynamic>()),
        messages: (j['messages'] as List? ?? const []).map((e) => GrievanceMessage.fromJson((e as Map).cast<String, dynamic>())).toList(),
      );
}

class DataRequest {
  const DataRequest({required this.id, required this.uid, required this.type, required this.status, this.details, this.dueAt, this.decisionNote, this.createdAt});
  final String id;
  final String uid;
  final String type; // access | correction | erasure
  final String status; // pending | completed | rejected
  final String? details;
  final DateTime? dueAt;
  final String? decisionNote;
  final DateTime? createdAt;

  bool get isPending => status == 'pending';

  String get typeLabel => switch (type) {
        'access' => 'Copy of data',
        'correction' => 'Correction',
        'erasure' => 'Erasure',
        _ => type,
      };

  String get statusLabel => switch (status) {
        'pending' => 'Pending',
        'completed' => 'Completed',
        'rejected' => 'Declined',
        _ => status,
      };

  factory DataRequest.fromJson(Map<String, dynamic> j) => DataRequest(
        id: j['dsrId'] as String,
        uid: j['uid'] as String? ?? '',
        type: j['type'] as String? ?? 'access',
        status: j['status'] as String? ?? 'pending',
        details: j['details'] as String?,
        dueAt: _date(j['dueAt']),
        decisionNote: j['decisionNote'] as String?,
        createdAt: _date(j['createdAt']),
      );
}
