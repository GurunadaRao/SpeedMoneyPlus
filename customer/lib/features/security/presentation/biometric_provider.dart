import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:local_auth/local_auth.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/state/app_state.dart';
import '../data/biometric_service.dart';

final biometricServiceProvider = Provider<BiometricService>((_) => BiometricService());

class BiometricState {
  const BiometricState({
    this.loaded = false,
    this.available = false,
    this.enabled = false,
    this.authenticating = false,
    this.types = const [],
  });

  final bool loaded;
  final bool available;

  /// User chose screen lock on this device (per account).
  final bool enabled;
  final bool authenticating;
  final List<BiometricType> types;

  String get label {
    if (types.contains(BiometricType.face)) return 'Face ID';
    if (types.contains(BiometricType.fingerprint)) return 'Fingerprint';
    if (types.contains(BiometricType.iris)) return 'Iris';
    return 'Screen Lock';
  }

  BiometricState copyWith({bool? loaded, bool? available, bool? enabled, bool? authenticating, List<BiometricType>? types}) =>
      BiometricState(
        loaded: loaded ?? this.loaded,
        available: available ?? this.available,
        enabled: enabled ?? this.enabled,
        authenticating: authenticating ?? this.authenticating,
        types: types ?? this.types,
      );
}

/// Device-side screen lock. The server only records the user's *decision* (onboarding step); whether the
/// lock is switched on for this device is a local preference, keyed by uid so accounts don't share it.
class BiometricNotifier extends Notifier<BiometricState> {
  String? get _prefKey {
    final uid = ref.read(firebaseAuthProvider).currentUser?.uid;
    return uid == null ? null : 'biometric_lock_$uid';
  }

  /// Each load gets a number; only the newest may write state. Without this, a slow load for the previous
  /// account could finish after the account changed and overwrite the new account's preference.
  int _loadId = 0;

  @override
  BiometricState build() {
    ref.watch(authStateProvider); // reload when the account changes
    _load();
    return const BiometricState();
  }

  Future<void> _load() async {
    final id = ++_loadId;
    final service = ref.read(biometricServiceProvider);
    final available = await service.isAvailable;
    final types = await service.types;
    final key = _prefKey;
    final enabled = key != null && (await SharedPreferences.getInstance()).getBool(key) == true;
    if (id != _loadId) return; // superseded by a newer load (account changed meanwhile)
    state = BiometricState(loaded: true, available: available, enabled: enabled && available, types: types);
  }

  Future<bool> authenticate(String reason) async {
    state = state.copyWith(authenticating: true);
    final ok = await ref.read(biometricServiceProvider).authenticate(reason);
    state = state.copyWith(authenticating: false);
    return ok;
  }

  Future<void> setEnabled(bool value) async {
    final key = _prefKey;
    if (key != null) await (await SharedPreferences.getInstance()).setBool(key, value);
    state = state.copyWith(enabled: value);
  }

  /// App-lock prompt. Unlocks the session on success.
  Future<bool> unlock() async {
    final ok = await authenticate('Unlock SpeedMoney using your ${state.label}');
    if (ok) ref.read(appSessionProvider.notifier).unlockSession();
    return ok;
  }
}

final biometricProvider = NotifierProvider<BiometricNotifier, BiometricState>(BiometricNotifier.new);
