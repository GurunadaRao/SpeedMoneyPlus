import 'dart:async';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:provider/provider.dart';
import 'package:sm_customer/app/theme/app_colors.dart';
import 'package:sm_customer/app/theme/app_text_theme.dart';
import 'package:sm_customer/features/home/data/models/banner_model.dart';
import 'package:sm_customer/features/home/presentation/viewmodels/banner_viewmodel.dart';
import 'package:sm_customer/features/loan/presentation/viewmodels/loan_viewmodel.dart';
import 'package:sm_customer/features/products/domain/loan_product.dart';
import 'package:sm_customer/features/products/presentation/viewmodels/product_viewmodel.dart';
import 'package:sm_loan_core/loan_application_entity.dart';

/// Air India inspired 60fps Parallax Card Scroll component for SpeedMoney.
///
/// Features:
/// - Smooth horizontal PageView with card peeking (viewportFraction: 0.88).
/// - Physics-based background image parallax moving counter to scroll direction.
/// - Layered foreground text counter-movement for multi-depth 3D feel.
/// - Active card scale damping and focus elevation.
/// - Dynamic stretching pill page indicator.
/// - Auto-advance timer with interactive drag-pause support.
/// - Directly connected to Admin-uploaded banners via [BannerViewModel].
class AirIndiaParallaxCardScroll extends StatefulWidget {
  const AirIndiaParallaxCardScroll({super.key});

  @override
  State<AirIndiaParallaxCardScroll> createState() =>
      _AirIndiaParallaxCardScrollState();
}

class _AirIndiaParallaxCardScrollState
    extends State<AirIndiaParallaxCardScroll> {
  // 25200 is an exact multiple of 1, 2, 3, 4, 5, 6, 7, 8, 9, 10 for continuous loop alignment
  static const int _kLoopBase = 25200;
  late final PageController _pageController;
  double _currentPage = _kLoopBase.toDouble();
  Timer? _autoScrollTimer;
  bool _isUserInteracting = false;

  @override
  void initState() {
    super.initState();
    // Continuous loop initialized at center multiple so forward and backward scrolling never hit limits
    _pageController = PageController(
      initialPage: _kLoopBase,
      viewportFraction: 0.93,
    );
    _pageController.addListener(_onScroll);
    _startAutoScroll();
  }

  void _onScroll() {
    if (_pageController.hasClients && mounted) {
      setState(() {
        _currentPage = _pageController.page ?? _kLoopBase.toDouble();
      });
    }
  }

  LoanApplicationEntity? _findActiveLoan(LoanViewModel loanVm) {
    for (final app in loanVm.customerApplications) {
      if (app.isDisbursed && !app.isClosed) return app;
    }
    return loanVm.pendingApplication;
  }

  void _startAutoScroll() {
    _autoScrollTimer?.cancel();
    _autoScrollTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (!mounted || _isUserInteracting || !_pageController.hasClients) return;
      final products = context.read<ProductViewModel>().products;
      final banners = context.read<BannerViewModel>().activeBanners;
      final loanVm = context.read<LoanViewModel>();
      final hasActive = _findActiveLoan(loanVm) != null;
      final total = (hasActive ? 1 : 0) + (products.isNotEmpty ? products.length : (banners.isNotEmpty ? banners.length : 1));
      if (total <= 1) return;

      // Continuously loop forward into the next card instead of resetting to 0
      final nextPage = (_pageController.page?.round() ?? _kLoopBase) + 1;
      _pageController.animateToPage(
        nextPage,
        duration: const Duration(milliseconds: 650),
        curve: Curves.easeOutCubic,
      );
    });
  }

  @override
  void dispose() {
    _autoScrollTimer?.cancel();
    _pageController.removeListener(_onScroll);
    _pageController.dispose();
    super.dispose();
  }

  void _handleCardTap(BuildContext context, _CarouselItemData item) {
    if (item.isActiveLoan && item.activeLoan != null) {
      context.push('/portal/loans/${item.activeLoan!.id}');
      return;
    }
    if (item.isProduct && item.product != null) {
      _handleProductTap(context, item.product!);
      return;
    }
    if (item.banner != null) {
      _handleBannerTap(context, item.banner!);
    }
  }

  void _handleProductTap(BuildContext context, LoanProductModel product) {
    final loanVm = context.read<LoanViewModel>();
    final activeApp = loanVm.pendingApplication ??
        loanVm.customerApplications.cast<LoanApplicationEntity?>().firstWhere(
          (app) => app != null && ((app.isDisbursed && !app.isClosed) || app.isOpen),
          orElse: () => null,
        );

    if (activeApp != null) {
      _showActiveLoanNotice(context, activeApp, product: product);
      return;
    }

    context.push(
      '/portal/apply?productId=${Uri.encodeComponent(product.id)}&productType=${Uri.encodeComponent(product.title)}&amount=${product.maxAmount.toStringAsFixed(0)}',
    );
  }

  void _handleBannerTap(BuildContext context, BannerModel banner) {
    final loanVm = context.read<LoanViewModel>();
    final activeApp = loanVm.pendingApplication ??
        loanVm.customerApplications.cast<LoanApplicationEntity?>().firstWhere(
          (app) => app != null && ((app.isDisbursed && !app.isClosed) || app.isOpen),
          orElse: () => null,
        );

    if ((banner.actionRoute == '/portal/apply' || banner.actionRoute.startsWith('/portal/apply')) && activeApp != null) {
      _showActiveLoanNotice(context, activeApp, bannerTitle: banner.title);
      return;
    }

    if (banner.actionRoute.isNotEmpty) {
      context.go(banner.actionRoute);
    }
  }

  void _showActiveLoanNotice(
    BuildContext context,
    LoanApplicationEntity activeLoan, {
    LoanProductModel? product,
    String? bannerTitle,
  }) {
    final loanRef =
        activeLoan.id.substring(0, min(14, activeLoan.id.length)).toUpperCase();
    final targetName = product?.title ?? bannerTitle ?? 'a new loan';
    showDialog(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        contentPadding: const EdgeInsets.fromLTRB(24, 24, 24, 20),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 56,
              height: 56,
              decoration: const BoxDecoration(
                color: AppColors.primarySubtle,
                shape: BoxShape.circle,
              ),
              child: const Icon(
                LucideIcons.info,
                color: AppColors.primary,
                size: 28,
              ),
            ),
            const SizedBox(height: 16),
            Text(
              'Active Loan in Progress',
              style: AppFont.style(
                fontSize: 18,
                fontWeight: FontWeight.w800,
                color: AppColors.primaryDark,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 10),
            Text(
              'You currently have an active loan (#$loanRef) with SpeedMoney.\n\nUnder our single-loan policy, you can explore all loan products freely. New applications for "$targetName" will open once your current loan is settled.',
              style: AppFont.style(
                fontSize: 13,
                color: AppColors.textSecondary,
                height: 1.4,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 20),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.primary,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 13),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  elevation: 0,
                ),
                onPressed: () => Navigator.pop(dialogCtx),
                child: Text(
                  'Got it, Keep Browsing',
                  style: AppFont.style(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 8),
            TextButton(
              onPressed: () {
                Navigator.pop(dialogCtx);
                context.push('/portal/loans/${activeLoan.id}');
              },
              child: Text(
                'View My Active Loan Details',
                style: AppFont.style(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: AppColors.textSecondary,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final productVm = context.watch<ProductViewModel>();
    final products = productVm.products;
    final bannerVm = context.watch<BannerViewModel>();
    final banners = bannerVm.activeBanners;
    final loanVm = context.watch<LoanViewModel>();
    final activeLoan = _findActiveLoan(loanVm);
    final isLoading = (bannerVm.isLoading || productVm.isLoading) &&
        products.isEmpty &&
        banners.isEmpty &&
        activeLoan == null;

    if (isLoading) {
      return _buildSkeletonLoader(context);
    }

    // Build carousel items:
    // 1. If active loan exists, show it first
    // 2. Based on loan products data and images: show all available loan products
    // 3. Fallback to promotional banners or welcome card if no loan products exist
    final List<_CarouselItemData> displayItems = [];
    if (activeLoan != null) {
      displayItems.add(_CarouselItemData.activeLoan(activeLoan));
    }
    if (products.isNotEmpty) {
      for (final p in products) {
        displayItems.add(_CarouselItemData.product(p));
      }
    } else if (banners.isNotEmpty) {
      for (final b in banners) {
        displayItems.add(_CarouselItemData.banner(b));
      }
    } else if (activeLoan == null) {
      displayItems.add(_CarouselItemData.banner(
        BannerModel(
          id: 'default_welcome',
          title: 'Instant Financial Freedom',
          subtitle: 'Flexible loans with quick approvals & minimal paperwork.',
          actionText: 'Explore Loans',
          actionRoute: '/portal/apply',
          badgeText: 'SPEEDMONEY SPECIAL',
          iconType: 'sparkles',
          createdAt: DateTime.now(),
        ),
      ));
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final availableWidth = constraints.maxWidth;
        // Minor gaps over margin: 0.93 viewportFraction with 6px card margin
        const viewportFraction = 0.93;
        const horizontalCardMargin = 6.0;
        final cardWidth = (availableWidth * viewportFraction) - (horizontalCardMargin * 2);
        // Base 16:9 ratio, expanding gracefully when accessibility text scale is enlarged
        final textScale = MediaQuery.textScalerOf(context).scale(1.0);
        final baseHeight = cardWidth * (9.0 / 16.0);
        final extraTextHeight = textScale > 1.0 ? (textScale - 1.0) * 140.0 : 0.0;
        final cardHeight = (baseHeight + extraTextHeight).clamp(140.0, 420.0);

        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Horizontal Parallax Card Viewport with 16:9 ratio
            Listener(
              onPointerDown: (_) {
                _isUserInteracting = true;
              },
              onPointerUp: (_) {
                _isUserInteracting = false;
                _startAutoScroll();
              },
              child: SizedBox(
                height: cardHeight,
                child: PageView.builder(
                  controller: _pageController,
                  // Continuous loop when multiple items exist (null itemCount allows endless forward/backward swipe)
                  itemCount: displayItems.length > 1 ? null : 1,
                  physics: const BouncingScrollPhysics(),
                  itemBuilder: (context, index) {
                    final realIndex = (index % displayItems.length + displayItems.length) % displayItems.length;
                    final item = displayItems[realIndex];
                    final pageOffset = _currentPage - index;

                    if (item.isActiveLoan) {
                      return _ActiveLoanParallaxCard(
                        loan: item.activeLoan!,
                        pageOffset: pageOffset,
                        onTap: () => _handleCardTap(context, item),
                      );
                    }

                    if (item.isProduct && item.product != null) {
                      return _LoanProductParallaxCard(
                        product: item.product!,
                        index: realIndex,
                        pageOffset: pageOffset,
                        onTap: () => _handleCardTap(context, item),
                      );
                    }

                    return _AirIndiaParallaxCard(
                      banner: item.banner!,
                      pageOffset: pageOffset,
                      onTap: () => _handleCardTap(context, item),
                    );
                  },
                ),
              ),
            ),

            const SizedBox(height: 10),

            // Dynamic Pill Indicator (only if > 1 item exists)
            if (displayItems.length > 1)
              Center(
                child: _AnimatedPillIndicator(
                  itemCount: displayItems.length,
                  currentPage: _currentPage,
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _buildSkeletonLoader(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final cardWidth = (constraints.maxWidth * 0.93) - 12.0;
        final cardHeight = cardWidth * (9.0 / 16.0);
        return SizedBox(
          height: cardHeight,
          child: _CarouselShimmerSkeleton(height: cardHeight),
        );
      },
    );
  }
}

/// Shimmer skeleton that mirrors the 16:9 parallax carousel card dimensions and layout slots
/// without using raw BoxShadows or spinners.
class _CarouselShimmerSkeleton extends StatefulWidget {
  final double? height;
  const _CarouselShimmerSkeleton({this.height});

  @override
  State<_CarouselShimmerSkeleton> createState() => _CarouselShimmerSkeletonState();
}

class _CarouselShimmerSkeletonState extends State<_CarouselShimmerSkeleton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _shimmerCtrl;

  @override
  void initState() {
    super.initState();
    _shimmerCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1100),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _shimmerCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final borderRadius = BorderRadius.circular(18);
    return AnimatedBuilder(
      animation: _shimmerCtrl,
      builder: (context, _) {
        final opacity = 0.38 + (_shimmerCtrl.value * 0.42);
        final baseColor = const Color(0xFFCBD5E1).withValues(alpha: opacity);
        final highlightColor = const Color(0xFFF1F5F9).withValues(alpha: opacity * 0.8);

        return Container(
          height: widget.height,
          margin: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: borderRadius,
            border: Border.all(color: const Color(0xFFE2E8F0)),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Container(
                    width: 90,
                    height: 12,
                    decoration: BoxDecoration(
                      color: baseColor,
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                  Container(
                    width: 60,
                    height: 12,
                    decoration: BoxDecoration(
                      color: highlightColor,
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                ],
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 140,
                    height: 22,
                    decoration: BoxDecoration(
                      color: baseColor,
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Container(
                    width: 180,
                    height: 12,
                    decoration: BoxDecoration(
                      color: highlightColor,
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                ],
              ),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Container(
                    width: 80,
                    height: 12,
                    decoration: BoxDecoration(
                      color: highlightColor,
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                  Container(
                    width: 84,
                    height: 26,
                    decoration: BoxDecoration(
                      color: baseColor,
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Individual card implementing the signature Air India parallax motion.
class _AirIndiaParallaxCard extends StatelessWidget {
  final BannerModel banner;
  final double pageOffset;
  final VoidCallback onTap;

  const _AirIndiaParallaxCard({
    required this.banner,
    required this.pageOffset,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final hasImage =
        banner.imageUrl != null && banner.imageUrl!.trim().isNotEmpty;

    // Scale calculation: 1.0 when active, scaling down to ~0.93 as it slides away
    final absOffset = pageOffset.abs().clamp(0.0, 1.0);
    final scale = 1.0 - (absOffset * 0.07);

    // Parallax background translation: opposite to scroll direction
    final bgTranslation = pageOffset * 48.0;

    // Foreground counter-parallax: subtle offset for layered 3D depth
    final fgTranslation = pageOffset * -12.0;

    return Transform.scale(
      scale: scale,
      alignment: Alignment.center,
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(18),
          boxShadow: [
            BoxShadow(
              color: const Color(0xFF0F172A).withValues(alpha: 0.12),
              blurRadius: 14,
              spreadRadius: -2,
              offset: const Offset(0, 5),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(18),
          child: Stack(
            fit: StackFit.expand,
            children: [
              // 1. Parallax Background Layer
              Positioned.fill(
                left: -28 + bgTranslation,
                right: -28 - bgTranslation,
                child: hasImage
                    ? Image.network(
                        banner.imageUrl!.trim(),
                        fit: BoxFit.cover,
                        errorBuilder: (_, __, ___) => _buildAirIndiaGradient(),
                      )
                    : _buildAirIndiaGradient(),
              ),

              // 2. High-contrast bottom scrim gradient (top transparent so banner artwork shines through)
              Container(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    stops: const [0.0, 0.40, 1.0],
                    colors: [
                      Colors.transparent,
                      const Color(0xFF031127).withValues(alpha: 0.45),
                      const Color(0xFF020617).withValues(alpha: 0.92),
                    ],
                  ),
                ),
              ),

              // 3. Foreground Layer with Counter-Movement
              Transform.translate(
                offset: Offset(fgTranslation, 0),
                child: Material(
                  color: Colors.transparent,
                  child: InkWell(
                    onTap: onTap,
                    borderRadius: BorderRadius.circular(18),
                    splashColor: Colors.white.withValues(alpha: 0.15),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 14,
                      ),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              // Title and Description at bottom-left
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      banner.title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: AppFont.style(
                                        fontSize: 16.5,
                                        fontWeight: FontWeight.w800,
                                        color: Colors.white,
                                        letterSpacing: -0.3,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      banner.subtitle,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: AppFont.style(
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w500,
                                        color: Colors.white.withValues(alpha: 0.88),
                                        height: 1.25,
                                      ),
                                    ),
                                  ],
                                ),
                              ),

                              const SizedBox(width: 12),

                              // Action CTA Pill at bottom-right
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 5.5,
                                ),
                                decoration: BoxDecoration(
                                  color: Colors.white,
                                  borderRadius: BorderRadius.circular(18),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      banner.actionText.isNotEmpty
                                          ? banner.actionText
                                          : 'Explore',
                                      style: AppFont.style(
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w700,
                                        color: const Color(0xFF0B2545),
                                      ),
                                    ),
                                    const SizedBox(width: 4),
                                    const Icon(
                                      LucideIcons.chevronRight,
                                      size: 13,
                                      color: Color(0xFF0B2545),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Atmospheric gradient with ambient concentric graphics when image is absent.
  Widget _buildAirIndiaGradient() {
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color(0xFF003087), // Deep Navy
            Color(0xFF001E50), // Regal Midnight
            Color(0xFF047857), // Emerald accent
          ],
        ),
      ),
      child: Stack(
        children: [
          Positioned(
            right: -40,
            top: -40,
            child: Container(
              width: 180,
              height: 180,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                  color: Colors.white.withValues(alpha: 0.08),
                  width: 28,
                ),
              ),
            ),
          ),
          Positioned(
            left: 20,
            bottom: -50,
            child: Container(
              width: 140,
              height: 140,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: const Color(0xFF00B074).withValues(alpha: 0.12),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Fluid morphing pill indicator tracking fractional PageView offset on a continuous loop.
class _AnimatedPillIndicator extends StatelessWidget {
  final int itemCount;
  final double currentPage;

  const _AnimatedPillIndicator({
    required this.itemCount,
    required this.currentPage,
  });

  @override
  Widget build(BuildContext context) {
    if (itemCount <= 1) return const SizedBox.shrink();

    // Map currentPage into modulo [0, itemCount) space
    final modPage = (currentPage % itemCount + itemCount) % itemCount;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: List.generate(itemCount, (index) {
        // Compute circular distance along the ring
        double diff = (modPage - index).abs();
        if (diff > itemCount / 2) {
          diff = itemCount - diff;
        }
        final normalized = (1.0 - diff).clamp(0.0, 1.0);

        // Active indicator expands from 6px to 22px
        final width = 6.0 + (16.0 * normalized);
        final opacity = 0.35 + (0.65 * normalized);

        return AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          margin: const EdgeInsets.symmetric(horizontal: 3),
          width: width,
          height: 6,
          decoration: BoxDecoration(
            color: AppColors.primary.withValues(alpha: opacity),
            borderRadius: BorderRadius.circular(3),
          ),
        );
      }),
    );
  }
}

/// Internal data model supporting mixed carousel items (active loan card vs promotional banners).
class _CarouselItemData {
  final LoanApplicationEntity? activeLoan;
  final BannerModel? banner;
  final LoanProductModel? product;

  const _CarouselItemData.activeLoan(this.activeLoan) : banner = null, product = null;
  const _CarouselItemData.banner(this.banner) : activeLoan = null, product = null;
  const _CarouselItemData.product(this.product) : activeLoan = null, banner = null;

  bool get isActiveLoan => activeLoan != null;
  bool get isProduct => product != null;
  bool get isBanner => banner != null;
}

/// Minimal, product-grade active loan card for the carousel:
/// - Strictly NO stickers, NO emojis, NO pills
/// - Large clean currency amount
/// - Direct stage & status description
/// - Seamless Air India parallax depth motion matching adjacent cards
class _ActiveLoanParallaxCard extends StatelessWidget {
  final LoanApplicationEntity loan;
  final double pageOffset;
  final VoidCallback onTap;

  const _ActiveLoanParallaxCard({
    required this.loan,
    required this.pageOffset,
    required this.onTap,
  });

  String _formatCurrency(double amount) {
    final value = amount.round().toString();
    if (value.length <= 3) return '₹$value';
    final lastThree = value.substring(value.length - 3);
    final rest = value.substring(0, value.length - 3);
    final withCommas = rest.replaceAllMapped(
      RegExp(r'\B(?=(\d{2})+(?!\d))'),
      (match) => ',',
    );
    return '₹$withCommas,$lastThree';
  }

  String _stageNote(LoanApplicationEntity loan) {
    if (loan.isDisbursed) {
      return 'Disbursed to bank account';
    }
    if (loan.status == 'approved') {
      return 'Approved · Ready for disbursement';
    }
    if (loan.status == 'underReview') {
      return 'Under review by credit team';
    }
    if (loan.status == 'inProgress') {
      return 'Application in progress';
    }
    return 'Status: ${loan.status}';
  }

  String _statusLabel(LoanApplicationEntity loan) {
    if (loan.isDisbursed) return 'Active Loan';
    if (loan.status == 'approved') return 'Approved';
    if (loan.status == 'underReview') return 'Under Review';
    if (loan.status == 'inProgress') return 'In Progress';
    return loan.status;
  }

  @override
  Widget build(BuildContext context) {
    final absOffset = pageOffset.abs().clamp(0.0, 1.0);
    final scale = 1.0 - (absOffset * 0.07);
    final fgTranslation = pageOffset * -12.0;
    final amount = loan.disbursedAmount ?? loan.requestedAmount;

    return Transform.scale(
      scale: scale,
      alignment: Alignment.center,
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
          color: const Color(0xFF041C16),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: const Color(0xFF10B981).withValues(alpha: 0.28),
            width: 1.0,
          ),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(18),
          child: Transform.translate(
            offset: Offset(fgTranslation, 0),
            child: Material(
              color: Colors.transparent,
              child: InkWell(
                onTap: onTap,
                borderRadius: BorderRadius.circular(18),
                splashColor: Colors.white.withValues(alpha: 0.08),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 18,
                    vertical: 10,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      // Top row: Minimal category and status text (no pills, no stickers, no emojis)
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Flexible(
                            child: Text(
                              loan.isDisbursed ? 'ACTIVE LOAN' : 'LOAN APPLICATION',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppFont.style(
                                fontSize: 12.0,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 1.4,
                                color: const Color(0xFF5ED6A4),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text(
                              _statusLabel(loan),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppFont.style(
                                fontSize: 12.0,
                                fontWeight: FontWeight.w600,
                                color: Colors.white.withValues(alpha: 0.85),
                              ),
                            ),
                          ),
                        ],
                      ),

                      // Middle: Large amount & loan info (minimal, institutional)
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: Text(
                              _formatCurrency(amount),
                              style: AppFont.style(
                                fontSize: 26.0,
                                fontWeight: FontWeight.w800,
                                letterSpacing: -0.5,
                                color: Colors.white,
                                height: 1.1,
                              ),
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            '${loan.productType} · ${loan.id}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppFont.style(
                              fontSize: 12.0,
                              fontWeight: FontWeight.w500,
                              color: Colors.white.withValues(alpha: 0.70),
                            ),
                          ),
                        ],
                      ),

                      // Bottom row: Stage summary and clean minimal link (no pill button)
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          Expanded(
                            child: Text(
                              _stageNote(loan),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppFont.style(
                                fontSize: 12.0,
                                fontWeight: FontWeight.w500,
                                color: Colors.white.withValues(alpha: 0.60),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text(
                              loan.isDisbursed ? 'View Schedule & Pay' : 'View Details',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.right,
                              style: AppFont.style(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}


/// Distinct theme configuration for each loan product card in the carousel:
/// - Provides rich, high-contrast luxury gradients (Royal Sapphire, Golden Amber, Imperial Indigo, Obsidian Mint)
/// - Perfectly contrasts against the green dashboard background so cards never look murky or blend in
class _CarouselCardTheme {
  final List<Color> gradientColors;
  final Color borderColor;
  final Color glowColor;
  final Color tagBg;
  final Color tagText;
  final Color amountColor;
  final Color ctaTextColor;

  const _CarouselCardTheme({
    required this.gradientColors,
    required this.borderColor,
    required this.glowColor,
    required this.tagBg,
    required this.tagText,
    required this.amountColor,
    required this.ctaTextColor,
  });

  static _CarouselCardTheme forIndex(int index) {
    const themes = [
      // 0. Royal Midnight Sapphire & Ice Blue (Institutional Prestige)
      _CarouselCardTheme(
        gradientColors: [
          Color(0xFF0F2B48),
          Color(0xFF0A1D33),
          Color(0xFF040E1B),
        ],
        borderColor: Color(0xFF38BDF8),
        glowColor: Color(0xFF0284C7),
        tagBg: Color(0xFF0E3866),
        tagText: Color(0xFF7DD3FC),
        amountColor: Color(0xFF38BDF8),
        ctaTextColor: Color(0xFF0A1D33),
      ),
      // 1. Warm Golden Amber & Champagne (Wealth & Prosperity showcase)
      _CarouselCardTheme(
        gradientColors: [
          Color(0xFF5A2E0A),
          Color(0xFF783D0C),
          Color(0xFF331704),
        ],
        borderColor: Color(0xFFFBBF24),
        glowColor: Color(0xFFD97706),
        tagBg: Color(0xFF6B3308),
        tagText: Color(0xFFFDE68A),
        amountColor: Color(0xFFFBBF24),
        ctaTextColor: Color(0xFF783D0C),
      ),
      // 2. Imperial Indigo & Platinum (Modern FinTech Luxury)
      _CarouselCardTheme(
        gradientColors: [
          Color(0xFF1E1B4B),
          Color(0xFF2E1065),
          Color(0xFF0E0D25),
        ],
        borderColor: Color(0xFFA78BFA),
        glowColor: Color(0xFF7C3AED),
        tagBg: Color(0xFF3B1E78),
        tagText: Color(0xFFDDD6FE),
        amountColor: Color(0xFFA78BFA),
        ctaTextColor: Color(0xFF2E1065),
      ),
      // 3. Sleek Obsidian Carbon & Mint (High-Tech Contrast)
      _CarouselCardTheme(
        gradientColors: [
          Color(0xFF1E293B),
          Color(0xFF0F172A),
          Color(0xFF020617),
        ],
        borderColor: Color(0xFF34D399),
        glowColor: Color(0xFF059669),
        tagBg: Color(0xFF064E3B),
        tagText: Color(0xFF6EE7B7),
        amountColor: Color(0xFF34D399),
        ctaTextColor: Color(0xFF0F172A),
      ),
    ];
    return themes[index % themes.length];
  }
}

/// Dynamic Parallax Card representing a real loan product from sm-admin:
/// - High-contrast luxury background tailored to stand out on the green hero section
/// - Displays product title, max amount, full description, tenure & interest info
/// - Features product image/illustration on the right half with parallax depth and ambient lighting
/// - Direct "Apply Now" CTA button navigating to loan application flow
class _LoanProductParallaxCard extends StatefulWidget {
  final LoanProductModel product;
  final int index;
  final double pageOffset;
  final VoidCallback onTap;

  const _LoanProductParallaxCard({
    required this.product,
    this.index = 0,
    required this.pageOffset,
    required this.onTap,
  });

  @override
  State<_LoanProductParallaxCard> createState() => _LoanProductParallaxCardState();
}

class _LoanProductParallaxCardState extends State<_LoanProductParallaxCard> {
  bool _isImageReady = false;
  ImageStream? _imageStream;
  ImageStreamListener? _streamListener;
  Timer? _safetyTimer;

  @override
  void initState() {
    super.initState();
    _checkImageReady();
  }

  @override
  void didUpdateWidget(covariant _LoanProductParallaxCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.product.logoUrl != widget.product.logoUrl) {
      _checkImageReady();
    }
  }

  void _checkImageReady() {
    final url = widget.product.logoUrl.trim();
    if (url.isEmpty || (!url.startsWith('http://') && !url.startsWith('https://'))) {
      _isImageReady = true;
      return;
    }

    _cleanupListener();
    _isImageReady = false;

    // Safety timeout: ensure card reveals even on severe network timeouts
    _safetyTimer = Timer(const Duration(milliseconds: 3000), () {
      if (mounted && !_isImageReady) {
        setState(() => _isImageReady = true);
      }
    });

    try {
      final imageProvider = NetworkImage(url);
      _imageStream = imageProvider.resolve(ImageConfiguration.empty);
      _streamListener = ImageStreamListener(
        (ImageInfo info, bool synchronousCall) {
          _safetyTimer?.cancel();
          if (synchronousCall) {
            _isImageReady = true;
          } else if (mounted) {
            setState(() => _isImageReady = true);
          }
        },
        onError: (dynamic error, StackTrace? stackTrace) {
          _safetyTimer?.cancel();
          if (mounted) {
            setState(() => _isImageReady = true);
          }
        },
      );
      _imageStream?.addListener(_streamListener!);
    } catch (_) {
      _safetyTimer?.cancel();
      _isImageReady = true;
    }
  }

  void _cleanupListener() {
    _safetyTimer?.cancel();
    _safetyTimer = null;
    if (_imageStream != null && _streamListener != null) {
      _imageStream!.removeListener(_streamListener!);
      _imageStream = null;
      _streamListener = null;
    }
  }

  @override
  void dispose() {
    _cleanupListener();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final absOffset = widget.pageOffset.abs().clamp(0.0, 1.0);
    final scale = 1.0 - (absOffset * 0.07);

    if (!_isImageReady) {
      return Transform.scale(
        scale: scale,
        alignment: Alignment.center,
        child: const _CarouselShimmerSkeleton(),
      );
    }

    final product = widget.product;
    final index = widget.index;
    final pageOffset = widget.pageOffset;
    final onTap = widget.onTap;
    final theme = _CarouselCardTheme.forIndex(index);
    final bgTranslation = pageOffset * 36.0;
    final fgTranslation = (pageOffset * -6.0).clamp(-2.0, 6.0);

    final hasLogo = product.logoUrl.trim().isNotEmpty;
    final minRate = product.tenureTiers.isNotEmpty
        ? product.tenureTiers.map((t) => t.interestRate).reduce((a, b) => a < b ? a : b)
        : null;
    final maxTier = product.tenureTiers.isNotEmpty ? product.tenureTiers.last : null;

    final tagText = product.tag.trim().isNotEmpty
        ? product.tag.trim().toUpperCase()
        : 'SPEEDMONEY LOAN';

    return Transform.scale(
      scale: scale,
      alignment: Alignment.center,
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: Colors.white.withValues(alpha: 0.22),
            width: 1.2,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.22),
              blurRadius: 16,
              spreadRadius: -2,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(18),
          child: Stack(
            fit: StackFit.expand,
            children: [
              // 1. High-Contrast Luxury Gradient Background
              Container(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: theme.gradientColors,
                  ),
                ),
                child: Stack(
                  children: [
                    // Ambient corner rings
                    Positioned(
                      right: -30,
                      top: -30,
                      child: Container(
                        width: 180,
                        height: 180,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: theme.borderColor.withValues(alpha: 0.12),
                            width: 24,
                          ),
                        ),
                      ),
                    ),
                    // Ambient radial glow behind the product illustration
                    Positioned(
                      right: 10,
                      top: 15,
                      bottom: 15,
                      width: 120,
                      child: Container(
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: theme.glowColor.withValues(alpha: 0.22),
                        ),
                      ),
                    ),
                  ],
                ),
              ),

              // 2. Parallax Product Image on Right/End Half (Prominent size matching Agriculture)
              PositionedDirectional(
                end: 10 - bgTranslation,
                top: 8,
                bottom: 8,
                width: 140,
                child: Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: hasLogo
                      ? Image.network(
                          product.logoUrl.trim(),
                          // Key forces widget recreation when URL changes (e.g. admin replaces image)
                          key: ValueKey('logo_${product.id}_${product.logoUrl.trim()}'),
                          fit: BoxFit.contain,
                          alignment: AlignmentDirectional.centerEnd,
                          errorBuilder: (_, __, ___) => _buildFallbackGraphic(theme),
                        )
                      : _buildFallbackGraphic(theme),
                ),
              ),

              // 3. Foreground Content with Counter-Parallax
              Transform.translate(
                offset: Offset(fgTranslation, 0),
                child: Material(
                  color: Colors.transparent,
                  child: InkWell(
                    onTap: onTap,
                    borderRadius: BorderRadius.circular(18),
                    splashColor: Colors.white.withValues(alpha: 0.12),
                    child: Padding(
                      padding: const EdgeInsetsDirectional.fromSTEB(14, 8, 134, 8),
                      child: SingleChildScrollView(
                        physics: const NeverScrollableScrollPhysics(),
                        child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          // Top: Category Tag & Product Title
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                decoration: BoxDecoration(
                                  color: theme.tagBg,
                                  borderRadius: BorderRadius.circular(6),
                                  border: Border.all(
                                    color: theme.borderColor.withValues(alpha: 0.35),
                                    width: 0.8,
                                  ),
                                ),
                                child: Text(
                                  tagText,
                                  style: AppFont.style(
                                    fontSize: 8.5,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: 1.0,
                                    color: theme.tagText,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                product.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: AppFont.style(
                                  fontSize: 16.5,
                                  fontWeight: FontWeight.w800,
                                  color: Colors.white,
                                  letterSpacing: -0.3,
                                  height: 1.15,
                                ),
                              ),
                              const SizedBox(height: 1),
                              Text(
                                'Up to ${product.maxAmountLabel}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: AppFont.style(
                                  fontSize: 13.0,
                                  fontWeight: FontWeight.w700,
                                  color: theme.amountColor,
                                  letterSpacing: -0.2,
                                ),
                              ),
                            ],
                          ),

                          // Middle: Description and Tenure info
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (product.description.trim().isNotEmpty)
                                Text(
                                  product.description.trim(),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: AppFont.style(
                                    fontSize: 10.0,
                                    fontWeight: FontWeight.w400,
                                    color: Colors.white.withValues(alpha: 0.85),
                                    height: 1.2,
                                  ),
                                ),
                              if (minRate != null && maxTier != null) ...[
                                const SizedBox(height: 2),
                                Text(
                                  'From ${minRate.toStringAsFixed(1)}% flat · Up to ${maxTier.shortLabel}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: AppFont.style(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w500,
                                    color: Colors.white.withValues(alpha: 0.8),
                                    letterSpacing: -0.1,
                                  ),
                                ),
                              ],
                            ],
                          ),

                          // Bottom: Apply Now Action Button
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(16),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Flexible(
                                  child: Text(
                                    'Apply Now',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: AppFont.style(
                                      fontSize: 11.0,
                                      fontWeight: FontWeight.w700,
                                      color: theme.ctaTextColor,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 3),
                                Icon(
                                  LucideIcons.chevronRight,
                                  size: 12,
                                  color: theme.ctaTextColor,
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildFallbackGraphic(_CarouselCardTheme theme) {
    return Container(
      width: 78,
      height: 78,
      decoration: BoxDecoration(
        color: theme.tagBg.withValues(alpha: 0.6),
        shape: BoxShape.circle,
        border: Border.all(
          color: theme.borderColor.withValues(alpha: 0.35),
          width: 1.5,
        ),
      ),
      alignment: Alignment.center,
      child: Icon(
        LucideIcons.handCoins,
        size: 38,
        color: theme.amountColor,
      ),
    );
  }
}
