import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../../ops_common/ops_common.dart';
import '../data/audit_api_repository.dart';
import '../domain/audit_models.dart';

final auditRepositoryProvider = Provider<AuditRepository>((ref) => AuditApiRepository(ref.watch(apiClientProvider), ref.watch(textFetcherProvider)));

class AuditFilterNotifier extends Notifier<AuditFilter> {
  @override
  AuditFilter build() => const AuditFilter();
  void set(AuditFilter f) => state = f;
}

final auditFilterProvider = NotifierProvider<AuditFilterNotifier, AuditFilter>(AuditFilterNotifier.new);

/// Pages of audit events accumulated for the current filter. [loadMore] follows the server's cursor.
class AuditFeed {
  const AuditFeed({required this.events, this.nextCursor});
  final List<AuditEvent> events;
  final int? nextCursor;
}

class AuditFeedNotifier extends AsyncNotifier<AuditFeed> {
  @override
  Future<AuditFeed> build() async {
    final p = await ref.watch(auditRepositoryProvider).page(ref.watch(auditFilterProvider));
    return AuditFeed(events: p.events, nextCursor: p.nextCursor);
  }

  Future<void> loadMore() async {
    final cur = state.value;
    if (cur == null || cur.nextCursor == null) return;
    final p = await ref.read(auditRepositoryProvider).page(ref.read(auditFilterProvider), cursor: cur.nextCursor);
    state = AsyncData(AuditFeed(events: [...cur.events, ...p.events], nextCursor: p.nextCursor));
  }
}

final auditFeedProvider = AsyncNotifierProvider.autoDispose<AuditFeedNotifier, AuditFeed>(AuditFeedNotifier.new);
