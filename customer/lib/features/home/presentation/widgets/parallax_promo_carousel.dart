import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/state/app_state.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_text_theme.dart';
import '../providers/home_state.dart';

/// Auto-advancing 60fps parallax carousel for active loans, loan products, and banners,
/// matching the archive `AirIndiaParallaxCardScroll` design.
class ParallaxPromoCarousel extends ConsumerStatefulWidget {
  const ParallaxPromoCarousel({
    super.key,
    required this.activeLoan,
    required this.products,
    required this.banners,
    required this.onLoanTap,
    required this.onProductTap,
    required this.onBannerTap,
    this.isLoading = false,
  });

  final ActiveLoanSummary? activeLoan;
  final List<LoanProductSummary> products;
  final List<HomeBannerItem> banners;
  final ValueChanged<ActiveLoanSummary> onLoanTap;
  final ValueChanged<LoanProductSummary> onProductTap;
  final ValueChanged<HomeBannerItem> onBannerTap;
  final bool isLoading;

  @override
  ConsumerState<ParallaxPromoCarousel> createState() =>
      _ParallaxPromoCarouselState();
}

class _ParallaxPromoCarouselState extends ConsumerState<ParallaxPromoCarousel> {
  // Multiple of 1..10 so modulo indexing wraps seamlessly in both directions.
  static const int _kLoopBase = 25200;
  static const double _kViewportFraction = 0.93;

  late final PageController _pageController;
  double _currentPage = _kLoopBase.toDouble();
  Timer? _autoPlayTimer;
  bool _isUserInteracting = false;

  List<_CarouselItemData> _buildItems() {
    final items = <_CarouselItemData>[];
    if (widget.activeLoan != null) {
      items.add(_CarouselItemData.activeLoan(widget.activeLoan!));
    }
    if (widget.products.isNotEmpty) {
      for (final p in widget.products.take(2)) {
        items.add(_CarouselItemData.product(p));
      }
    }
    if (widget.banners.isNotEmpty) {
      for (final b in widget.banners) {
        items.add(_CarouselItemData.banner(b));
      }
    } else if (widget.activeLoan == null && widget.products.isEmpty) {
      items.add(
        const _CarouselItemData.banner(
          HomeBannerItem(
            id: 'default_welcome',
            title: 'Instant Financial Freedom',
            subtitle: 'Flexible loans with quick approvals & minimal paperwork.',
            actionLabel: 'Explore Loans',
            actionRoute: '/products',
          ),
        ),
      );
    }
    return items;
  }

  @override
  void initState() {
    super.initState();
    _pageController = PageController(
      initialPage: _kLoopBase,
      viewportFraction: _kViewportFraction,
    );
    _pageController.addListener(_onScroll);
    _startAutoPlay();
  }

  void _onScroll() {
    if (_pageController.hasClients && mounted) {
      setState(() {
        _currentPage = _pageController.page ?? _kLoopBase.toDouble();
      });
    }
  }

  void _startAutoPlay() {
    _autoPlayTimer?.cancel();
    _autoPlayTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (!mounted || _isUserInteracting || !_pageController.hasClients) return;
      final itemCount = _buildItems().length;
      if (itemCount <= 1) return;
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
    _autoPlayTimer?.cancel();
    _pageController.removeListener(_onScroll);
    _pageController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final showSkeleton = widget.isLoading &&
        widget.products.isEmpty &&
        widget.banners.isEmpty &&
        widget.activeLoan == null;

    if (showSkeleton) {
      return LayoutBuilder(
        builder: (context, constraints) {
          final cardWidth = (constraints.maxWidth * _kViewportFraction) - 12.0;
          final cardHeight = (cardWidth * (9.0 / 16.0)).clamp(140.0, 210.0);
          return SizedBox(
            height: cardHeight,
            child: _CarouselShimmerSkeleton(height: cardHeight),
          );
        },
      );
    }

    final items = _buildItems();
    if (items.isEmpty) return const SizedBox.shrink();

    return LayoutBuilder(
      builder: (context, constraints) {
        final availableWidth = constraints.maxWidth;
        const horizontalCardMargin = 6.0;
        final cardWidth =
            (availableWidth * _kViewportFraction) - (horizontalCardMargin * 2);
        final textScale = MediaQuery.textScalerOf(context).scale(1.0);
        final baseHeight = cardWidth * (9.0 / 16.0);
        final extraTextHeight =
            textScale > 1.0 ? (textScale - 1.0) * 140.0 : 0.0;
        final cardHeight = (baseHeight + extraTextHeight).clamp(140.0, 210.0);

        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (items.length == 1)
              SizedBox(
                height: cardHeight,
                width: double.infinity,
                child: _buildItemWidget(items.first, 0, 0.0),
              )
            else
              Listener(
                onPointerDown: (_) => _isUserInteracting = true,
                onPointerUp: (_) {
                  _isUserInteracting = false;
                  _startAutoPlay();
                },
                child: SizedBox(
                  height: cardHeight,
                  child: PageView.builder(
                    controller: _pageController,
                    itemCount: null,
                    physics: const BouncingScrollPhysics(),
                    itemBuilder: (context, index) {
                      final realIndex =
                          (index % items.length + items.length) % items.length;
                      final item = items[realIndex];
                      final pageOffset = _currentPage - index;
                      return _buildItemWidget(item, realIndex, pageOffset);
                    },
                  ),
                ),
              ),
            if (items.length > 1) ...[
              const SizedBox(height: 10),
              Center(
                child: _AnimatedPillIndicator(
                  itemCount: items.length,
                  currentPage: _currentPage,
                ),
              ),
            ],
          ],
        );
      },
    );
  }

  Widget _buildItemWidget(_CarouselItemData item, int realIndex, double pageOffset) {
    if (item.activeLoan != null) {
      return _ActiveLoanParallaxCard(
        loan: item.activeLoan!,
        pageOffset: pageOffset,
        onTap: () => widget.onLoanTap(item.activeLoan!),
      );
    }
    if (item.product != null) {
      return _LoanProductParallaxCard(
        product: item.product!,
        index: realIndex,
        pageOffset: pageOffset,
        onTap: () => widget.onProductTap(item.product!),
      );
    }
    return _BannerParallaxCard(
      banner: item.banner!,
      pageOffset: pageOffset,
      onTap: () => widget.onBannerTap(item.banner!),
    );
  }
}

class _CarouselItemData {
  const _CarouselItemData.activeLoan(this.activeLoan)
      : product = null,
        banner = null;
  const _CarouselItemData.product(this.product)
      : activeLoan = null,
        banner = null;
  const _CarouselItemData.banner(this.banner)
      : activeLoan = null,
        product = null;

  final ActiveLoanSummary? activeLoan;
  final LoanProductSummary? product;
  final HomeBannerItem? banner;
}

class _CarouselShimmerSkeleton extends StatefulWidget {
  const _CarouselShimmerSkeleton({this.height});

  final double? height;

  @override
  State<_CarouselShimmerSkeleton> createState() =>
      _CarouselShimmerSkeletonState();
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
        final baseColor = AppColors.border.withValues(alpha: opacity);
        final highlightColor = const Color(0xFFF1F5F9).withValues(alpha: opacity * 0.8);

        return Container(
          height: widget.height,
          margin: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          decoration: BoxDecoration(
            color: AppColors.surface,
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
                  _box(90, 12, baseColor, 4),
                  _box(60, 12, highlightColor, 4),
                ],
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  _box(140, 22, baseColor, 4),
                  const SizedBox(height: 6),
                  _box(180, 12, highlightColor, 4),
                ],
              ),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  _box(80, 12, highlightColor, 4),
                  _box(84, 26, baseColor, 14),
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _box(double w, double h, Color color, double radius) => Container(
        width: w,
        height: h,
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(radius),
        ),
      );
}

class _AnimatedPillIndicator extends StatelessWidget {
  const _AnimatedPillIndicator({
    required this.itemCount,
    required this.currentPage,
  });

  final int itemCount;
  final double currentPage;

  @override
  Widget build(BuildContext context) {
    if (itemCount <= 1) return const SizedBox.shrink();
    final modPage = (currentPage % itemCount + itemCount) % itemCount;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: List.generate(itemCount, (index) {
        double diff = (modPage - index).abs();
        if (diff > itemCount / 2) diff = itemCount - diff;
        final normalized = (1.0 - diff).clamp(0.0, 1.0);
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

class _ActiveLoanParallaxCard extends ConsumerWidget {
  const _ActiveLoanParallaxCard({
    required this.loan,
    required this.pageOffset,
    required this.onTap,
  });

  final ActiveLoanSummary loan;
  final double pageOffset;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final currency = ref.watch(currencyFormatterProvider);
    final absOffset = pageOffset.abs().clamp(0.0, 1.0);
    final scale = 1.0 - (absOffset * 0.07);
    final fgTranslation = pageOffset * -12.0;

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
                    vertical: 12,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Flexible(
                            child: Text(
                              'ACTIVE LOAN',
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
                              loan.statusLabel,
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
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: Text(
                              currency.format(loan.amount),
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
                            '${loan.productTitle} · ${loan.id}',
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
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Expanded(
                            child: Text(
                              loan.stageNote,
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
                          Text(
                            'View Details',
                            style: AppFont.style(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: Colors.white,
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

class _CarouselCardTheme {
  const _CarouselCardTheme({
    required this.gradientColors,
    required this.borderColor,
    required this.glowColor,
    required this.tagBg,
    required this.tagText,
    required this.amountColor,
    required this.ctaTextColor,
  });

  final List<Color> gradientColors;
  final Color borderColor;
  final Color glowColor;
  final Color tagBg;
  final Color tagText;
  final Color amountColor;
  final Color ctaTextColor;

  static _CarouselCardTheme forIndex(int index) {
    const themes = [
      _CarouselCardTheme(
        gradientColors: [Color(0xFF0F2B48), Color(0xFF0A1D33), Color(0xFF040E1B)],
        borderColor: Color(0xFF38BDF8),
        glowColor: Color(0xFF0284C7),
        tagBg: Color(0xFF0E3866),
        tagText: Color(0xFF7DD3FC),
        amountColor: Color(0xFF38BDF8),
        ctaTextColor: Color(0xFF0A1D33),
      ),
      _CarouselCardTheme(
        gradientColors: [Color(0xFF5A2E0A), Color(0xFF783D0C), Color(0xFF331704)],
        borderColor: Color(0xFFFBBF24),
        glowColor: Color(0xFFD97706),
        tagBg: Color(0xFF6B3308),
        tagText: Color(0xFFFDE68A),
        amountColor: Color(0xFFFBBF24),
        ctaTextColor: Color(0xFF783D0C),
      ),
      _CarouselCardTheme(
        gradientColors: [Color(0xFF1E1B4B), Color(0xFF2E1065), Color(0xFF0E0D25)],
        borderColor: Color(0xFFA78BFA),
        glowColor: Color(0xFF7C3AED),
        tagBg: Color(0xFF3B1E78),
        tagText: Color(0xFFDDD6FE),
        amountColor: Color(0xFFA78BFA),
        ctaTextColor: Color(0xFF2E1065),
      ),
      _CarouselCardTheme(
        gradientColors: [Color(0xFF1E293B), Color(0xFF0F172A), Color(0xFF020617)],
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

class _LoanProductParallaxCard extends ConsumerWidget {
  const _LoanProductParallaxCard({
    required this.product,
    required this.index,
    required this.pageOffset,
    required this.onTap,
  });

  final LoanProductSummary product;
  final int index;
  final double pageOffset;
  final VoidCallback onTap;

  static const _badgeAssets = [
    'assets/images/illustrations/product_badge_1.png',
    'assets/images/illustrations/product_badge_2.png',
    'assets/images/illustrations/product_badge_3.png',
    'assets/images/illustrations/product_badge_4.png',
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final currency = ref.watch(currencyFormatterProvider);
    final absOffset = pageOffset.abs().clamp(0.0, 1.0);
    final scale = 1.0 - (absOffset * 0.07);
    final theme = _CarouselCardTheme.forIndex(index);
    final bgTranslation = pageOffset * 36.0;
    final fgTranslation = (pageOffset * -6.0).clamp(-2.0, 6.0);
    final tagText = product.category.trim().isNotEmpty
        ? '${product.category.trim().toUpperCase()} LOAN'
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
              PositionedDirectional(
                end: 10 - bgTranslation,
                top: 8,
                bottom: 8,
                width: 120,
                child: Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: Image.asset(
                    _badgeAssets[index % _badgeAssets.length],
                    height: 92,
                    fit: BoxFit.contain,
                    errorBuilder: (_, _, _) => _fallbackGraphic(theme),
                  ),
                ),
              ),
              Transform.translate(
                offset: Offset(fgTranslation, 0),
                child: Material(
                  color: Colors.transparent,
                  child: InkWell(
                    onTap: onTap,
                    borderRadius: BorderRadius.circular(18),
                    splashColor: Colors.white.withValues(alpha: 0.12),
                    child: Padding(
                      padding: const EdgeInsetsDirectional.fromSTEB(14, 10, 128, 10),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 2,
                                ),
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
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: AppFont.style(
                                    fontSize: 8.5,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: 1.0,
                                    color: theme.tagText,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 4),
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
                              const SizedBox(height: 2),
                              Text(
                                'Up to ${currency.format(product.maxAmount)}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: AppFont.style(
                                  fontSize: 13.0,
                                  fontWeight: FontWeight.w700,
                                  color: theme.amountColor,
                                  letterSpacing: -0.2,
                                ).copyWith(
                                  fontFeatures: const [FontFeature.tabularFigures()],
                                ),
                              ),
                            ],
                          ),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (product.subtitle.trim().isNotEmpty)
                                Text(
                                  product.subtitle.trim(),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: AppFont.style(
                                    fontSize: 10.5,
                                    color: Colors.white.withValues(alpha: 0.85),
                                    height: 1.2,
                                  ),
                                ),
                              const SizedBox(height: 2),
                              Text(
                                'From ${product.minInterestRate.toStringAsFixed(1)}% flat · Up to ${product.maxTenureMonths}M',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: AppFont.style(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w500,
                                  color: Colors.white.withValues(alpha: 0.8),
                                ),
                              ),
                            ],
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(16),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  'Apply Now',
                                  style: AppFont.style(
                                    fontSize: 11.0,
                                    fontWeight: FontWeight.w700,
                                    color: theme.ctaTextColor,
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
            ],
          ),
        ),
      ),
    );
  }

  Widget _fallbackGraphic(_CarouselCardTheme theme) => Container(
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

class _BannerParallaxCard extends StatelessWidget {
  const _BannerParallaxCard({
    required this.banner,
    required this.pageOffset,
    required this.onTap,
  });

  final HomeBannerItem banner;
  final double pageOffset;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final absOffset = pageOffset.abs().clamp(0.0, 1.0);
    final scale = 1.0 - (absOffset * 0.07);
    final bgTranslation = pageOffset * 48.0;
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
              Positioned.fill(
                left: -28 + bgTranslation,
                right: -28 - bgTranslation,
                child: Container(
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [
                        Color(0xFF003087),
                        Color(0xFF001E50),
                        Color(0xFF047857),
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
                            color: AppColors.primary.withValues(alpha: 0.12),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (banner.imageUrl != null)
                Positioned.fill(
                  left: -28 + bgTranslation,
                  right: -28 - bgTranslation,
                  child: Image.network(
                    banner.imageUrl!,
                    fit: BoxFit.cover,
                    // A picture that fails to load leaves the brand gradient underneath.
                    errorBuilder: (_, _, _) => const SizedBox.shrink(),
                  ),
                ),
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
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    if (banner.badgeText.isNotEmpty) ...[
                                      Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                        decoration: BoxDecoration(
                                          color: AppColors.primary,
                                          borderRadius: BorderRadius.circular(100),
                                        ),
                                        child: Text(
                                          banner.badgeText,
                                          style: AppFont.style(fontSize: 9.5, fontWeight: FontWeight.w800, color: Colors.white, letterSpacing: 0.4),
                                        ),
                                      ),
                                      const SizedBox(height: 6),
                                    ],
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
                                      banner.actionLabel.isNotEmpty
                                          ? banner.actionLabel
                                          : 'Explore',
                                      style: AppFont.style(
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w700,
                                        color: AppColors.secondary,
                                      ),
                                    ),
                                    const SizedBox(width: 4),
                                    const Icon(
                                      LucideIcons.chevronRight,
                                      size: 13,
                                      color: AppColors.secondary,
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
}
