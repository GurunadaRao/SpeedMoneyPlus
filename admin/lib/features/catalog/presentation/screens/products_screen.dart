import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/auth/admin_permissions.dart';
import '../../../../core/format/money.dart';
import '../../../../core/router/app_routes.dart';
import '../../../../core/theme/app_tokens.dart';
import '../../../../core/ui/index.dart';
import '../../../../core/widgets/async_view.dart';
import '../../../auth/presentation/auth_providers.dart';
import '../../domain/catalog_models.dart';
import '../catalog_providers.dart';

/// Loan products (archive: AdminProductsScreen): count header + "Add loan product", search, and a responsive grid of
/// product cards (status, title, "Up to …", rate tiers, Edit Product). Staff with `products.write` can create and edit.
class ProductsScreen extends ConsumerStatefulWidget {
  const ProductsScreen({super.key});

  @override
  ConsumerState<ProductsScreen> createState() => _ProductsScreenState();
}

class _ProductsScreenState extends ConsumerState<ProductsScreen> {
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final products = ref.watch(productsProvider);
    final canWrite = roleCan(ref.watch(adminProfileProvider).value?.role, AdminPermission.productsWrite);
    final pad = MediaQuery.sizeOf(context).width < 600 ? 16.0 : 24.0;

    return AsyncView<List<LoanProduct>>(
      value: products,
      onRetry: () => ref.invalidate(productsProvider),
      data: (all) {
        final q = _search.text.trim().toLowerCase();
        final list = q.isEmpty ? all : all.where((p) => p.title.toLowerCase().contains(q) || p.description.toLowerCase().contains(q)).toList();
        return RefreshIndicator(
          onRefresh: () async {
            ref.invalidate(productsProvider);
            await ref.read(productsProvider.future);
          },
          child: CustomScrollView(slivers: [
            SliverPadding(
              padding: EdgeInsets.fromLTRB(pad, pad, pad, 12),
              sliver: SliverToBoxAdapter(
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  AppListHeader(
                    title: 'LOAN PRODUCTS (${all.length})',
                    action: canWrite
                        ? AppButton(
                            label: 'Add loan product',
                            icon: LucideIcons.plus,
                            onPressed: () => context.go(AppRoutes.productCreate),
                          )
                        : null,
                  ),
                  const SizedBox(height: 16),
                  AppTextField(
                    label: 'Search products',
                    controller: _search,
                    prefixIcon: LucideIcons.search,
                    onChanged: (_) => setState(() {}),
                  ),
                ]),
              ),
            ),
            if (list.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: Center(
                  child: AppEmptyState(
                    icon: LucideIcons.package,
                    title: q.isNotEmpty ? 'No Matching Products' : 'No Loan Products Found',
                    description: q.isNotEmpty ? 'Try another name.' : 'Create a product so customers can apply.',
                  ),
                ),
              )
            else
              SliverPadding(
                padding: EdgeInsets.fromLTRB(pad, 0, pad, 24),
                sliver: SliverGrid(
                  gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 360,
                    mainAxisSpacing: 16,
                    crossAxisSpacing: 16,
                    mainAxisExtent: 240 * MediaQuery.textScalerOf(context).scale(10).clamp(10, 18) / 10,
                  ),
                  delegate: SliverChildBuilderDelegate(
                    (context, i) => ProductCard(
                      product: list[i],
                      onEdit: canWrite ? () => context.go(AppRoutes.productEdit(list[i].productId), extra: list[i]) : null,
                    ),
                    childCount: list.length,
                  ),
                ),
              ),
          ]),
        );
      },
    );
  }
}

/// One product (archive: _AdminProductCard, no-image variant).
class ProductCard extends StatelessWidget {
  const ProductCard({super.key, required this.product, this.onEdit});

  final LoanProduct product;
  final VoidCallback? onEdit;

  @override
  Widget build(BuildContext context) {
    final p = product;
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final (label, tone) = switch (p.status) {
      'live' => ('ACTIVE', AppBadgeTone.success),
      'draft' => ('DRAFT', AppBadgeTone.warning),
      _ => ('RETIRED', AppBadgeTone.neutral),
    };
    final rates = ([...p.tiers]..sort((a, b) => a.tenureMonths.compareTo(b.tenureMonths)))
        .map((t) => '${t.tenureMonths}m @ ${formatBps(t.flatRateBps)}')
        .join('  ·  ');
    return AppCard(
      onTap: onEdit,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Align(alignment: Alignment.centerLeft, child: AppBadge(label: label, tone: tone)),
        const Spacer(),
        Text(p.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleMedium),
        const SizedBox(height: AppSpacing.xxs),
        Text('Up to ${formatPaise(p.maxAmountPaise)}',
            style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600, color: theme.colorScheme.onSurface)),
        const SizedBox(height: AppSpacing.xxs),
        Text(rates, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall?.copyWith(color: muted)),
        if (onEdit != null) ...[
          const SizedBox(height: AppSpacing.sm),
          AppButton(
            label: 'Edit Product',
            icon: LucideIcons.pencil,
            variant: AppButtonVariant.tonal,
            size: AppButtonSize.sm,
            expanded: true,
            onPressed: onEdit,
          ),
        ],
      ]),
    );
  }
}
