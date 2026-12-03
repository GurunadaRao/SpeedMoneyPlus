import '../../ops_common/ops_common.dart';

class OfficerInfo {
  const OfficerInfo({required this.name, required this.email, required this.phone, required this.address, this.hours});
  final String name, email, phone, address;
  final String? hours;

  static OfficerInfo? tryParse(Object? v) {
    if (v is! Map || v['name'] is! String) return null;
    return OfficerInfo(
      name: v['name'] as String,
      email: v['email'] as String? ?? '',
      phone: v['phone'] as String? ?? '',
      address: v['address'] as String? ?? '',
      hours: v['hours'] as String?,
    );
  }
}

class AppConfigState {
  const AppConfigState({required this.flags, required this.minVersions, this.officer, this.updatedAt});
  final Map<String, bool> flags;
  final Map<String, String> minVersions; // customer | agent | admin
  final OfficerInfo? officer;
  final DateTime? updatedAt;

  factory AppConfigState.fromJson(Map<String, dynamic> j) => AppConfigState(
        flags: {for (final e in ((j['flags'] as Map?) ?? const {}).entries) e.key as String: e.value == true},
        minVersions: {for (final e in ((j['minAppVersion'] as Map?) ?? const {}).entries) e.key as String: '${e.value}'},
        officer: OfficerInfo.tryParse(j['grievanceOfficer']),
        updatedAt: parseTime(j['updatedAt']),
      );
}

/// Late-fee, prepayment and EMI-date rules. Money is paise, rates are basis points.
class LendingPolicy {
  const LendingPolicy({
    required this.lateFeeEnabled, required this.graceDays, required this.flatPaise, required this.capPaise,
    required this.prepaymentEnabled, required this.rebateBps, required this.feeBps,
    this.monthlyEmiDay = 5, this.biweeklyEmiDays = const [5, 20],
  });
  final bool lateFeeEnabled;
  final int graceDays, flatPaise, capPaise;
  final bool prepaymentEnabled;
  final int rebateBps, feeBps;

  /// The day of the month monthly EMIs fall on (1–28).
  final int monthlyEmiDay;

  /// The two days of the month every-15-days EMIs fall on (1–28, earlier first).
  final List<int> biweeklyEmiDays;

  factory LendingPolicy.fromJson(Map<String, dynamic> j) {
    final lf = (j['lateFee'] as Map?)?.cast<String, dynamic>() ?? const {};
    final pp = (j['prepayment'] as Map?)?.cast<String, dynamic>() ?? const {};
    final emi = (j['emiDates'] as Map?)?.cast<String, dynamic>() ?? const {};
    int n(Object? v) => (v as num?)?.toInt() ?? 0;
    final bi = [for (final d in (emi['biweeklyDays'] as List? ?? const [5, 20])) n(d)];
    return LendingPolicy(
      monthlyEmiDay: (emi['monthlyDay'] as num?)?.toInt() ?? 5,
      biweeklyEmiDays: bi.length == 2 ? bi : const [5, 20],
      lateFeeEnabled: lf['enabled'] == true,
      graceDays: n(lf['graceDays']),
      flatPaise: n(lf['flatPaise']),
      capPaise: n(lf['capPaise']),
      prepaymentEnabled: pp['enabled'] == true,
      rebateBps: n(pp['rebateBps']),
      feeBps: n(pp['feeBps']),
    );
  }
}

class JobState {
  const JobState({required this.name, required this.state, this.lastSuccessAt, this.lastError, this.failures = 0});
  final String name;
  final String state; // healthy | stale | failing | never_ran
  final DateTime? lastSuccessAt;
  final String? lastError;
  final int failures;

  factory JobState.fromJson(Map<String, dynamic> j) => JobState(
        name: j['name'] as String? ?? '',
        state: j['state'] as String? ?? 'never_ran',
        lastSuccessAt: parseTime(j['lastSuccessAt']),
        lastError: j['lastError'] as String?,
        failures: (j['failures'] as num?)?.toInt() ?? 0,
      );
}

/// Runtime configuration (`/api/admin/config*`). Every change needs a reason that lands in the audit trail.
/// Same rules as the server: days 1–28 (every month has them); the two every-15-days dates earlier first, 10–18 days
/// apart so instalments stay evenly spaced. Null when valid.
String? emiDatesError({required int? monthlyDay, required int? first, required int? second}) {
  bool day(int? d) => d != null && d >= 1 && d <= 28;
  if (!day(monthlyDay)) return 'The monthly EMI day must be between 1 and 28.';
  if (!day(first) || !day(second)) return 'The every-15-days EMI days must be between 1 and 28.';
  final gap = second! - first!;
  if (gap < 10 || gap > 18) return 'Put the earlier day first, 10 to 18 days apart (e.g. 5 and 20).';
  return null;
}

abstract interface class ConfigRepository {
  Future<AppConfigState> config();
  Future<LendingPolicy> lendingPolicy();
  Future<List<JobState>> jobs();
  Future<void> setFlag(String name, {required bool enabled, required String reason});
  Future<void> setMinVersion(String app, String version, String reason);
  Future<void> setOfficer(OfficerInfo officer, String reason);
  Future<void> setLateFee({required bool enabled, required int graceDays, required int flatPaise, required int capPaise, required String reason});
  Future<void> setEmiDates({required int monthlyDay, required List<int> biweeklyDays, required String reason});
}
