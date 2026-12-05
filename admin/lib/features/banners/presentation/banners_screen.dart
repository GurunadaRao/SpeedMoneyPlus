import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/auth/admin_permissions.dart';
import '../../../core/router/app_routes.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/ui/index.dart';
import '../../../core/widgets/async_view.dart';
import '../../auth/presentation/auth_providers.dart';
import '../data/banners_repository.dart';
import '../domain/banner_models.dart';

/// Home banners list (archive: AdminBannersScreen). Cards show the picture, badge, text, button and a live switch.
class BannersScreen extends ConsumerWidget {
  const BannersScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final banners = ref.watch(bannersProvider);
    final canEdit = roleCan(ref.watch(adminProfileProvider).value?.role, AdminPermission.contentManage);
    final pad = MediaQuery.sizeOf(context).width < 600 ? 16.0 : 24.0;

    return RefreshIndicator(
      onRefresh: () => ref.refresh(bannersProvider.future),
      child: AsyncView<List<HomeBanner>>(
        value: banners,
        onRetry: () => ref.invalidate(bannersProvider),
        data: (list) => ListView(
          padding: EdgeInsets.all(pad),
          children: [
            AppListHeader(
              title: 'PROMOTIONAL BANNERS (${list.length})',
              action: canEdit && list.isNotEmpty
                  ? AppButton(label: 'New banner', icon: LucideIcons.plus, onPressed: () => context.push(AppRoutes.bannerCreate))
                  : null,
            ),
            const SizedBox(height: 16),
            if (list.isEmpty)
              _EmptyBanners(canEdit: canEdit)
            else
              for (final b in list) ...[
                _BannerCard(banner: b, canEdit: canEdit),
                const SizedBox(height: 12),
              ],
          ],
        ),
      ),
    );
  }
}

class _EmptyBanners extends StatelessWidget {
  const _EmptyBanners({required this.canEdit});

  final bool canEdit;

  @override
  Widget build(BuildContext context) {
    return AppEmptyState(
      icon: LucideIcons.images,
      title: 'No Banners Found',
      description: 'Create and upload carousel banners for the customer home screen.',
      actionLabel: canEdit ? 'Add First Banner' : null,
      actionIcon: LucideIcons.plus,
      onAction: canEdit ? () => context.push(AppRoutes.bannerCreate) : null,
    );
  }
}

class _BannerCard extends ConsumerStatefulWidget {
  const _BannerCard({required this.banner, required this.canEdit});

  final HomeBanner banner;
  final bool canEdit;

  @override
  ConsumerState<_BannerCard> createState() => _BannerCardState();
}

class _BannerCardState extends ConsumerState<_BannerCard> {
  bool _busy = false;

  HomeBanner get b => widget.banner;

  BannerDraft _draft({required bool active}) => BannerDraft(
      title: b.title, subtitle: b.subtitle, badgeText: b.badgeText, ctaLabel: b.ctaLabel, ctaRoute: b.ctaRoute, active: active, order: b.order);

  Future<void> _toggle(bool value) async {
    if (value && !b.hasImage) return AppToast.error(context, 'Upload a picture before showing this banner.');
    setState(() => _busy = true);
    try {
      await ref.read(bannersRepositoryProvider).update(b.bannerId, _draft(active: value));
      ref.invalidate(bannersProvider);
      if (mounted) AppToast.success(context, value ? 'Banner is live' : 'Banner hidden');
    } catch (e) {
      if (mounted) AppToast.error(context, errorText(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _delete() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Banner?'),
        content: Text('Are you sure you want to delete "${b.title}"?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(backgroundColor: Theme.of(ctx).colorScheme.error, foregroundColor: Theme.of(ctx).colorScheme.onError),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await ref.read(bannersRepositoryProvider).delete(b.bannerId);
      ref.invalidate(bannersProvider);
      if (mounted) AppToast.success(context, 'Banner removed');
    } catch (e) {
      if (mounted) AppToast.error(context, errorText(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final repo = ref.watch(bannersRepositoryProvider);
    final thumb = _Thumb(url: b.imageUrl == null ? null : repo.imageUrl(b.imageUrl!), active: b.active);
    final cta = b.ctaRoute == null ? 'No button' : 'CTA: ${b.ctaLabel} → ${bannerDestinations[b.ctaRoute] ?? b.ctaRoute}';
    final ctaText = Text(cta,
        maxLines: 1, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.labelMedium?.copyWith(color: Theme.of(context).colorScheme.primary));
    final details = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (b.badgeText.isNotEmpty) ...[_BadgePill(b.badgeText), const SizedBox(height: 6)],
        Text(b.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
        if (b.subtitle.isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(b.subtitle, maxLines: 2, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
        ],
      ],
    );
    final status = Column(mainAxisSize: MainAxisSize.min, children: [
      Switch(value: b.active, activeThumbColor: AppColors.secondary, onChanged: widget.canEdit && !_busy ? _toggle : null),
      Text(b.active ? 'Active' : 'Hidden',
          style: Theme.of(context).textTheme.labelMedium?.copyWith(color: b.active ? Theme.of(context).colorScheme.secondary : Theme.of(context).colorScheme.onSurfaceVariant)),
    ]);
    final actions = [
      IconButton(
        icon: const Icon(LucideIcons.pencil, size: 18),
        color: AppColors.primary,
        tooltip: 'Edit Banner',
        onPressed: () => context.push(AppRoutes.bannerEdit(b.bannerId), extra: b),
      ),
      IconButton(
        icon: const Icon(LucideIcons.trash2, size: 18),
        color: AppColors.danger,
        tooltip: 'Delete Banner',
        onPressed: _delete,
      ),
    ];

    return AppCard(
      padding: const EdgeInsets.all(16),
      child: LayoutBuilder(builder: (context, c) {
        if (c.maxWidth < 540) {
          return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              thumb,
              const SizedBox(width: 12),
              Expanded(child: details),
              const SizedBox(width: 8),
              status,
            ]),
            const SizedBox(height: 10),
            const Divider(height: 1),
            const SizedBox(height: 6),
            Row(children: [Expanded(child: ctaText), if (widget.canEdit) ...actions]),
          ]);
        }
        return Row(children: [
          thumb,
          const SizedBox(width: 16),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [details, const SizedBox(height: 8), ctaText])),
          const SizedBox(width: 16),
          status,
          if (widget.canEdit) ...[const SizedBox(width: 8), ...actions],
        ]);
      }),
    );
  }
}

/// Picture preview (archive: the icon tile). Falls back to an image icon until a picture is uploaded.
class _Thumb extends StatelessWidget {
  const _Thumb({required this.url, required this.active});

  final String? url;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final fallback = Icon(LucideIcons.image, size: 24, color: active ? AppColors.primary : AppColors.textMuted);
    return Container(
      width: 88,
      height: 56,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: active ? AppColors.primaryContainer : AppColors.surfaceContainer,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
      ),
      child: url == null ? fallback : Image.network(url!, fit: BoxFit.cover, errorBuilder: (_, _, _) => fallback),
    );
  }
}

class _BadgePill extends StatelessWidget {
  const _BadgePill(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Align(alignment: Alignment.centerLeft, child: AppBadge(label: text, tone: AppBadgeTone.success));
}
