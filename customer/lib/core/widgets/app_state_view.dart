import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/app_colors.dart';
import '../theme/app_text_theme.dart';

enum AppStateKind {
  empty,
  noResults,
  error,
  offline,
  notFound,
  emptyInbox,
  emptyDocuments,
  accessDenied,
  confirmed,
}

const _stateAssets = <AppStateKind, String>{
  AppStateKind.empty: 'assets/images/states/state_empty.png',
  AppStateKind.noResults: 'assets/images/states/state_no_results.png',
  AppStateKind.error: 'assets/images/states/state_error.png',
  AppStateKind.offline: 'assets/images/states/state_offline.png',
  AppStateKind.notFound: 'assets/images/states/state_404.png',
  AppStateKind.emptyInbox: 'assets/images/states/state_empty_inbox.png',
  AppStateKind.emptyDocuments: 'assets/images/states/state_empty_docs.png',
  AppStateKind.accessDenied: 'assets/images/states/state_access_denied.png',
  AppStateKind.confirmed: 'assets/images/states/state_success.png',
};

/// Pre-warms core state PNGs in Flutter's [ImageCache] so empty/error views render with zero decode delay.
Future<void> precacheStateIllustrations(BuildContext context) async {
  for (final path in _stateAssets.values) {
    if (!context.mounted) return;
    await precacheImage(AssetImage(path), context).catchError((_) {});
  }
}

/// Low-latency, zero-highlight illustrated state view for empty, offline, error, and 404 screens.
class AppStateView extends StatelessWidget {
  const AppStateView({
    super.key,
    required this.kind,
    required this.title,
    this.message,
    this.fallbackIcon,
    this.action,
    this.compact = false,
  });

  final AppStateKind kind;
  final String title;
  final String? message;
  final IconData? fallbackIcon;
  final Widget? action;
  final bool compact;

  IconData get _defaultIcon => switch (kind) {
        AppStateKind.offline => LucideIcons.wifiOff,
        AppStateKind.error => LucideIcons.circleAlert,
        AppStateKind.notFound => LucideIcons.fileQuestionMark,
        AppStateKind.emptyInbox => LucideIcons.bell,
        AppStateKind.emptyDocuments => LucideIcons.fileText,
        AppStateKind.accessDenied => LucideIcons.shieldAlert,
        AppStateKind.confirmed => LucideIcons.circleCheck,
        AppStateKind.noResults => LucideIcons.searchX,
        AppStateKind.empty => LucideIcons.inbox,
      };

  @override
  Widget build(BuildContext context) {
    final imgHeight = compact ? 104.0 : 148.0;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final cachePx = (imgHeight * dpr).round().clamp(104, 512);

    return Center(
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: 32,
          vertical: compact ? 20 : 40,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ExcludeFocus(
              child: RepaintBoundary(
                child: SizedBox(
                  height: imgHeight,
                  child: Image.asset(
                    _stateAssets[kind]!,
                    fit: BoxFit.contain,
                    gaplessPlayback: true,
                    filterQuality: FilterQuality.medium,
                    cacheWidth: cachePx,
                    errorBuilder: (_, _, _) => Container(
                      width: 64,
                      height: 64,
                      decoration: const BoxDecoration(
                        color: AppColors.primarySubtle,
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        fallbackIcon ?? _defaultIcon,
                        color: AppColors.primary,
                        size: 28,
                      ),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 18),
            Text(
              title,
              textAlign: TextAlign.center,
              style: AppFont.style(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: AppColors.secondary,
              ),
            ),
            if (message != null && message!.trim().isNotEmpty) ...[
              const SizedBox(height: 6),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 360),
                child: Text(
                  message!,
                  textAlign: TextAlign.center,
                  style: AppFont.style(
                    fontSize: 13.5,
                    color: AppColors.textSecondary,
                    height: 1.4,
                  ),
                ),
              ),
            ],
            if (action != null) ...[
              const SizedBox(height: 20),
              action!,
            ],
          ],
        ),
      ),
    );
  }
}
