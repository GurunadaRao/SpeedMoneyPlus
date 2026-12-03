import 'package:customer/features/home/presentation/providers/home_state.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('server banners map to carousel items with absolute picture URLs and app routes', () {
    final items = ApiHomeRepository.bannersFromJson({
      'banners': [
        {'bannerId': 'bnr_1', 'title': 'Festive offer', 'subtitle': 'Low rates', 'badgeText': 'NEW', 'ctaLabel': 'Apply now', 'ctaRoute': 'products', 'imageUrl': '/api/banners/bnr_1/image?v=2'},
        {'bannerId': 'bnr_2', 'title': 'No button', 'ctaLabel': '', 'ctaRoute': null, 'imageUrl': null},
        {'bannerId': 'bnr_3', 'title': 'Odd route', 'ctaLabel': 'Go', 'ctaRoute': 'https://evil.example', 'imageUrl': '/x'},
        {'bannerId': 'bnr_4'}, // no title: skipped
        'garbage',
      ],
    }, 'http://127.0.0.1:8860');

    expect(items.map((b) => b.id), ['bnr_1', 'bnr_2', 'bnr_3']);
    expect(items[0].imageUrl, 'http://127.0.0.1:8860/api/banners/bnr_1/image?v=2');
    expect(items[0].actionRoute, '/products');
    expect(items[0].actionLabel, 'Apply now');
    expect(items[0].badgeText, 'NEW');
    expect(items[1].actionRoute, isEmpty);
    expect(items[1].imageUrl, isNull);
    // an unknown destination never becomes a link
    expect(items[2].actionRoute, isEmpty);
    expect(items[2].actionLabel, isEmpty);
  });

  test('an empty or malformed reply gives no banners (the home screen keeps its default)', () {
    expect(ApiHomeRepository.bannersFromJson({}, 'http://x'), isEmpty);
    expect(ApiHomeRepository.bannersFromJson({'banners': 'nope'}, 'http://x'), isEmpty);
  });
}
