import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/state/app_state.dart';
import '../../../../core/ui/app_state_view.dart';
import '../../../../core/widgets/brand_logo.dart';

/// Minimal splash (archive design): the centered brand mark fades and scales in on white, then the router takes over
/// (login or home). A tap skips the wait.
class SplashScreen extends ConsumerStatefulWidget {
  const SplashScreen({super.key});

  @override
  ConsumerState<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends ConsumerState<SplashScreen> with SingleTickerProviderStateMixin {
  late final AnimationController _anim = AnimationController(vsync: this, duration: const Duration(milliseconds: 900))..forward();
  late final Animation<double> _fade = CurvedAnimation(parent: _anim, curve: Curves.easeIn);
  late final Animation<double> _scale =
      Tween<double>(begin: 0.88, end: 1.0).animate(CurvedAnimation(parent: _anim, curve: Curves.easeOutCubic));
  late final Timer _timer = Timer(const Duration(milliseconds: 1800), _done);
  bool _finished = false;

  @override
  void initState() {
    super.initState();
    _timer; // start the countdown
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) precacheStateIllustrations(context);
    });
  }

  void _done() {
    if (_finished || !mounted) return;
    _finished = true;
    ref.read(appSessionProvider.notifier).completeSplash();
  }

  @override
  void dispose() {
    _timer.cancel();
    _anim.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Theme.of(context).colorScheme.surfaceContainerLowest,
      body: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _done,
        child: Center(
          child: FadeTransition(
            opacity: _fade,
            child: ScaleTransition(scale: _scale, child: const BrandLogo(size: 96, showWordmark: false)),
          ),
        ),
      ),
    );
  }
}
