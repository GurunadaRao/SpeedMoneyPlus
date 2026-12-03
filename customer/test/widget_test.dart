import 'package:customer/core/config/app_config.dart';
import 'package:customer/core/state/app_state.dart';
import 'package:customer/core/theme/app_theme.dart';
import 'package:customer/features/home/presentation/providers/home_state.dart';
import 'package:customer/features/home/presentation/screens/customer_dashboard_screen.dart';
import 'package:customer/features/profile/data/profile_repository.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _FakeUser implements User {
  @override
  String get uid => 'u1';
  @override
  dynamic noSuchMethod(Invocation i) => null;
}

class _FakeHomeRepository implements HomeRepository {
  @override
  Future<HomeDashboardState> fetchDashboard({required String? uid}) async {
    return const HomeDashboardState(
      isLoading: false,
      unreadNotifications: 2,
      products: [
        LoanProductSummary(
          id: 'personal-loan',
          title: 'Personal Loan',
          subtitle: 'Quick unsecured credit',
          maxAmount: 500000,
          minInterestRate: 11.5,
          maxTenureMonths: 36,
          category: 'personal',
        ),
      ],
      banners: [
        HomeBannerItem(
          id: 'welcome',
          title: 'Instant Financial Freedom',
          subtitle: 'Paperless KYC',
          actionLabel: 'Explore Loans',
          actionRoute: '/loans',
        ),
      ],
    );
  }
}

void main() {
  test('Customer AppConfig and AppTheme defaults are valid', () {
    expect(AppConfig.appRole, 'customer');
    expect(AppConfig.currencySymbol, '₹');
    expect(AppTheme.light.useMaterial3, isTrue);
  });

  testWidgets('CustomerDashboardScreen renders header, carousel, and products',
      (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authStateProvider.overrideWith((ref) => Stream<User?>.value(_FakeUser())),
          profileProvider.overrideWith((ref) async => const ProfileSummary(firstName: 'Test', lastName: 'Customer', locked: true)),
          homeRepositoryProvider.overrideWithValue(_FakeHomeRepository()),
        ],
        child: MaterialApp(
          theme: AppTheme.light,
          home: const Scaffold(body: CustomerDashboardScreen()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Test Customer'), findsOneWidget);
    expect(find.text('Loan Products'), findsOneWidget);
    expect(find.text('Personal Loan'), findsWidgets);
    expect(find.text('POWERED BY'), findsOneWidget);
    expect(find.text('SpeedMoney Plus', findRichText: true), findsOneWidget);
  });
}
