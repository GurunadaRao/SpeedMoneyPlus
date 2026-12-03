import 'package:customer/features/home/presentation/screens/customer_dashboard_screen.dart';
import 'package:customer/features/home/presentation/widgets/dashboard_header.dart';
import 'package:customer/features/profile/data/profile_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test('greeting follows the time of day', () {
    expect(DashboardHeader.greeting(DateTime(2026, 1, 1, 9)), 'Good morning,');
    expect(DashboardHeader.greeting(DateTime(2026, 1, 1, 14)), 'Good afternoon,');
    expect(DashboardHeader.greeting(DateTime(2026, 1, 1, 20)), 'Good evening,');
  });

  // The greeting name comes from GET /api/profile only; home data (products, open loan) from the loan API.
  testWidgets('dashboard shows the customer name from the server profile', (tester) async {
    tester.view.physicalSize = const Size(800, 1600); // tall enough that the footer sliver is built
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        profileProvider.overrideWith(
          (ref) async => const ProfileSummary(firstName: 'Asha', lastName: 'Rao', phone: '+916300614592', locked: true),
        ),
      ],
      child: const MaterialApp(home: Scaffold(body: CustomerDashboardScreen())),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Asha Rao'), findsOneWidget);
    expect(find.text('Instant Financial Freedom'), findsOneWidget);
    expect(find.text('Loan Products'), findsOneWidget);
    expect(find.text('No loan products available at this time'), findsOneWidget);
    expect(find.text('POWERED BY'), findsOneWidget);
  });

  testWidgets('header falls back to "Applicant" when the profile has no name', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: DashboardHeader())));
    expect(find.text('Applicant'), findsOneWidget);
  });
}
