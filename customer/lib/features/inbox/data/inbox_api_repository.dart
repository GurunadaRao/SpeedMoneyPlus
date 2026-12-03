import '../../../core/network/api_client.dart';
import '../domain/inbox_repository.dart';

class InboxApiRepository implements InboxRepository {
  InboxApiRepository(this._api);
  final ApiClient _api;

  @override
  Future<NotificationFeed> notifications() async => NotificationFeed.fromJson(await _api.get('/api/notifications'));

  @override
  Future<void> markAllRead() => _api.post('/api/notifications/read', body: {'all': true});

  @override
  Future<List<LoanDocument>> documents(String loanId) async {
    final res = await _api.get('/api/documents?loanId=${Uri.encodeQueryComponent(loanId)}');
    return (res['documents'] as List? ?? const []).map((e) => LoanDocument.fromJson((e as Map).cast<String, dynamic>())).toList();
  }

  @override
  Future<Uri> documentLink(String docId) async => Uri.parse((await _api.get('/api/documents/$docId/download'))['url'] as String);

  @override
  Future<RewardsSummary> rewards() async => RewardsSummary.fromJson(await _api.get('/api/me/rewards'));
}
