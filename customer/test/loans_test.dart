import 'dart:convert';
import 'dart:typed_data';

import 'package:customer/core/format/money.dart';
import 'package:customer/core/network/api_client.dart';
import 'package:customer/features/loans/data/loan_api_repository.dart';
import 'package:customer/features/loans/domain/loan_journey.dart';
import 'package:customer/features/loans/domain/loan_models.dart';
import 'package:customer/features/loans/domain/loan_repository.dart';
import 'package:customer/features/loans/presentation/loan_providers.dart';
import 'package:customer/features/loans/presentation/screens/apply_screen.dart';
import 'package:customer/features/loans/presentation/screens/loan_screens.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:customer/features/loans/presentation/widgets/loan_ui.dart' show UpperCaseFormatter;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

const _productJson = {
  'productId': 'gold',
  'title': 'Gold Loan',
  'description': 'Against your gold',
  'minAmountPaise': 1000000,
  'maxAmountPaise': 10000000,
  'amountStepPaise': 500000,
  'amountChipsPaise': [2000000, 5000000, 8000000],
  'tiers': [
    {'tenureMonths': 12, 'flatRateBps': 2400},
    {'tenureMonths': 6, 'flatRateBps': 1200},
  ],
  'frequencies': ['monthly'],
};

Map<String, dynamic> _quoteJson(int principal) => {
      'principalPaise': principal,
      'interestPaise': principal ~/ 10,
      'totalPayablePaise': principal + principal ~/ 10,
      'instalments': List.filled(6, (principal + principal ~/ 10) ~/ 6),
      'charges': [
        {'code': 'processing', 'label': 'Processing fee', 'amountPaise': 100000},
      ],
      'netDisbursalPaise': principal - 100000,
      'aprPercent': 28.4,
    };

Map<String, dynamic> _loanJson({String status = 'UNDER_REVIEW', Map<String, dynamic> checklist = const {}, List<Map<String, dynamic>> returns = const []}) => {
      'loanId': 'ln_3f9a2c1b77',
      'status': status,
      'version': 3,
      'product': {'title': 'Gold Loan'},
      'terms': {'principalPaise': 5000000, 'tenureMonths': 6, 'flatRateBps': 1200, 'frequency': 'monthly'},
      'quote': _quoteJson(5000000),
      'checklist': checklist,
      'returns': returns,
    };

Loan _loan({String status = 'UNDER_REVIEW', Map<String, dynamic> checklist = const {}, List<Map<String, dynamic>> returns = const []}) =>
    Loan.fromJson(_loanJson(status: status, checklist: checklist, returns: returns));

/// In-memory [LoanRepository] for widget tests; records the quote requests it receives.
class _FakeLoans implements LoanRepository {
  _FakeLoans({this.loans = const []});
  final List<Loan> loans;
  final quoted = <int>[];

  @override
  Future<List<LoanProduct>> products() async => [LoanProduct.fromJson(_productJson)];
  @override
  Future<LoanQuote> quote({required String productId, required int principalPaise, required int tenureMonths, required Frequency frequency}) async {
    quoted.add(principalPaise);
    return LoanQuote.fromJson(_quoteJson(principalPaise));
  }

  @override
  Future<List<Loan>> myLoans() async => loans;
  @override
  dynamic noSuchMethod(Invocation i) => throw UnimplementedError('${i.memberName}');
}

Widget _app(Widget child, LoanRepository repo) => ProviderScope(
      overrides: [loanRepositoryProvider.overrideWithValue(repo)],
      child: MaterialApp(home: Scaffold(body: child)),
    );

void main() {
  group('money', () {
    test('formats paise for display and parses typed rupees', () {
      expect(formatPaise(5000000), '₹50,000');
      expect(formatPaise(216667), '₹2,166.67');
      expect(formatPaiseShort(20000000), '₹2L');
      expect(formatBps(1450), '14.5%');
      expect(parseRupeesToPaise('25,000'), 2500000);
      expect(parseRupeesToPaise('12.5'), isNull);
    });
  });

  group('payout proof', () {
    test('the loan knows when the office attached payout proof (that shows the Payout proof button)', () {
      final paid = {..._loanJson(status: 'ACTIVE'), 'disbursement': {'disbursedAt': '2026-12-03T05:00:00.000Z', 'amountPaise': 945000, 'proof': {'mime': 'image/png', 'uploadedAt': '2026-12-03T05:00:00.000Z'}}};
      expect(Loan.fromJson(paid).payoutProofMime, 'image/png');
      expect(Loan.fromJson({...paid, 'disbursement': {'disbursedAt': '2026-12-03T05:00:00.000Z', 'amountPaise': 945000}}).payoutProofMime, isNull);
      expect(_loan().payoutProofMime, isNull);
    });
  });

  group('product & quote models', () {
    final p = LoanProduct.fromJson(_productJson);

    test('tiers are sorted and amounts snap onto the step grid', () {
      expect(p.tiers.map((t) => t.tenureMonths), [6, 12]);
      expect(p.snap(2300000), 2500000);
      expect(p.snap(0), p.minAmountPaise);
      expect(p.snap(1 << 40), p.maxAmountPaise);
      expect(p.defaultAmount, 5000000); // middle chip
    });

    test('quote exposes the usual instalment and total charges', () {
      final q = LoanQuote.fromJson(_quoteJson(5000000));
      expect(q.chargesPaise, 100000);
      expect(q.instalmentPaise, 916666);
      expect(q.charges.single.label, 'Processing fee');
    });
  });

  group('journey', () {
    test('next step follows status and checklist', () {
      expect(nextStepFor(_loan()), NextStep.uploadDocuments);
      expect(nextStepFor(_loan(checklist: {'documentsSubmitted': true})), NextStep.inReview);
      expect(nextStepFor(_loan(returns: [{'field': 'pan', 'reason': 'Blurry'}])), NextStep.fixReturns);
      expect(nextStepFor(_loan(status: 'APPROVED', checklist: {'documentsSubmitted': true, 'kycVerified': true})), NextStep.addBank);
      expect(nextStepFor(_loan(status: 'APPROVED', checklist: {'bankSubmitted': true})), NextStep.bankInReview);
      expect(nextStepFor(_loan(status: 'APPROVED', checklist: {'bankSubmitted': true, 'bankVerified': true})), NextStep.signAgreement);
      expect(nextStepFor(_loan(status: 'APPROVED', checklist: {'bankSubmitted': true, 'bankVerified': true, 'agreementSigned': true})), NextStep.payout);
      expect(nextStepFor(_loan(status: 'ACTIVE')), NextStep.repaying);
      expect(nextStepFor(_loan(status: 'REJECTED')), NextStep.rejected);
    });

    test('milestones', () {
      expect(milestonesDone(_loan()), 1);
      expect(milestonesDone(_loan(status: 'APPROVED', checklist: {'documentsSubmitted': true, 'kycVerified': true, 'bankVerified': true})), 4);
      expect(milestonesDone(_loan(status: 'ACTIVE')), Milestone.values.length);
    });

    test('loan reference is short and upper-case', () => expect(_loan().reference, '3F9A2C1B'));
  });

  group('validators', () {
    test('aadhaar uses the Verhoeff check digit', () {
      expect(isValidAadhaar('2345 6789 0124'), isTrue);
      expect(isValidAadhaar('234567890125'), isFalse);
      expect(isValidAadhaar('134567890124'), isFalse); // cannot start with 1
    });

    test('pan, ifsc, account, mobile, names', () {
      expect(isValidPan('abcpe1234f'), isTrue);
      expect(isValidPan('ABCDE1234F'), isFalse); // 4th char must be a holder type
      expect(isValidIfsc('SBIN0001234'), isTrue);
      expect(isValidIfsc('SBIN1001234'), isFalse);
      expect(isValidAccountNumber('12345678'), isFalse);
      expect(isValidAccountNumber('123456789012'), isTrue);
      expect(isValidMobile('+91 98765 43210'), isTrue);
      expect(isValidMobile('5876543210'), isFalse);
      expect(mobileKey('+91 98765 43210'), '9876543210');
      expect(isValidPersonName('Asha Rao'), isTrue);
      expect(isValidPersonName('A1'), isFalse);
    });
  });

  group('LoanApiRepository', () {
    http.Response json(Object body, [int status = 200]) => http.Response(jsonEncode(body), status, headers: {'content-type': 'application/json'});

    test('apply sends the terms, details and idempotency key', () async {
      late http.Request sent;
      final api = ApiClient(baseUrl: 'http://t', tokenProvider: () async => 'tok', client: MockClient((r) async {
        sent = r;
        return json(_loanJson(), 201);
      }));
      final loan = await LoanApiRepository(api, MockClient((_) async => http.Response('', 500))).apply(
        productId: 'gold',
        principalPaise: 5000000,
        tenureMonths: 6,
        frequency: Frequency.monthly,
        details: const ApplicationDetails(
          employmentType: 'salaried',
          monthlyIncomePaise: 3500000,
          employerName: 'Acme',
          employerAddress: 'MG Road, Pune',
          nominee: Nominee(name: 'Ravi Rao', phone: '9876543210', relationship: 'spouse'),
        ),
        idempotencyKey: 'key-1',
      );
      expect(loan.status, LoanStatus.underReview);
      expect(sent.url.path, '/api/loans');
      expect(sent.headers['Idempotency-Key'], 'key-1');
      final body = jsonDecode(sent.body) as Map<String, dynamic>;
      expect(body['principalPaise'], 5000000);
      expect(body['nominee'], {'name': 'Ravi Rao', 'phone': '9876543210', 'relationship': 'spouse'});
      expect(body.containsKey('referralId'), isFalse);
    });

    test('upload signs, PUTs the bytes to the signed URL, and returns the fileRef', () async {
      final api = ApiClient(baseUrl: 'http://t', tokenProvider: () async => 'tok', client: MockClient((r) async {
        expect(jsonDecode(r.body), {'kind': 'pan', 'mime': 'image/jpeg', 'sizeBytes': 3});
        return json({'fileRef': 'kyc/ln_1/pan-1', 'upload': {'url': 'https://storage.test/put', 'method': 'PUT', 'headers': {'content-type': 'image/jpeg'}}});
      }));
      late http.Request put;
      final storage = MockClient((r) async {
        put = r;
        return http.Response('', 200);
      });
      final doc = PickedDocument(bytes: Uint8List.fromList([1, 2, 3]), mime: 'image/jpeg', name: 'pan.jpg');
      final ref = await LoanApiRepository(api, storage).uploadDocument('ln_1', DocKind.pan, doc);
      expect(ref, 'kyc/ln_1/pan-1');
      expect(put.method, 'PUT');
      expect(put.url.toString(), 'https://storage.test/put');
      expect(put.bodyBytes, [1, 2, 3]);
    });

    test('a failed storage PUT surfaces FILE_NOT_UPLOADED', () async {
      final api = ApiClient(baseUrl: 'http://t', tokenProvider: () async => 'tok', client: MockClient((_) async => json({'fileRef': 'f', 'upload': {'url': 'https://s.test/p'}})));
      final repo = LoanApiRepository(api, MockClient((_) async => http.Response('', 403)));
      expect(
        repo.uploadDocument('ln_1', DocKind.selfie, PickedDocument(bytes: Uint8List(1), mime: 'image/png', name: 's.png')),
        throwsA(isA<ApiException>().having((e) => e.code, 'code', 'FILE_NOT_UPLOADED')),
      );
    });

    test('key facts parse the statement and its hash', () async {
      final api = ApiClient(baseUrl: 'http://t', tokenProvider: () async => 'tok', client: MockClient((_) async => json({
            'kfsHash': 'h1',
            'signed': false,
            'kfs': {
              'borrower': {'name': 'Asha Rao'},
              'product': {'title': 'Gold Loan'},
              'terms': {'tenureMonths': 6, 'flatRateBps': 1200, 'frequency': 'monthly'},
              'quote': _quoteJson(5000000),
              'bank': {'holderName': 'Asha Rao', 'ifsc': 'SBIN0001234', 'accountMasked': 'XXXX1234'},
            },
          })));
      final k = await LoanApiRepository(api, MockClient((_) async => http.Response('', 500))).keyFacts('ln_1');
      expect(k.kfsHash, 'h1');
      expect(k.borrowerName, 'Asha Rao');
      expect(k.bank!.accountMasked, 'XXXX1234');
      expect(k.quote.netDisbursalPaise, 4900000);
    });
  });

  test('PAN letters become capitals whatever the keyboard sends', () {
    const f = UpperCaseFormatter();
    final out = f.formatEditUpdate(TextEditingValue.empty, const TextEditingValue(text: 'abcde1234f', selection: TextSelection.collapsed(offset: 10)));
    expect(out.text, 'ABCDE1234F');
    expect(out.selection.baseOffset, 10, reason: 'cursor stays where it was');
  });

  group('screens', () {
    testWidgets('apply: shows a live quote and re-quotes when a chip is picked', (tester) async {
      final repo = _FakeLoans();
      await tester.pumpWidget(_app(const ApplyScreen(productId: 'gold'), repo));
      await tester.pumpAndSettle();

      expect(find.text('How much do you need?'), findsOneWidget);
      expect(repo.quoted, [5000000]);
      expect(find.text('₹49,000'), findsWidgets); // you receive = principal − processing fee

      await tester.tap(find.text('₹80,000'));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(repo.quoted.last, 8000000);
      expect(find.text('₹79,000'), findsWidgets);
    });

    testWidgets('apply: the referral is its own step (3 of 4) and cannot be skipped', (tester) async {
      final repo = _FakeLoans();
      await tester.binding.setSurfaceSize(const Size(800, 2400));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(_app(const ApplyScreen(productId: 'gold'), repo));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      expect(find.text('About you'), findsOneWidget);
      expect(find.text('Referrer’s mobile number'), findsNothing, reason: 'no referral on the about-you step');

      await tester.tap(find.text('Salaried'));
      final fields = find.byType(TextField);
      await tester.enterText(fields.at(0), '35000');
      await tester.enterText(fields.at(1), 'Acme Textiles');
      await tester.enterText(fields.at(2), '12 MG Road, Pune');
      await tester.enterText(fields.at(3), 'Rahul Sharma');
      await tester.enterText(fields.at(4), '9876501234');
      await tester.tap(find.text('Spouse'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();

      expect(find.text('Who referred you?'), findsOneWidget);
      expect(find.text('3 of 4'), findsOneWidget);
      expect(find.text('Referrer’s full name'), findsOneWidget);
      expect(find.text('Referrer’s mobile number'), findsOneWidget);
      await tester.tap(find.text('Review'));
      await tester.pumpAndSettle();
      expect(find.text('Who referred you?'), findsOneWidget, reason: 'cannot continue without a verified referrer');
      expect(find.text('Enter the referrer’s full name.'), findsOneWidget);
      expect(find.text('Enter the referrer’s 10-digit mobile number.'), findsOneWidget);
    });

    testWidgets('my loans: the open loan shows its next step and action', (tester) async {
      await tester.pumpWidget(_app(const MyLoansScreen(), _FakeLoans(loans: [_loan()])));
      await tester.pumpAndSettle();

      expect(find.text('₹50,000'), findsOneWidget);
      expect(find.text('Upload your documents'), findsOneWidget);
      expect(find.text('Upload documents'), findsOneWidget);
      expect(find.text('Step 2 of 6 · Documents'), findsOneWidget);
    });

    testWidgets('products: while an application is open, Apply explains and offers to go to it or keep exploring', (tester) async {
      await tester.pumpWidget(_app(const ProductsScreen(), _FakeLoans(loans: [_loan()])));
      await tester.pumpAndSettle();

      expect(find.text('You have an open loan'), findsOneWidget);
      expect(tester.widget<ProductCard>(find.byType(ProductCard)).locked, isTrue);
      await tester.tap(find.byType(ProductCard));
      await tester.pumpAndSettle();
      expect(find.text('Application in progress'), findsOneWidget); // under review: an application, not a loan yet
      expect(find.text('Go to my application'), findsOneWidget);
      expect(find.text('Keep exploring'), findsNothing);
      await tester.tapAt(const Offset(8, 8)); // tapping outside still closes it
      await tester.pumpAndSettle();
      expect(find.text('Application in progress'), findsNothing);
    });

    testWidgets('products: a running loan is called a loan', (tester) async {
      await tester.pumpWidget(_app(const ProductsScreen(), _FakeLoans(loans: [_loan(status: 'ACTIVE')])));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(ProductCard));
      await tester.pumpAndSettle();
      expect(find.text('You have an active loan'), findsOneWidget);
      expect(find.text('Go to my loan'), findsOneWidget);
    });

    testWidgets('apply opened directly while an application is open: no form, the same two choices', (tester) async {
      final repo = _FakeLoans(loans: [_loan()]);
      await tester.pumpWidget(_app(const ApplyScreen(productId: 'gold'), repo));
      await tester.pumpAndSettle();
      expect(find.text('Application in progress'), findsOneWidget);
      expect(find.text('Go to my application'), findsOneWidget);
      expect(find.text('Keep exploring'), findsNothing);
      expect(find.text('How much do you need?'), findsNothing);
      expect(repo.quoted, isEmpty);
    });
  });
}
