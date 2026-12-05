/// Loan data exactly as the customer API describes it (docs/loan-server-reference.md). Money is integer paise, rates
/// are basis points of the TOTAL flat rate for the tenure. Models are read-only: the app renders what the server says
/// and never decides a status, an amount or an eligibility itself.
library;

int _int(Object? v) => (v as num?)?.toInt() ?? 0;
DateTime? _date(Object? v) => v is String ? DateTime.tryParse(v)?.toLocal() : null;
Map<String, dynamic> _map(Object? v) => v is Map ? v.cast<String, dynamic>() : const {};
List<Map<String, dynamic>> _maps(Object? v) => v is List ? v.map(_map).toList() : const [];
List<int> _ints(Object? v) => v is List ? v.map(_int).toList() : const [];

enum Frequency {
  monthly('monthly', 'Monthly', 'month'),
  biweekly('biweekly', 'Every 15 days', '15 days');

  const Frequency(this.wire, this.label, this.period);
  final String wire;
  final String label;
  final String period;

  static Frequency parse(String? wire) => wire == 'biweekly' ? biweekly : monthly;
}

class TenureTier {
  const TenureTier({required this.tenureMonths, required this.flatRateBps});
  final int tenureMonths;
  final int flatRateBps;
}

class LoanProduct {
  const LoanProduct({
    required this.productId,
    required this.title,
    required this.description,
    required this.minAmountPaise,
    required this.maxAmountPaise,
    required this.amountStepPaise,
    required this.tiers,
    required this.frequencies,
    this.amountChipsPaise = const [],
  });

  factory LoanProduct.fromJson(Map<String, dynamic> j) => LoanProduct(
        productId: j['productId'] as String,
        title: j['title'] as String? ?? '',
        description: j['description'] as String? ?? '',
        minAmountPaise: _int(j['minAmountPaise']),
        maxAmountPaise: _int(j['maxAmountPaise']),
        amountStepPaise: _int(j['amountStepPaise']).clamp(1, 1 << 40),
        amountChipsPaise: _ints(j['amountChipsPaise']),
        tiers: _maps(j['tiers']).map((t) => TenureTier(tenureMonths: _int(t['tenureMonths']), flatRateBps: _int(t['flatRateBps']))).toList()
          ..sort((a, b) => a.tenureMonths.compareTo(b.tenureMonths)),
        frequencies: (j['frequencies'] as List? ?? const ['monthly']).map((f) => Frequency.parse(f as String?)).toSet().toList(),
      );

  final String productId;
  final String title;
  final String description;
  final int minAmountPaise;
  final int maxAmountPaise;
  final int amountStepPaise;
  final List<int> amountChipsPaise;
  final List<TenureTier> tiers;
  final List<Frequency> frequencies;

  int get stepCount => (maxAmountPaise - minAmountPaise) ~/ amountStepPaise;
  int get longestTenure => tiers.isEmpty ? 0 : tiers.last.tenureMonths;

  /// Snap any amount onto the product's grid (min + k·step, within min–max).
  int snap(int paise) {
    final k = ((paise - minAmountPaise) / amountStepPaise).round().clamp(0, stepCount);
    return minAmountPaise + k * amountStepPaise;
  }

  /// Sensible starting amount: the middle quick-pick, else the middle of the range.
  int get defaultAmount => amountChipsPaise.isNotEmpty ? amountChipsPaise[amountChipsPaise.length ~/ 2] : snap((minAmountPaise + maxAmountPaise) ~/ 2);
}

class QuoteCharge {
  const QuoteCharge({required this.label, required this.amountPaise});
  final String label;
  final int amountPaise;
}

/// The price of a request: what is charged, what is paid out, and how it is repaid.
class LoanQuote {
  const LoanQuote({
    required this.principalPaise,
    required this.interestPaise,
    required this.totalPayablePaise,
    required this.instalments,
    required this.charges,
    required this.netDisbursalPaise,
    required this.aprPercent,
  });

  factory LoanQuote.fromJson(Object? json) {
    final j = _map(json);
    return LoanQuote(
      principalPaise: _int(j['principalPaise']),
      interestPaise: _int(j['interestPaise']),
      totalPayablePaise: _int(j['totalPayablePaise']),
      instalments: _ints(j['instalments']),
      charges: _maps(j['charges']).map((c) => QuoteCharge(label: c['label'] as String? ?? c['code'] as String? ?? 'Charge', amountPaise: _int(c['amountPaise']))).toList(),
      netDisbursalPaise: _int(j['netDisbursalPaise']),
      aprPercent: (j['aprPercent'] as num?)?.toDouble() ?? 0,
    );
  }

  final int principalPaise;
  final int interestPaise;
  final int totalPayablePaise;
  final List<int> instalments;
  final List<QuoteCharge> charges;
  final int netDisbursalPaise;
  final double aprPercent;

  int get chargesPaise => charges.fold(0, (s, c) => s + c.amountPaise);

  /// The usual instalment (the first ones may carry one extra paisa of rounding).
  int get instalmentPaise => instalments.isEmpty ? 0 : instalments.last;
}

enum LoanStatus {
  underReview('UNDER_REVIEW', 'Under review'),
  approved('APPROVED', 'Approved'),
  active('ACTIVE', 'Active'),
  closed('CLOSED', 'Closed'),
  rejected('REJECTED', 'Not approved'),
  cancelled('CANCELLED', 'Cancelled');

  const LoanStatus(this.wire, this.label);
  final String wire;
  final String label;

  bool get isOpen => this == underReview || this == approved || this == active;

  static LoanStatus parse(String? wire) => values.firstWhere((s) => s.wire == wire, orElse: () => underReview);
}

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

/// Something staff sent back for the customer to correct.
class ReturnedItem {
  const ReturnedItem({required this.field, required this.reason, this.note});
  final String field;
  final String reason;
  final String? note;

  String get label => returnedFieldLabels[field] ?? field;
}

const returnedFieldLabels = <String, String>{
  'aadhaarNumber': 'Aadhaar number',
  'panNumber': 'PAN number',
  'aadhaar': 'Aadhaar card photo',
  'pan': 'PAN card photo',
  'selfie': 'Selfie',
  'signature': 'Signature',
  'asset': 'Asset document',
  'bank': 'Bank details',
  'nominee': 'Nominee',
};

class Nominee {
  const Nominee({required this.name, required this.phone, required this.relationship});
  final String name;
  final String phone;
  final String relationship;

  Map<String, dynamic> toJson() => {'name': name, 'phone': phone, 'relationship': relationship};
}

class BankInfo {
  const BankInfo({required this.holderName, required this.ifsc, required this.accountMasked});
  final String holderName;
  final String ifsc;
  final String accountMasked;
}

class RepaymentSummary {
  const RepaymentSummary({required this.outstandingPaise, required this.paidPaise, required this.instalmentCount, required this.overdue, this.nextDueDate});

  static RepaymentSummary? fromJson(Object? json) {
    if (json is! Map) return null;
    final j = json.cast<String, dynamic>();
    return RepaymentSummary(
      outstandingPaise: _int(j['outstandingPaise']),
      paidPaise: _int(j['paidPaise']),
      instalmentCount: _int(j['instalmentCount']),
      overdue: j['overdue'] == true,
      nextDueDate: j['nextDueDate'] is String ? DateTime.tryParse(j['nextDueDate'] as String) : null,
    );
  }

  final int outstandingPaise;
  final int paidPaise;
  final int instalmentCount;
  final bool overdue;
  final DateTime? nextDueDate;

  double get progress => outstandingPaise + paidPaise == 0 ? 0 : paidPaise / (outstandingPaise + paidPaise);
}

class Loan {
  const Loan({
    required this.loanId,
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
    this.nominee,
    this.referralPhone,
    this.aadhaarMasked,
    this.panMasked,
    this.bank,
    this.disbursedAt,
    this.disbursedPaise,
    this.payoutProofMime,
    this.summary,
    this.rejectionReason,
    this.createdAt,
    this.closedAt,
  });

  factory Loan.fromJson(Map<String, dynamic> j) {
    final terms = _map(j['terms']);
    final nominee = _map(j['nominee']);
    final kyc = _map(j['kyc']);
    final bank = _map(j['bank']);
    final disb = _map(j['disbursement']);
    return Loan(
      loanId: j['loanId'] as String,
      status: LoanStatus.parse(j['status'] as String?),
      version: _int(j['version']),
      productTitle: _map(j['product'])['title'] as String? ?? 'Loan',
      principalPaise: _int(terms['principalPaise']),
      tenureMonths: _int(terms['tenureMonths']),
      flatRateBps: _int(terms['flatRateBps']),
      frequency: Frequency.parse(terms['frequency'] as String?),
      quote: LoanQuote.fromJson(j['quote']),
      checklist: Checklist.fromJson(j['checklist']),
      assetDocRequired: j['assetDocRequired'] == true,
      returns: _maps(j['returns']).map((r) => ReturnedItem(field: r['field'] as String? ?? '', reason: r['reason'] as String? ?? '', note: r['note'] as String?)).toList(),
      nominee: nominee.isEmpty ? null : Nominee(name: nominee['name'] as String? ?? '', phone: nominee['phone'] as String? ?? '', relationship: nominee['relationship'] as String? ?? ''),
      referralPhone: _map(j['referral'])['phone'] as String?,
      aadhaarMasked: kyc['aadhaarMasked'] as String?,
      panMasked: kyc['panMasked'] as String?,
      bank: bank.isEmpty ? null : BankInfo(holderName: bank['holderName'] as String? ?? '', ifsc: bank['ifsc'] as String? ?? '', accountMasked: bank['accountMasked'] as String? ?? ''),
      disbursedAt: _date(disb['disbursedAt']),
      disbursedPaise: (disb['amountPaise'] as num?)?.toInt(),
      payoutProofMime: _map(disb['proof'])['mime'] as String?,
      summary: RepaymentSummary.fromJson(j['summary']),
      rejectionReason: j['rejectionReason'] as String?,
      createdAt: _date(j['createdAt']),
      closedAt: _date(j['closedAt']),
    );
  }

  final String loanId;
  final LoanStatus status;
  final int version;
  final String productTitle;
  final int principalPaise;
  final int tenureMonths;
  final int flatRateBps;
  final Frequency frequency;
  final LoanQuote quote;
  final Checklist checklist;
  final bool assetDocRequired;
  final List<ReturnedItem> returns;
  final Nominee? nominee;
  final String? referralPhone;
  final String? aadhaarMasked;
  final String? panMasked;
  final BankInfo? bank;
  final DateTime? disbursedAt;
  final int? disbursedPaise;

  /// Set when the office attached proof of the payout (a transfer screenshot or bank advice): its file type.
  final String? payoutProofMime;
  final RepaymentSummary? summary;
  final String? rejectionReason;
  final DateTime? createdAt;
  final DateTime? closedAt;

  /// Reference for display: the loan number itself (`SMLK7Q2M9X4P`); older `ln_3f9a…` ids → `3F9A2C1B`.
  String get reference {
    if (!loanId.startsWith('ln_')) return loanId;
    final id = loanId.substring(3);
    return (id.length > 8 ? id.substring(0, 8) : id).toUpperCase();
  }
}

class Installment {
  const Installment({required this.n, required this.dueDate, required this.duePaise, required this.paidPaise, required this.status});

  factory Installment.fromJson(Map<String, dynamic> j) => Installment(
        n: _int(j['n']),
        dueDate: DateTime.tryParse(j['dueDate'] as String? ?? '') ?? DateTime(1970),
        duePaise: _int(j['duePaise']),
        paidPaise: _int(j['paidPaise']),
        status: j['status'] as String? ?? 'due',
      );

  final int n;
  final DateTime dueDate;
  final int duePaise;
  final int paidPaise;
  final String status; // due | partial | paid

  bool get isPaid => status == 'paid';
  int get remainingPaise => duePaise - paidPaise;
}

class RepaymentSchedule {
  const RepaymentSchedule({required this.summary, required this.installments});

  factory RepaymentSchedule.fromJson(Map<String, dynamic> j) =>
      RepaymentSchedule(summary: RepaymentSummary.fromJson(j['summary']), installments: _maps(j['installments']).map(Installment.fromJson).toList());

  final RepaymentSummary? summary;
  final List<Installment> installments;
}

class LoanPayment {
  const LoanPayment({required this.paymentId, required this.amountPaise, required this.channel, required this.status, required this.receiptNo, this.createdAt});

  factory LoanPayment.fromJson(Map<String, dynamic> j) => LoanPayment(
        paymentId: j['paymentId'] as String? ?? '',
        amountPaise: _int(j['amountPaise']),
        channel: j['channel'] as String? ?? '',
        status: j['status'] as String? ?? 'completed',
        receiptNo: j['receiptNo'] as String? ?? '',
        createdAt: _date(j['createdAt']),
      );

  final String paymentId;
  final int amountPaise;
  final String channel;
  final String status;
  final String receiptNo;
  final DateTime? createdAt;

  bool get reversed => status == 'reversed';
  String get channelLabel => switch (channel) {
        'online' => 'Paid online',
        'agent_cash' => 'Cash to agent',
        'bank_transfer' => 'Bank transfer',
        'upi' => 'UPI',
        'cash_deposit' => 'Cash deposit',
        _ => 'Payment',
      };
}

class TimelineEvent {
  const TimelineEvent({required this.type, required this.title, required this.at});
  final String type;
  final String title;
  final DateTime at;
}

/// The Key Facts Statement the customer signs, with the hash the OTP step must quote.
class KeyFacts {
  const KeyFacts({
    required this.kfsHash,
    required this.signed,
    required this.borrowerName,
    required this.productTitle,
    required this.tenureMonths,
    required this.flatRateBps,
    required this.frequency,
    required this.quote,
    required this.firstDueRule,
    this.nominee,
    this.referralPhone,
    this.bank,
    this.signedAt,
    this.emiDays = const [],
    this.emiStart,
    this.sanction = const [],
  });

  factory KeyFacts.fromJson(Map<String, dynamic> root) {
    final k = _map(root['kfs']);
    final terms = _map(k['terms']);
    final nominee = _map(k['nominee']);
    final bank = _map(k['bank']);
    // Before signing: the office's EMI day(s) and the customer's pick so far. After: the plan as signed.
    final plan = _map(_map(k['repayment'])['emiPlan']);
    final choice = _map(root['emiChoice']);
    final days = (plan['days'] ?? choice['days']) as List? ?? const [];
    return KeyFacts(
      emiDays: [for (final d in days) (d as num).toInt()],
      emiStart: EmiStart.parse((plan['start'] ?? choice['selected']) as String?),
      kfsHash: root['kfsHash'] as String? ?? '',
      signed: root['signed'] == true,
      signedAt: _date(root['signedAt']),
      borrowerName: _map(k['borrower'])['name'] as String? ?? '',
      productTitle: _map(k['product'])['title'] as String? ?? '',
      tenureMonths: _int(terms['tenureMonths']),
      flatRateBps: _int(terms['flatRateBps']),
      frequency: Frequency.parse(terms['frequency'] as String?),
      quote: LoanQuote.fromJson(k['quote']),
      firstDueRule: _map(k['repayment'])['firstDueRule'] as String? ?? '',
      nominee: nominee.isEmpty ? null : Nominee(name: nominee['name'] as String? ?? '', phone: nominee['phone'] as String? ?? '', relationship: nominee['relationship'] as String? ?? ''),
      referralPhone: _map(k['referral'])['phone'] as String?,
      bank: bank.isEmpty ? null : BankInfo(holderName: bank['holderName'] as String? ?? '', ifsc: bank['ifsc'] as String? ?? '', accountMasked: bank['accountMasked'] as String? ?? ''),
      sanction: _maps(root['sanction']).map(SanctionBlock.fromJson).toList(),
    );
  }

  /// The Key Facts Statement + Sanction Letter exactly as the server prints it in the signed PDF.
  final List<SanctionBlock> sanction;

  final String kfsHash;
  final bool signed;
  final DateTime? signedAt;
  final String borrowerName;
  final String productTitle;
  final int tenureMonths;
  final int flatRateBps;
  final Frequency frequency;
  final LoanQuote quote;
  final String firstDueRule;
  final Nominee? nominee;
  final String? referralPhone;
  final BankInfo? bank;

  /// The EMI day(s) of the month: one for monthly loans, two for every-15-days loans. Empty for older agreements.
  final List<int> emiDays;

  /// When EMIs start (the customer's choice, part of what is signed); null until chosen.
  final EmiStart? emiStart;

  /// The new agreements need the choice before signing; older signed ones never had it.
  bool get needsEmiStart => !signed && emiDays.isNotEmpty && emiStart == null;

  /// "This month" is only a real choice while an EMI day is still ahead this month (strictly after today, as the
  /// server rule): once they've all passed, the first EMI falls in next month either way.
  bool canStartThisMonth(DateTime today) => emiDays.any((d) => d > today.day);
}

/// One piece of the sanction letter (server `documents/sanction.js`): a title, a paragraph, a grid table, the
/// acceptance line, the company stamp or a page break. Unknown kinds from a newer server parse as [SanctionKind.other].
enum SanctionKind { title, subtitle, p, table, accept, stamp, pageBreak, other }

class SanctionCell {
  const SanctionCell(this.text, {this.span = 1, this.bold = false});
  final String text;
  final int span;
  final bool bold;
}

class SanctionBlock {
  const SanctionBlock(
    this.kind, {
    this.text = '',
    this.bold = false,
    this.italic = false,
    this.right = false,
    this.cols = 1,
    this.rows = const [],
    this.evidence,
    this.companyLines = const [],
    this.borrowerLines = const [],
  });

  static List<SanctionCell> _lines(Object? v) => [for (final l in _maps(v)) SanctionCell(l['x'] as String? ?? '', bold: l['b'] == true)];

  factory SanctionBlock.fromJson(Map<String, dynamic> j) {
    const kinds = {'title': SanctionKind.title, 'subtitle': SanctionKind.subtitle, 'p': SanctionKind.p, 'table': SanctionKind.table, 'accept': SanctionKind.accept, 'stamp': SanctionKind.stamp, 'break': SanctionKind.pageBreak};
    return SanctionBlock(
      kinds[j['t']] ?? SanctionKind.other,
      text: j['x'] as String? ?? '',
      bold: j['b'] == true,
      italic: j['i'] == true,
      right: j['right'] == true,
      cols: _int(j['cols']).clamp(1, 12),
      rows: [
        for (final r in j['rows'] as List? ?? const [])
          [for (final c in _maps(r)) SanctionCell(c['x'] as String? ?? '', span: _int(c['span']).clamp(1, 12), bold: c['b'] == true)],
      ],
      evidence: j['evidence'] as String?,
      companyLines: _lines(j['left']),
      borrowerLines: _lines(j['right']),
    );
  }

  /// Signatures row only: the company signatory's lines (left) and the borrower's (right).
  final List<SanctionCell> companyLines;
  final List<SanctionCell> borrowerLines;

  final SanctionKind kind;
  final String text;
  final bool bold;
  final bool italic;
  final bool right;
  final int cols;
  final List<List<SanctionCell>> rows;

  /// Acceptance line only: the OTP signing time once signed.
  final String? evidence;
}

/// [5] → "the 5th of every month"; [5, 20] → "the 5th and 20th of every month".
String emiDaysText(List<int> days) {
  final s = [...days]..sort();
  return s.length == 1 ? 'the ${ordinalDay(s[0])} of every month' : 'the ${ordinalDay(s[0])} and ${ordinalDay(s[1])} of every month';
}

/// "Start my EMIs this month / next month" — chosen before signing.
enum EmiStart {
  thisMonth('this_month'),
  nextMonth('next_month');

  const EmiStart(this.wire);
  final String wire;

  static EmiStart? parse(String? v) => values.where((e) => e.wire == v).firstOrNull;
}

/// 5 → "5th", 21 → "21st".
String ordinalDay(int n) => '$n${n % 100 >= 11 && n % 100 <= 13 ? 'th' : const {1: 'st', 2: 'nd', 3: 'rd'}[n % 10] ?? 'th'}';

/// An online payment order; the checkout opens it with the gateway's public key.
class PaymentOrder {
  const PaymentOrder({required this.orderId, required this.gatewayOrderId, required this.amountPaise, required this.keyId});

  factory PaymentOrder.fromJson(Map<String, dynamic> j) =>
      PaymentOrder(orderId: j['orderId'] as String? ?? '', gatewayOrderId: j['gatewayOrderId'] as String? ?? '', amountPaise: _int(j['amountPaise']), keyId: j['keyId'] as String? ?? '');

  final String orderId;
  final String gatewayOrderId;
  final int amountPaise;
  final String keyId;
}

/// What the customer fills in to apply (everything the server's apply schema takes besides the quote terms).
class ApplicationDetails {
  const ApplicationDetails({
    required this.employmentType,
    required this.monthlyIncomePaise,
    required this.employerName,
    required this.employerAddress,
    required this.nominee,
    this.referralId,
  });

  final String employmentType;
  final int monthlyIncomePaise;
  final String employerName;
  final String employerAddress;
  final Nominee nominee;
  final String? referralId;
}

const employmentTypes = <String, String>{
  'salaried': 'Salaried',
  'self_employed': 'Self-employed',
  'micro_enterprise': 'Small business',
  'agriculture': 'Agriculture',
};

const relationships = <String, String>{
  'spouse': 'Spouse',
  'parent': 'Parent',
  'sibling': 'Sibling',
  'friend': 'Friend',
  'other': 'Other',
};

/// A document kind the customer uploads, with what the server accepts for it.
enum DocKind {
  aadhaar('aadhaar', 'Aadhaar card', 'Front side, all four corners visible', allowPdf: true),
  pan('pan', 'PAN card', 'Clear photo of the card', allowPdf: true),
  selfie('selfie', 'Selfie', 'Face the camera in good light', allowPdf: false),
  signature('signature', 'Signature', 'Sign on white paper and take a photo', allowPdf: false),
  asset('asset', 'Asset document', 'Proof of an asset you own', allowPdf: true);

  const DocKind(this.wire, this.label, this.hint, {required this.allowPdf});
  final String wire;
  final String label;
  final String hint;
  final bool allowPdf;

  static DocKind? parse(String wire) => values.where((k) => k.wire == wire).firstOrNull;
}
