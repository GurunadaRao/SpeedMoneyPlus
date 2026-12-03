import '../../ops_common/ops_common.dart';

class RiskSignal {
  const RiskSignal({required this.code, required this.weight, this.detail});
  final String code;
  final int weight;
  final String? detail;

  factory RiskSignal.fromJson(Map<String, dynamic> j) =>
      RiskSignal(code: j['code'] as String? ?? '', weight: (j['weight'] as num?)?.toInt() ?? 0, detail: j['detail'] as String?);

  static const _labels = {
    'duplicate_pan': 'PAN used on another customer',
    'duplicate_aadhaar': 'Aadhaar used on another customer',
    'duplicate_phone': 'Phone used on another customer',
    'duplicate_bank': 'Bank account used on another customer',
    'watchlist_review': 'On the watchlist (review)',
    'watchlist_block': 'On the watchlist (blocked)',
    'velocity': 'Many applications recently',
    'bureau_low': 'Low bureau score',
    'bureau_very_low': 'Very low bureau score',
    'high_obligation': 'High existing obligations',
    'bureau_unavailable': 'Bureau check unavailable',
  };
  String get label => _labels[code] ?? code;
}

class RiskAssessment {
  const RiskAssessment({required this.loanId, required this.score, required this.band, required this.block, required this.signals, this.trigger, this.assessedAt});
  final String loanId;
  final int score;
  final String band; // low | medium | high
  final bool block;
  final List<RiskSignal> signals;
  final String? trigger;
  final DateTime? assessedAt;

  factory RiskAssessment.fromJson(Map<String, dynamic> j) => RiskAssessment(
        loanId: j['loanId'] as String? ?? '',
        score: (j['score'] as num?)?.toInt() ?? 0,
        band: j['band'] as String? ?? 'low',
        block: j['block'] == true,
        signals: (j['signals'] as List? ?? const []).map((e) => RiskSignal.fromJson((e as Map).cast<String, dynamic>())).toList(),
        trigger: j['trigger'] as String?,
        assessedAt: parseTime(j['assessedAt']),
      );
}

const watchKinds = {'pan': 'PAN', 'aadhaar': 'Aadhaar', 'phone': 'Phone', 'bank': 'Bank account', 'name': 'Name'};

class WatchEntry {
  const WatchEntry({required this.fp, required this.kind, required this.action, required this.reason, this.tail, this.addedAt});
  final String fp;
  final String kind;
  final String action; // block | review
  final String reason;
  final String? tail;
  final DateTime? addedAt;

  factory WatchEntry.fromJson(Map<String, dynamic> j) => WatchEntry(
        fp: j['fp'] as String? ?? '',
        kind: j['kind'] as String? ?? '',
        action: j['action'] as String? ?? 'review',
        reason: j['reason'] as String? ?? '',
        tail: j['tail'] as String?,
        addedAt: parseTime(j['addedAt']),
      );
}

class Chargeback {
  const Chargeback({required this.id, required this.paymentId, required this.loanId, required this.status, required this.reason, required this.reference, this.openedAt, this.resolution});
  final String id;
  final String paymentId;
  final String loanId;
  final String status; // open | won | lost
  final String reason;
  final String reference;
  final DateTime? openedAt;
  final String? resolution;

  factory Chargeback.fromJson(Map<String, dynamic> j) => Chargeback(
        id: j['chargebackId'] as String? ?? '',
        paymentId: j['paymentId'] as String? ?? '',
        loanId: j['loanId'] as String? ?? '',
        status: j['status'] as String? ?? 'open',
        reason: j['reason'] as String? ?? '',
        reference: j['reference'] as String? ?? '',
        openedAt: parseTime(j['openedAt']),
        resolution: j['resolution'] as String?,
      );
}

/// Risk, watchlist and chargebacks (`/api/admin/*`). Screens depend on this; HTTP lives in `data/`.
abstract interface class RiskRepository {
  Future<RiskAssessment?> assessment(String loanId); // null when none exists yet
  Future<RiskAssessment> runAssessment(String loanId);
  Future<List<WatchEntry>> watchlist({bool active = true});
  Future<void> addWatch({required String kind, required String value, required String action, required String reason});
  Future<void> removeWatch(String fp, String reason);
  Future<List<Chargeback>> chargebacks({String? status});
  Future<void> openChargeback(String paymentId, {required String reason, required String reference});
  Future<void> resolveChargeback(String id, {required String outcome, String? note});
}
