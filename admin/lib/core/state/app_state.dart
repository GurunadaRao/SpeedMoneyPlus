import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../features/push/presentation/push_coordinator.dart';
import '../config/app_config.dart';

/// Core Firebase Auth instance provider.
final firebaseAuthProvider = Provider<FirebaseAuth>(
  (ref) => FirebaseAuth.instance,
);

/// Core Cloud Firestore instance provider.
final firestoreProvider = Provider<FirebaseFirestore>(
  (ref) => FirebaseFirestore.instance,
);

/// Reactive stream of the currently signed-in Firebase user.
final authStateProvider = StreamProvider<User?>(
  (ref) => ref.watch(firebaseAuthProvider).authStateChanges(),
);

/// INR currency formatter for financial amounts.
final currencyFormatterProvider = Provider<NumberFormat>(
  (ref) => NumberFormat.currency(
    locale: AppConfig.currencyLocale,
    symbol: AppConfig.currencySymbol,
    decimalDigits: 2,
  ),
);

/// Session and security lock state for the admin finance console.
class AppSessionState {
  const AppSessionState({
    this.hasCompletedSplash = false,
    this.isLocked = false,
    this.selectedTab = 0,
  });

  final bool hasCompletedSplash;
  final bool isLocked;
  final int selectedTab;

  AppSessionState copyWith({
    bool? hasCompletedSplash,
    bool? isLocked,
    int? selectedTab,
  }) {
    return AppSessionState(
      hasCompletedSplash: hasCompletedSplash ?? this.hasCompletedSplash,
      isLocked: isLocked ?? this.isLocked,
      selectedTab: selectedTab ?? this.selectedTab,
    );
  }
}

/// Manages app-level session lock and navigation tab state.
class AppSessionNotifier extends Notifier<AppSessionState> {
  @override
  AppSessionState build() => const AppSessionState();

  void completeSplash() => state = state.copyWith(hasCompletedSplash: true);

  void lockSession() => state = state.copyWith(isLocked: true);

  void unlockSession() => state = state.copyWith(isLocked: false);

  void setTab(int index) => state = state.copyWith(selectedTab: index);

  Future<void> signOut() async {
    await ref.read(pushCoordinatorProvider).unregister(); // while the request can still authenticate
    await ref.read(firebaseAuthProvider).signOut();
    state = const AppSessionState(hasCompletedSplash: true);
  }
}

final appSessionProvider =
    NotifierProvider<AppSessionNotifier, AppSessionState>(
  AppSessionNotifier.new,
);
