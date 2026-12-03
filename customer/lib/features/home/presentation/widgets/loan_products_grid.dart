import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/state/app_state.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_text_theme.dart';
import '../providers/home_state.dart';

/// Displays the "Loan Products" heading and up to four featured product tiles
/// in a 2x2 layout with shimmer skeletons and bottom-left illustrations,
/// matching the archive dashboard design.
class LoanProductsGrid extends ConsumerWidget {
  const LoanProductsGrid({
    super.key,
    required this.products,
    required this.isLoading,
    required this.onProductTap,
  });

  final List<LoanProductSummary> products;
  final bool isLoading;
  final ValueChanged<LoanProductSummary> onProductTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final visibleProducts = products.take(4).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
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
        ),
        const SizedBox(height: 14),
        if (isLoading && visibleProducts.isEmpty)
          const Column(
            children: [
              Row(
                children: [
                  Expanded(child: _ProductCardSkeleton(height: 168)),
                  SizedBox(width: 12),
                  Expanded(child: _ProductCardSkeleton(height: 168)),
                ],
              ),
              SizedBox(height: 12),
              Row(
                children: [
                  Expanded(child: _ProductCardSkeleton(height: 168)),
                  SizedBox(width: 12),
                  Expanded(child: _ProductCardSkeleton(height: 168)),
                ],
              ),
            ],
          )
        else if (visibleProducts.isEmpty)
          Container(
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
          )
        else
          _buildProductRows(visibleProducts),
      ],
    );
  }

  Widget _buildProductRows(List<LoanProductSummary> displayProducts) {
    final rows = <Widget>[];
    for (var i = 0; i < displayProducts.length; i += 2) {
      final hasSecond = i + 1 < displayProducts.length;
      if (rows.isNotEmpty) rows.add(const SizedBox(height: 12));
      rows.add(
        Row(
          children: [
            Expanded(
              child: _LoanProductTile(
                product: displayProducts[i],
                index: i,
                onTap: () => onProductTap(displayProducts[i]),
              ),
            ),
            const SizedBox(width: 12),
            if (hasSecond)
              Expanded(
                child: _LoanProductTile(
                  product: displayProducts[i + 1],
                  index: i + 1,
                  onTap: () => onProductTap(displayProducts[i + 1]),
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

class _LoanProductTile extends ConsumerWidget {
  const _LoanProductTile({
    required this.product,
    required this.index,
    required this.onTap,
  });

  final LoanProductSummary product;
  final int index;
  final VoidCallback onTap;

  static const _illustrations = [
    'assets/images/illustrations/product_badge_1.png',
    'assets/images/illustrations/product_badge_2.png',
    'assets/images/illustrations/product_badge_3.png',
    'assets/images/illustrations/product_badge_4.png',
  ];

  static const _cardGradients = [
    [Color(0xFF0B2545), Color(0xFF044E3B)],
    [Color(0xFF134074), Color(0xFF065F46)],
    [Color(0xFF1E293B), Color(0xFF064E3B)],
    [Color(0xFF0F2B48), Color(0xFF004D3A)],
  ];

  IconData _iconForProduct(String title, String category, int idx) {
    final lower = '${title.toLowerCase()} ${category.toLowerCase()}';
    if (lower.contains('home') || lower.contains('house')) return LucideIcons.home;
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
    if (idx == 0) return LucideIcons.clock;
    if (idx == 1) return LucideIcons.users;
    if (idx == 2) return LucideIcons.shoppingBag;
    return LucideIcons.sparkles;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cs = Theme.of(context).colorScheme;
    final currency = ref.watch(currencyFormatterProvider);
    final borderRadius = BorderRadius.circular(18);
    final textScale = MediaQuery.textScalerOf(context).scale(1.0);
    final cardHeight = 168.0 + (textScale > 1.0 ? (textScale - 1.0) * 56.0 : 0.0);
    final illustration = _illustrations[index % _illustrations.length];
    final gradient = _cardGradients[index % _cardGradients.length];

    return Container(
      height: cardHeight,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: gradient,
        ),
        borderRadius: borderRadius,
        boxShadow: [
          BoxShadow(
            color: cs.shadow.withValues(alpha: 0.12),
            offset: const Offset(0, 4),
            blurRadius: 12,
          ),
        ],
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          // 1. Full-bleed background illustration
          Positioned.fill(
            child: Image.asset(
              illustration,
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => const SizedBox.shrink(),
            ),
          ),

          // 2. Dark scrim overlay for crisp foreground readability
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  stops: const [0.0, 0.45, 1.0],
                  colors: [
                    Colors.black.withValues(alpha: 0.10),
                    const Color(0xFF0B2545).withValues(alpha: 0.48),
                    const Color(0xFF041C16).withValues(alpha: 0.92),
                  ],
                ),
              ),
            ),
          ),

          // 3. Title + remaining metadata as overlay
          Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: onTap,
              borderRadius: borderRadius,
              splashColor: Colors.white.withValues(alpha: 0.14),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        Container(
                          width: 30,
                          height: 30,
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.18),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: Colors.white.withValues(alpha: 0.25),
                            ),
                          ),
                          alignment: Alignment.center,
                          child: Icon(
                            _iconForProduct(product.title, product.category, index),
                            size: 16,
                            color: Colors.white,
                          ),
                        ),
                      ],
                    ),
                    const Spacer(),
                    Text(
                      product.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppFont.style(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                        letterSpacing: -0.2,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Up to ${currency.format(product.maxAmount)}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppFont.style(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              color: const Color(0xFF5ED6A4),
                            ).copyWith(
                              fontFeatures: const [FontFeature.tabularFigures()],
                            ),
                          ),
                        ),
                        const Icon(
                          LucideIcons.chevronRight,
                          size: 17,
                          color: Colors.white,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ProductCardSkeleton extends StatefulWidget {
  const _ProductCardSkeleton({this.height});

  final double? height;

  @override
  State<_ProductCardSkeleton> createState() => _ProductCardSkeletonState();
}

class _ProductCardSkeletonState extends State<_ProductCardSkeleton>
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
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: borderRadius,
            border: Border.all(color: const Color(0xFFE2E8F0)),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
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
                        Container(
                          width: 88,
                          height: 14,
                          decoration: BoxDecoration(
                            color: baseColor,
                            borderRadius: BorderRadius.circular(4),
                          ),
                        ),
                        const SizedBox(height: 6),
                        Container(
                          width: 60,
                          height: 11,
                          decoration: BoxDecoration(
                            color: highlightColor,
                            borderRadius: BorderRadius.circular(4),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: const Color(0xFFEFF6FF).withValues(alpha: opacity),
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                ],
              ),
              const Spacer(),
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Container(
                    width: 64,
                    height: 48,
                    decoration: BoxDecoration(
                      color: baseColor,
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                  Container(
                    width: 18,
                    height: 18,
                    decoration: BoxDecoration(
                      color: baseColor,
                      shape: BoxShape.circle,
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
