import '../../ops_common/ops_common.dart';

class AuditEvent {
  const AuditEvent({required this.id, required this.type, this.uid, this.meta = const {}, this.at});
  final String id;
  final String type;
  final String? uid; // who did it
  final Map<String, dynamic> meta;
  final DateTime? at;

  factory AuditEvent.fromJson(Map<String, dynamic> j) => AuditEvent(
        id: j['id'] as String? ?? '',
        type: j['type'] as String? ?? '',
        uid: j['uid'] as String?,
        meta: (j['meta'] as Map?)?.cast<String, dynamic>() ?? const {},
        at: parseTime(j['at']),
      );
}

/// Filters for the audit trail. The server accepts a type or an actor, not both.
class AuditFilter {
  const AuditFilter({this.type, this.uid, this.from, this.to});
  final String? type;
  final String? uid;
  final String? from; // YYYY-MM-DD
  final String? to;

  Map<String, String> toQuery() => {
        if (type != null && type!.isNotEmpty) 'type': type!,
        if ((type == null || type!.isEmpty) && uid != null && uid!.isNotEmpty) 'uid': uid!,
        'from': ?from,
        'to': ?to,
      };
}

class AuditPage {
  const AuditPage({required this.events, this.nextCursor});
  final List<AuditEvent> events;
  final int? nextCursor;
}

/// The searchable audit trail (`/api/admin/audit`).
abstract interface class AuditRepository {
  Future<AuditPage> page(AuditFilter filter, {int? cursor});
  Future<String> csv(AuditFilter filter);
}
