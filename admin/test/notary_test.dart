import 'dart:convert';

import 'package:admin/core/network/api_client.dart';
import 'package:admin/features/auth/domain/admin_auth_repository.dart';
import 'package:admin/features/auth/presentation/auth_providers.dart';
import 'package:admin/features/customers/data/customers_repository.dart';
import 'package:admin/features/customers/domain/customer_models.dart';
import 'package:admin/features/customers/presentation/customers_screen.dart';
import 'package:admin/features/notary/data/notary_repository.dart';
import 'package:admin/features/notary/domain/notary_models.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'support/viewport.dart';

const _customer = {'uid': 'u_123456', 'name': 'Priya Sharma', 'phoneMasked': 'XXXXXX4321', 'emailMasked': 'p***@x.in', 'accountStatus': 'active'};

class _Customers implements CustomersRepository {
  @override
  Future<CustomerDossier> dossier(String uid) async => CustomerDossier.fromJson({
        'customer': _customer,
        'profile': {},
        'loans': [],
        'totals': {'loans': 0, 'open': 0, 'outstandingPaise': 0, 'paidPaise': 0},
      });
  @override
  dynamic noSuchMethod(Invocation i) => throw UnimplementedError();
}

NotaryDocument _doc(int i, {String? title, String mime = 'application/pdf', String? note}) => NotaryDocument(
      docId: 'doc_$i',
      uid: 'u_123456',
      title: title ?? 'Affidavit number $i',
      category: NotaryCategory.affidavit,
      mime: mime,
      sizeBytes: 2048 * i,
      note: note,
      createdAt: DateTime(2026, 3, i),
    );

class _FakeNotary implements NotaryRepository {
  _FakeNotary(this.docs);
  List<NotaryDocument> docs;
  final calls = <String>[];
  Object? uploadError;
  Object? urlError;

  @override
  Future<List<NotaryDocument>> list(String uid) async {
    calls.add('list');
    return List.of(docs);
  }

  @override
  Future<NotaryDocument> upload(String uid, {required NotaryFile file, required String title, required NotaryCategory category, String? note}) async {
    calls.add('upload:${file.name}:${file.size}:$title:${category.code}:${note ?? ''}');
    if (uploadError != null) throw uploadError!;
    return _doc(9, title: title);
  }

  @override
  Future<Uri> viewUrl(String docId) async {
    calls.add('url:$docId');
    if (urlError != null) throw urlError!;
    return Uri.parse('https://files.example/$docId');
  }

  @override
  Future<void> remove(String docId, {required String reason}) async {
    calls.add('remove:$docId:$reason');
    docs = docs.where((d) => d.docId != docId).toList();
  }
}

Future<void> _pump(WidgetTester t, _FakeNotary repo, {String role = 'admin', NotaryFile? picked, List<Uri>? launched}) async {
  applyViewport(t, const Size(1000, 2400));
  await t.pumpWidget(ProviderScope(
    overrides: [
      customersRepositoryProvider.overrideWithValue(_Customers()),
      notaryRepositoryProvider.overrideWithValue(repo),
      notaryFilePickerProvider.overrideWithValue(() async => picked),
      externalLinkLauncherProvider.overrideWithValue((u) async {
        launched?.add(u);
        return true;
      }),
      adminProfileProvider.overrideWith((ref) async => AdminProfile(adminId: 'a', email: 'a@x.in', name: 'Asha', role: role)),
    ],
    child: const MaterialApp(home: Scaffold(body: CustomerDossierScreen(uid: 'u_123456'))),
  ));
  await t.pumpAndSettle();
}

final _dialog = find.byType(AlertDialog);
Finder _inDialog(Finder f) => find.descendant(of: _dialog, matching: f);
NotaryFile _pdf([int size = 1500, String name = 'deed.pdf']) => NotaryFile(name: name, bytes: List.filled(size, 1));

Future<void> _openUpload(WidgetTester t, {String? title}) async {
  await t.tap(find.text('Upload'));
  await t.pumpAndSettle();
  await t.tap(_inDialog(find.textContaining('Choose file')));
  await t.pumpAndSettle();
  if (title != null) await t.enterText(_inDialog(find.widgetWithText(TextField, 'Title')), title);
}

Future<void> _submit(WidgetTester t) async {
  await t.tap(_inDialog(find.widgetWithText(FilledButton, 'Upload')));
  await t.pumpAndSettle();
}

void main() {
  group('visibility', () {
    for (final role in ['underwriter', 'support']) {
      testWidgets('hidden for $role', (t) async {
        await _pump(t, _FakeNotary([_doc(1)]), role: role);
        expect(find.text('Notary documents'), findsNothing);
      });
    }
    for (final role in ['admin', 'super_admin']) {
      testWidgets('shown for $role', (t) async {
        await _pump(t, _FakeNotary([_doc(1)]), role: role);
        expect(find.text('Notary documents'), findsOneWidget);
        expect(find.text('Affidavit number 1'), findsOneWidget);
      });
    }
  });

  testWidgets('rows show title, category, size, date, note; long titles ellipsize', (t) async {
    await _pump(t, _FakeNotary([_doc(1, note: 'Signed in Pune'), _doc(2, title: 'T' * 100, mime: 'image/png')]));
    expect(find.text('Affidavit'), findsNWidgets(2));
    expect(find.textContaining('2 KB'), findsOneWidget);
    expect(find.textContaining('1 Mar 2026'), findsOneWidget);
    expect(find.text('Signed in Pune'), findsOneWidget);
    expect(find.text('T' * 100), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('empty state', (t) async {
    await _pump(t, _FakeNotary([]));
    expect(find.text('No notary documents yet'), findsOneWidget);
  });

  testWidgets('upload happy path sends typed values, refreshes and toasts', (t) async {
    final repo = _FakeNotary([]);
    await _pump(t, repo, picked: _pdf());
    await _openUpload(t, title: '  Sale deed  ');
    await t.enterText(_inDialog(find.widgetWithText(TextField, 'Note (optional)')), 'Original held');
    await _submit(t);
    expect(repo.calls, contains('upload:deed.pdf:1500:  Sale deed  :affidavit:Original held'));
    expect(repo.calls.where((c) => c == 'list').length, 2);
    expect(_dialog, findsNothing);
    expect(find.text('Uploaded'), findsOneWidget);
    await t.pump(const Duration(seconds: 6));
  });

  group('local validation blocks without a request', () {
    Future<void> expectBlocked(WidgetTester t, NotaryFile file, String title, String message) async {
      final repo = _FakeNotary([]);
      await _pump(t, repo, picked: file);
      await _openUpload(t, title: title);
      await _submit(t);
      expect(repo.calls.where((c) => c.startsWith('upload')), isEmpty);
      expect(find.text(message), findsOneWidget);
      expect(_dialog, findsOneWidget);
    }

    testWidgets('too large', (t) => expectBlocked(t, _pdf(notaryMaxBytes + 1), 'Sale deed', 'That file is larger than 5 MB.'));
    testWidgets('wrong type', (t) => expectBlocked(t, _pdf(10, 'notes.txt'), 'Sale deed', 'Only PDF, JPG or PNG files are allowed.'));
    testWidgets('short title', (t) => expectBlocked(t, _pdf(), 'ab', 'The title must be 3 to 100 characters.'));
  });

  testWidgets('server error is shown and the dialog stays open', (t) async {
    final repo = _FakeNotary([])..uploadError = ApiException(422, 'FILE_NOT_UPLOADED');
    await _pump(t, repo, picked: _pdf());
    await _openUpload(t, title: 'Sale deed');
    await _submit(t);
    expect(find.text('The file did not upload. Please try again.'), findsOneWidget);
    expect(_dialog, findsOneWidget);
    expect(repo.calls.where((c) => c == 'list').length, 1);
  });

  testWidgets('View on a PDF requests the link and launches it', (t) async {
    final launched = <Uri>[];
    final repo = _FakeNotary([_doc(1)]);
    await _pump(t, repo, launched: launched);
    await t.tap(find.text('View'));
    await t.pumpAndSettle();
    expect(launched, [Uri.parse('https://files.example/doc_1')]);
    expect(find.byType(InteractiveViewer), findsNothing);
  });

  testWidgets('View on a picture opens it inside the app, not externally', (t) async {
    final launched = <Uri>[];
    final repo = _FakeNotary([_doc(1, title: 'Stamp page', mime: 'image/jpeg')]);
    await _pump(t, repo, launched: launched);
    await t.tap(find.text('View'));
    await t.pump();
    await t.pump();
    expect(repo.calls, contains('url:doc_1'));
    expect(launched, isEmpty);
    expect(find.byType(InteractiveViewer), findsOneWidget);
    expect(find.descendant(of: find.byType(Dialog), matching: find.text('Stamp page')), findsOneWidget);
    await t.tap(find.byTooltip('Close'));
    await t.pumpAndSettle();
    expect(find.byType(InteractiveViewer), findsNothing);
    expect(find.text('Stamp page'), findsOneWidget, reason: 'back on the dossier');
  });

  testWidgets('View failure shows an error toast', (t) async {
    final repo = _FakeNotary([_doc(1)])..urlError = ApiException(404, 'NOT_FOUND');
    await _pump(t, repo);
    await t.tap(find.text('View'));
    await t.pumpAndSettle();
    expect(find.text('That record was not found.'), findsOneWidget);
    await t.pump(const Duration(seconds: 6));
  });

  testWidgets('Remove needs a reason, then refreshes', (t) async {
    final repo = _FakeNotary([_doc(1)]);
    await _pump(t, repo);
    await t.tap(find.text('Remove'));
    await t.pumpAndSettle();
    await t.tap(_inDialog(find.widgetWithText(FilledButton, 'Remove')));
    await t.pumpAndSettle();
    expect(repo.calls.where((c) => c.startsWith('remove')), isEmpty);
    await t.enterText(_inDialog(find.byType(TextField)), 'Uploaded to wrong customer');
    await t.tap(_inDialog(find.widgetWithText(FilledButton, 'Remove')));
    await t.pumpAndSettle();
    expect(repo.calls, contains('remove:doc_1:Uploaded to wrong customer'));
    expect(find.text('No notary documents yet'), findsOneWidget);
    await t.pump(const Duration(seconds: 6));
  });

  group('NotaryApiRepository', () {
    test('sends exact paths and bodies; PUT uses only the signed headers', () async {
      final seen = <String>[];
      final putHeaders = <Map<String, String>>[];
      final putBodies = <List<int>>[];
      final api = ApiClient(
        baseUrl: 'http://x',
        tokenProvider: () async => 't',
        client: MockClient((r) async {
          seen.add('${r.method} ${r.url.path} ${r.body}');
          if (r.url.path.endsWith('/sign')) {
            return http.Response(
                jsonEncode({
                  'docId': 'nd_1',
                  'fileRef': 'ref_1',
                  'upload': {'url': 'https://up.example/put?sig=1', 'method': 'PUT', 'headers': {'Content-Type': 'application/pdf'}},
                }),
                201);
          }
          if (r.url.path.endsWith('/url')) return http.Response(jsonEncode({'url': 'https://v.example/f', 'expiresInSec': 60}), 200);
          if (r.method == 'GET') return http.Response(jsonEncode({'documents': [_docJson]}), 200);
          return http.Response(jsonEncode(_docJson), 201);
        }),
      );
      final put = MockClient((r) async {
        seen.add('${r.method} ${r.url}');
        putHeaders.add(r.headers);
        putBodies.add(r.bodyBytes);
        return http.Response('', 200);
      });
      final repo = NotaryApiRepository(api, put);
      expect((await repo.list('u1')).single.title, 'Sale deed');
      await repo.upload('u1', file: _pdf(3), title: ' Sale deed ', category: NotaryCategory.powerOfAttorney, note: ' n ');
      expect(await repo.viewUrl('nd_1'), Uri.parse('https://v.example/f'));
      await repo.remove('nd_1', reason: 'Wrong customer');
      expect(seen, [
        'GET /api/admin/customers/u1/notary ',
        'POST /api/admin/customers/u1/notary/sign {"mime":"application/pdf","sizeBytes":3}',
        'PUT https://up.example/put?sig=1',
        'POST /api/admin/customers/u1/notary {"docId":"nd_1","fileRef":"ref_1","title":"Sale deed","category":"power_of_attorney","note":"n"}',
        'GET /api/admin/notary/nd_1/url ',
        'POST /api/admin/notary/nd_1/remove {"reason":"Wrong customer"}',
      ]);
      expect(putHeaders.single.containsKey('Authorization'), isFalse);
      expect(putHeaders.single['content-type'], startsWith('application/pdf'));
      expect(putBodies.single, [1, 1, 1]);
    });

    test('PUT non-2xx throws FILE_NOT_UPLOADED and never creates the document', () async {
      final seen = <String>[];
      final api = ApiClient(
        baseUrl: 'http://x',
        tokenProvider: () async => 't',
        client: MockClient((r) async {
          seen.add(r.url.path);
          return http.Response(jsonEncode({'docId': 'd', 'fileRef': 'r', 'upload': {'url': 'https://up.example/p', 'headers': {}}}), 201);
        }),
      );
      final repo = NotaryApiRepository(api, MockClient((_) async => http.Response('no', 403)));
      await expectLater(
        repo.upload('u1', file: _pdf(), title: 'Sale deed', category: NotaryCategory.other),
        throwsA(isA<ApiException>().having((e) => e.code, 'code', 'FILE_NOT_UPLOADED')),
      );
      expect(seen, ['/api/admin/customers/u1/notary/sign']);
    });
  });

  for (final s in sweepSizes) {
    testWidgets('overflow: dossier with 6 notary documents @${s.width.toInt()}x${s.height.toInt()} x1.3', (t) async {
      sweepSize = s;
      addTearDown(() => sweepSize = null);
      await _pump(t, _FakeNotary([for (var i = 1; i <= 6; i++) _doc(i, title: 'Very long notarised agreement title number $i ' * 3, note: 'A fairly long note about this document ' * 4)]));
      await t.scrollUntilVisible(find.text('Upload'), 300, scrollable: find.byType(Scrollable).first);
      await t.tap(find.text('Upload'));
      await t.pumpAndSettle();
      expect(_dialog, findsOneWidget);
      expect(t.takeException(), isNull);
    });
  }
}

const _docJson = {'docId': 'nd_1', 'uid': 'u1', 'title': 'Sale deed', 'category': 'agreement', 'note': null, 'mime': 'application/pdf', 'sizeBytes': 3, 'uploadedBy': 'a', 'createdAt': '2026-03-01T00:00:00Z'};
