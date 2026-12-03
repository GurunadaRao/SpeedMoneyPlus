import 'package:flutter_dotenv/flutter_dotenv.dart';

/// Environment and finance application configuration loaded from `.env`.
class AppConfig {
  AppConfig._();

  static const String appRole = 'customer';
  static const String currencySymbol = '₹';
  static const String currencyLocale = 'en_IN';
  static const Duration sessionTimeout = Duration(minutes: 15);

  static String get appName =>
      _env('APP_NAME', fallback: 'SpeedMoney Plus');

  static String get appEnv => _env('APP_ENV', fallback: 'development');

  static String get packageName =>
      _env('APP_PACKAGE_NAME', fallback: 'in.speedmoney.customer');

  /// `--dart-define=BACKEND_URL=...` wins over `.env` (lets an end-to-end test point the app at its own server).
  static const String _backendUrlOverride = String.fromEnvironment('BACKEND_URL');

  static String get backendApiUrl => _backendUrlOverride.isNotEmpty
      ? _backendUrlOverride
      : _env('BACKEND_API_URL', fallback: 'http://127.0.0.1:8860');

  /// Server origin. The `.env` value historically ends in `/api`, but our request paths already start
  /// with `/api/...`, so a trailing `/api` or `/` is dropped (otherwise every call would 404 as `/api/api/...`).
  static String get backendOrigin =>
      backendApiUrl.replaceFirst(RegExp(r'/+api/*$'), '').replaceFirst(RegExp(r'/+$'), '');

  /// Set per launch with `--dart-define=USE_FIREBASE_EMULATOR=true` (see `firebase_emulator.dart`).
  static const bool useFirebaseEmulator = bool.fromEnvironment('USE_FIREBASE_EMULATOR');

  /// `--dart-define=ENABLE_SEMANTICS=true` builds the accessibility tree from the start so browser tests
  /// (Playwright) can find widgets by role and label. Flutter web otherwise paints to a canvas with no DOM.
  static const bool enableSemantics = bool.fromEnvironment('ENABLE_SEMANTICS');

  static bool get isProduction => appEnv.toLowerCase() == 'production';

  /// Loads `.env` if present; falls back to safe defaults on failure.
  static Future<void> load() async {
    try {
      await dotenv.load(fileName: '.env');
    } catch (_) {
      // Allow tests and fallback environments to run without a bundled .env.
    }
  }

  static String _env(String key, {required String fallback}) {
    if (!dotenv.isInitialized) return fallback;
    final value = dotenv.maybeGet(key)?.trim();
    return (value == null || value.isEmpty) ? fallback : value;
  }
}
