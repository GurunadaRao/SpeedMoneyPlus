import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:sm_customer/features/auth/presentation/screens/app_lock_screen.dart';
import 'package:sm_customer/features/auth/presentation/viewmodels/auth_viewmodel.dart';
import 'package:sm_customer/features/auth/presentation/viewmodels/biometric_security_viewmodel.dart';

/// SessionManager handles biometric screen locking on app resume.
/// Inactivity auto-logout has been disabled.
class SessionManager extends StatefulWidget {
  final Widget child;

  const SessionManager({super.key, required this.child});

  @override
  State<SessionManager> createState() => _SessionManagerState();
}

class _SessionManagerState extends State<SessionManager>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _profileSub;
  String? _watchedUid;

  @override
  void dispose() {
    _profileSub?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// Signs the customer out as soon as an admin deletes their account. The Firebase session otherwise
  /// stays valid on the device (cached ID token, cached profile) until the next cold start.
  /// Only a server-confirmed missing profile counts; a cache miss while offline must not log anyone out.
  void _watchAccount(AuthViewModel authVm) {
    final uid = authVm.isAuthenticated ? authVm.currentUser?.id : null;
    if (uid == _watchedUid) return;
    _profileSub?.cancel();
    _profileSub = null;
    _watchedUid = uid;
    if (uid == null || uid == 'pending_registration') return;
    try {
      _profileSub = FirebaseFirestore.instance
          .collection('users')
          .doc(uid)
          .snapshots(includeMetadataChanges: true)
          .listen((snap) {
        if (!snap.exists && !snap.metadata.isFromCache) authVm.logout();
      }, onError: (Object e) {
        // A signed-in owner can always read their own profile, so a denial means the token was revoked.
        if (e is FirebaseException && e.code == 'permission-denied') authVm.logout();
      });
    } catch (_) {
      // Firebase not initialised (widget tests): nothing to watch.
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!mounted) return;
    final authViewModel = context.read<AuthViewModel>();
    final bioVm = context.read<BiometricSecurityViewModel>();

    bioVm.handleLifecycleChange(
      state,
      isUserLoggedIn: authViewModel.isAuthenticated,
    );
  }

  @override
  Widget build(BuildContext context) {
    final authViewModel = context.watch<AuthViewModel>();
    final bioVm = context.watch<BiometricSecurityViewModel>();

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _watchAccount(authViewModel);
    });

    // Biometric lock screen should only ever protect an authenticated session.
    // If the user has logged out, clear any lingering lock immediately.
    // Only once the session check has finished: on a cold start the status is still initial/loading while
    // Firebase restores the session, and clearing the lock then is what let the app open without a prompt.
    if (authViewModel.status == AuthStatus.unauthenticated && bioVm.isAppLocked) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          bioVm.unlockSilently();
        }
      });
    }

    final shouldShowLock = bioVm.isAppLocked && authViewModel.isAuthenticated;

    return Directionality(
      textDirection: Directionality.maybeOf(context) ?? TextDirection.ltr,
      child: Stack(
        alignment: Alignment.topLeft,
        children: [
          widget.child,
          if (shouldShowLock)
            const Positioned.fill(
              child: AppLockScreen(),
            ),
        ],
      ),
    );
  }
}
