import 'package:agent/core/shell/agent_shell.dart';
import 'package:agent/core/theme/app_theme.dart';
import 'package:agent/features/auth/presentation/login_screen.dart';
import 'package:agent/features/field/domain/field_models.dart';
import 'package:agent/features/field/presentation/field_providers.dart';
import 'package:agent/features/field/presentation/screens/account_screens.dart';
import 'package:agent/features/field/presentation/screens/collect_screen.dart';
import 'package:agent/features/field/presentation/screens/home_screen.dart';
import 'package:agent/features/field/presentation/screens/loan_screens.dart';
import 'package:agent/features/field/presentation/screens/visit_screen.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'field_test.dart' show FieldFake, fakeOverrides, sampleLoan;

const _sizes = [Size(360, 740), Size(400, 800)];
const _longName = 'Venkata Subrahmanyam Satyanarayana Raghavendra Prasad Kuchimanchi';
const _address = {
  'line1': 'Flat 4B, Sri Lakshmi Narasimha Residency, Opposite Government Junior College',
  'city': 'Visakhapatnam',
  'state': 'Andhra Pradesh',
  'pincode': '530001',
};

/// Pumps [screen] on a phone-sized, 1.3x text-scale surface and asserts nothing overflowed.
void _noOverflow(String name, Widget Function() screen, {FieldFake? Function()? fake, Future<void> Function(WidgetTester)? act}) {
  for (final size in _sizes) {
    testWidgets('$name @${size.width.toInt()}x${size.height.toInt()}', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final f = fake?.call() ?? FieldFake();
      await tester.pumpWidget(ProviderScope(
        overrides: [
          ...fakeOverrides(f),
          agentProfileProvider.overrideWith((ref) async => const AgentProfile(agentId: 'a1', name: _longName, email: 'venkata.subrahmanyam.kuchimanchi@speedmoney-example.in', phone: '+919800000001')),
        ],
        child: MediaQuery(
          data: MediaQueryData(size: size, textScaler: const TextScaler.linear(1.3)),
          child: MaterialApp(theme: AppTheme.light, home: screen()),
        ),
      ));
      await tester.pumpAndSettle();
      if (act != null) await act(tester);
      expect(tester.takeException(), isNull);
    });
  }
}

void main() {
  _noOverflow('login', () => const LoginScreen());
  _noOverflow('home', () => const Scaffold(body: HomeScreen()));
  _noOverflow('collect queues', () => const Scaffold(body: CollectQueueScreen()));
  _noOverflow('customers', () => const Scaffold(body: CustomersScreen()));
  _noOverflow('loan detail (long name + address)', () => const LoanDetailScreen(loanId: 'ln_1'),
      fake: () => FieldFake()..loanValue = sampleLoan(name: _longName, address: _address));
  _noOverflow('follow-ups', () => const Scaffold(body: FollowUpsScreen()));
  _noOverflow('performance', () => const Scaffold(body: PerformanceScreen()));
  _noOverflow('profile', () => const Scaffold(body: ProfileScreen()));
  _noOverflow('handovers', () => const Scaffold(body: HandoversScreen()));
  _noOverflow('drawer (long name)', () => const AgentShell(location: '/dashboard', child: HomeScreen()), act: (t) async {
    await t.tap(find.byTooltip('Open navigation menu'));
    await t.pumpAndSettle();
  });
  _noOverflow('visit (promised)', () => const VisitScreen(loanId: 'ln_1'), act: (t) async {
    await t.tap(find.byType(DropdownButtonFormField<VisitOutcome>));
    await t.pumpAndSettle();
    await t.tap(find.text(VisitOutcome.metPromised.label).last);
    await t.pumpAndSettle();
  });
  _noOverflow('collect (full)', () => const CollectScreen(loanId: 'ln_1'));
  _noOverflow('collect (partial + both)', () => const CollectScreen(loanId: 'ln_1'), act: (t) async {
    await t.tap(find.text('Partial'));
    await t.pumpAndSettle();
    await t.ensureVisible(find.text('Both'));
    await t.pumpAndSettle();
    await t.tap(find.text('Both'));
    await t.pumpAndSettle();
    await t.enterText(find.widgetWithText(TextField, 'Amount paid now (₹)'), '600');
    await t.ensureVisible(find.widgetWithText(TextField, 'Cash part (₹)'));
    await t.enterText(find.widgetWithText(TextField, 'Cash part (₹)'), '200');
    await t.pumpAndSettle();
  });
  _noOverflow('collect (confirm dialog)', () => const CollectScreen(loanId: 'ln_1'), act: (t) async {
    await t.tap(find.text('Record collection'));
    await t.pumpAndSettle();
    expect(find.text('Record this collection?'), findsOneWidget);
  });
  _noOverflow('collect (receipt)', () => const CollectScreen(loanId: 'ln_1'), act: (t) async {
    await t.tap(find.text('Record collection'));
    await t.pumpAndSettle();
    await t.tap(find.text('Record'));
    await t.pumpAndSettle();
    expect(find.text('Collected'), findsOneWidget);
  });
}
