import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';

import 'app_config.dart';

/// Points Firebase Auth and Firestore at the local emulators so local testing never touches the real project.
/// Opt-in per launch: `flutter run --dart-define=USE_FIREBASE_EMULATOR=true`. Ignored in production builds.
///
/// Host is always `127.0.0.1`:
///  - Chrome / desktop: the emulators listen there.
///  - A real Android phone: `adb reverse tcp:9199 tcp:9199` (and 8180) makes the phone's own 127.0.0.1 reach the PC.
/// FlutterFire's *automatic host mapping* would rewrite `localhost`/`127.0.0.1` to `10.0.2.2` on Android — the
/// Android **emulator's** alias for the host, which does not exist on a physical phone, so every call hangs.
/// `automaticHostMapping: false` turns that rewrite off.
const emulatorHost = '127.0.0.1';
const _authPort = 9199;
const _firestorePort = 8180;

Future<void> connectFirebaseEmulators({FirebaseAuth? auth, FirebaseFirestore? firestore}) async {
  if (!AppConfig.useFirebaseEmulator || AppConfig.isProduction) return;
  await (auth ?? FirebaseAuth.instance).useAuthEmulator(emulatorHost, _authPort, automaticHostMapping: false);
  (firestore ?? FirebaseFirestore.instance).useFirestoreEmulator(emulatorHost, _firestorePort, automaticHostMapping: false);
  debugPrint('[SpeedMoney] Firebase emulators: auth $emulatorHost:$_authPort, firestore $emulatorHost:$_firestorePort (host mapping off)');
}
