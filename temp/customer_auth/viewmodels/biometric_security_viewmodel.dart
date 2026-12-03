import 'package:flutter/material.dart';
import 'package:local_auth/local_auth.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sm_customer/features/auth/data/services/biometric_auth_service.dart';

/// ViewModel managing PhonePe-style Biometric Screen Lock and Quick Login.
///
/// Handles:
/// 1. Device hardware detection & enrollment status.
/// 2. User preference persistence (Screen Lock toggle).
/// 3. App-level session lock barrier on launch/resume.
/// 4. Biometric quick unlock.
class BiometricSecurityViewModel extends ChangeNotifier {
  static const String _prefKeyEnabled = 'biometric_screen_lock_enabled';
  static const String _legacyPrefKeyUserEmail = 'biometric_user_email';
  static const String _prefKeySetupDone = 'biometric_setup_done';

  final BiometricAuthService _biometricService;
  final SharedPreferences? _prefsOverride;

  bool _isInitialized = false;
  bool _isHardwareSupported = false;
  bool _canCheckBiometrics = false;
  List<BiometricType> _availableBiometrics = const [];

  bool _isBiometricEnabled = false;
  bool _setupDone = false;
  bool _isAppLocked = false;
  bool _isAuthenticating = false;
  DateTime? _lastPausedTime;

  BiometricSecurityViewModel({
    BiometricAuthService? biometricService,
    SharedPreferences? prefs,
  })  : _biometricService = biometricService ?? BiometricAuthService(),
        _prefsOverride = prefs;

  bool get isInitialized => _isInitialized;
  bool get isHardwareSupported => _isHardwareSupported;
  bool get canCheckBiometrics => _canCheckBiometrics;
  bool get hasBiometricsAvailable => _availableBiometrics.isNotEmpty;
  List<BiometricType> get availableBiometrics => _availableBiometrics;

  bool get isBiometricEnabled => _isBiometricEnabled;

  /// The post-registration biometric offer has not been answered yet on a device that can do it.
  bool get setupPromptPending =>
      _isInitialized && hasBiometricsAvailable && !_isBiometricEnabled && !_setupDone;

  /// This device can do biometrics. Sign-up shows its biometric step whenever hardware and enrolled
  /// biometrics are available.
  bool get canOfferBiometric => _isInitialized && (hasBiometricsAvailable || _canCheckBiometrics);

  /// Prompts the native biometric dialog for confirmation without persisting preferences.
  Future<bool> authenticateBiometric({String? reason}) async {
    if (_isAuthenticating) return false;
    _isAuthenticating = true;
    notifyListeners();

    try {
      return await _biometricService.authenticate(
        localizedReason: reason ?? 'Confirm your $biometricTypeLabel to enable SpeedMoney Screen Lock',
      );
    } finally {
      _isAuthenticating = false;
      notifyListeners();
    }
  }

  /// Records that the user has answered (enabled or skipped) the biometric offer.
  Future<void> markSetupDone() async {
    _setupDone = true;
    notifyListeners();
    final prefs = _prefsOverride ?? await SharedPreferences.getInstance();
    await prefs.setBool(_prefKeySetupDone, true);
  }
  bool get isAppLocked => _isAppLocked;
  bool get isAuthenticating => _isAuthenticating;

  /// Human-readable label for available biometric sensor (e.g. 'Fingerprint', 'Face ID', 'Biometrics').
  String get biometricTypeLabel {
    if (_availableBiometrics.contains(BiometricType.face)) {
      return 'Face ID';
    }
    if (_availableBiometrics.contains(BiometricType.fingerprint) ||
        _availableBiometrics.contains(BiometricType.strong)) {
      return 'Fingerprint';
    }
    if (_availableBiometrics.contains(BiometricType.iris)) {
      return 'Iris';
    }
    if (_canCheckBiometrics || _isHardwareSupported) {
      return 'Fingerprint';
    }
    return 'Screen Lock';
  }

  Future<void> init() async {
    final prefs = _prefsOverride ?? await SharedPreferences.getInstance();
    _isHardwareSupported = await _biometricService.isDeviceSupported();
    _canCheckBiometrics = await _biometricService.canCheckBiometrics();
    _availableBiometrics = await _biometricService.getAvailableBiometrics();

    _isBiometricEnabled = prefs.getBool(_prefKeyEnabled) ?? false;
    await prefs.remove(_legacyPrefKeyUserEmail);
    _setupDone = prefs.getBool(_prefKeySetupDone) ?? false;

    // Lock on every cold start while the lock is on. Not tied to a saved email: a profile without an
    // email would otherwise never be locked. SessionManager lifts it if there turns out to be no session.
    if (_isBiometricEnabled) {
      _isAppLocked = true;
    }

    _isInitialized = true;
    notifyListeners();
  }

  /// Toggles Screen Lock on/off with biometric authentication verification.
  /// Matches PhonePe: user must verify fingerprint/face to enable or disable it.
  /// Pass [skipVerification: true] if user was already verified right before this call.
  Future<bool> setBiometricEnabled({
    required bool enable,
    String? userEmail,
    bool skipVerification = false,
  }) async {
    if (skipVerification) {
      final prefs = _prefsOverride ?? await SharedPreferences.getInstance();
      _isBiometricEnabled = enable;
      await prefs.setBool(_prefKeyEnabled, enable);
      await prefs.remove(_legacyPrefKeyUserEmail);
      _setupDone = true;
      await prefs.setBool(_prefKeySetupDone, true);
      notifyListeners();
      return true;
    }

    final reason = enable
        ? 'Confirm your $biometricTypeLabel to enable SpeedMoney Screen Lock'
        : 'Confirm your $biometricTypeLabel to disable SpeedMoney Screen Lock';

    _isAuthenticating = true;
    notifyListeners();

    try {
      final authenticated = await _biometricService.authenticate(
        localizedReason: reason,
      );

      if (authenticated) {
        final prefs = _prefsOverride ?? await SharedPreferences.getInstance();
        _isBiometricEnabled = enable;
        await prefs.setBool(_prefKeyEnabled, enable);
        await prefs.remove(_legacyPrefKeyUserEmail);
        _setupDone = true;
        await prefs.setBool(_prefKeySetupDone, true);
        notifyListeners();
        return true;
      }
      return false;
    } finally {
      _isAuthenticating = false;
      notifyListeners();
    }
  }

  /// Locks the app and presents the PhonePe-style barrier curtain.
  void lockApp() {
    if (!_isBiometricEnabled || _isAppLocked) return;
    _isAppLocked = true;
    notifyListeners();
  }

  /// Force-clears lock state (e.g. after user logs out).
  void unlockSilently() {
    _isAppLocked = false;
    _lastPausedTime = null;
    notifyListeners();
  }

  /// Performs biometric authentication to lift the Screen Lock curtain.
  Future<bool> unlockWithBiometrics() async {
    if (_isAuthenticating) return false;
    _isAuthenticating = true;
    notifyListeners();

    try {
      final success = await _biometricService.authenticate(
        localizedReason: 'Unlock SpeedMoney using your $biometricTypeLabel',
      );

      if (success) {
        _isAppLocked = false;
        _lastPausedTime = null;
        notifyListeners();
        return true;
      }
      return false;
    } finally {
      _isAuthenticating = false;
      notifyListeners();
    }
  }

  bool _lockSuppressed = false;
  DateTime? _suppressedAt;
  Duration suppressTimeout = const Duration(minutes: 2);

  bool get isLockSuppressed {
    if (_lockSuppressed && _suppressedAt != null) {
      if (DateTime.now().difference(_suppressedAt!) >= suppressTimeout) {
        _lockSuppressed = false;
        _suppressedAt = null;
      }
    }
    return _lockSuppressed;
  }

  /// Temporarily suppresses biometric app lock (e.g. during camera capture or document file picking).
  /// Auto-clears after [suppressTimeout] (2 minutes) so a forgotten flag never leaves the app unlocked.
  void suppressLock(bool suppress, {DateTime? now}) {
    _lockSuppressed = suppress;
    if (suppress) {
      _suppressedAt = now ?? DateTime.now();
      _lastPausedTime = null;
    } else {
      _suppressedAt = null;
    }
  }

  Duration autoLockThreshold = const Duration(seconds: 15);

  /// Handles AppLifecycleState transitions:
  /// Locks the app if returning from background and biometrics are enabled.
  void handleLifecycleChange(AppLifecycleState state, {required bool isUserLoggedIn}) {
    // Never lock if biometrics not enabled, user not logged in, lock suppressed,
    // or currently showing an authentication dialog (which itself pauses the app).
    if (!_isBiometricEnabled || !isUserLoggedIn || isLockSuppressed || _isAuthenticating) return;

    if (state == AppLifecycleState.paused) {
      _lastPausedTime = DateTime.now();
    } else if (state == AppLifecycleState.resumed) {
      final paused = _lastPausedTime;
      _lastPausedTime = null;
      // Auto-lock if paused for more than autoLockThreshold (avoiding immediate relock on brief interruptions)
      if (paused != null && DateTime.now().difference(paused) >= autoLockThreshold) {
        lockApp();
      }
    }
  }

  /// Clears saved biometric lock state on explicit user logout or account removal.
  Future<void> onUserLogout() async {
    final prefs = _prefsOverride ?? await SharedPreferences.getInstance();
    _isAppLocked = false;
    _isBiometricEnabled = false;
    _setupDone = false;
    await prefs.remove(_prefKeyEnabled);
    await prefs.remove(_prefKeySetupDone);
    await prefs.remove(_legacyPrefKeyUserEmail);
    notifyListeners();
  }
}
