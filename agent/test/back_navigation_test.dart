import 'package:agent/core/router/back_navigation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test('every page backs up to its parent; home and setup pages leave the app', () {
    for (final exit in ['/dashboard', '/login', '/lock', '/splash']) {
      expect(agentBackTarget(exit), isNull, reason: exit);
    }
    expect(agentBackTarget('/loans/L1/visit'), '/loans/L1');
    expect(agentBackTarget('/loans/L1/collect'), '/loans/L1');
    expect(agentBackTarget('/loans/L1'), '/loans');
    expect(agentBackTarget('/loans'), '/dashboard');
    expect(agentBackTarget('/collections'), '/dashboard');
    expect(agentBackTarget('/profile'), '/dashboard');
    expect(agentBackTarget('/follow-ups'), '/dashboard');
    expect(agentBackTarget('/performance'), '/dashboard');
    expect(agentBackTarget('/collect'), '/dashboard');
  });

  group('Android back', () {
    late List<String> exits;
    late GoRouter router;

    Widget page(String name) => Scaffold(
          body: Builder(
            builder: (context) => Column(children: [
              Text(name),
              TextButton(
                onPressed: () => showDialog<void>(context: context, builder: (_) => const AlertDialog(content: Text('dialog'))),
                child: const Text('open dialog'),
              ),
            ]),
          ),
        );

    Future<void> back(WidgetTester tester) async {
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
    }

    setUp(() {
      exits = [];
      router = GoRouter(initialLocation: '/dashboard', routes: [
        GoRoute(path: '/dashboard', builder: (_, _) => page('home')),
        GoRoute(path: '/loans', builder: (_, _) => page('loans')),
        GoRoute(path: '/loans/:id', builder: (_, s) => page('loan ${s.pathParameters['id']}')),
      ]);
    });

    Future<void> pumpApp(WidgetTester tester) async {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'SystemNavigator.pop') exits.add(call.method);
        return null;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
      addTearDown(router.dispose);
      await tester.pumpWidget(MaterialApp.router(routerConfig: backAwareRouterConfig(router, agentBackTarget)));
      // As after a push-notification tap: the loan page is opened with go, alone on the stack.
      router.go('/loans/L1');
      await tester.pumpAndSettle();
    }

    testWidgets('on a page opened with go walks up to home instead of leaving, then leaves from home', (tester) async {
      await pumpApp(tester);
      expect(find.text('loan L1'), findsOneWidget);

      await back(tester);
      expect(find.text('loans'), findsOneWidget);
      await back(tester);
      expect(find.text('home'), findsOneWidget);
      expect(exits, isEmpty);

      await back(tester);
      expect(exits, ['SystemNavigator.pop']);
    });

    testWidgets('closes an open dialog first and stays on the page', (tester) async {
      await pumpApp(tester);
      await tester.tap(find.text('open dialog'));
      await tester.pumpAndSettle();

      await back(tester);
      expect(find.text('dialog'), findsNothing);
      expect(find.text('loan L1'), findsOneWidget);
      expect(exits, isEmpty);
    });
  });
}
