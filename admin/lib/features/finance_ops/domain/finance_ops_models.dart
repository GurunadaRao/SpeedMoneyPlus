/// Views of money-correcting work: waivers / write-offs and gateway payments that need a person
/// (`/api/admin/adjustments`, `/api/admin/payment-reviews`). All money is integer paise.
library;

DateTime? _date(Object? v) => v is String ? DateTime.tryParse(v)?.toLocal() : null;

enum AdjustmentKind {
  waiver('waiver', 'Waiver'),
  writeOff('write_off', 'Write-off');

  const AdjustmentKind(this.wire, this.label);
  final String wire;
  final String label;

  static AdjustmentKind parse(String? v) => values.firstWhere((k) => k.wire == v, orElse: () => waiver);
}

class Adjustment {
  const Adjustment({
    required this.id,
    required this.loanId,
    required this.kind,
    required this.status,
    required this.reason,
    required this.requestedBy,
    this.amountPaise,
    this.decidedBy,
    this.decisionNote,
    this.createdAt,
  });

  final String id;
  final String loanId;
  final AdjustmentKind kind;
  final String status; // pending | approved | rejected
  final String reason;
  final String requestedBy;
  final int? amountPaise; // a write-off has no amount: it clears whatever is outstanding
  final String? decidedBy;
  final String? decisionNote;
  final DateTime? createdAt;

  bool get isPending => status == 'pending';

  factory Adjustment.fromJson(Map<String, dynamic> j) => Adjustment(
        id: j['adjId'] as String,
        loanId: j['loanId'] as String? ?? '',
        kind: AdjustmentKind.parse(j['kind'] as String?),
        status: j['status'] as String? ?? 'pending',
        reason: j['reason'] as String? ?? '',
        requestedBy: j['requestedBy'] as String? ?? '',
        amountPaise: (j['amountPaise'] as num?)?.toInt(),
        decidedBy: j['decidedBy'] as String?,
        decisionNote: j['decisionNote'] as String?,
        createdAt: _date(j['createdAt']),
      );
}

/// A gateway payment the server could not match to a loan and parked for a person to resolve or refund.
class ParkedPayment {
  const ParkedPayment({required this.eventId, required this.reason, required this.gatewayPaymentId, required this.amountPaise, this.createdAt});
  final String eventId;
  final String reason;
  final String gatewayPaymentId;
  final int amountPaise;
  final DateTime? createdAt;

  factory ParkedPayment.fromJson(Map<String, dynamic> j) => ParkedPayment(
        eventId: j['eventId'] as String,
        reason: j['reason'] as String? ?? '',
        gatewayPaymentId: j['gatewayPaymentId'] as String? ?? '',
        amountPaise: (j['amountPaise'] as num?)?.toInt() ?? 0,
        createdAt: _date(j['createdAt']),
      );
}

/// A recorded payment whose gateway record disagrees with ours.
class PaymentMismatch {
  const PaymentMismatch({required this.paymentId, required this.loanId, required this.gatewayPaymentId, required this.amountPaise, required this.reason, this.createdAt});
  final String paymentId;
  final String loanId;
  final String gatewayPaymentId;
  final int amountPaise;
  final String reason;
  final DateTime? createdAt;

  factory PaymentMismatch.fromJson(Map<String, dynamic> j) => PaymentMismatch(
        paymentId: j['paymentId'] as String? ?? '',
        loanId: j['loanId'] as String? ?? '',
        gatewayPaymentId: j['gatewayPaymentId'] as String? ?? '',
        amountPaise: (j['amountPaise'] as num?)?.toInt() ?? 0,
        reason: j['reason'] as String? ?? '',
        createdAt: _date(j['createdAt']),
      );
}

class PaymentReviews {
  const PaymentReviews({required this.parked, required this.mismatches});
  final List<ParkedPayment> parked;
  final List<PaymentMismatch> mismatches;

  bool get isEmpty => parked.isEmpty && mismatches.isEmpty;

  factory PaymentReviews.fromJson(Map<String, dynamic> j) {
    List<Map<String, dynamic>> list(String k) => (j[k] as List? ?? const []).map((e) => (e as Map).cast<String, dynamic>()).toList();
    return PaymentReviews(parked: list('parked').map(ParkedPayment.fromJson).toList(), mismatches: list('mismatches').map(PaymentMismatch.fromJson).toList());
  }
}
