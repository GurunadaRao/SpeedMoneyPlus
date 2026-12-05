import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/state/app_state.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_text_theme.dart';
import '../providers/home_state.dart';

/// Displays the "Loan Products" heading and up to four featured product tiles
/// in a 2x2 layout: white cards with a green bottom rim, icon chip and
/// bottom-left character art, matching the archive dashboard design.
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

  static const _rimColor = Color(0xFF00785A);
  static const _ink = Color(0xFF0F172A);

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
    final currency = ref.watch(currencyFormatterProvider);
    final borderRadius = BorderRadius.circular(18);
    final textScale = MediaQuery.textScalerOf(context).scale(1.0);
    final cardHeight = 168.0 + (textScale > 1.0 ? (textScale - 1.0) * 56.0 : 0.0);
    final description = product.subtitle.trim();

    // Green base peeking out at bottom/right gives the archive's 3D rim.
    return Container(
      height: cardHeight,
      padding: const EdgeInsets.only(right: 1.5, bottom: 3.5),
      decoration: BoxDecoration(
        color: _rimColor,
        borderRadius: borderRadius,
        boxShadow: [
          BoxShadow(
            color: _ink.withValues(alpha: 0.05),
            offset: const Offset(0, 3),
            blurRadius: 8,
          ),
        ],
      ),
      child: Material(
        color: Colors.white,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: borderRadius,
          side: const BorderSide(color: Color(0xFFE2E8F0)),
        ),
        child: InkWell(
          onTap: onTap,
          splashColor: _rimColor.withValues(alpha: 0.08),
          child: Stack(
            children: [
              Positioned(
                left: 14,
                bottom: 0,
                child: Image.asset(
                  productArtAssets[index % productArtAssets.length],
                  height: 74,
                  cacheHeight: 240,
                  fit: BoxFit.contain,
                  alignment: Alignment.bottomLeft,
                  errorBuilder: (_, _, _) => const SizedBox.shrink(),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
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
                                style: AppFont.style(
                                  fontSize: 14.5,
                                  fontWeight: FontWeight.w700,
                                  color: _ink,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                'Up to ${currency.format(product.maxAmount)}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: AppFont.style(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                  color: const Color(0xFF0A8F63),
                                ).copyWith(
                                  fontFeatures: const [FontFeature.tabularFigures()],
                                ),
                              ),
                              if (description.isNotEmpty) ...[
                                const SizedBox(height: 4),
                                Text(
                                  description,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: AppFont.style(
                                    fontSize: 11.5,
                                    color: AppColors.textMuted,
                                    height: 1.3,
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
                            color: const Color(0xFFEFF4FF),
                            borderRadius: BorderRadius.circular(9),
                          ),
                          alignment: Alignment.center,
                          child: Icon(
                            _iconForProduct(product.title, product.category, index),
                            size: 18,
                            color: const Color(0xFF2F5FD0),
                          ),
                        ),
                      ],
                    ),
                    const Spacer(),
                    const Align(
                      alignment: Alignment.bottomRight,
                      child: Padding(
                        padding: EdgeInsets.only(bottom: 2, right: 2),
                        child: Icon(LucideIcons.chevronRight, size: 18, color: _ink),
                      ),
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
