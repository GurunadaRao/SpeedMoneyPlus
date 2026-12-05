import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/config/app_config.dart';
import '../../../../core/network/api_client.dart';
import '../../../../core/state/app_state.dart';
import '../../../loans/domain/loan_journey.dart';
import '../../../loans/domain/loan_models.dart';
import '../../../loans/domain/loan_repository.dart';
import '../../../loans/presentation/loan_providers.dart';
import '../../../profile/data/profile_repository.dart';

/// Summary of a loan product displayed on the customer home dashboard.
/// Character art for product cards/slides, picked by position.
// ponytail: products carry no image yet; switch to a product imageUrl once admin uploads exist.
const productArtAssets = [
  'assets/images/illustrations/product_art_1.png',
  'assets/images/illustrations/product_art_2.png',
  'assets/images/illustrations/product_art_3.png',
  'assets/images/illustrations/product_art_4.png',
];

class LoanProductSummary {
  const LoanProductSummary({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.maxAmount,
    required this.minInterestRate,
    required this.maxTenureMonths,
    required this.category,
  });

  final String id;
  final String title;
  final String subtitle;
  final double maxAmount;
  final double minInterestRate;
  final int maxTenureMonths;
  final String category;
}

/// Summary of an active loan application or disbursed loan.
class ActiveLoanSummary {
  const ActiveLoanSummary({
    required this.id,
    required this.productTitle,
    required this.statusLabel,
    required this.stageNote,
    required this.amount,
  });

  final String id;
  final String productTitle;
  final String statusLabel;
  final String stageNote;
  final double amount;
}

/// Promotional or informational banner for the home carousel.
class HomeBannerItem {
  const HomeBannerItem({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.actionLabel,
    required this.actionRoute,
    this.imageUrl,
    this.badgeText = '',
  });

  final String id;
  final String title;
  final String subtitle;
  final String actionLabel;

  /// App route the banner opens; empty = the banner has no button.
  final String actionRoute;

  /// Absolute URL of the admin-uploaded picture (null for the built-in banner).
  final String? imageUrl;
  final String badgeText;
}

/// Immutable state for the customer home dashboard.
class HomeDashboardState {
  const HomeDashboardState({
    this.isLoading = false,
    this.displayName = 'Applicant',
    this.unreadNotifications = 0,
    this.activeLoan,
    this.products = const [],
    this.banners = const [],
  });

  final bool isLoading;
  final String displayName;
  final int unreadNotifications;
  final ActiveLoanSummary? activeLoan;
  final List<LoanProductSummary> products;
  final List<HomeBannerItem> banners;

  HomeDashboardState copyWith({
    bool? isLoading,
    String? displayName,
    int? unreadNotifications,
    ActiveLoanSummary? activeLoan,
    bool clearActiveLoan = false,
    List<LoanProductSummary>? products,
    List<HomeBannerItem>? banners,
  }) {
    return HomeDashboardState(
      isLoading: isLoading ?? this.isLoading,
      displayName: displayName ?? this.displayName,
      unreadNotifications: unreadNotifications ?? this.unreadNotifications,
      activeLoan: clearActiveLoan ? null : (activeLoan ?? this.activeLoan),
      products: products ?? this.products,
      banners: banners ?? this.banners,
    );
  }
}

/// Abstraction for loading home dashboard data (DIP).
abstract interface class HomeRepository {
  Future<HomeDashboardState> fetchDashboard({required String? uid});
}

const _defaultBanners = <HomeBannerItem>[
  HomeBannerItem(
    id: 'welcome-banner',
    title: 'Instant Financial Freedom',
    subtitle: 'Zero hidden charges • Paperless KYC & fast disbursal',
    actionLabel: 'Explore Loans',
    actionRoute: '/products',
  ),
];

/// Home data from the loan API: the live products and the customer's open loan. The greeting name comes from the
/// profile (see [HomeDashboardNotifier]), not from here.
class ApiHomeRepository implements HomeRepository {
  ApiHomeRepository(this._loans, [this._api]);

  final LoanRepository _loans;
  final ApiClient? _api;

  /// Admin banner destinations (server `CTA_ROUTES`) → this app's routes.
  static const _bannerRoutes = {
    'products': '/products',
    'loans': '/loans',
    'repayments': '/repayments',
    'profile': '/profile',
  };

  /// Published banners from `/api/banners`. Marketing content must never break the home screen: any failure → none.
  Future<List<HomeBannerItem>> _banners() async {
    final api = _api;
    if (api == null) return const [];
    try {
      return bannersFromJson(await api.get('/api/banners'), AppConfig.backendOrigin);
    } catch (_) {
      return const [];
    }
  }

  /// Maps the `/api/banners` reply. Unknown destinations become "no button"; picture paths become absolute URLs.
  static List<HomeBannerItem> bannersFromJson(Map<String, dynamic> res, String origin) => [
        for (final raw in (res['banners'] is List ? res['banners'] as List : const []))
          if (raw is Map && raw['title'] is String)
            HomeBannerItem(
              id: raw['bannerId'] as String? ?? '',
              title: raw['title'] as String,
              subtitle: raw['subtitle'] as String? ?? '',
              badgeText: raw['badgeText'] as String? ?? '',
              actionLabel: _bannerRoutes.containsKey(raw['ctaRoute']) ? raw['ctaLabel'] as String? ?? '' : '',
              actionRoute: _bannerRoutes[raw['ctaRoute']] ?? '',
              imageUrl: raw['imageUrl'] is String ? '$origin${raw['imageUrl']}' : null,
            ),
      ];

  @override
  Future<HomeDashboardState> fetchDashboard({required String? uid}) async {
    final (products, loans, banners) = await (_loans.products(), _loans.myLoans(), _banners()).wait;
    final open = loans.where((l) => l.status.isOpen).firstOrNull;
    return HomeDashboardState(
      products: [for (final p in products.take(4)) _summary(p)],
      activeLoan: open == null
          ? null
          : ActiveLoanSummary(
              id: open.loanId,
              productTitle: open.productTitle,
              statusLabel: open.status.label,
              stageNote: nextStepFor(open).title,
              amount: open.principalPaise / 100,
            ),
      banners: banners.isEmpty ? _defaultBanners : banners,
    );
  }

  static LoanProductSummary _summary(LoanProduct p) {
    final rates = p.tiers.map((t) => t.flatRateBps).toList()..sort();
    return LoanProductSummary(
      id: p.productId,
      title: p.title,
      subtitle: p.description,
      maxAmount: p.maxAmountPaise / 100,
      minInterestRate: rates.isEmpty ? 0 : rates.first / 100,
      maxTenureMonths: p.longestTenure,
      category: 'personal',
    );
  }
}

final homeRepositoryProvider = Provider<HomeRepository>(
  (ref) => ApiHomeRepository(ref.watch(loanRepositoryProvider), ref.watch(apiClientProvider)),
);

/// Orchestrates customer home dashboard state.
class HomeDashboardNotifier extends Notifier<HomeDashboardState> {
  @override
  HomeDashboardState build() {
    final user = ref.watch(authStateProvider).asData?.value;
    final profile = ref.watch(profileProvider).asData?.value;
    final profileName = profile == null
        ? ''
        : '${profile.firstName} ${profile.lastName}'.trim();
    final initialName = profileName.isNotEmpty
        ? profileName
        : (user?.displayName?.trim().isNotEmpty == true
            ? user!.displayName!.trim()
            : 'Applicant');

    if (user != null) Future.microtask(() => refresh(uid: user.uid));

    return HomeDashboardState(
      isLoading: false,
      displayName: initialName,
      products: const [],
      banners: _defaultBanners,
    );
  }

  Future<void> refresh({String? uid}) async {
    final targetUid = uid ?? ref.read(authStateProvider).asData?.value?.uid;
    state = state.copyWith(isLoading: true);
    try {
      final next = await ref.read(homeRepositoryProvider).fetchDashboard(uid: targetUid);
      state = next.copyWith(displayName: state.displayName, unreadNotifications: state.unreadNotifications, clearActiveLoan: next.activeLoan == null);
    } on Exception {
      state = state.copyWith(isLoading: false); // ponytail: keeps the last data offline; the loan tabs show the error.
    }
  }

  void clearUnreadNotifications() {
    if (state.unreadNotifications == 0) return;
    state = state.copyWith(unreadNotifications: 0);
  }
}

final homeDashboardProvider =
    NotifierProvider<HomeDashboardNotifier, HomeDashboardState>(
  HomeDashboardNotifier.new,
);
