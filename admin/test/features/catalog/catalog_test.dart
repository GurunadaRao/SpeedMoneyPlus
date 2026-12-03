import 'package:admin/core/network/api_client.dart';
import 'package:admin/features/auth/domain/admin_auth_repository.dart';
import 'package:admin/features/auth/presentation/auth_providers.dart';
import 'package:admin/features/catalog/domain/catalog_models.dart';
import 'package:admin/features/catalog/domain/catalog_repository.dart';
import 'package:admin/features/catalog/domain/product_form.dart';
import 'package:admin/features/catalog/presentation/catalog_providers.dart';
import 'package:admin/features/catalog/presentation/screens/charges_screen.dart';
import 'package:admin/features/catalog/presentation/screens/product_form_screen.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:admin/features/catalog/presentation/screens/products_screen.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/loan_fixtures.dart';
import '../../support/viewport.dart';

ProductFormInput form({
  String title = 'Salary Advance',
  String min = '10000',
  String max = '200000',
  String step = '5000',
  List<({String months, String percent})> tiers = const [(months: '12', percent: '36'), (months: '6', percent: '30')],
  Set<String> frequencies = const {'monthly'},
  String asset = '',
  String chips = '',
}) =>
    ProductFormInput(title: title, description: ' Quick ', status: 'live', min: min, max: max, step: step, tiers: tiers, frequencies: frequencies, chargeCodes: const {'service_charge', 'platform_charge'}, assetThreshold: asset, chips: chips);

class FakeCatalogRepository implements CatalogRepository {
  FakeCatalogRepository({this.failWith});

  ApiException? failWith;
  final saved = <String>[];
  final productList = <LoanProduct>[
    const LoanProduct(
      productId: 'lp_1', title: 'Salary Advance', description: '', status: 'live', minAmountPaise: 1000000, maxAmountPaise: 20000000, amountStepPaise: 500000,
      tiers: [TierRate(tenureMonths: 6, flatRateBps: 3000), TierRate(tenureMonths: 12, flatRateBps: 3600)], frequencies: ['monthly'], chargeCodes: ['platform_charge'], version: 2,
    ),
  ];
  final chargeList = <LoanCharge>[
    const LoanCharge(code: 'platform_charge', label: 'Platform charge', type: 'fixed', value: 50000, active: true, version: 1),
    const LoanCharge(code: 'promo_fee', label: 'Promo fee', type: 'percent', value: 150, active: false, version: 3),
  ];

  @override
  Future<List<LoanProduct>> products() async => productList;

  @override
  Future<LoanProduct> createProduct(ProductDraft draft) async => throw UnimplementedError();

  @override
  Future<LoanProduct> updateProduct(String productId, ProductDraft draft, {required int expectedVersion}) async {
    saved.add('update:$productId:$expectedVersion:${draft.title}:${draft.minAmountPaise}');
    if (failWith != null) throw failWith!;
    return productList.first;
  }

  @override
  Future<List<LoanCharge>> charges() async => chargeList;

  @override
  Future<LoanCharge> saveCharge(String code, {required String label, required String type, required int value, required bool active, int? expectedVersion}) async {
    if (failWith != null) throw failWith!;
    saved.add('$code:$type:$value:$active:$expectedVersion');
    return LoanCharge(code: code, label: label, type: type, value: value, active: active, version: (expectedVersion ?? 0) + 1);
  }
}

Future<void> pump(WidgetTester tester, Widget screen, FakeCatalogRepository repo, AdminProfile me) async {
  applyViewport(tester, const Size(900, 2000));
  await tester.pumpWidget(const SizedBox());
  await tester.pumpWidget(ProviderScope(
    overrides: [catalogRepositoryProvider.overrideWithValue(repo), adminProfileProvider.overrideWith((ref) async => me)],
    child: MaterialApp(home: Scaffold(body: screen)),
  ));
  await tester.pumpAndSettle();
}

void main() {
  group('product form validation (mirrors the server rules)', () {
    test('a valid form becomes a draft in paise and basis points, tiers sorted, charges sorted', () {
      final r = buildProductDraft(form(asset: '50000'));
      expect(r.error, isNull);
      final d = r.draft!;
      expect([d.minAmountPaise, d.maxAmountPaise, d.amountStepPaise, d.assetDocThresholdPaise], [1000000, 20000000, 500000, 5000000]);
      expect(d.tiers.map((t) => [t.tenureMonths, t.flatRateBps]), [[6, 3000], [12, 3600]]);
      expect(d.chargeCodes, ['platform_charge', 'service_charge']);
      expect(d.description, 'Quick');
      expect(d.toJson(expectedVersion: 4)['expectedVersion'], 4);
      expect(d.toJson().containsKey('expectedVersion'), isFalse);
    });

    test('each rule gives a clear message', () {
      String? err(ProductFormInput i) => buildProductDraft(i).error;
      expect(err(form(title: 'x')), contains('title'));
      expect(err(form(min: '')), contains('rupees'));
      expect(err(form(min: '300000')), contains('maximum'));
      expect(err(form(step: '3000')), contains('step'));
      expect(err(form(tiers: const [])), contains('tenure'));
      expect(err(form(tiers: const [(months: '0', percent: '30')])), contains('1 to 60'));
      expect(err(form(tiers: const [(months: '6', percent: '0')])), contains('rate'));
      expect(err(form(tiers: const [(months: '6', percent: '120')])), contains('rate'));
      expect(err(form(tiers: const [(months: '6', percent: '30'), (months: '6', percent: '31')])), contains('only once'));
      expect(err(form(frequencies: const {})), contains('frequency'));
      expect(err(form(asset: 'abc')), contains('threshold'));
      expect(err(form(asset: '999999')), contains('above the maximum'));
    });

    test('a rate with decimals is exact', () {
      final d = buildProductDraft(form(tiers: const [(months: '3', percent: '12.5')])).draft!;
      expect(d.tiers.single.flatRateBps, 1250);
    });

    test('quick-pick amounts: optional, sorted, on a step within min–max, unique, at most 8', () {
      expect(buildProductDraft(form()).draft!.amountChipsPaise, isEmpty);
      final d = buildProductDraft(form(chips: '50000, 10000 25000')).draft!;
      expect(d.amountChipsPaise, [1000000, 2500000, 5000000]);
      expect(d.toJson()['amountChipsPaise'], [1000000, 2500000, 5000000]);
      String? err(String chips) => buildProductDraft(form(chips: chips)).error;
      expect(err('5000'), contains('quick-pick'), reason: 'below min');
      expect(err('250000'), contains('quick-pick'), reason: 'above max');
      expect(err('12000'), contains('quick-pick'), reason: 'off-step');
      expect(err('15000, 15000'), contains('only once'));
      expect(err(List.generate(9, (i) => '${10000 + i * 5000}').join(',')), contains('at most 8'));
    });
  });

  group('products and charges screens', () {
    testWidgets('products: cards show status, max amount and rates; writers can add/edit; search narrows', (tester) async {
      await pump(tester, const ProductsScreen(), FakeCatalogRepository(), adminA);
      expect(find.text('Salary Advance'), findsOneWidget);
      expect(find.text('Up to ₹2,00,000'), findsOneWidget);
      expect(find.textContaining('6m @ 30%'), findsOneWidget);
      expect(find.text('ACTIVE'), findsOneWidget);
      expect(find.text('Add loan product'), findsOneWidget);
      expect(find.text('Edit Product'), findsOneWidget);

      await tester.enterText(find.byType(TextField), 'gold');
      await tester.pumpAndSettle();
      expect(find.text('No Matching Products'), findsOneWidget);
    });

    testWidgets('product form: archive section cards; nothing is sent until the form is valid', (tester) async {
      final repo = FakeCatalogRepository();
      await pump(tester, const ProductFormScreen(), repo, adminA);
      for (final s in ['Basic Information', 'Loan Amounts', 'Tenure Options & Rates', 'Charges']) {
        expect(find.text(s), findsOneWidget);
      }
      await tester.ensureVisible(find.text('Publish'));
      await tester.tap(find.text('Publish'));
      await tester.pumpAndSettle();
      expect(find.byIcon(LucideIcons.circleAlert), findsOneWidget); // the local rule's message, in the error banner
      expect(repo.saved, isEmpty);
    });

    testWidgets('product form: editing sends the version; a conflict is shown and the form stays', (tester) async {
      final repo = FakeCatalogRepository(failWith: ApiException(409, 'VERSION_CONFLICT'));
      await pump(tester, ProductFormScreen(product: repo.productList.first), repo, adminA);
      expect(find.widgetWithText(TextField, 'Salary Advance'), findsOneWidget);
      await tester.ensureVisible(find.text('Save Changes'));
      await tester.tap(find.text('Save Changes'));
      await tester.pumpAndSettle();
      expect(repo.saved.single, 'update:lp_1:2:Salary Advance:1000000'); // ₹10,000 shown, paise sent, version carried
      expect(find.text(ApiException(409, 'VERSION_CONFLICT').message), findsOneWidget);
      expect(find.text('Save Changes'), findsOneWidget);
    });

    testWidgets('products: support can read but not create or edit', (tester) async {
      await pump(tester, const ProductsScreen(), FakeCatalogRepository(), supportAdmin);
      expect(find.text('Salary Advance'), findsOneWidget);
      expect(find.text('Add loan product'), findsNothing);
      expect(find.text('Edit Product'), findsNothing);
    });

    testWidgets('charges: list; an admin can edit and the version is sent', (tester) async {
      final repo = FakeCatalogRepository();
      await pump(tester, const ChargesScreen(), repo, adminA);
      expect(find.textContaining('₹500'), findsOneWidget);
      expect(find.textContaining('1.5% of the amount'), findsOneWidget);
      expect(find.text('Off'), findsOneWidget);

      await tester.tap(find.text('Platform charge'));
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextField, 'Amount (₹)'), '600');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(repo.saved, ['platform_charge:fixed:60000:true:1']);
    });

    testWidgets('charges: a new charge is created without a version; a bad code is refused locally', (tester) async {
      final repo = FakeCatalogRepository();
      await pump(tester, const ChargesScreen(), repo, adminA);
      await tester.tap(find.text('New charge'));
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextField, 'Code (e.g. platform_charge)'), 'Bad Code!');
      await tester.enterText(find.widgetWithText(TextField, 'Name shown to customers'), 'GST on fees');
      await tester.enterText(find.widgetWithText(TextField, 'Amount (₹)'), '10');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Code: lowercase'), findsOneWidget);
      expect(repo.saved, isEmpty);

      await tester.enterText(find.widgetWithText(TextField, 'Code (e.g. platform_charge)'), 'gst_on_fees');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(repo.saved, ['gst_on_fees:fixed:1000:true:null']);
    });

    testWidgets("charges: the server's refusal is shown and nothing is lost", (tester) async {
      final repo = FakeCatalogRepository(failWith: ApiException(422, 'CHARGES_TOO_HIGH'));
      await pump(tester, const ChargesScreen(), repo, adminA);
      await tester.tap(find.text('Platform charge'));
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextField, 'Amount (₹)'), '9500');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(find.textContaining('too little of the loan'), findsOneWidget);
      expect(find.text('Edit charge'), findsOneWidget, reason: 'the dialog stays open so the admin can fix it');
    });

    testWidgets('charges: support cannot edit', (tester) async {
      await pump(tester, const ChargesScreen(), FakeCatalogRepository(), supportAdmin);
      expect(find.text('New charge'), findsNothing);
      await tester.tap(find.text('Platform charge'));
      await tester.pumpAndSettle();
      expect(find.text('Edit charge'), findsNothing);
    });
  });

  group('no overflow on phones and tablets', () {
    overflowSweep('products, form and charges', (t) async {
      for (final screen in <Widget>[const ProductsScreen(), const ProductFormScreen(), const ChargesScreen()]) {
        await pump(t, screen, FakeCatalogRepository(), adminA);
      }
    });
  });
}
