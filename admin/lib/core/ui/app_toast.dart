import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../theme/app_color_scheme.dart';
import '../theme/app_semantic_colors.dart';
import '../theme/app_tokens.dart';

enum ToastType { success, error, warning, info }

/// Transient confirmation or error message, styled as a Material 3 snackbar (inverse surface, radius 4, text
/// first). It lives in the root overlay on purpose: a `SnackBar` is drawn under dialogs and bottom sheets, so
/// a message raised from inside a sheet would be hidden. One message at a time; tap to dismiss.
///
/// The `title` parameter is accepted for old call sites and ignored: say what happened in the message.
class AppToast {
  AppToast._();

  static OverlayEntry? _activeEntry;
  static Timer? _dismissTimer;

  static void show(
    BuildContext context, {
    required String message,
    String? title,
    ToastType type = ToastType.info,
    Duration? duration,
  }) {
    _activeEntry?.remove();
    _activeEntry = null;
    _dismissTimer?.cancel();

    final overlay = Overlay.of(context, rootOverlay: true);

    late OverlayEntry entry;
    entry = OverlayEntry(
      builder: (context) => _ToastWidget(
        message: message,
        type: type,
        onDismiss: () {
          if (_activeEntry == entry) {
            _activeEntry?.remove();
            _activeEntry = null;
            _dismissTimer?.cancel();
          }
        },
      ),
    );

    _activeEntry = entry;
    overlay.insert(entry);

    _dismissTimer = Timer(duration ?? _defaultDuration(type), () {
      if (_activeEntry == entry) {
        _activeEntry?.remove();
        _activeEntry = null;
      }
    });
  }

  /// Errors stay longer so they can be read.
  static Duration _defaultDuration(ToastType type) => switch (type) {
        ToastType.error => const Duration(seconds: 6),
        ToastType.warning => const Duration(seconds: 5),
        ToastType.success || ToastType.info => const Duration(seconds: 4),
      };

  static void success(BuildContext context, String message, {String? title, Duration? duration}) =>
      show(context, message: message, type: ToastType.success, duration: duration);

  static void error(BuildContext context, String message, {String? title, Duration? duration}) =>
      show(context, message: message, type: ToastType.error, duration: duration);

  static void warning(BuildContext context, String message, {String? title, Duration? duration}) =>
      show(context, message: message, type: ToastType.warning, duration: duration);

  static void info(BuildContext context, String message, {String? title, Duration? duration}) =>
      show(context, message: message, type: ToastType.info, duration: duration);
}

class _ToastWidget extends StatefulWidget {
  final String message;
  final ToastType type;
  final VoidCallback onDismiss;

  const _ToastWidget({required this.message, required this.type, required this.onDismiss});

  @override
  State<_ToastWidget> createState() => _ToastWidgetState();
}

class _ToastWidgetState extends State<_ToastWidget> with SingleTickerProviderStateMixin {
  late final AnimationController _controller =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 200));
  late final Animation<double> _fade = CurvedAnimation(parent: _controller, curve: Curves.easeOut);
  late final Animation<Offset> _slide = Tween<Offset>(begin: const Offset(0, -0.3), end: Offset.zero)
      .animate(CurvedAnimation(parent: _controller, curve: Curves.easeOutCubic));
  bool _reducedMotion = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reducedMotion = MediaQuery.disableAnimationsOf(context);
    if (_reducedMotion) {
      _controller.value = 1;
    } else if (_controller.status == AnimationStatus.dismissed) {
      _controller.forward();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _dismiss() async {
    if (!_reducedMotion) await _controller.reverse();
    widget.onDismiss();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final media = MediaQuery.of(context);

    // Accent tones are chosen for the inverse surface: pale on the dark light-theme bubble, deep on the pale
    // dark-theme bubble.
    final onDarkBubble = theme.brightness == Brightness.light;
    final (Color accent, IconData icon) = switch (widget.type) {
      ToastType.success => (
          onDarkBubble ? AppSemanticColors.dark.success : AppSemanticColors.light.success,
          LucideIcons.checkCircle2
        ),
      ToastType.error => (onDarkBubble ? darkScheme.error : lightScheme.error, LucideIcons.alertCircle),
      ToastType.warning => (
          onDarkBubble ? AppSemanticColors.dark.warning : AppSemanticColors.light.warning,
          LucideIcons.alertTriangle
        ),
      ToastType.info => (cs.inversePrimary, LucideIcons.info),
    };

    return Positioned(
      top: media.padding.top + AppSpacing.sm,
      left: AppSpacing.md,
      right: AppSpacing.md,
      child: FadeTransition(
        opacity: _fade,
        child: SlideTransition(
          position: _slide,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: Semantics(
                liveRegion: true,
                container: true,
                child: Material(
                  color: cs.inverseSurface,
                  elevation: AppElevation.level2,
                  shape: const RoundedRectangleBorder(borderRadius: AppRadius.mdAll),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: _dismiss,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: AppSizes.touch),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: AppSpacing.sm),
                        child: Row(
                          children: [
                            Icon(icon, color: accent, size: AppIconSize.lg),
                            const SizedBox(width: AppSpacing.sm),
                            Expanded(
                              child: Text(
                                widget.message,
                                style: theme.textTheme.bodyMedium?.copyWith(color: cs.onInverseSurface),
                              ),
                            ),
                            const SizedBox(width: AppSpacing.xs),
                            IconButton(
                              icon: Icon(
                                LucideIcons.x,
                                color: cs.onInverseSurface.withValues(alpha: 0.8),
                                size: 18,
                              ),
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                              tooltip: 'Dismiss',
                              onPressed: _dismiss,
                            ),
                          ],
                        ),
                      ),
                    ),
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
