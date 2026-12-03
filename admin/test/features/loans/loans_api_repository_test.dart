import 'dart:convert';

import 'package:admin/core/network/api_client.dart';
import 'package:admin/features/catalog/data/catalog_api_repository.dart';
import 'package:admin/features/catalog/domain/catalog_models.dart';
import 'package:admin/features/loans/data/loans_api_repository.dart';
import 'package:admin/features/loans/domain/loan_models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../../support/loan_fixtures.dart';

class _Recorded {
  _Recorded(this.method, this.uri, this.headers, this.body);
  final String method;
  final Uri uri;
  final Map<String, String> headers;
  final Map<String, dynamic>? body;
}

/// An ApiClient whose HTTP layer is scripted: records each request, answers with [respond].
(ApiClient, List<_Recorded>) _client(http.Response Function(http.Request) respond) {
  final seen = <_Recorded>[];
  final mock = MockClient((req) async {
    seen.add(_Recorded(req.method, req.url, req.headers, req.body.isEmpty ? null : jsonDecode(req.body) as Map<String, dynamic>));
    return respond(req);
  });
  return (ApiClient(baseUrl: 'http://server.test', tokenProvider: () async => 'TOKEN', client: mock), seen);
}

http.Response _json(Object body, [int status = 200]) => http.Response(jsonEncode(body), status, headers: {'content-type': 'application/json'});

void main() {
  group('LoansApiRepository', () {
    test('list: GET with the status filter, page size and cursor as query parameters', () async {
      final (api, seen) = _client((_) => _json({'loans': [loanJson()], 'nextCursor': 99}));
      final page = await LoansApiRepository(api).list(status: LoanStatus.underReview, cursor: 5, limit: 10);
      expect(page.items, hasLength(1));
      expect(page.nextCursor, 99);
      final r = seen.single;
      expect([r.method, r.uri.path], ['GET', '/api/admin/loans']);
      expect(r.uri.queryParameters, {'limit': '10', 'status': 'UNDER_REVIEW', 'cursor': '5'});
      expect(r.headers['Authorization'], 'Bearer TOKEN');
    });

    test('detail and payments hit the right paths and parse', () async {
      final (api, seen) = _client((req) => req.url.path.endsWith('/payments')
          ? _json({'payments': [{'paymentId': 'pay_1', 'amountPaise': 100, 'channel': 'upi', 'status': 'reversed', 'receiptNo': 'RCPT-1', 'reference': 'REF12345'}]})
          : _json(detailJson()));
      final repo = LoansApiRepository(api);
      expect((await repo.detail('ln_1')).loanId, startsWith('ln_'));
      final p = (await repo.payments('ln_1')).single;
      expect([p.paymentId, p.reversed, p.reference], ['pay_1', true, 'REF12345']);
      expect(seen.map((r) => r.uri.path), ['/api/admin/loans/ln_1', '/api/admin/loans/ln_1/payments']);
    });

    test('actions: right path, POST, and exactly the body the server expects', () async {
      final (api, seen) = _client((_) => _json(detailJson()));
      final repo = LoansApiRepository(api);
      await repo.approve('ln_1');
      await repo.reject('ln_1', remarks: 'Income not verifiable');
      await repo.returnFields('ln_1', fields: ['selfie', 'bank'], reason: 'Photo is dark', note: 'Use daylight');
      await repo.returnFields('ln_1', fields: ['pan'], reason: 'Number unreadable');
      await repo.clearReturns('ln_1', fields: ['selfie']);
      await repo.verifyBank('ln_1');
      await repo.startDisbursement('ln_1');
      await repo.assignAgent('ln_1', agentId: 'agt_one');
      await repo.assignAgent('ln_1', agentId: null);

      expect(seen.map((r) => '${r.method} ${r.uri.path}'), [
        'POST /api/admin/loans/ln_1/approve',
        'POST /api/admin/loans/ln_1/reject',
        'POST /api/admin/loans/ln_1/return',
        'POST /api/admin/loans/ln_1/return',
        'POST /api/admin/loans/ln_1/clear-return',
        'POST /api/admin/loans/ln_1/verify-bank',
        'POST /api/admin/loans/ln_1/disbursement/start',
        'POST /api/admin/loans/ln_1/assign-agent',
        'POST /api/admin/loans/ln_1/assign-agent',
      ]);
      expect(seen[1].body, {'remarks': 'Income not verifiable'});
      expect(seen[2].body, {'fields': ['selfie', 'bank'], 'reason': 'Photo is dark', 'note': 'Use daylight'});
      expect(seen[3].body, {'fields': ['pan'], 'reason': 'Number unreadable'}, reason: 'no empty note is sent');
      expect(seen[4].body, {'fields': ['selfie']});
      expect(seen[7].body, {'agentId': 'agt_one'});
      expect(seen[8].body, {'agentId': null}, reason: 'null unassigns');
    });

    test('payout confirmation sends an idempotency key, the UTR and the net amount in paise', () async {
      final (api, seen) = _client((_) => _json(detailJson()));
      final repo = LoansApiRepository(api);
      await repo.confirmDisbursement('ln_1', utr: 'HDFCR512345678', amountPaise: 945000, remarks: 'IMPS');
      await repo.confirmDisbursement('ln_1', utr: 'HDFCR512345679', amountPaise: 945000);
      expect(seen[0].body, {'utr': 'HDFCR512345678', 'amountPaise': 945000, 'remarks': 'IMPS'});
      expect(seen[1].body, {'utr': 'HDFCR512345679', 'amountPaise': 945000});
      final keys = seen.map((r) => r.headers['Idempotency-Key']).toList();
      expect(keys.every((k) => k != null && RegExp(r'^[A-Za-z0-9_-]{8,100}$').hasMatch(k)), isTrue, reason: 'valid per the server rule');
      expect(keys[0], isNot(keys[1]), reason: 'each action gets its own key');
    });

    test('payments: record and reverse', () async {
      final (api, seen) = _client((_) => _json({'ok': true}));
      final repo = LoansApiRepository(api);
      await repo.recordPayment('ln_1', amountPaise: 216667, channel: 'upi', reference: 'UPIREF12345');
      await repo.reversePayment('pay_9', reason: 'Bank returned it');
      expect(seen[0].uri.path, '/api/admin/loans/ln_1/payments');
      expect(seen[0].body, {'amountPaise': 216667, 'channel': 'upi', 'reference': 'UPIREF12345'});
      expect(seen[1].uri.path, '/api/admin/payments/pay_9/reverse');
      expect(seen[1].body, {'reason': 'Bank returned it'});
    });

    test('sensitive reads: identity and a document link', () async {
      final (api, seen) = _client((req) => req.url.path.endsWith('/pii')
          ? _json({'aadhaarNumber': '999941057058', 'panNumber': 'ABCPE1234F', 'bankAccountNumber': '50100123456789'})
          : _json({'url': 'https://storage.test/signed?x=1', 'expiresInSec': 120}));
      final repo = LoansApiRepository(api);
      final id = await repo.viewIdentity('ln_1');
      expect([id.aadhaarNumber, id.panNumber, id.bankAccountNumber], ['999941057058', 'ABCPE1234F', '50100123456789']);
      expect((await repo.documentLink('ln_1', 'doc_a')).host, 'storage.test');
      expect(seen.map((r) => r.uri.path), ['/api/admin/loans/ln_1/pii', '/api/admin/loans/ln_1/documents/doc_a/url']);
    });

    test('server refusals become ApiExceptions with the code and plain-language copy', () async {
      final (api, _) = _client((_) => _json({'error': {'code': 'SEPARATION_OF_DUTIES'}}, 403));
      await expectLater(
        LoansApiRepository(api).confirmDisbursement('ln_1', utr: 'HDFCR512345678', amountPaise: 1),
        throwsA(isA<ApiException>().having((e) => e.status, 'status', 403).having((e) => e.code, 'code', 'SEPARATION_OF_DUTIES').having((e) => e.message, 'message', contains('different person'))),
      );
      for (final code in ['OPEN_RETURNS', 'VERSION_CONFLICT', 'UTR_ALREADY_USED', 'OVERPAYMENT', 'PII_PURGED', 'LOAN_REOPEN_BLOCKED', 'CHARGES_TOO_HIGH']) {
        expect(ApiException(409, code).message, isNot(startsWith('Something went wrong')), reason: code);
      }
    });
  });

  group('ApiClient (extended)', () {
    test('PUT with a JSON body and custom headers; GET adds query strings', () async {
      final (api, seen) = _client((_) => _json({'ok': true}));
      await api.put('/x', body: {'a': 1}, headers: {'X-Test': '1'});
      await api.get('/y', query: {'q': 'a b'});
      expect([seen[0].method, seen[0].body, seen[0].headers['X-Test'], seen[0].headers['Content-Type']], ['PUT', {'a': 1}, '1', 'application/json']);
      expect(seen[1].uri.toString(), 'http://server.test/y?q=a+b');
    });
  });

  group('CatalogApiRepository', () {
    test('products: list, create (idempotent), update with the version', () async {
      final product = {
        'productId': 'lp_1', 'title': 'Salary Advance', 'description': '', 'status': 'live', 'minAmountPaise': 1000000, 'maxAmountPaise': 20000000,
        'amountStepPaise': 500000, 'tiers': [{'tenureMonths': 6, 'flatRateBps': 3000}], 'frequencies': ['monthly'], 'chargeCodes': ['platform_charge'],
        'assetDocThresholdPaise': null, 'version': 2,
      };
      final (api, seen) = _client((req) => req.method == 'GET' ? _json({'products': [product]}) : _json(product, req.method == 'POST' ? 201 : 200));
      final repo = CatalogApiRepository(api);
      final list = await repo.products();
      expect(list.single.tiers.single.flatRateBps, 3000);

      const draft = ProductDraft(
        title: 'Salary Advance', description: '', status: 'live', minAmountPaise: 1000000, maxAmountPaise: 20000000, amountStepPaise: 500000,
        tiers: [TierRate(tenureMonths: 6, flatRateBps: 3000)], frequencies: ['monthly'], chargeCodes: ['platform_charge'],
      );
      await repo.createProduct(draft);
      await repo.updateProduct('lp_1', draft, expectedVersion: 2);
      expect(seen[1].method, 'POST');
      expect(seen[1].headers['Idempotency-Key'], isNotNull);
      expect(seen[1].body!.containsKey('expectedVersion'), isFalse);
      expect(seen[1].body!['minAmountPaise'], 1000000);
      expect([seen[2].method, seen[2].uri.path, seen[2].body!['expectedVersion']], ['PUT', '/api/admin/loan-products/lp_1', 2]);
    });

    test('charges: list, create without a version, update with one', () async {
      final charge = {'code': 'platform_charge', 'label': 'Platform charge', 'type': 'fixed', 'value': 50000, 'active': true, 'version': 1};
      final (api, seen) = _client((req) => req.method == 'GET' ? _json({'charges': [charge]}) : _json(charge));
      final repo = CatalogApiRepository(api);
      expect((await repo.charges()).single.value, 50000);
      await repo.saveCharge('promo_fee', label: 'Promo fee', type: 'percent', value: 150, active: true);
      await repo.saveCharge('platform_charge', label: 'Platform charge', type: 'fixed', value: 60000, active: true, expectedVersion: 1);
      expect(seen[1].uri.path, '/api/admin/loan-charges/promo_fee');
      expect(seen[1].body, {'label': 'Promo fee', 'type': 'percent', 'value': 150, 'active': true});
      expect(seen[2].body!['expectedVersion'], 1);
    });
  });
}
