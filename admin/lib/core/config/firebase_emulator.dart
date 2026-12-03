import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';

import 'app_config.dart';

/// Points Firebase Auth at the local emulator so local testing never touches the real project.
/// Opt-in per launch: `flutter run --dart-define=USE_FIREBASE_EMULATOR=true`. Ignored in production builds.
/// Host is `127.0.0.1` (same as the customer app): on a real phone `adb reverse tcp:9199 tcp:9199` makes it reach the
/// PC, and the emulator only listens on IPv4. `automaticHostMapping: false` stops FlutterFire rewriting it to
/// `10.0.2.2`, the Android *emulator's* alias for the host, which does not exist on a physical phone.
/// The admin app never talks to Firestore (the server does), so only Auth is redirected.
const _authHost = '127.0.0.1';
const _authPort = 9199;

Future<void> connectFirebaseEmulators({FirebaseAuth? auth}) async {
  if (!AppConfig.useFirebaseEmulator || AppConfig.isProduction) return;
  await (auth ?? FirebaseAuth.instance).useAuthEmulator(_authHost, _authPort, automaticHostMapping: false);
  debugPrint('[SpeedMoney Admin] Firebase Auth emulator: $_authHost:$_authPort (host mapping off)');
}
