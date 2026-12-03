import 'package:admin/features/banners/data/banners_repository.dart';
import 'package:admin/features/banners/domain/banner_models.dart';
import 'package:admin/features/banners/presentation/banner_editor_screen.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

class _FakeRepo implements BannersRepository {
  final calls = <String>[];

  HomeBanner _b(String id, BannerDraft d) => HomeBanner(
      bannerId: id, title: d.title, subtitle: d.subtitle, badgeText: d.badgeText, ctaLabel: d.ctaLabel, ctaRoute: d.ctaRoute,
      active: d.active, order: d.order, imageUrl: null);

  @override
  Future<List<HomeBanner>> list() async => const [];
  @override
  Future<HomeBanner> create(BannerDraft d) async {
    calls.add('create:${d.title}:active=${d.active}');
    return _b('bnr_1', d);
  }

  @override
  Future<HomeBanner> update(String id, BannerDraft d) async {
    calls.add('update:$id:active=${d.active}:cta=${d.ctaRoute}');
    return _b(id, d);
  }

  @override
  Future<void> delete(String id) async => calls.add('delete:$id');
  @override
  Future<HomeBanner> uploadImage(String id, List<int> bytes, {required String contentType}) async {
    calls.add('image:$id');
    return _b(id, const BannerDraft(title: 't'));
  }

  @override
  String imageUrl(String path) => 'http://test$path';
}

Widget _app(_FakeRepo repo) {
  final router = GoRouter(initialLocation: '/edit', routes: [
    GoRoute(path: '/', builder: (_, _) => const Scaffold(body: Text('list'))),
    GoRoute(path: '/edit', builder: (_, _) => const Scaffold(body: BannerEditorScreen())),
  ]);
  return ProviderScope(
    overrides: [bannersRepositoryProvider.overrideWithValue(repo)],
    child: MaterialApp.router(routerConfig: router),
  );
}

Future<void> _tap(WidgetTester t, String text) async {
  await t.ensureVisible(find.text(text));
  await t.tap(find.text(text));
  await t.pump();
  await t.pump(const Duration(milliseconds: 400));
}

void main() {
  testWidgets('a live banner needs a picture and a title before anything is sent', (t) async {
    final repo = _FakeRepo();
    await t.pumpWidget(_app(repo));
    await _tap(t, 'Publish Banner');
    expect(find.text('Banner title is required'), findsOneWidget);
    expect(find.text('Upload a picture to show this banner'), findsOneWidget);
    expect(repo.calls, isEmpty);
  });

  testWidgets('a button needs both its text and a destination', (t) async {
    final repo = _FakeRepo();
    await t.pumpWidget(_app(repo));
    await t.enterText(find.byType(TextField).at(0), 'Festive offer');
    await t.enterText(find.byType(TextField).at(2), 'Apply now'); // button text, no destination
    await _tap(t, 'Active on Customer Home'); // switch off: no picture needed
    await _tap(t, 'Publish Banner');
    expect(find.text('Choose where the button opens'), findsOneWidget);
    expect(repo.calls, isEmpty);
  });

  testWidgets('a new hidden banner is created hidden, then saved with its text', (t) async {
    final repo = _FakeRepo();
    await t.pumpWidget(_app(repo));
    await t.enterText(find.byType(TextField).at(0), 'Festive offer');
    await _tap(t, 'Active on Customer Home');
    await _tap(t, 'Publish Banner');
    expect(repo.calls, ['create:Festive offer:active=false', 'update:bnr_1:active=false:cta=null']);
    await t.pump(const Duration(seconds: 10)); // let the success toast finish its timer
  });
}
