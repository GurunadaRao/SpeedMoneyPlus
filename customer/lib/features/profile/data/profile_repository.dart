import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../../../core/state/app_state.dart';

/// Customer profile & lock state returned by `GET /api/profile`.
class ProfileSummary {
  const ProfileSummary({
    this.firstName,
    this.lastName,
    this.phone,
    this.email,
    this.photoUrl,
    this.dob,
    this.gender,
    this.panMasked,
    this.aadhaarMasked,
    this.addressLine,
    this.city,
    this.state,
    this.pincode,
    this.employmentType,
    this.businessName,
    this.monthlyIncome,
    required this.locked,
    this.grantExpiresAt,
  });

  final String? firstName;
  final String? lastName;
  final String? phone;
  final String? email;
  final String? photoUrl;
  final String? dob;
  final String? gender;
  final String? panMasked;
  final String? aadhaarMasked;
  final String? addressLine;
  final String? city;
  final String? state;
  final String? pincode;
  final String? employmentType;
  final String? businessName;
  final double? monthlyIncome;

  /// True once onboarding is done and no admin-granted edit window is open.
  final bool locked;
  final DateTime? grantExpiresAt;

  String get displayName => [firstName, lastName]
      .whereType<String>()
      .where((s) => s.trim().isNotEmpty)
      .join(' ');

  String get locationLabel {
    final c = city?.trim() ?? '';
    final s = state?.trim() ?? '';
    if (c.isNotEmpty && s.isNotEmpty) return '$c, $s';
    if (c.isNotEmpty) return c;
    if (s.isNotEmpty) return s;
    return 'India';
  }
}

enum ProfileEditStatus { none, pending, approved, rejected, used }

/// Latest profile-edit request status from `GET /api/profile/edit-requests`.
class ProfileEditRequestSummary {
  const ProfileEditRequestSummary({
    this.id,
    this.status = ProfileEditStatus.none,
    this.reason,
    this.adminRemarks,
    this.expiresAt,
  });

  final String? id;
  final ProfileEditStatus status;
  final String? reason;
  final String? adminRemarks;
  final DateTime? expiresAt;

  bool get canEditNow =>
      status == ProfileEditStatus.approved &&
      (expiresAt == null || expiresAt!.isAfter(DateTime.now()));
}

/// `GET / PATCH /api/profile` and `/api/profile/edit-requests`.
class ProfileRepository {
  ProfileRepository(this._api);

  final ApiClient _api;

  Future<ProfileSummary> fetch() async {
    final res = await _api.get('/api/profile');
    final p = (res['profile'] as Map?)?.cast<String, dynamic>() ?? const {};
    final lock = (res['lock'] as Map?)?.cast<String, dynamic>() ?? const {};
    final address = (p['address'] as Map?)?.cast<String, dynamic>() ?? const {};
    final kyc = (p['kyc'] as Map?)?.cast<String, dynamic>() ?? const {};
    final employment = (p['employment'] as Map?)?.cast<String, dynamic>() ?? const {};
    final grant = (lock['activeGrant'] as Map?)?.cast<String, dynamic>() ?? const {};

    DateTime? expiresAt;
    final rawExp = grant['expiresAt'];
    if (rawExp is String) expiresAt = DateTime.tryParse(rawExp);

    return ProfileSummary(
      firstName: p['firstName'] as String?,
      lastName: p['lastName'] as String?,
      phone: p['phone'] as String?,
      email: p['email'] as String?,
      photoUrl: p['photoUrl'] as String?,
      dob: (p['dob'] ?? kyc['dob']) as String?,
      gender: (p['gender'] ?? kyc['gender']) as String?,
      panMasked: (p['panMasked'] ?? kyc['panMasked'] ?? kyc['panNumber']) as String?,
      aadhaarMasked: (p['aadhaarMasked'] ?? kyc['aadhaarMasked']) as String?,
      addressLine: (p['addressLine'] ?? address['line1'] ?? kyc['addressLine']) as String?,
      city: (p['city'] ?? address['city'] ?? kyc['city']) as String?,
      state: (p['state'] ?? address['state'] ?? kyc['state']) as String?,
      pincode: (p['pincode'] ?? address['pincode'] ?? kyc['pincode']) as String?,
      employmentType: (p['employmentType'] ?? employment['type']) as String?,
      businessName: (p['businessName'] ?? employment['businessName']) as String?,
      monthlyIncome: ((p['monthlyIncome'] ?? employment['monthlyIncome']) as num?)?.toDouble(),
      locked: lock['locked'] as bool? ?? true,
      grantExpiresAt: expiresAt,
    );
  }

  Future<void> patchProfile(Map<String, dynamic> payload) async {
    await _api.patch('/api/profile', body: payload);
  }

  Future<ProfileEditRequestSummary> fetchLatestEditRequest() async {
    final res = await _api.get('/api/profile/edit-requests');
    final list = (res['requests'] as List?) ?? const [];
    if (list.isEmpty) return const ProfileEditRequestSummary();
    final item = (list.first as Map).cast<String, dynamic>();
    final rawStatus = (item['status'] as String? ?? '').toLowerCase();
    final status = switch (rawStatus) {
      'pending' => ProfileEditStatus.pending,
      'approved' => ProfileEditStatus.approved,
      'rejected' => ProfileEditStatus.rejected,
      'used' => ProfileEditStatus.used,
      _ => ProfileEditStatus.none,
    };
    DateTime? expiresAt;
    if (item['expiresAt'] is String) {
      expiresAt = DateTime.tryParse(item['expiresAt'] as String);
    }
    return ProfileEditRequestSummary(
      id: item['id'] as String?,
      status: status,
      reason: item['reason'] as String?,
      adminRemarks: item['adminRemarks'] as String?,
      expiresAt: expiresAt,
    );
  }

  /// [fields] ⊆ firstName, lastName, dob, gender, address; [category] is one of the server's reason categories.
  Future<void> createEditRequest({required List<String> fields, required String category, required String reason}) async {
    await _api.post('/api/profile/edit-requests', body: {'requestedFields': fields, 'reasonCategory': category, 'reason': reason});
  }
}

final profileRepositoryProvider = Provider<ProfileRepository>(
  (ref) => ProfileRepository(ref.watch(apiClientProvider)),
);

/// The signed-in customer's profile. Rebuilds on sign-in/out; `ref.invalidate` to refresh.
final profileProvider = FutureProvider<ProfileSummary?>((ref) async {
  if (ref.watch(authStateProvider).asData?.value == null) return null;
  return ref.read(profileRepositoryProvider).fetch();
});

/// Latest admin-approved profile-edit request status for the signed-in customer.
final profileEditRequestProvider = FutureProvider<ProfileEditRequestSummary>((ref) async {
  if (ref.watch(authStateProvider).asData?.value == null) {
    return const ProfileEditRequestSummary();
  }
  try {
    return await ref.read(profileRepositoryProvider).fetchLatestEditRequest();
  } catch (_) {
    return const ProfileEditRequestSummary();
  }
});
