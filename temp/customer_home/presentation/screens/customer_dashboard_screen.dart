import 'dart:async';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:provider/provider.dart';
import 'package:sm_customer/app/theme/app_colors.dart';
import 'package:sm_customer/app/theme/app_text_theme.dart';
import 'package:sm_customer/core/utils/app_toast.dart';
import 'package:sm_customer/core/utils/responsive_helpers.dart';
import 'package:sm_customer/features/auth/presentation/viewmodels/auth_viewmodel.dart';
import 'package:sm_customer/features/home/presentation/viewmodels/banner_viewmodel.dart';
import 'package:sm_customer/features/home/presentation/widgets/air_india_parallax_card_scroll.dart';
import 'package:sm_customer/features/home/presentation/widgets/dashboard_header.dart';
import 'package:sm_customer/features/loan/presentation/viewmodels/loan_viewmodel.dart';
import 'package:sm_customer/features/notifications/data/push_notification_service.dart';
import 'package:sm_customer/features/products/domain/loan_product.dart';
import 'package:sm_customer/features/products/presentation/viewmodels/product_viewmodel.dart';
import 'package:sm_customer/features/products/presentation/widgets/product_card.dart';
import 'package:sm_loan_core/sm_loan_core.dart';

/// Customer Home Dashboard Screen of SpeedMoney.
///
/// Hierarchy:
/// 1. DashboardHeader (personalized greeting, notifications bell, circular drawer menu button)
/// 2. AirIndiaParallaxCardScroll (60fps parallax banner scroll connected to Admin banners)
/// 3. Loan Products Section (recreated ProductCards with bottom-left image, no emojis/icons, bottom-right shadow)
class CustomerDashboardScreen extends StatefulWidget {
  const CustomerDashboardScreen({super.key});

  @override
  State<CustomerDashboardScreen> createState() =>
      _CustomerDashboardScreenState();
}

class _CustomerDashboardScreenState extends State<CustomerDashboardScreen>
    with WidgetsBindingObserver {
  DateTime? _lastBackPressTime;
  String? _lastLoadedUserId;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      _refreshDashboard(force: false);
      _setupNotifications();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final user = context.watch<AuthViewModel>().currentUser;
    if (user != null && user.id != _lastLoadedUserId) {
      _lastLoadedUserId = user.id;
      _refreshDashboard(force: false);
      _setupNotifications();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _refreshDashboard(force: false);
    }
  }

  Future<void> _setupNotifications() async {
    try {
      final user = context.read<AuthViewModel>().currentUser;
      if (user != null) {
        await PushNotificationService.requestPermission(uid: user.id);
      }
    } catch (e) {
      debugPrint('[CustomerDashboard] Notification setup error: $e');
    }
  }

  Future<void> _refreshDashboard({bool force = false}) async {
    final user = context.read<AuthViewModel>().currentUser;
    final futures = <Future>[
      context.read<BannerViewModel>().fetchBanners(forceLoading: force),
      context.read<ProductViewModel>().fetchProducts(forceLoading: force),
    ];
    if (user != null) {
      futures.add(
        context.read<LoanViewModel>().fetchCustomerApplications(
          user.id,
          forceLoading: force,
        ),
      );
    }
    await Future.wait(futures);
  }

  @override
  Widget build(BuildContext context) {
    final user = context.watch<AuthViewModel>().currentUser;
    final loanVm = context.watch<LoanViewModel>();
    final hasActiveLoan = loanVm.hasPendingApplication;

    final horizontalPadding = ResponsiveHelper.getHorizontalPadding(context);
    final verticalPadding = ResponsiveHelper.getVerticalPadding(context);
    final maxWidth = ResponsiveHelper.getMaxContainerWidth(context);

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        final now = DateTime.now();
        if (_lastBackPressTime == null ||
            now.difference(_lastBackPressTime!) > const Duration(seconds: 2)) {
          _lastBackPressTime = now;
          AppToast.info(context, 'Press back again to exit SpeedMoney');
        } else {
          SystemNavigator.pop();
        }
      },
      child: Scaffold(
        backgroundColor: AppColors.background,
        body: RefreshIndicator(
          onRefresh: () => _refreshDashboard(force: true),
          child: CustomScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // 1. Green theme background component: covers header & upto the carousel only
                    Container(
                      width: double.infinity,
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            Color(0xFF004D3A), // Deep Emerald
                            Color(0xFF00785A), // SpeedMoney Brand Primary
                            Color(0xFF008F6B), // Rich Luminous Green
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
                          // Subtle ambient decorative circle 1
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
                          // Subtle ambient decorative circle 2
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

                          // Foreground Header & Carousel inside the green hero component
                          SafeArea(
                            bottom: false,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Padding(
                                  padding: EdgeInsets.fromLTRB(
                                    horizontalPadding,
                                    verticalPadding,
                                    horizontalPadding,
                                    10,
                                  ),
                                  child: Center(
                                    child: ConstrainedBox(
                                      constraints: BoxConstraints(maxWidth: maxWidth),
                                      child: DashboardHeader(
                                        user: user,
                                        onDarkBackground: true,
                                      ),
                                    ),
                                  ),
                                ),

                                // 16:9 ratio carousel with minor gaps over the margin
                                Center(
                                  child: ConstrainedBox(
                                    constraints: BoxConstraints(maxWidth: maxWidth),
                                    child: const AirIndiaParallaxCardScroll(),
                                  ),
                                ),

                                // Clean minor bottom buffer ending the green component right after carousel
                                const SizedBox(height: 14),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),

                    // 2. Loan Products Section on light neutral background
                    Padding(
                      padding: EdgeInsets.symmetric(
                        horizontal: horizontalPadding,
                        vertical: 24,
                      ),
                      child: Center(
                        child: ConstrainedBox(
                          constraints: BoxConstraints(
                            maxWidth: maxWidth,
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const _LoanProductsSectionHeader(),
                              const SizedBox(height: 14),
                              LoanProductsGrid(hasActiveLoan: hasActiveLoan),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),

              // 3. Powered By footer pinned to the bottom of the screen
              const SliverFillRemaining(
                hasScrollBody: false,
                child: Align(
                  alignment: Alignment.bottomCenter,
                  child: PoweredByFooter(),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Section header matching mockup: "OUR PRODUCTS" in muted slate grey
class _LoanProductsSectionHeader extends StatelessWidget {
  const _LoanProductsSectionHeader();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Text(
        'Loan Products',
        style: AppFont.style(
          fontSize: 13.0,
          fontWeight: FontWeight.w800,
          letterSpacing: 1.2,
          color: const Color(0xFF64748B),
        ),
      ),
    );
  }
}

/// Exact 2x2 "OUR PRODUCTS" services grid dynamically bound to sm-admin products:
/// - Connected directly to ProductViewModel / Firestore loan_products
/// - Displays real product titles and amounts from sm-admin (e.g. "Personal loan - Up to ₹3,04,250", "Home Loan - Up to ₹5,00,000")
/// - Maintains exact 2x2 uniform layout (148dp height, bottom-flushed graphics, 3D bottom-right rim)
class LoanProductsGrid extends StatelessWidget {
  final bool hasActiveLoan;

  const LoanProductsGrid({this.hasActiveLoan = false, super.key});

  void _handleApply(BuildContext context, LoanProductModel product) {
    final loanVm = context.read<LoanViewModel>();
    final activeLoan = loanVm.pendingApplication ??
        loanVm.customerApplications.cast<LoanApplicationEntity?>().firstWhere(
          (app) => app != null && ((app.isDisbursed && !app.isClosed) || app.isOpen),
          orElse: () => null,
        );

    if (activeLoan != null) {
      _showActiveLoanNotice(context, activeLoan, product);
      return;
    }
    context.push(
      '/portal/apply?productId=${Uri.encodeComponent(product.id)}&productType=${Uri.encodeComponent(product.title)}&amount=${product.maxAmount.toStringAsFixed(0)}',
    );
  }

  void _showActiveLoanNotice(
    BuildContext context,
    LoanApplicationEntity activeLoan,
    LoanProductModel product,
  ) {
    final loanRef =
        activeLoan.id.substring(0, min(14, activeLoan.id.length)).toUpperCase();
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
              'You currently have an active loan (#$loanRef) with SpeedMoney.\n\nUnder our single-loan policy, you can explore all loan products freely. New applications for "${product.title}" will open once your current loan is settled.',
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

  IconData _iconForProduct(String title, int index) {
    final lower = title.toLowerCase();
    if (lower.contains('home') || lower.contains('house')) {
      return LucideIcons.home;
    }
    if (lower.contains('salary') || lower.contains('salaried') || lower.contains('work')) {
      return LucideIcons.briefcase;
    }
    if (lower.contains('business') || lower.contains('shop')) {
      return LucideIcons.shoppingBag;
    }
    if (lower.contains('fast') || lower.contains('instant') || lower.contains('gold')) {
      return LucideIcons.zap;
    }
    if (lower.contains('card') || lower.contains('credit')) {
      return LucideIcons.creditCard;
    }
    if (index == 0) return LucideIcons.clock;
    if (index == 1) return LucideIcons.users;
    if (index == 2) return LucideIcons.shoppingBag;
    return LucideIcons.sparkles;
  }

  Widget _illustrationForProduct(LoanProductModel product, int index) {
    final url = product.logoUrl.trim();
    if (url.isNotEmpty && (url.startsWith('http://') || url.startsWith('https://'))) {
      return Image.network(
        url,
        key: ValueKey('product_img_${product.id}_$url'),
        height: 74,
        fit: BoxFit.contain,
        alignment: Alignment.bottomLeft,
        errorBuilder: (_, __, ___) => _fallbackIllustration(index),
      );
    }
    return _fallbackIllustration(index);
  }

  Widget _fallbackIllustration(int index) {
    if (index == 0) {
      return Image.asset(
        'assets/images/illustrations/autopay_phone.png',
        height: 74,
        fit: BoxFit.contain,
        alignment: Alignment.bottomLeft,
      );
    }
    if (index == 1) {
      return Image.asset(
        'assets/images/illustrations/reference_people.png',
        height: 74,
        fit: BoxFit.contain,
        alignment: Alignment.bottomLeft,
      );
    }
    return const SizedBox.shrink();
  }

  Widget _buildProductSlot({
    required BuildContext context,
    required LoanProductModel product,
    required int index,
  }) {
    return _DashboardProductCardItem(
      product: product,
      index: index,
      onTap: () => _handleApply(context, product),
      illustrationBuilder: _illustrationForProduct,
      iconBuilder: _iconForProduct,
    );
  }

  @override
  Widget build(BuildContext context) {
    final productVm = context.watch<ProductViewModel>();
    final products = productVm.products;

    if (productVm.isLoading && products.isEmpty) {
      return Column(
        children: const [
          Row(
            children: [
              Expanded(child: ProductCardSkeleton(height: 168)),
              SizedBox(width: 12),
              Expanded(child: ProductCardSkeleton(height: 168)),
            ],
          ),
          SizedBox(height: 12),
          Row(
            children: [
              Expanded(child: ProductCardSkeleton(height: 168)),
              SizedBox(width: 12),
              Expanded(child: ProductCardSkeleton(height: 168)),
            ],
          ),
        ],
      );
    }

    final displayProducts = products.take(4).toList();

    if (displayProducts.isEmpty) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 16),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: const Color(0xFFE2E8F0)),
        ),
        alignment: Alignment.center,
        child: Text(
          'No loan products available at this time',
          style: AppFont.style(
            fontSize: 13.5,
            fontWeight: FontWeight.w600,
            color: const Color(0xFF64748B),
          ),
        ),
      );
    }

    final rows = <Widget>[];
    for (var i = 0; i < displayProducts.length; i += 2) {
      final pFirst = displayProducts[i];
      final hasSecond = i + 1 < displayProducts.length;
      final pSecond = hasSecond ? displayProducts[i + 1] : null;

      if (rows.isNotEmpty) {
        rows.add(const SizedBox(height: 12));
      }

      rows.add(
        Row(
          children: [
            Expanded(
              child: _buildProductSlot(
                context: context,
                product: pFirst,
                index: i,
              ),
            ),
            const SizedBox(width: 12),
            if (hasSecond)
              Expanded(
                child: _buildProductSlot(
                  context: context,
                  product: pSecond!,
                  index: i + 1,
                ),
              )
            else
              const Spacer(),
          ],
        ),
      );
    }

    return Column(children: rows);
  }
}

/// Individual product tile in the dashboard grid.
/// If its product image has not finished loading into memory, displays the full [ProductCardSkeleton]
/// until ready so the user never sees a bare card with an image loading spinner.
class _DashboardProductCardItem extends StatefulWidget {
  final LoanProductModel product;
  final int index;
  final VoidCallback onTap;
  final Widget? Function(LoanProductModel product, int index) illustrationBuilder;
  final IconData Function(String title, int index) iconBuilder;

  const _DashboardProductCardItem({
    required this.product,
    required this.index,
    required this.onTap,
    required this.illustrationBuilder,
    required this.iconBuilder,
  });

  @override
  State<_DashboardProductCardItem> createState() => _DashboardProductCardItemState();
}

class _DashboardProductCardItemState extends State<_DashboardProductCardItem> {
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
  void didUpdateWidget(covariant _DashboardProductCardItem oldWidget) {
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
    if (!_isImageReady) {
      return const ProductCardSkeleton(height: 168);
    }

    final product = widget.product;
    final index = widget.index;
    final borderRadius = BorderRadius.circular(18);
    final hasImageGraphic = product.logoUrl.trim().isNotEmpty || index < 2;

    final cs = Theme.of(context).colorScheme;
    final textScale = MediaQuery.textScalerOf(context).scale(1.0);
    final cardHeight = 168.0 + (textScale > 1.0 ? (textScale - 1.0) * 56.0 : 0.0);

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: widget.onTap,
        borderRadius: borderRadius,
        splashColor: cs.primary.withValues(alpha: 0.08),
        child: Container(
          height: cardHeight,
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: cs.surfaceContainerLowest,
            borderRadius: borderRadius,
            border: Border.all(
              color: cs.outlineVariant,
              width: 1.0,
            ),
            boxShadow: [
              BoxShadow(
                color: cs.shadow.withValues(alpha: 0.04),
                offset: const Offset(0, 3),
                blurRadius: 8,
              ),
            ],
          ),
          child: Stack(
            children: [
              if (hasImageGraphic)
                Positioned(
                  left: 14,
                  bottom: 0,
                  child: widget.illustrationBuilder(product, index) ?? const SizedBox.shrink(),
                ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                product.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.titleSmall?.copyWith(
                                      fontWeight: FontWeight.w700,
                                      color: cs.onSurface,
                                    ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                'Up to ${product.maxAmountLabel}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                                      fontWeight: FontWeight.w600,
                                      color: cs.primary,
                                      fontFeatures: const [FontFeature.tabularFigures()],
                                    ),
                              ),
                              if (product.description.trim().isNotEmpty) ...[
                                const SizedBox(height: 3),
                                Text(
                                  product.description.trim(),
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                                        fontSize: 11,
                                        color: cs.onSurfaceVariant,
                                      ),
                                ),
                              ],
                            ],
                          ),
                        ),
                        const SizedBox(width: 6),
                        Container(
                          width: 32,
                          height: 32,
                          decoration: BoxDecoration(
                            color: cs.primaryContainer,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          alignment: Alignment.center,
                          child: Icon(
                            widget.iconBuilder(product.title, index),
                            size: 18,
                            color: cs.primary,
                          ),
                        ),
                      ],
                    ),
                    const Spacer(),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        if (!hasImageGraphic)
                          Flexible(
                            child: widget.illustrationBuilder(product, index) ?? const SizedBox.shrink(),
                          )
                        else
                          const SizedBox.shrink(),
                        Padding(
                          padding: const EdgeInsets.only(bottom: 2, right: 2),
                          child: Icon(
                            LucideIcons.chevronRight,
                            size: 18,
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Brand "POWERED BY" footer tag pinned to the absolute bottom/end of the screen.
class PoweredByFooter extends StatelessWidget {
  const PoweredByFooter({super.key});

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    return Padding(
      padding: EdgeInsets.only(
        top: 24,
        bottom: bottomInset > 0 ? bottomInset + 20 : 34,
      ),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'POWERED BY',
              style: AppFont.style(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                letterSpacing: 2.2,
                color: const Color(0xFF94A3B8),
              ),
            ),
            const SizedBox(height: 5),
            Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: 'SpeedMoney',
                    style: AppFont.style(
                      fontSize: 18.5,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.4,
                      color: AppColors.primary,
                    ),
                  ),
                  TextSpan(
                    text: ' Plus',
                    style: AppFont.style(
                      fontSize: 18.5,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.4,
                      color: const Color(0xFF64748B),
                    ),
                  ),
                ],
              ),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}
