/// Loan data exactly as the admin API describes it (see docs/loan-server-reference.md). Models are read-only views;
/// the client never decides a status, an amount or an eligibility — it renders what the server says.
library;

enum LoanStatus {
  underReview('UNDER_REVIEW', 'Under review'),
  approved('APPROVED', 'Approved'),
  active('ACTIVE', 'Active'),
  closed('CLOSED', 'Closed'),
  rejected('REJECTED', 'Rejected'),
  cancelled('CANCELLED', 'Cancelled');

  const LoanStatus(this.wire, this.label);
  final String wire;
  final String label;

  static LoanStatus parse(String? wire) => LoanStatus.values.firstWhere((s) => s.wire == wire, orElse: () => LoanStatus.underReview);
}

/// Items staff can send back to the customer, with the wording shown in the app.
const returnableFields = <String, String>{
  'aadhaarNumber': 'Aadhaar number',
  'panNumber': 'PAN number',
  'aadhaar': 'Aadhaar photo',
  'pan': 'PAN photo',
  'selfie': 'Selfie',
  'signature': 'Signature',
  'asset': 'Asset document',
  'bank': 'Bank details',
  'nominee': 'Nominee',
};

String fieldLabel(String field) => returnableFields[field] ?? field;

T? _opt<T>(Object? v) => v is T ? v : null;
int _int(Object? v) => (v as num?)?.toInt() ?? 0;
DateTime? _date(Object? v) => v is String ? DateTime.tryParse(v)?.toLocal() : null;
Map<String, dynamic> _map(Object? v) => v is Map ? v.cast<String, dynamic>() : const {};
List<Map<String, dynamic>> _maps(Object? v) => v is List ? v.map(_map).toList() : const [];

class Checklist {
  const Checklist({
    this.documentsSubmitted = false,
    this.kycVerified = false,
    this.bankSubmitted = false,
    this.bankVerified = false,
    this.agreementSigned = false,
  });

  factory Checklist.fromJson(Object? json) {
    final j = _map(json);
    return Checklist(
      documentsSubmitted: j['documentsSubmitted'] == true,
      kycVerified: j['kycVerified'] == true,
      bankSubmitted: j['bankSubmitted'] == true,
      bankVerified: j['bankVerified'] == true,
      agreementSigned: j['agreementSigned'] == true,
    );
  }

  final bool documentsSubmitted;
  final bool kycVerified;
  final bool bankSubmitted;
  final bool bankVerified;
  final bool agreementSigned;
}

class LoanListItem {
  const LoanListItem({
    required this.loanId,
    required this.status,
    required this.productTitle,
    required this.principalPaise,
    required this.tenureMonths,
    required this.frequency,
    required this.checklist,
    required this.openReturns,
    required this.overdue,
    required this.createdAt,
    this.outstandingPaise,
    this.assignedAgentId,
    this.applicantName,
    this.applicantPhoneMasked,
    this.agentName,
  });

  factory LoanListItem.fromJson(Map<String, dynamic> j) {
    final terms = _map(j['terms']);
    final summary = _map(j['summary']);
    return LoanListItem(
      loanId: j['loanId'] as String,
      status: LoanStatus.parse(j['status'] as String?),
      productTitle: _map(j['product'])['title'] as String? ?? '',
      principalPaise: _int(terms['principalPaise']),
      tenureMonths: _int(terms['tenureMonths']),
      frequency: terms['frequency'] as String? ?? 'monthly',
      checklist: Checklist.fromJson(j['checklist']),
      openReturns: _maps(j['returns']).length,
      overdue: summary['overdue'] == true,
      outstandingPaise: _opt<num>(summary['outstandingPaise'])?.toInt(),
      assignedAgentId: j['assignedAgentId'] as String?,
      createdAt: _date(j['createdAt']),
      applicantName: _map(j['applicant'])['name'] as String?,
      applicantPhoneMasked: _map(j['applicant'])['phoneMasked'] as String?,
      agentName: j['agentName'] as String?,
    );
  }

  final String loanId;
  final LoanStatus status;
  final String productTitle;
  final int principalPaise;
  final int tenureMonths;
  final String frequency;
  final Checklist checklist;
  final int openReturns;
  final bool overdue;
  final int? outstandingPaise;
  final String? assignedAgentId;
  final DateTime? createdAt;

  /// From the onboarding profile; null if the customer never finished it.
  final String? applicantName;

  /// Last four digits only (`XXXXXX1234`).
  final String? applicantPhoneMasked;
  final String? agentName;

  /// Case-insensitive match on name, phone digits, loan id, product or agent (the queue's search box).
  bool matches(String query) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return true;
    return [applicantName, applicantPhoneMasked, loanId, productTitle, agentName].any((f) => f != null && f.toLowerCase().contains(q));
  }
}

class LoanPage {
  const LoanPage({required this.items, this.nextCursor});

  factory LoanPage.fromJson(Map<String, dynamic> j) => LoanPage(
        items: _maps(j['loans']).map(LoanListItem.fromJson).toList(),
        nextCursor: (j['nextCursor'] as num?)?.toInt(),
      );

  final List<LoanListItem> items;
  final int? nextCursor;
}

class QuoteCharge {
  const QuoteCharge({required this.label, required this.amountPaise});
  final String label;
  final int amountPaise;
}

class LoanQuote {
  const LoanQuote({
    required this.principalPaise,
    required this.interestPaise,
    required this.totalPayablePaise,
    required this.chargesPaise,
    required this.netDisbursalPaise,
    required this.aprPercent,
    required this.charges,
    required this.instalments,
  });

  factory LoanQuote.fromJson(Object? json) {
    final j = _map(json);
    return LoanQuote(
      principalPaise: _int(j['principalPaise']),
      interestPaise: _int(j['interestPaise']),
      totalPayablePaise: _int(j['totalPayablePaise']),
      chargesPaise: _int(j['chargesPaise']),
      netDisbursalPaise: _int(j['netDisbursalPaise']),
      aprPercent: (j['aprPercent'] as num?)?.toDouble() ?? 0,
      charges: _maps(j['charges']).map((c) => QuoteCharge(label: c['label'] as String? ?? c['code'] as String? ?? '', amountPaise: _int(c['amountPaise']))).toList(),
      instalments: (j['instalments'] is List ? (j['instalments'] as List).map(_int).toList() : <int>[]),
    );
  }

  final int principalPaise;
  final int interestPaise;
  final int totalPayablePaise;
  final int chargesPaise;
  final int netDisbursalPaise;
  final double aprPercent;
  final List<QuoteCharge> charges;
  final List<int> instalments;
}

class ReturnedItem {
  const ReturnedItem({required this.field, required this.reason, this.note});
  final String field;
  final String reason;
  final String? note;
}

class LoanDocument {
  const LoanDocument({required this.docId, required this.kind, required this.state, required this.mime, required this.sizeBytes});

  factory LoanDocument.fromJson(Map<String, dynamic> j) => LoanDocument(
        docId: j['docId'] as String,
        kind: j['kind'] as String? ?? '',
        state: j['state'] as String? ?? '',
        mime: j['mime'] as String? ?? '',
        sizeBytes: _int(j['sizeBytes']),
      );

  final String docId;
  final String kind;
  final String state;
  final String mime;
  final int sizeBytes;
}

/// A PDF the server generated for the loan (agreement, disbursement letter, EMI invoice, No Objection Certificate).
/// `status`: pending | rendering | active | failed | revoked — only stored ones (active/revoked) can be opened.
class GeneratedDocument {
  const GeneratedDocument({required this.docId, required this.type, required this.title, required this.serial, required this.status, this.generatedAt, this.lastError});

  factory GeneratedDocument.fromJson(Map<String, dynamic> j) => GeneratedDocument(
        docId: j['docId'] as String? ?? '',
        type: j['type'] as String? ?? '',
        title: j['title'] as String? ?? 'Document',
        serial: j['serial'] as String? ?? '',
        status: j['status'] as String? ?? 'pending',
        generatedAt: _date(j['generatedAt']),
        lastError: j['lastError'] as String?,
      );

  final String docId;
  final String type;
  final String title;
  final String serial;
  final String status;
  final DateTime? generatedAt;
  final String? lastError;

  bool get canOpen => status == 'active' || status == 'revoked';
}

class Installment {
  const Installment({required this.n, required this.dueDate, required this.duePaise, required this.paidPaise, required this.status});

  factory Installment.fromJson(Map<String, dynamic> j) => Installment(
        n: _int(j['n']),
        dueDate: j['dueDate'] as String? ?? '',
        duePaise: _int(j['duePaise']),
        paidPaise: _int(j['paidPaise']),
        status: j['status'] as String? ?? 'due',
      );

  final int n;
  final String dueDate;
  final int duePaise;
  final int paidPaise;
  final String status;
}

class RepaymentSummary {
  const RepaymentSummary({required this.outstandingPaise, required this.paidPaise, this.nextDueDate, this.overdue = false});

  static RepaymentSummary? fromJson(Object? json) {
    final j = _map(json);
    if (j.isEmpty) return null;
    return RepaymentSummary(
      outstandingPaise: _int(j['outstandingPaise']),
      paidPaise: _int(j['paidPaise']),
      nextDueDate: j['nextDueDate'] as String?,
      overdue: j['overdue'] == true,
    );
  }

  final int outstandingPaise;
  final int paidPaise;
  final String? nextDueDate;
  final bool overdue;
}

class BankInfo {
  const BankInfo({required this.holderName, required this.ifsc, required this.accountMasked, this.nameMatches});
  final String holderName;
  final String ifsc;
  final String accountMasked;

  /// Advisory: do the words of the customer's name appear in the account holder's name?
  final bool? nameMatches;
}

class Disbursement {
  const Disbursement({this.startedBy, this.confirmedBy, this.utr, this.disbursedAt, this.amountPaise, this.proof});
  final String? startedBy;
  final String? confirmedBy;
  final String? utr;
  final DateTime? disbursedAt;
  final int? amountPaise;

  /// The screenshot / bank advice of the transfer, which the customer also sees. Null until an admin adds it.
  final PayoutProof? proof;
}

class PayoutProof {
  const PayoutProof({required this.mime, this.uploadedAt});
  final String mime;
  final DateTime? uploadedAt;
  bool get isImage => mime.startsWith('image/');
}

/// The borrower's biodata, read live by the server from their onboarding profile (`applicant` in the detail response).
class ApplicantProfile {
  const ApplicantProfile({required this.name, this.dob, this.gender, this.email, this.phone, this.address});

  static ApplicantProfile? fromJson(Object? json) {
    if (json is! Map) return null;
    final j = json.cast<String, dynamic>();
    final a = _map(j['address']);
    final address = [a['line1'], a['line2'], a['city'], a['state'], a['pincode']].whereType<String>().where((s) => s.trim().isNotEmpty).join(', ');
    return ApplicantProfile(
      name: '${j['firstName'] ?? ''} ${j['lastName'] ?? ''}'.trim(),
      dob: j['dob'] as String?,
      gender: (j['gender'] as String?)?.replaceAll('_', ' '),
      email: j['email'] as String?,
      phone: j['phone'] as String?,
      address: address.isEmpty ? null : address,
    );
  }

  final String name;
  final String? dob;
  final String? gender;
  final String? email;
  final String? phone;
  final String? address;
}

class LoanDetail {
  const LoanDetail({
    required this.loanId,
    required this.uid,
    required this.status,
    required this.version,
    required this.productTitle,
    required this.principalPaise,
    required this.tenureMonths,
    required this.flatRateBps,
    required this.frequency,
    required this.quote,
    required this.checklist,
    required this.assetDocRequired,
    required this.returns,
    required this.documents,
    required this.schedule,
    required this.employmentType,
    required this.monthlyIncomePaise,
    required this.employerName,
    required this.nomineeName,
    required this.nomineeRelationship,
    required this.nomineePhone,
    required this.disbursement,
    this.referralPhone,
    this.aadhaarMasked,
    this.panMasked,
    this.bank,
    this.summary,
    this.rejectionReason,
    this.assignedAgentId,
    this.bankVerifiedBy,
    this.agreementSignedAt,
    this.agreementHash,
    this.createdAt,
    this.applicant,
  });

  /// Parses `{ loan, documents, schedule, agreement }` — the response of `GET /api/admin/loans/:id` and of every action.
  factory LoanDetail.fromJson(Map<String, dynamic> root) {
    final j = _map(root['loan']);
    final terms = _map(j['terms']);
    final employment = _map(j['employment']);
    final nominee = _map(j['nominee']);
    final kyc = _map(j['kyc']);
    final bank = _map(j['bank']);
    final disb = _map(j['disbursement']);
    final review = _map(j['review']);
    return LoanDetail(
      loanId: j['loanId'] as String,
      uid: j['uid'] as String? ?? '',
      status: LoanStatus.parse(j['status'] as String?),
      version: _int(j['version']),
      productTitle: _map(j['product'])['title'] as String? ?? '',
      principalPaise: _int(terms['principalPaise']),
      tenureMonths: _int(terms['tenureMonths']),
      flatRateBps: _int(terms['flatRateBps']),
      frequency: terms['frequency'] as String? ?? 'monthly',
      quote: LoanQuote.fromJson(j['quote']),
      checklist: Checklist.fromJson(j['checklist']),
      assetDocRequired: j['assetDocRequired'] == true,
      returns: _maps(j['returns']).map((r) => ReturnedItem(field: r['field'] as String? ?? '', reason: r['reason'] as String? ?? '', note: r['note'] as String?)).toList(),
      documents: _maps(root['documents']).map(LoanDocument.fromJson).toList(),
      schedule: _maps(root['schedule']).map(Installment.fromJson).toList(),
      employmentType: employment['type'] as String? ?? '',
      monthlyIncomePaise: _int(employment['monthlyIncomePaise']),
      employerName: employment['employerName'] as String? ?? '',
      nomineeName: nominee['name'] as String? ?? '',
      nomineeRelationship: nominee['relationship'] as String? ?? '',
      nomineePhone: nominee['phone'] as String? ?? '',
      referralPhone: _map(j['referral'])['phone'] as String?,
      aadhaarMasked: kyc['aadhaarMasked'] as String?,
      panMasked: kyc['panMasked'] as String?,
      bank: bank.isEmpty
          ? null
          : BankInfo(holderName: bank['holderName'] as String? ?? '', ifsc: bank['ifsc'] as String? ?? '', accountMasked: bank['accountMasked'] as String? ?? '', nameMatches: bank['nameMatches'] as bool?),
      summary: RepaymentSummary.fromJson(j['summary']),
      rejectionReason: j['rejectionReason'] as String?,
      assignedAgentId: j['assignedAgentId'] as String?,
      bankVerifiedBy: review['bankVerifiedBy'] as String?,
      disbursement: Disbursement(
        startedBy: disb['startedBy'] as String?,
        confirmedBy: disb['confirmedBy'] as String?,
        utr: disb['utr'] as String?,
        disbursedAt: _date(disb['disbursedAt']),
        amountPaise: _opt<num>(disb['amountPaise'])?.toInt(),
        proof: disb['proof'] is Map
            ? PayoutProof(mime: _map(disb['proof'])['mime'] as String? ?? '', uploadedAt: _date(_map(disb['proof'])['uploadedAt']))
            : null,
      ),
      agreementSignedAt: _date(_map(root['agreement'])['signedAt']),
      agreementHash: _map(root['agreement'])['kfsHash'] as String?,
      createdAt: _date(j['createdAt']),
      applicant: ApplicantProfile.fromJson(root['applicant']),
    );
  }

  final String loanId;
  final String uid;
  final LoanStatus status;
  final int version;
  final String productTitle;
  final int principalPaise;
  final int tenureMonths;
  final int flatRateBps;
  final String frequency;
  final LoanQuote quote;
  final Checklist checklist;
  final bool assetDocRequired;
  final List<ReturnedItem> returns;
  final List<LoanDocument> documents;
  final List<Installment> schedule;
  final String employmentType;
  final int monthlyIncomePaise;
  final String employerName;
  final String nomineeName;
  final String nomineeRelationship;
  final String nomineePhone;
  final Disbursement disbursement;
  final String? referralPhone;
  final String? aadhaarMasked;
  final String? panMasked;
  final BankInfo? bank;
  final RepaymentSummary? summary;
  final String? rejectionReason;
  final String? assignedAgentId;
  final String? bankVerifiedBy;
  final DateTime? agreementSignedAt;

  /// SHA-256 of the Key Fact Statement the customer signed (tamper evidence).
  final String? agreementHash;
  final DateTime? createdAt;
  final ApplicantProfile? applicant;

  bool get hasOpenReturns => returns.isNotEmpty;
  bool get payoutStarted => disbursement.startedBy != null;
  bool get readyToDisburse => status == LoanStatus.approved && checklist.kycVerified && checklist.bankVerified && checklist.agreementSigned && !hasOpenReturns;
}

class LoanPayment {
  const LoanPayment({required this.paymentId, required this.amountPaise, required this.channel, required this.status, required this.receiptNo, this.reference, this.createdAt});

  factory LoanPayment.fromJson(Map<String, dynamic> j) => LoanPayment(
        paymentId: j['paymentId'] as String,
        amountPaise: _int(j['amountPaise']),
        channel: j['channel'] as String? ?? '',
        status: j['status'] as String? ?? '',
        receiptNo: j['receiptNo'] as String? ?? '',
        reference: j['reference'] as String?,
        createdAt: _date(j['createdAt']),
      );

  final String paymentId;
  final int amountPaise;
  final String channel;
  final String status;
  final String receiptNo;
  final String? reference;
  final DateTime? createdAt;
  bool get reversed => status == 'reversed';
}

/// Full identifiers, returned only by the audited PII endpoint. Hold these in memory only while they are on screen.
class SensitiveIdentity {
  const SensitiveIdentity({this.aadhaarNumber, this.panNumber, this.bankAccountNumber});

  factory SensitiveIdentity.fromJson(Map<String, dynamic> j) => SensitiveIdentity(
        aadhaarNumber: j['aadhaarNumber'] as String?,
        panNumber: j['panNumber'] as String?,
        bankAccountNumber: j['bankAccountNumber'] as String?,
      );

  final String? aadhaarNumber;
  final String? panNumber;
  final String? bankAccountNumber;
}
