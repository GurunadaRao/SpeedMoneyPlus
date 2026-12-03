import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/state/app_state.dart';
import 'biometric_provider.dart';

/// Locks the app when it returns from the background after [autoLockAfter] (source: SessionManager +
/// BiometricSecurityViewModel.handleLifecycleChange), and once on cold start if the user turned the lock on.
/// It only raises the lock flag; the router sends the user to the lock screen.
class SessionManager extends ConsumerStatefulWidget {
  const SessionManager({super.key, required this.child});

  final Widget child;

  static const autoLockAfter = Duration(seconds: 15);

  @override
  ConsumerState<SessionManager> createState() => _SessionManagerState();
}

class _SessionManagerState extends ConsumerState<SessionManager> with WidgetsBindingObserver {
  DateTime? _pausedAt;
  bool _coldStartChecked = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  bool get _shouldLock =>
      ref.read(authStateProvider).asData?.value != null && ref.read(biometricProvider).enabled;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      _pausedAt = DateTime.now();
    } else if (state == AppLifecycleState.resumed) {
      final away = _pausedAt == null ? Duration.zero : DateTime.now().difference(_pausedAt!);
      _pausedAt = null;
      if (away >= SessionManager.autoLockAfter && _shouldLock) {
        ref.read(appSessionProvider.notifier).lockSession();
      }
    }
  }

  /// Cold start: lock once, as soon as BOTH facts are known — who is signed in, and whether that account turned the
  /// lock on. Deciding earlier (e.g. as soon as the preference loaded, before Firebase had restored the user) would
  /// see "nobody signed in", mark the check done, and never lock.
  void _coldStartLockWhenKnown() {
    if (_coldStartChecked) return;
    final auth = ref.read(authStateProvider);
    final bio = ref.read(biometricProvider);
    if (auth.isLoading || !bio.loaded) return; // the other listener calls us again when it settles
    _coldStartChecked = true;
    if (auth.asData?.value != null && bio.enabled) ref.read(appSessionProvider.notifier).lockSession();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(authStateProvider, (_, _) => _coldStartLockWhenKnown());
    ref.listen(biometricProvider, (_, _) => _coldStartLockWhenKnown());
    return widget.child;
  }
}
