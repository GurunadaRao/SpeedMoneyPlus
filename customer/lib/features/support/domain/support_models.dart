/// Client models for the customer's help, privacy and notification-settings screens (`/api/me/*`).
/// They only read what the server sends; the server stays the source of truth for every rule.
library;

DateTime? _date(Object? v) => v is String ? DateTime.tryParse(v)?.toLocal() : null;

enum GrievanceCategory {
  payment('payment', 'Payments'),
  loanTerms('loan_terms', 'Loan terms'),
  agentConduct('agent_conduct', 'Agent conduct'),
  privacy('privacy', 'Privacy'),
  disbursement('disbursement', 'Loan payout'),
  other('other', 'Something else');

  const GrievanceCategory(this.wire, this.label);
  final String wire;
  final String label;

  static GrievanceCategory fromWire(String? v) => values.firstWhere((c) => c.wire == v, orElse: () => other);
}

class Grievance {
  const Grievance({
    required this.id,
    required this.category,
    required this.subject,
    required this.description,
    required this.status,
    this.loanId,
    this.slaDueAt,
    this.resolution,
    this.resolvedAt,
    this.rating,
    this.createdAt,
  });

  final String id;
  final GrievanceCategory category;
  final String subject;
  final String description;
  final String status; // open | in_progress | escalated | resolved | closed
  final String? loanId;
  final DateTime? slaDueAt;
  final String? resolution;
  final DateTime? resolvedAt;
  final int? rating;
  final DateTime? createdAt;

  bool get isResolved => status == 'resolved';
  bool get isClosed => status == 'closed';
  bool get canReply => !isClosed;
  bool get canRate => isResolved && rating == null;

  String get statusLabel => switch (status) {
        'open' => 'Received',
        'in_progress' => 'In progress',
        'escalated' => 'Escalated',
        'resolved' => 'Resolved',
        'closed' => 'Closed',
        _ => status,
      };

  factory Grievance.fromJson(Map<String, dynamic> j) => Grievance(
        id: j['grvId'] as String,
        category: GrievanceCategory.fromWire(j['category'] as String?),
        subject: j['subject'] as String? ?? '',
        description: j['description'] as String? ?? '',
        status: j['status'] as String? ?? 'open',
        loanId: j['loanId'] as String?,
        slaDueAt: _date(j['slaDueAt']),
        resolution: j['resolution'] as String?,
        resolvedAt: _date(j['resolvedAt']),
        rating: (j['rating'] as num?)?.toInt(),
        createdAt: _date(j['createdAt']),
      );
}

class GrievanceMessage {
  const GrievanceMessage({required this.fromCustomer, required this.text, this.at});
  final bool fromCustomer;
  final String text;
  final DateTime? at;

  factory GrievanceMessage.fromJson(Map<String, dynamic> j) =>
      GrievanceMessage(fromCustomer: j['by'] == 'customer', text: j['text'] as String? ?? '', at: _date(j['at']));
}

class GrievanceThread {
  const GrievanceThread({required this.grievance, required this.messages});
  final Grievance grievance;
  final List<GrievanceMessage> messages;
}

class ConsentItem {
  const ConsentItem({required this.purpose, required this.title, required this.description, required this.granted});
  final String purpose;
  final String title;
  final String description;
  final bool granted;

  factory ConsentItem.fromJson(Map<String, dynamic> j) => ConsentItem(
        purpose: j['purpose'] as String,
        title: j['title'] as String? ?? '',
        description: j['description'] as String? ?? '',
        granted: j['granted'] == true,
      );
}

class DataRequest {
  const DataRequest({required this.id, required this.type, required this.status, this.details, this.dueAt, this.decisionNote, this.createdAt});
  final String id;
  final String type; // access | correction | erasure
  final String status; // pending | approved | rejected | fulfilled
  final String? details;
  final DateTime? dueAt;
  final String? decisionNote;
  final DateTime? createdAt;

  String get typeLabel => switch (type) {
        'access' => 'Copy of my data',
        'correction' => 'Correct my data',
        'erasure' => 'Close my account', // approved = sign-in removed; records kept as lending law requires
        _ => type,
      };

  factory DataRequest.fromJson(Map<String, dynamic> j) => DataRequest(
        id: j['dsrId'] as String,
        type: j['type'] as String? ?? 'access',
        status: j['status'] as String? ?? 'pending',
        details: j['details'] as String?,
        dueAt: _date(j['dueAt']),
        decisionNote: j['decisionNote'] as String?,
        createdAt: _date(j['createdAt']),
      );
}

/// Languages the server accepts for the customer's preference.
const supportedLanguages = {
  'en': 'English',
  'hi': 'हिन्दी',
  'bn': 'বাংলা',
  'ta': 'தமிழ்',
  'te': 'తెలుగు',
  'mr': 'मराठी',
  'gu': 'ગુજરાતી',
  'kn': 'ಕನ್ನಡ',
  'ml': 'മലയാളം',
  'pa': 'ਪੰਜਾਬੀ',
};

class UserPrefs {
  const UserPrefs({
    this.language = 'en',
    this.push = true,
    this.sms = true,
    this.email = true,
    this.whatsapp = false,
    this.paymentReminders = true,
    this.loanUpdates = true,
    this.offers = false,
    this.quietEnabled = false,
    this.quietStart = '21:00',
    this.quietEnd = '08:00',
  });

  final String language;
  final bool push;
  final bool sms;
  final bool email;
  final bool whatsapp;
  final bool paymentReminders;
  final bool loanUpdates;
  final bool offers;
  final bool quietEnabled;
  final String quietStart;
  final String quietEnd;

  UserPrefs copyWith({
    String? language,
    bool? push,
    bool? sms,
    bool? email,
    bool? whatsapp,
    bool? paymentReminders,
    bool? loanUpdates,
    bool? offers,
    bool? quietEnabled,
    String? quietStart,
    String? quietEnd,
  }) =>
      UserPrefs(
        language: language ?? this.language,
        push: push ?? this.push,
        sms: sms ?? this.sms,
        email: email ?? this.email,
        whatsapp: whatsapp ?? this.whatsapp,
        paymentReminders: paymentReminders ?? this.paymentReminders,
        loanUpdates: loanUpdates ?? this.loanUpdates,
        offers: offers ?? this.offers,
        quietEnabled: quietEnabled ?? this.quietEnabled,
        quietStart: quietStart ?? this.quietStart,
        quietEnd: quietEnd ?? this.quietEnd,
      );

  factory UserPrefs.fromJson(Map<String, dynamic> j) {
    final ch = (j['channels'] as Map?)?.cast<String, dynamic>() ?? const {};
    final cat = (j['categories'] as Map?)?.cast<String, dynamic>() ?? const {};
    final q = (j['quietHours'] as Map?)?.cast<String, dynamic>() ?? const {};
    const d = UserPrefs();
    return UserPrefs(
      language: j['language'] as String? ?? d.language,
      push: ch['push'] as bool? ?? d.push,
      sms: ch['sms'] as bool? ?? d.sms,
      email: ch['email'] as bool? ?? d.email,
      whatsapp: ch['whatsapp'] as bool? ?? d.whatsapp,
      paymentReminders: cat['payment_reminders'] as bool? ?? d.paymentReminders,
      loanUpdates: cat['loan_updates'] as bool? ?? d.loanUpdates,
      offers: cat['offers'] as bool? ?? d.offers,
      quietEnabled: q['enabled'] as bool? ?? d.quietEnabled,
      quietStart: q['start'] as String? ?? d.quietStart,
      quietEnd: q['end'] as String? ?? d.quietEnd,
    );
  }

  Map<String, dynamic> toJson() => {
        'language': language,
        'channels': {'push': push, 'sms': sms, 'email': email, 'whatsapp': whatsapp},
        'categories': {'payment_reminders': paymentReminders, 'loan_updates': loanUpdates, 'offers': offers},
        'quietHours': {'enabled': quietEnabled, 'start': quietStart, 'end': quietEnd},
      };
}

/// The Grievance Redressal Officer shown in the app (set by the admin, delivered in `/api/config`).
class GrievanceOfficer {
  const GrievanceOfficer({required this.name, required this.email, required this.phone, required this.address, this.hours});
  final String name;
  final String email;
  final String phone;
  final String address;
  final String? hours;

  static GrievanceOfficer? tryParse(Object? v) {
    if (v is! Map) return null;
    final j = v.cast<String, dynamic>();
    if (j['name'] is! String) return null;
    return GrievanceOfficer(
      name: j['name'] as String,
      email: j['email'] as String? ?? '',
      phone: j['phone'] as String? ?? '',
      address: j['address'] as String? ?? '',
      hours: j['hours'] as String?,
    );
  }
}
