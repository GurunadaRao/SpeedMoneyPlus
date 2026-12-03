import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';

/// Central Design System Motion & Animation Tokens for V-Max Digital Lending.
/// Standardized for 60/120fps native performance, subtle and purposeful feel.
class AppMotion {
  AppMotion._();

  // Durations
  static const Duration fast = Duration(milliseconds: 150);
  static const Duration medium = Duration(milliseconds: 250);
  static const Duration standard = Duration(milliseconds: 300);
  static const Duration slow = Duration(milliseconds: 450);

  // Easing Curves (Aligned with Google M3 Motion Tokens)
  static const Curve standardEasing = Curves.easeOutCubic;
  static const Curve emphasizedEasing = Curves.fastOutSlowIn;
  static const Curve decelerateEasing = Curves.decelerate;
  static const Curve bounceEasing = Curves.elasticOut;

  /// Custom transition page with smooth fade + subtle 8dp slide for GoRouter.
  static Page<dynamic> fadeSlideTransition({
    required LocalKey key,
    required Widget child,
    Duration duration = medium,
  }) {
    return CustomTransitionPage<void>(
      key: key,
      child: child,
      transitionDuration: duration,
      reverseTransitionDuration: fast,
      transitionsBuilder: (context, animation, secondaryAnimation, child) {
        final isReducedMotion = MediaQuery.of(context).disableAnimations;
        if (isReducedMotion) return child;

        final curvedAnimation = CurvedAnimation(
          parent: animation,
          curve: standardEasing,
          reverseCurve: Curves.easeInCubic,
        );

        return FadeTransition(
          opacity: curvedAnimation,
          child: SlideTransition(
            position: Tween<Offset>(
              begin: const Offset(0.0, 0.02),
              end: Offset.zero,
            ).animate(curvedAnimation),
            child: child,
          ),
        );
      },
    );
  }
}
