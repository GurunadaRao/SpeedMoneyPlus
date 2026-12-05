import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../domain/customer_models.dart';

/// Customers, their dossier, account control and profile edit requests (`/api/admin/*`).
abstract interface class CustomersRepository {
  /// [phone] = exact 10-digit lookup; otherwise newest first, optionally by account [status].
  Future<CustomerPage> list({String? status, String? phone, int? cursor});
  Future<CustomerDossier> dossier(String uid);

  /// Suspend or reactivate (reason required, audited, the customer is told).
  Future<void> setAccess(String uid, {required bool suspend, required String reason});

  /// Archives the customer: sign-in removed, every record kept (listed under Archived). The server demands the
  /// literal confirmation word. [force]: archive even while a loan is open (an application not yet paid out is
  /// cancelled; a paid-out loan is kept).
  Future<void> archive(String uid, {required String reason, bool force = false});

  Future<List<EditRequest>> editRequests({String? status});
  Future<void> approveEdit(String requestId, {required DateTime until, String? note});
  Future<void> rejectEdit(String requestId, {required String note});
}

class CustomersApiRepository implements CustomersRepository {
  CustomersApiRepository(this._api);

  final ApiClient _api;

  @override
  Future<CustomerPage> list({String? status, String? phone, int? cursor}) async => CustomerPage.fromJson(await _api.get(
        '/api/admin/customers',
        query: {'status': ?status, 'phone': ?phone, 'cursor': ?cursor?.toString()},
      ));

  @override
  Future<CustomerDossier> dossier(String uid) async => CustomerDossier.fromJson(await _api.get('/api/admin/customers/$uid'));

  @override
  Future<void> setAccess(String uid, {required bool suspend, required String reason}) =>
      _api.post('/api/admin/users/$uid/access', body: {'action': suspend ? 'suspend' : 'reactivate', 'reason': reason});

  @override
  Future<void> archive(String uid, {required String reason, bool force = false}) =>
      _api.post('/api/admin/users/$uid/archive', body: {'reason': reason, 'confirm': 'ARCHIVE', if (force) 'force': true});

  @override
  Future<List<EditRequest>> editRequests({String? status}) async {
    final res = await _api.get('/api/admin/profile-edit-requests', query: {'status': ?status});
    return [for (final r in (res['requests'] as List? ?? const [])) if (r is Map) EditRequest.fromJson(r.cast<String, dynamic>())];
  }

  @override
  Future<void> approveEdit(String requestId, {required DateTime until, String? note}) => _api.post(
        '/api/admin/profile-edit-requests/$requestId/approve',
        body: {'accessGrantedUntil': until.toUtc().toIso8601String(), 'decisionNote': ?note},
      );

  @override
  Future<void> rejectEdit(String requestId, {required String note}) =>
      _api.post('/api/admin/profile-edit-requests/$requestId/reject', body: {'decisionNote': note});
}

final customersRepositoryProvider = Provider<CustomersRepository>((ref) => CustomersApiRepository(ref.watch(apiClientProvider)));

final customerDossierProvider = FutureProvider.autoDispose.family<CustomerDossier, String>(
  (ref, uid) => ref.watch(customersRepositoryProvider).dossier(uid),
  retry: (_, _) => null,
);

final editRequestsProvider = FutureProvider.autoDispose.family<List<EditRequest>, String?>(
  (ref, status) => ref.watch(customersRepositoryProvider).editRequests(status: status),
  retry: (_, _) => null,
);
