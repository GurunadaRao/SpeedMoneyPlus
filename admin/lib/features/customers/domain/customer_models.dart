import '../../loans/domain/loan_models.dart';

int _int(Object? v) => (v as num?)?.toInt() ?? 0;
Map<String, dynamic> _map(Object? v) => v is Map ? v.cast<String, dynamic>() : const {};
DateTime? _date(Object? v) => v is String ? DateTime.tryParse(v)?.toLocal() : null;

/// A customer in the ledger (`/api/admin/customers`). Contact details are masked by the server.
class CustomerItem {
  const CustomerItem({required this.uid, this.name, this.phoneMasked, this.emailMasked, this.accountStatus, this.createdAt});

  factory CustomerItem.fromJson(Map<String, dynamic> j) => CustomerItem(
        uid: j['uid'] as String? ?? '',
        name: j['name'] as String?,
        phoneMasked: j['phoneMasked'] as String?,
        emailMasked: j['emailMasked'] as String?,
        accountStatus: j['accountStatus'] as String?,
        createdAt: _date(j['createdAt']),
      );

  final String uid;
  final String? name;
  final String? phoneMasked;
  final String? emailMasked;
  final String? accountStatus;
  final DateTime? createdAt;

  String get displayName => (name?.isNotEmpty ?? false) ? name! : 'Unnamed customer';
  bool get suspended => accountStatus == 'suspended';
}

class CustomerPage {
  const CustomerPage({required this.items, this.nextCursor});

  factory CustomerPage.fromJson(Map<String, dynamic> j) => CustomerPage(
        items: [for (final c in (j['customers'] as List? ?? const [])) if (c is Map) CustomerItem.fromJson(c.cast<String, dynamic>())],
        nextCursor: (j['nextCursor'] as num?)?.toInt(),
      );

  final List<CustomerItem> items;
  final int? nextCursor;
}

/// Everything the dossier shows (`/api/admin/customers/:uid`).
class CustomerDossier {
  const CustomerDossier({
    required this.customer,
    this.dob,
    this.gender,
    this.city,
    this.state,
    this.pincode,
    required this.loans,
    required this.totalLoans,
    required this.openLoans,
    required this.outstandingPaise,
    required this.paidPaise,
  });

  factory CustomerDossier.fromJson(Map<String, dynamic> j) {
    final profile = _map(j['profile']);
    final address = _map(profile['address']);
    final totals = _map(j['totals']);
    return CustomerDossier(
      customer: CustomerItem.fromJson(_map(j['customer'])),
      dob: profile['dob'] as String?,
      gender: profile['gender'] as String?,
      city: address['city'] as String?,
      state: address['state'] as String?,
      pincode: address['pincode'] as String?,
      loans: [for (final l in (j['loans'] as List? ?? const [])) if (l is Map) LoanListItem.fromJson(l.cast<String, dynamic>())],
      totalLoans: _int(totals['loans']),
      openLoans: _int(totals['open']),
      outstandingPaise: _int(totals['outstandingPaise']),
      paidPaise: _int(totals['paidPaise']),
    );
  }

  final CustomerItem customer;
  final String? dob;
  final String? gender;
  final String? city;
  final String? state;
  final String? pincode;
  final List<LoanListItem> loans;
  final int totalLoans;
  final int openLoans;
  final int outstandingPaise;
  final int paidPaise;
}

/// A customer's request to change a locked profile field (`/api/admin/profile-edit-requests`).
class EditRequest {
  const EditRequest({
    required this.requestId,
    required this.uid,
    required this.fields,
    required this.reason,
    required this.category,
    required this.status,
    this.decisionNote,
    this.grantedUntil,
    this.createdAt,
  });

  factory EditRequest.fromJson(Map<String, dynamic> j) => EditRequest(
        requestId: j['requestId'] as String? ?? '',
        uid: j['uid'] as String? ?? '',
        fields: [for (final f in (j['requestedFields'] as List? ?? const [])) '$f'],
        reason: j['reason'] as String? ?? '',
        category: j['reasonCategory'] as String? ?? '',
        status: j['status'] as String? ?? 'pending',
        decisionNote: j['decisionNote'] as String?,
        grantedUntil: _date(j['accessGrantedUntil']),
        createdAt: _date(j['createdAt']),
      );

  final String requestId;
  final String uid;
  final List<String> fields;
  final String reason;
  final String category;
  final String status;
  final String? decisionNote;
  final DateTime? grantedUntil;
  final DateTime? createdAt;
}

/// Plain wording for profile fields and request categories.
const profileFieldLabels = {'firstName': 'First name', 'lastName': 'Last name', 'dob': 'Date of birth', 'gender': 'Gender', 'address': 'Address'};

String humanize(String code) => code.isEmpty ? '' : (code[0].toUpperCase() + code.substring(1)).replaceAll('_', ' ');
