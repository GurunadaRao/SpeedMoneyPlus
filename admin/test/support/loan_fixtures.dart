import 'package:admin/core/network/api_client.dart';
import 'package:admin/features/auth/domain/admin_auth_repository.dart';
import 'package:admin/features/loans/domain/loan_models.dart';
import 'package:admin/features/loans/domain/loans_repository.dart';

/// Server-shaped JSON (what `GET /api/admin/loans/:id` really returns), so the models are tested against the contract.
Map<String, dynamic> loanJson({
  String status = 'UNDER_REVIEW',
  Map<String, dynamic> checklist = const {},
  List<Map<String, dynamic>> returns = const [],
  Map<String, dynamic>? bank,
  Map<String, dynamic>? disbursement,
  Map<String, dynamic>? summary,
  Map<String, dynamic>? review,
  bool assetDocRequired = false,
  String? assignedAgentId,
  String? rejectionReason,
}) =>
    {
      'loanId': 'ln_aaaaaaaaaaaaaaaaaaaaaaaa',
      'uid': 'cust_1',
      'status': status,
      'version': 3,
      'product': {'productId': 'lp_1', 'title': 'Salary Advance', 'version': 1},
      'terms': {'principalPaise': 1000000, 'tenureMonths': 6, 'flatRateBps': 3000, 'frequency': 'monthly'},
      'quote': {
        'principalPaise': 1000000,
        'interestPaise': 300000,
        'totalPayablePaise': 1300000,
        'instalments': [216667, 216667, 216667, 216667, 216666, 216666],
        'charges': [
          {'code': 'platform_charge', 'label': 'Platform charge', 'amountPaise': 50000},
          {'code': 'service_charge', 'label': 'Service charge', 'amountPaise': 5000},
        ],
        'chargesPaise': 55000,
        'netDisbursalPaise': 945000,
        'aprPercent': 119.4,
      },
      'employment': {'type': 'salaried', 'monthlyIncomePaise': 4200000, 'employerName': 'Acme Textiles Pvt Ltd', 'employerAddress': '12 MG Road, Pune'},
      'nominee': {'name': 'Rahul Sharma', 'phone': '+919876501234', 'relationship': 'spouse'},
      'referral': {'phone': '+919833333333'},
      'checklist': {'documentsSubmitted': false, 'kycVerified': false, 'bankSubmitted': false, 'bankVerified': false, 'agreementSigned': false, ...checklist},
      'assetDocRequired': assetDocRequired,
      'returns': returns,
      'kyc': {'aadhaarMasked': 'XXXX XXXX 7058', 'panMasked': 'XXXXXX234F'},
      'bank': bank,
      'disbursement': disbursement,
      'summary': summary,
      'review': review,
      'assignedAgentId': assignedAgentId,
      'rejectionReason': rejectionReason,
      'createdAt': '2026-12-01T10:00:00.000Z',
    };

Map<String, dynamic> detailJson({
  String status = 'UNDER_REVIEW',
  Map<String, dynamic> checklist = const {'documentsSubmitted': true},
  List<Map<String, dynamic>> returns = const [],
  Map<String, dynamic>? bank,
  Map<String, dynamic>? disbursement,
  Map<String, dynamic>? summary,
  Map<String, dynamic>? review,
  bool assetDocRequired = false,
  String? assignedAgentId,
  List<Map<String, dynamic>> schedule = const [],
  String? signedAt,
}) =>
    {
      'loan': loanJson(
        status: status, checklist: checklist, returns: returns, bank: bank, disbursement: disbursement, summary: summary,
        review: review, assetDocRequired: assetDocRequired, assignedAgentId: assignedAgentId,
      ),
      'documents': [
        {'docId': 'doc_a', 'kind': 'aadhaar', 'state': 'submitted', 'mime': 'image/jpeg', 'sizeBytes': 20480, 'createdAt': '2026-12-01T10:05:00.000Z'},
        {'docId': 'doc_s', 'kind': 'selfie', 'state': 'submitted', 'mime': 'image/png', 'sizeBytes': 3145728, 'createdAt': '2026-12-01T10:06:00.000Z'},
      ],
      'schedule': schedule,
      'agreement': signedAt == null ? null : {'kfsHash': 'f' * 64, 'signedAt': signedAt},
    };

const bankJson = {'holderName': 'Priya Sharma', 'ifsc': 'HDFC0001234', 'accountMasked': 'XXXXXXXXXX6789', 'nameMatches': true};

LoanDetail buildDetail({
  String status = 'UNDER_REVIEW',
  Map<String, dynamic> checklist = const {'documentsSubmitted': true},
  List<Map<String, dynamic>> returns = const [],
  Map<String, dynamic>? bank,
  Map<String, dynamic>? disbursement,
  Map<String, dynamic>? summary,
  Map<String, dynamic>? review,
  bool assetDocRequired = false,
}) =>
    LoanDetail.fromJson(detailJson(status: status, checklist: checklist, returns: returns, bank: bank, disbursement: disbursement, summary: summary, review: review, assetDocRequired: assetDocRequired));

const underwriter = AdminProfile(adminId: 'adm_uw', email: 'uw@speedmoney.in', name: 'Uma Rao', role: 'underwriter');
const supportAdmin = AdminProfile(adminId: 'adm_sup', email: 'sup@speedmoney.in', name: 'Sam Das', role: 'support');
const adminA = AdminProfile(adminId: 'adm_a', email: 'a@speedmoney.in', name: 'Asha Rao', role: 'admin');
const adminB = AdminProfile(adminId: 'adm_b', email: 'b@speedmoney.in', name: 'Bala Iyer', role: 'admin');

/// Records every call; returns what the test configured, or throws [failWith].
class FakeLoansRepository implements LoansRepository {
  FakeLoansRepository({LoanDetail? initial, this.page, this.failWith}) : current = initial ?? buildDetail();

  LoanDetail current;
  LoanPage? page;
  ApiException? failWith;
  final calls = <String>[];
  var paymentList = <LoanPayment>[];
  SensitiveIdentity identity = const SensitiveIdentity(aadhaarNumber: '999941057058', panNumber: 'ABCPE1234F', bankAccountNumber: '50100123456789');

  Future<T> _do<T>(String call, T Function() result) async {
    calls.add(call);
    if (failWith != null) throw failWith!;
    return result();
  }

  @override
  Future<LoanPage> list({LoanStatus? status, int? cursor, int limit = 20}) => _do('list:${status?.wire}:$cursor', () => page ?? const LoanPage(items: []));

  @override
  Future<LoanDetail> detail(String loanId) => _do('detail', () => current);

  @override
  Future<List<LoanPayment>> payments(String loanId) => _do('payments', () => paymentList);

  @override
  Future<LoanDetail> approve(String loanId) => _do('approve', () => current);

  @override
  Future<LoanDetail> reject(String loanId, {required String remarks}) => _do('reject:$remarks', () => current);

  @override
  Future<LoanDetail> returnFields(String loanId, {required List<String> fields, required String reason, String? note}) => _do('return:${fields.join(',')}:$reason', () => current);

  @override
  Future<LoanDetail> clearReturns(String loanId, {required List<String> fields}) => _do('clear:${fields.join(',')}', () => current);

  @override
  Future<LoanDetail> verifyBank(String loanId) => _do('verifyBank', () => current);

  @override
  Future<LoanDetail> startDisbursement(String loanId) => _do('startPayout', () => current);

  @override
  Future<LoanDetail> confirmDisbursement(String loanId, {required String utr, required int amountPaise, String? remarks, String? proofFileRef}) =>
      _do('confirmPayout:$utr:$amountPaise:$proofFileRef', () => current);

  @override
  Future<String> uploadPayoutProof(String loanId, {required List<int> bytes, required String mime}) => _do('uploadProof:$mime:${bytes.length}', () => 'payout/ref');

  @override
  Future<LoanDetail> attachPayoutProof(String loanId, {required String fileRef}) => _do('attachProof:$fileRef', () => current);

  @override
  Future<({Uri url, String mime})> payoutProofLink(String loanId) => _do('proofLink', () => (url: Uri.parse('https://example.test/proof.png'), mime: 'image/png'));

  @override
  Future<void> recordPayment(String loanId, {required int amountPaise, required String channel, required String reference}) => _do('pay:$amountPaise:$channel:$reference', () {});

  @override
  Future<void> reversePayment(String paymentId, {required String reason}) => _do('reverse:$paymentId:$reason', () {});

  @override
  Future<LoanDetail> assignAgent(String loanId, {required String? agentId}) => _do('assign:$agentId', () => current);

  @override
  Future<SensitiveIdentity> viewIdentity(String loanId) => _do('identity', () => identity);

  @override
  Future<Uri> documentLink(String loanId, String docId) => _do('doc:$docId', () => Uri.parse('https://example.test/doc'));

  var generated = <GeneratedDocument>[];

  @override
  Future<List<GeneratedDocument>> generatedDocuments(String loanId) => _do('generated', () => generated);

  @override
  Future<Uri> generatedDocumentLink(String docId) => _do('genDoc:$docId', () => Uri.parse('https://example.test/gen.pdf'));

  @override
  Future<void> retryGeneratedDocument(String docId) => _do('retryGen:$docId', () {});
}
