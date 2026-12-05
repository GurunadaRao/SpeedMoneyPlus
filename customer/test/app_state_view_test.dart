import 'package:customer/core/widgets/app_state_view.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('AppStateView renders PNG with gaplessPlayback, ExcludeFocus, and no InkWell', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: AppStateView(
            kind: AppStateKind.emptyInbox,
            title: 'Inbox is empty',
            message: 'All caught up.',
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('Inbox is empty'), findsOneWidget);
    expect(find.text('All caught up.'), findsOneWidget);
    expect(find.byType(InkWell), findsNothing);

    final excludeFocusFinder = find.ancestor(
      of: find.byType(Image),
      matching: find.byType(ExcludeFocus),
    );
    expect(excludeFocusFinder, findsOneWidget);

    final image = tester.widget<Image>(find.byType(Image));
    expect(image.gaplessPlayback, isTrue);
    expect(image.filterQuality, FilterQuality.medium);
    expect(
      image.image,
      isA<ResizeImage>().having(
        (r) => (r.imageProvider as AssetImage).assetName,
        'assetName',
        'assets/images/states/state_empty_inbox.png',
      ),
    );
  });

  testWidgets('AppStateView errorBuilder falls back to Icon without throwing', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: AppStateView(
            kind: AppStateKind.offline,
            title: 'You are offline',
            compact: true,
          ),
        ),
      ),
    );
    await tester.pump();

    final image = tester.widget<Image>(find.byType(Image));
    final fallback = image.errorBuilder!(
      tester.element(find.byType(Image)),
      Exception('missing asset'),
      null,
    );
    expect(fallback, isA<Container>());
  });
}
