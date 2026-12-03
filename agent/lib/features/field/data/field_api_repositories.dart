import 'package:firebase_auth/firebase_auth.dart';

import '../../../core/network/api_client.dart';
import '../domain/field_models.dart';
import '../domain/field_repositories.dart';

List<Map<String, dynamic>> _items(Map<String, dynamic> j, String key) => (j[key] as List? ?? const []).map((e) => (e as Map).cast<String, dynamic>()).toList();

class FieldApiRepository implements FieldRepository {
  FieldApiRepository(this._api);
  final ApiClient _api;

  @override
  Future<Portfolio> portfolio() async => Portfolio.fromJson(await _api.get('/api/agent/portfolio'));

  @override
  Future<AgentLoan> loan(String loanId) async => AgentLoan.fromJson(await _api.get('/api/agent/loans/$loanId'));

  @override
  Future<ContactHistory> history(String loanId) async => ContactHistory.fromJson(await _api.get('/api/agent/loans/$loanId/history'));

  @override
  Future<FollowUps> followUps() async => FollowUps.fromJson(await _api.get('/api/agent/follow-ups'));

  @override
  Future<Visit> logVisit(VisitDraft draft, {required String idempotencyKey}) async =>
      Visit.fromJson(await _api.post('/api/agent/visits', body: draft.toJson(), idempotencyKey: idempotencyKey));
}

class PerformanceApiRepository implements PerformanceRepository {
  PerformanceApiRepository(this._api);
  final ApiClient _api;

  @override
  Future<Performance> performance({String? month}) async => Performance.fromJson(await _api.get('/api/agent/performance${month == null ? '' : '?month=$month'}'));

  @override
  Future<Conduct> conduct() async => Conduct.fromJson(await _api.get('/api/agent/conduct'));

  @override
  Future<Conduct> acknowledgeConduct(String version) async => Conduct.fromJson(await _api.post('/api/agent/conduct/ack', body: {'version': version}));
}

class CollectionApiRepository implements CollectionRepository {
  CollectionApiRepository(this._api);
  final ApiClient _api;

  @override
  Future<Collection> collect(CollectionDraft draft, {required String idempotencyKey}) async =>
      Collection.fromJson(await _api.post('/api/agent/collections', body: draft.toJson(), idempotencyKey: idempotencyKey));

  @override
  Future<Collection> collection(String collectionId) async => Collection.fromJson(await _api.get('/api/agent/collections/$collectionId'));

  @override
  Future<List<Handover>> handovers() async => _items(await _api.get('/api/agent/handovers'), 'handovers').map(Handover.fromJson).toList();

  @override
  Future<Handover> submitHandover(int amountPaise, {String? note}) async =>
      Handover.fromJson(await _api.post('/api/agent/handovers', body: {'amountPaise': amountPaise, if (note != null && note.isNotEmpty) 'note': note}));
}

/// Password sign-in: the server checks the password and returns a custom token, which Firebase turns into a session.
class AgentAuthApiRepository implements AgentAuthRepository {
  AgentAuthApiRepository(this._api, this._auth);
  final ApiClient _api;
  final FirebaseAuth _auth;

  @override
  Future<void> signIn(String email, String password) async {
    final res = await _api.post('/api/agent/auth/login', body: {'email': email.trim(), 'password': password}, authenticated: false);
    final token = res['customToken'] as String?;
    if (token == null) throw ApiException(500, 'INTERNAL');
    await _auth.signInWithCustomToken(token);
  }

  @override
  Future<AgentProfile> me() async => AgentProfile.fromJson(((await _api.get('/api/agent/auth/me'))['agent'] as Map).cast<String, dynamic>());

  @override
  Future<void> signOut() async {
    try {
      await _api.post('/api/agent/auth/logout'); // revokes every session; a failure must not trap the agent signed in
    } on ApiException catch (_) {}
    await _auth.signOut();
  }
}
