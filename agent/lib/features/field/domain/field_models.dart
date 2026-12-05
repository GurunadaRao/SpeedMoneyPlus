/// Client models for the agent's field work (`/api/agent/*`). They only read what the server sends; the server stays the
/// source of truth for every rule. All money is integer paise.
library;

int _i(Object? v) => (v as num?)?.toInt() ?? 0;
List<Map<String, dynamic>> _list(Object? v) => (v as List? ?? const []).map((e) => (e as Map).cast<String, dynamic>()).toList();

class PortfolioLoan {
  const PortfolioLoan({required this.loanId, required this.borrowerName, required this.phoneMasked, required this.outstandingPaise, this.nextDueDate, this.overdue = false});
  final String loanId;
  final String borrowerName;
  final String phoneMasked;
  final int outstandingPaise;
  final String? nextDueDate;
  final bool overdue;

  factory PortfolioLoan.fromJson(Map<String, dynamic> j) => PortfolioLoan(
        loanId: j['loanId'] as String,
        borrowerName: j['borrowerName'] as String? ?? '',
        phoneMasked: j['phoneMasked'] as String? ?? '',
        outstandingPaise: _i(j['outstandingPaise']),
        nextDueDate: j['nextDueDate'] as String?,
        overdue: j['overdue'] == true,
      );
}

/// Where a loan sits in the agent's collection queue.
enum DueBucket {
  overdue('Overdue'),
  dueNow('Due now'),
  upcoming('Upcoming');

  const DueBucket(this.label);
  final String label;
}

extension PortfolioLoanBucket on PortfolioLoan {
  /// The server marks overdue (next due date before today, IST); a next due date of [today] (`YYYY-MM-DD`) or earlier is due now.
  DueBucket bucketOn(String today) {
    if (overdue) return DueBucket.overdue;
    final due = nextDueDate;
    return due != null && due.compareTo(today) <= 0 ? DueBucket.dueNow : DueBucket.upcoming;
  }

  String get displayName => borrowerName.isEmpty ? loanId : borrowerName;
}

class Portfolio {
  const Portfolio({required this.cashInHandPaise, required this.loans});
  final int cashInHandPaise;
  final List<PortfolioLoan> loans;

  factory Portfolio.fromJson(Map<String, dynamic> j) => Portfolio(cashInHandPaise: _i(j['cashInHandPaise']), loans: _list(j['loans']).map(PortfolioLoan.fromJson).toList());

  int get outstandingPaise => loans.fold(0, (s, l) => s + l.outstandingPaise);

  /// Loans in [bucket] (all when null) whose name, loan id or phone contains [query]; overdue first, then by next due date.
  List<PortfolioLoan> filter({required String today, DueBucket? bucket, String query = ''}) {
    final q = query.trim().toLowerCase();
    bool matches(PortfolioLoan l) =>
        q.isEmpty || l.borrowerName.toLowerCase().contains(q) || l.loanId.toLowerCase().contains(q) || l.phoneMasked.contains(q);
    return loans.where((l) => (bucket == null || l.bucketOn(today) == bucket) && matches(l)).toList()
      ..sort((a, b) {
        final byBucket = a.bucketOn(today).index - b.bucketOn(today).index;
        return byBucket != 0 ? byBucket : (a.nextDueDate ?? '9999').compareTo(b.nextDueDate ?? '9999');
      });
  }
}

class Instalment {
  const Instalment({required this.n, required this.dueDate, required this.duePaise, required this.paidPaise});
  final int n;
  final String dueDate;
  final int duePaise;
  final int paidPaise;
  bool get settled => paidPaise >= duePaise;

  factory Instalment.fromJson(Map<String, dynamic> j) =>
      Instalment(n: _i(j['n']), dueDate: j['dueDate'] as String? ?? '', duePaise: _i(j['duePaise']), paidPaise: _i(j['paidPaise']));
}

class LoanPaymentLine {
  const LoanPaymentLine({required this.paymentId, required this.amountPaise, required this.channel, required this.status, this.receiptNo, this.createdAt});
  final String paymentId;
  final int amountPaise;
  final String channel;
  final String status;
  final String? receiptNo;
  final String? createdAt;

  factory LoanPaymentLine.fromJson(Map<String, dynamic> j) => LoanPaymentLine(
        paymentId: j['paymentId'] as String? ?? '',
        amountPaise: _i(j['amountPaise']),
        channel: j['channel'] as String? ?? '',
        status: j['status'] as String? ?? '',
        receiptNo: j['receiptNo'] as String?,
        createdAt: j['createdAt'] as String?,
      );
}

/// `{ line1, line2?, city, state, pincode }` → `['line1', 'line2', 'city, state pincode']`. Tolerates null, a plain string
/// or missing parts; blank parts are dropped.
List<String> addressLines(Object? v) {
  if (v is String) return v.trim().isEmpty ? const [] : [v.trim()];
  if (v is! Map) return const [];
  String s(String k) => v[k] is String ? (v[k] as String).trim() : (v[k]?.toString() ?? '');
  final place = [s('city'), s('state')].where((x) => x.isNotEmpty).join(', ');
  final last = [place, s('pincode')].where((x) => x.isNotEmpty).join(' ');
  return [s('line1'), s('line2'), last].where((x) => x.isNotEmpty).toList();
}

class AgentLoan {
  const AgentLoan({
    required this.loanId,
    required this.productTitle,
    required this.principalPaise,
    required this.tenureMonths,
    required this.outstandingPaise,
    required this.paidPaise,
    required this.overdue,
    this.nextDueDate,
    required this.borrowerName,
    this.borrowerPhone,
    this.borrowerAddress = const [],
    this.nomineeName,
    this.nomineePhone,
    this.referralPhone,
    required this.instalments,
    required this.payments,
  });
  final String loanId;
  final String productTitle;
  final int principalPaise;
  final int tenureMonths;
  final int outstandingPaise;
  final int paidPaise;
  final bool overdue;
  final String? nextDueDate;
  final String borrowerName;
  final String? borrowerPhone;

  /// Display lines of the borrower's address; empty when the server has none.
  final List<String> borrowerAddress;
  final String? nomineeName;
  final String? nomineePhone;
  final String? referralPhone;
  final List<Instalment> instalments;
  final List<LoanPaymentLine> payments;

  factory AgentLoan.fromJson(Map<String, dynamic> j) {
    final terms = (j['terms'] as Map?)?.cast<String, dynamic>() ?? const {};
    final summary = (j['summary'] as Map?)?.cast<String, dynamic>() ?? const {};
    final borrower = (j['borrower'] as Map?)?.cast<String, dynamic>() ?? const {};
    final nominee = (j['nominee'] as Map?)?.cast<String, dynamic>();
    final referral = (j['referral'] as Map?)?.cast<String, dynamic>();
    return AgentLoan(
      loanId: j['loanId'] as String,
      productTitle: (j['product'] as Map?)?['title'] as String? ?? 'Loan',
      principalPaise: _i(terms['principalPaise']),
      tenureMonths: _i(terms['tenureMonths']),
      outstandingPaise: _i(summary['outstandingPaise']),
      paidPaise: _i(summary['paidPaise']),
      overdue: summary['overdue'] == true,
      nextDueDate: summary['nextDueDate'] as String?,
      borrowerName: borrower['name'] as String? ?? '',
      borrowerPhone: borrower['phone'] as String?,
      borrowerAddress: addressLines(borrower['address']),
      nomineeName: nominee?['name'] as String?,
      nomineePhone: nominee?['phone'] as String?,
      referralPhone: referral?['phone'] as String?,
      instalments: _list(j['installments']).map(Instalment.fromJson).toList(),
      payments: _list(j['payments']).map(LoanPaymentLine.fromJson).toList(),
    );
  }
}

/// Outcomes the server accepts for a visit, with the wording the agent sees.
enum VisitOutcome {
  metPaid('met_paid', 'Met, customer paid'),
  metPromised('met_promised', 'Met, customer promised to pay'),
  metRefused('met_refused', 'Met, customer refused'),
  notHome('not_home', 'Not at home'),
  wrongAddress('wrong_address', 'Wrong address'),
  phoneUnreachable('phone_unreachable', 'Phone unreachable'),
  other('other', 'Something else');

  const VisitOutcome(this.wire, this.label);
  final String wire;
  final String label;

  static VisitOutcome fromWire(String? v) => values.firstWhere((o) => o.wire == v, orElse: () => other);
}

class Visit {
  const Visit({required this.visitId, required this.loanId, required this.outcome, this.note, this.followUpOn, this.createdAt});
  final String visitId;
  final String loanId;
  final VisitOutcome outcome;
  final String? note;
  final String? followUpOn;
  final String? createdAt;

  factory Visit.fromJson(Map<String, dynamic> j) => Visit(
        visitId: j['visitId'] as String? ?? '',
        loanId: j['loanId'] as String? ?? '',
        outcome: VisitOutcome.fromWire(j['outcome'] as String?),
        note: j['note'] as String?,
        followUpOn: j['followUpOn'] as String?,
        createdAt: j['createdAt'] as String?,
      );
}

class Promise {
  const Promise({required this.promiseId, required this.loanId, required this.amountPaise, required this.promiseDate, required this.status});
  final String promiseId;
  final String loanId;
  final int amountPaise;
  final String promiseDate;
  final String status; // open | kept | broken

  factory Promise.fromJson(Map<String, dynamic> j) => Promise(
        promiseId: j['promiseId'] as String? ?? '',
        loanId: j['loanId'] as String? ?? '',
        amountPaise: _i(j['amountPaise']),
        promiseDate: j['promiseDate'] as String? ?? '',
        status: j['status'] as String? ?? 'open',
      );
}

class FollowUps {
  const FollowUps({required this.date, required this.promises, required this.followUps});
  final String date;
  final List<Promise> promises;
  final List<Visit> followUps;
  int get count => promises.length + followUps.length;

  factory FollowUps.fromJson(Map<String, dynamic> j) => FollowUps(
        date: j['date'] as String? ?? '',
        promises: _list(j['promises']).map(Promise.fromJson).toList(),
        followUps: _list(j['followUps']).map(Visit.fromJson).toList(),
      );
}

class ContactHistory {
  const ContactHistory({required this.visits, required this.promises});
  final List<Visit> visits;
  final List<Promise> promises;

  factory ContactHistory.fromJson(Map<String, dynamic> j) =>
      ContactHistory(visits: _list(j['visits']).map(Visit.fromJson).toList(), promises: _list(j['promises']).map(Promise.fromJson).toList());
}

/// What the agent entered on the visit form.
class VisitDraft {
  const VisitDraft({required this.loanId, required this.outcome, this.note, this.promiseAmountPaise, this.promiseDate, this.followUpOn});
  final String loanId;
  final VisitOutcome outcome;
  final String? note;
  final int? promiseAmountPaise;
  final String? promiseDate;
  final String? followUpOn;

  Map<String, dynamic> toJson() => {
        'loanId': loanId,
        'outcome': outcome.wire,
        if (note != null && note!.isNotEmpty) 'note': note,
        'promiseAmountPaise': ?promiseAmountPaise,
        'promiseDate': ?promiseDate,
        'followUpOn': ?followUpOn,
      };
}

class PerformanceTarget {
  const PerformanceTarget({required this.collectionPaise, required this.visits, this.collectionPct, this.visitsPct});
  final int collectionPaise;
  final int visits;
  final int? collectionPct;
  final int? visitsPct;
}

class Performance {
  const Performance({required this.month, required this.collectedPaise, required this.visits, required this.promisesMade, required this.promisesKept, required this.promisesBroken, required this.promisesOpen, this.promiseKeptPct, this.target});
  final String month;
  final int collectedPaise;
  final int visits;
  final int promisesMade;
  final int promisesKept;
  final int promisesBroken;
  final int promisesOpen;
  final int? promiseKeptPct;
  final PerformanceTarget? target;

  factory Performance.fromJson(Map<String, dynamic> j) {
    final p = (j['promises'] as Map?)?.cast<String, dynamic>() ?? const {};
    final t = (j['target'] as Map?)?.cast<String, dynamic>();
    return Performance(
      month: j['month'] as String? ?? '',
      collectedPaise: _i(j['collectedPaise']),
      visits: _i(j['visits']),
      promisesMade: _i(p['made']),
      promisesKept: _i(p['kept']),
      promisesBroken: _i(p['broken']),
      promisesOpen: _i(p['open']),
      promiseKeptPct: (j['promiseKeptPct'] as num?)?.toInt(),
      target: t == null
          ? null
          : PerformanceTarget(
              collectionPaise: _i(t['collectionPaise']),
              visits: _i(t['visits']),
              collectionPct: (t['collectionPct'] as num?)?.toInt(),
              visitsPct: (t['visitsPct'] as num?)?.toInt(),
            ),
    );
  }
}

// ── Collections and handovers ──

/// The online part of a collection: a Razorpay checkout order (`mode: checkout`), or a legacy UPI QR if present.
class OnlineCollection {
  const OnlineCollection({required this.mode, required this.orderId, required this.amountPaise, this.gatewayOrderId, this.keyId, this.qrImageUrl});
  final String mode; // checkout | upi_qr
  final String orderId;
  final int amountPaise;
  final String? gatewayOrderId;
  final String? keyId;
  final String? qrImageUrl;

  /// True when Razorpay checkout can be opened for this order.
  bool get canOpenCheckout => (keyId ?? '').isNotEmpty && (gatewayOrderId ?? '').isNotEmpty;
}

class Collection {
  const Collection({required this.collectionId, required this.loanId, required this.status, required this.cashPaise, required this.onlinePaise, this.receiptNo, this.online, required this.outstandingPaise});
  final String collectionId;
  final String loanId;
  final String status; // completed | awaiting_online
  final int cashPaise;
  final int onlinePaise;
  final String? receiptNo;
  final OnlineCollection? online;
  final int outstandingPaise;
  bool get awaitingOnline => status == 'awaiting_online';

  factory Collection.fromJson(Map<String, dynamic> j) {
    final cash = (j['cash'] as Map?)?.cast<String, dynamic>();
    final on = (j['online'] as Map?)?.cast<String, dynamic>();
    return Collection(
      collectionId: j['collectionId'] as String? ?? '',
      loanId: j['loanId'] as String? ?? '',
      status: j['status'] as String? ?? 'completed',
      cashPaise: _i(j['cashPaise']),
      onlinePaise: _i(j['onlinePaise']),
      receiptNo: cash?['receiptNo'] as String?,
      online: on == null ? null : OnlineCollection(mode: on['mode'] as String? ?? '', orderId: on['orderId'] as String? ?? '', amountPaise: _i(on['amountPaise']), gatewayOrderId: on['gatewayOrderId'] as String?, keyId: on['keyId'] as String?, qrImageUrl: on['qrImageUrl'] as String?),
      outstandingPaise: _i(j['outstandingPaise']),
    );
  }
}

class CollectionDraft {
  const CollectionDraft({required this.loanId, this.cashPaise = 0, this.onlinePaise = 0, this.carryForward = false});
  final String loanId;
  final int cashPaise;
  final int onlinePaise;
  final bool carryForward;

  /// The online part is paid in Razorpay checkout opened on the agent's phone.
  Map<String, dynamic> toJson() => {'loanId': loanId, 'cashPaise': cashPaise, 'onlinePaise': onlinePaise, 'carryForward': carryForward, 'onlineMode': 'checkout'};
}

class Handover {
  const Handover({required this.handoverId, required this.amountPaise, required this.status, this.note, this.createdAt, this.receivedAt});
  final String handoverId;
  final int amountPaise;
  final String status; // submitted | received
  final String? note;
  final String? createdAt;
  final String? receivedAt;

  factory Handover.fromJson(Map<String, dynamic> j) => Handover(
        handoverId: j['handoverId'] as String? ?? '',
        amountPaise: _i(j['amountPaise']),
        status: j['status'] as String? ?? 'submitted',
        note: j['note'] as String?,
        createdAt: j['createdAt'] as String?,
        receivedAt: j['receivedAt'] as String?,
      );
}

class AgentProfile {
  const AgentProfile({required this.agentId, required this.name, this.email, this.phone});
  final String agentId;
  final String name;
  final String? email;
  final String? phone;

  factory AgentProfile.fromJson(Map<String, dynamic> j) => AgentProfile(agentId: j['agentId'] as String? ?? '', name: j['name'] as String? ?? '', email: j['email'] as String?, phone: j['phone'] as String?);
}
