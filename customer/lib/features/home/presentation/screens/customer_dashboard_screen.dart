import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/router/app_router.dart';
import '../../../loans/domain/loan_models.dart' show LoanStatus;
import '../../../loans/presentation/widgets/open_application_dialog.dart';
import '../providers/home_state.dart';
import '../widgets/dashboard_header.dart';
import '../widgets/loan_products_grid.dart';
import '../widgets/parallax_promo_carousel.dart';
import '../widgets/powered_by_footer.dart';

/// Customer home dashboard combining the emerald hero header + parallax carousel,
/// 2x2 loan products grid, and bottom-pinned SpeedMoney Plus footer.
class CustomerDashboardScreen extends ConsumerWidget {
  const CustomerDashboardScreen({super.key});

  void _handleProductTap(
    BuildContext context,
    LoanProductSummary product,
    ActiveLoanSummary? activeLoan,
  ) {
    if (activeLoan != null) {
      // One open application at a time: explain, then keep exploring or jump to it.
      showOpenApplicationDialog(
        context,
        loanId: activeLoan.id,
        productTitle: activeLoan.productTitle,
        isActiveLoan: activeLoan.statusLabel == LoanStatus.active.label,
      );
      return;
    }
    context.push(AppRoutes.apply(product.id));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final homeState = ref.watch(homeDashboardProvider);
    final width = MediaQuery.sizeOf(context).width;
    final horizontalPadding = width < 600 ? 16.0 : 28.0;
    const maxWidth = 960.0;

    return RefreshIndicator(
      onRefresh: () => ref.read(homeDashboardProvider.notifier).refresh(),
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // 1. Emerald hero container covering header & parallax carousel
                Container(
                  width: double.infinity,
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Color(0xFF004D3A),
                        Color(0xFF00785A),
                        Color(0xFF008F6B),
                      ],
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: const Color(0xFF00382B).withValues(alpha: 0.16),
                        blurRadius: 16,
                        offset: const Offset(0, 5),
                      ),
                    ],
                  ),
                  child: Stack(
                    children: [
                      Positioned(
                        top: -50,
                        right: -40,
                        child: Container(
                          width: 220,
                          height: 220,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: Colors.white.withValues(alpha: 0.06),
                              width: 26,
                            ),
                          ),
                        ),
                      ),
                      Positioned(
                        bottom: -30,
                        left: -40,
                        child: Container(
                          width: 170,
                          height: 170,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: Colors.white.withValues(alpha: 0.04),
                          ),
                        ),
                      ),
                      SafeArea(
                        bottom: false,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Padding(
                              padding: EdgeInsets.fromLTRB(
                                horizontalPadding,
                                12,
                                horizontalPadding,
                                10,
                              ),
                              child: Center(
                                child: ConstrainedBox(
                                  constraints: const BoxConstraints(maxWidth: maxWidth),
                                  child: DashboardHeader(
                                    displayName: homeState.displayName,
                                    unreadCount: homeState.unreadNotifications,
                                    onDarkBackground: true,
                                    onNotificationsTap: () {
                                      ref
                                          .read(homeDashboardProvider.notifier)
                                          .clearUnreadNotifications();
                                      context.push(AppRoutes.notifications);
                                    },
                                  ),
                                ),
                              ),
                            ),
                            Center(
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(maxWidth: maxWidth),
                                child: ParallaxPromoCarousel(
                                  activeLoan: homeState.activeLoan,
                                  products: homeState.products,
                                  banners: homeState.banners,
                                  isLoading: homeState.isLoading,
                                  onLoanTap: (loan) => context.push(AppRoutes.loan(loan.id)),
                                  onProductTap: (product) => _handleProductTap(
                                    context,
                                    product,
                                    homeState.activeLoan,
                                  ),
                                  onBannerTap: (banner) {
                                    if (banner.actionRoute.isNotEmpty) {
                                      context.go(banner.actionRoute);
                                    }
                                  },
                                ),
                              ),
                            ),
                            const SizedBox(height: 14),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),

                // 2. Loan Products section on neutral background
                Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: horizontalPadding,
                    vertical: 24,
                  ),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: maxWidth),
                      child: LoanProductsGrid(
                        products: homeState.products,
                        isLoading: homeState.isLoading,
                        onProductTap: (product) => _handleProductTap(
                          context,
                          product,
                          homeState.activeLoan,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),

          // 3. Powered By footer pinned to bottom
          const SliverFillRemaining(
            hasScrollBody: false,
            child: Align(
              alignment: Alignment.bottomCenter,
              child: PoweredByFooter(),
            ),
          ),
        ],
      ),
    );
  }
}
