import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../network/api_client.dart';
import '../theme/app_colors.dart';
import 'app_state_view.dart';
export 'app_state_view.dart' show AppStateKind, AppStateView;

/// Standard page padding and gap between stacked blocks.
const double kPagePadding = 16;
const double kGap = 12;

void showMessage(BuildContext context, String text) =>
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

String errorText(Object e) => e is ApiException ? e.message : 'Something went wrong. Please try again.';

/// First letter of a name for an avatar; `?` when blank.
String initialOf(String name) => name.trim().isEmpty ? '?' : name.trim().characters.first.toUpperCase();

/// A page with a title, a back arrow and a scrolling body, with an optional pinned bottom action.
class ScreenPage extends StatelessWidget {
  const ScreenPage({super.key, required this.title, required this.children, this.onRefresh, this.bottom});
  final String title;
  final List<Widget> children;
  final Future<void> Function()? onRefresh;
  final Widget? bottom;

  @override
  Widget build(BuildContext context) {
    final list = ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.all(kPagePadding).copyWith(bottom: 32),
      children: children,
    );
    return Scaffold(
      appBar: AppBar(title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis)),
      body: onRefresh == null ? list : RefreshIndicator(onRefresh: onRefresh!, child: list),
      bottomNavigationBar: bottom == null ? null : BottomActionBar(child: bottom!),
    );
  }
}

/// Primary action pinned above the system bar, separated by a hairline.
class BottomActionBar extends StatelessWidget {
  const BottomActionBar({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => DecoratedBox(
        decoration: const BoxDecoration(
          color: AppColors.surface,
          border: Border(top: BorderSide(color: AppColors.surfaceContainerLow)),
        ),
        child: SafeArea(top: false, child: Padding(padding: const EdgeInsets.all(kPagePadding), child: child)),
      );
}

/// Scrolling list body for tab screens (they sit inside the shell, so no app bar).
class TabPage extends StatelessWidget {
  const TabPage({super.key, required this.children, required this.onRefresh});
  final List<Widget> children;
  final Future<void> Function() onRefresh;

  @override
  Widget build(BuildContext context) => RefreshIndicator(
        onRefresh: onRefresh,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.all(kPagePadding).copyWith(bottom: 32),
          children: children,
        ),
      );
}

/// Rounded, bordered card (same surface as the customer app's `AppCard`).
class Panel extends StatelessWidget {
  const Panel({super.key, required this.child, this.onTap, this.padding = const EdgeInsets.all(kPagePadding)});
  final Widget child;
  final VoidCallback? onTap;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(AppColors.radiusM);
    return Padding(
      padding: const EdgeInsets.only(bottom: kGap),
      child: Material(
        color: AppColors.surface,
        shape: RoundedRectangleBorder(borderRadius: radius, side: BorderSide(color: AppColors.border.withValues(alpha: 0.6))),
        clipBehavior: Clip.antiAlias,
        child: InkWell(onTap: onTap, child: Padding(padding: padding, child: child)),
      ),
    );
  }
}

/// A card row: title, optional subtitle, optional trailing widget. Never overflows.
class ListRow extends StatelessWidget {
  const ListRow({super.key, required this.title, this.subtitle, this.trailing, this.leading, this.onTap});
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final IconData? leading;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Panel(
      onTap: onTap,
      child: Row(children: [
        if (leading != null) ...[Icon(leading, color: AppColors.textSecondary), const SizedBox(width: kGap)],
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: t.titleMedium, maxLines: 2, overflow: TextOverflow.ellipsis),
            if (subtitle != null) ...[
              const SizedBox(height: 2),
              Text(subtitle!, style: t.bodyMedium?.copyWith(color: AppColors.textSecondary), maxLines: 4, overflow: TextOverflow.ellipsis),
            ],
          ]),
        ),
        if (trailing != null) ...[const SizedBox(width: kGap), Flexible(flex: 0, child: trailing!)],
        if (onTap != null && trailing == null) ...[const SizedBox(width: 8), const Icon(Icons.chevron_right, color: AppColors.textMuted)],
      ]),
    );
  }
}

class SectionLabel extends StatelessWidget {
  const SectionLabel(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 8, 4, 8),
        child: Text(text, style: Theme.of(context).textTheme.titleMedium, maxLines: 2, overflow: TextOverflow.ellipsis),
      );
}

class InfoRow extends StatelessWidget {
  const InfoRow(this.label, this.value, {super.key, this.emphasize = false});
  final String label;
  final String value;
  final bool emphasize;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Flexible(child: Text(label, style: t.bodyMedium?.copyWith(color: AppColors.textSecondary))),
        const SizedBox(width: kGap),
        Flexible(
          child: Text(
            value,
            textAlign: TextAlign.end,
            style: emphasize ? t.titleMedium : t.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
          ),
        ),
      ]),
    );
  }
}

/// Small pill badge: green by default, red when [warn].
class StatusChip extends StatelessWidget {
  const StatusChip(this.text, {super.key, this.warn = false});
  final String text;
  final bool warn;

  @override
  Widget build(BuildContext context) {
    final fg = warn ? AppColors.error : AppColors.primaryDark;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: warn ? AppColors.error.withValues(alpha: 0.1) : AppColors.primarySubtle,
        borderRadius: BorderRadius.circular(AppColors.radiusPill),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.labelMedium?.copyWith(color: fg)),
      ),
    );
  }
}

/// Inline validation / server error.
class ErrorText extends StatelessWidget {
  const ErrorText(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: kGap),
        child: Text(text, style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: AppColors.error)),
      );
}

/// Small spinner for use inside a button while busy.
class ButtonSpinner extends StatelessWidget {
  const ButtonSpinner({super.key});

  @override
  Widget build(BuildContext context) =>
      const SizedBox(height: 22, width: 22, child: CircularProgressIndicator(strokeWidth: 2.5, color: AppColors.onPrimary));
}

class EmptyState extends StatelessWidget {
  const EmptyState(this.message, {super.key, this.kind = AppStateKind.empty, this.compact = false});
  final String message;
  final AppStateKind kind;
  final bool compact;

  @override
  Widget build(BuildContext context) => AppStateView(
        kind: kind,
        message: message,
        compact: compact,
      );
}

/// Renders an [AsyncValue] as loading / error with retry / data.
class AsyncBody<T> extends StatelessWidget {
  const AsyncBody({super.key, required this.value, required this.data, this.onRetry});
  final AsyncValue<T> value;
  final Widget Function(T) data;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) => value.when(
        data: data,
        loading: () => const Padding(padding: EdgeInsets.all(32), child: Center(child: CircularProgressIndicator())),
        error: (e, _) {
          final isOffline = e is ApiException && e.status == 0;
          return Panel(
            child: AppStateView(
              kind: isOffline ? AppStateKind.offline : AppStateKind.error,
              message: errorText(e),
              compact: true,
              action: onRetry != null ? TextButton(onPressed: onRetry, child: const Text('Try again')) : null,
            ),
          );
        },
      );
}
