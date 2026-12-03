import 'package:firebase_core/firebase_core.dart' show FirebaseOptions;
import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, kIsWeb, TargetPlatform;

/// Default [FirebaseOptions] for use with your Firebase apps.
class DefaultFirebaseOptions {
  static FirebaseOptions get currentPlatform {
    if (kIsWeb) {
      return web;
    }
    switch (defaultTargetPlatform) {
      case TargetPlatform.android:
        return android;
      case TargetPlatform.iOS:
        return ios;
      case TargetPlatform.macOS:
        return macos;
      case TargetPlatform.windows:
        return windows;
      case TargetPlatform.linux:
        throw UnsupportedError(
          'DefaultFirebaseOptions have not been configured for linux.',
        );
      default:
        throw UnsupportedError(
          'DefaultFirebaseOptions are not supported for this platform.',
        );
    }
  }

  static const FirebaseOptions web = FirebaseOptions(
    apiKey: 'AIzaSyDYkRTedOpmtZ2QZ-4FgwDK2Bddpb4mOhA',
    appId: '1:976800983902:web:a7943c214f3e632ada3dcf',
    messagingSenderId: '976800983902',
    projectId: 'v-max-df646',
    authDomain: 'v-max-df646.firebaseapp.com',
    storageBucket: 'v-max-df646.firebasestorage.app',
  );

  static const FirebaseOptions android = FirebaseOptions(
    apiKey: 'AIzaSyAzg_XUUctNRMnOXaolAdM53EtcXRb0EjE',
    appId: '1:976800983902:android:ba55f9a9efb8df2ada3dcf',
    messagingSenderId: '976800983902',
    projectId: 'v-max-df646',
    storageBucket: 'v-max-df646.firebasestorage.app',
  );

  static const FirebaseOptions ios = FirebaseOptions(
    apiKey: 'AIzaSyB5aurjxwzbe6urgJMJbzNY_JflkMtvq2w',
    appId: '1:976800983902:ios:6b2da7f7c09857e3da3dcf',
    messagingSenderId: '976800983902',
    projectId: 'v-max-df646',
    storageBucket: 'v-max-df646.firebasestorage.app',
    iosBundleId: 'com.example.vMax',
  );

  static const FirebaseOptions macos = FirebaseOptions(
    apiKey: 'AIzaSyB5aurjxwzbe6urgJMJbzNY_JflkMtvq2w',
    appId: '1:976800983902:ios:6b2da7f7c09857e3da3dcf',
    messagingSenderId: '976800983902',
    projectId: 'v-max-df646',
    storageBucket: 'v-max-df646.firebasestorage.app',
    iosBundleId: 'com.example.vMax',
  );

  static const FirebaseOptions windows = FirebaseOptions(
    apiKey: 'AIzaSyDYkRTedOpmtZ2QZ-4FgwDK2Bddpb4mOhA',
    appId: '1:976800983902:web:a7943c214f3e632ada3dcf',
    messagingSenderId: '976800983902',
    projectId: 'v-max-df646',
    authDomain: 'v-max-df646.firebaseapp.com',
    storageBucket: 'v-max-df646.firebasestorage.app',
  );
}
