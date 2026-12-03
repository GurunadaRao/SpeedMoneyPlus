import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';

import 'app_config.dart';

/// Points Firebase Auth at the local emulator so local testing never touches the real project (same as the admin and
/// customer apps). Opt-in per launch: `flutter run --dart-define=USE_FIREBASE_EMULATOR=true`; ignored in production.
/// On a real phone `adb reverse tcp:9199 tcp:9199` reaches the PC; `automaticHostMapping: false` keeps 127.0.0.1
/// (FlutterFire would otherwise rewrite it to 10.0.2.2, which only exists on the Android emulator).
/// The agent app never talks to Firestore directly (the server does), so only Auth is redirected.
const _authHost = '127.0.0.1';
const _authPort = 9199;

Future<void> connectFirebaseEmulators({FirebaseAuth? auth}) async {
  if (!AppConfig.useFirebaseEmulator || AppConfig.isProduction) return;
  await (auth ?? FirebaseAuth.instance).useAuthEmulator(_authHost, _authPort, automaticHostMapping: false);
  debugPrint('[SpeedMoney Agent] Firebase Auth emulator: $_authHost:$_authPort (host mapping off)');
}
