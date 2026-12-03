import 'dart:async';

import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import '../domain/push_service.dart';

/// Background/terminated pushes: the system already shows the notification, so there is nothing to do here.
@pragma('vm:entry-point')
Future<void> pushBackgroundHandler(RemoteMessage message) async {}

/// Only the payload's title/body and link: nothing else from the message reaches the screen.
PushMessage pushMessageFromRemote(RemoteMessage m) =>
    PushMessage(title: m.notification?.title, body: m.notification?.body, link: m.data['link'] as String?);

// The server sends to FCM registration tokens, so this uses the token API (getToken/onTokenRefresh/deleteToken),
// deprecated in firebase_messaging 17 in favour of Firebase Installation IDs. Move both sides to FIDs together.
// ignore_for_file: deprecated_member_use
class FirebasePushService implements PushService {
  static const _channel = AndroidNotificationChannel('updates', 'Updates', importance: Importance.high);

  // Resolved lazily so constructing the service never touches Firebase (tests, sign-out without a token).
  FirebaseMessaging get _fcm => FirebaseMessaging.instance;
  final _local = FlutterLocalNotificationsPlugin();
  final _taps = StreamController<String>.broadcast();

  static void registerBackgroundHandler() => FirebaseMessaging.onBackgroundMessage(pushBackgroundHandler);

  @override
  Future<void> init() async {
    await _local.initialize(
      settings: const InitializationSettings(android: AndroidInitializationSettings('@mipmap/ic_launcher')),
      onDidReceiveNotificationResponse: (r) => _taps.add(r.payload ?? ''),
    );
    await _local
        .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
        ?.createNotificationChannel(_channel);
    FirebaseMessaging.onMessageOpenedApp.listen((m) => _taps.add(pushMessageFromRemote(m).link ?? ''));
  }

  @override
  Future<String?> requestPermissionAndGetToken() async {
    await _fcm.requestPermission();
    return _fcm.getToken();
  }

  @override
  Stream<String> get tokenRefreshes => _fcm.onTokenRefresh;

  @override
  Future<void> deleteToken() => _fcm.deleteToken();

  @override
  Stream<PushMessage> get foregroundMessages => FirebaseMessaging.onMessage.map(pushMessageFromRemote);

  @override
  Future<void> showLocal(PushMessage m) => _local.show(
        id: DateTime.now().millisecondsSinceEpoch & 0x7fffffff,
        title: m.title,
        body: m.body,
        payload: m.link,
        notificationDetails: NotificationDetails(
          android: AndroidNotificationDetails(_channel.id, _channel.name,
              importance: Importance.high, priority: Priority.high),
        ),
      );

  @override
  Stream<String> get taps => _taps.stream;

  @override
  Future<String?> initialTap() async {
    final m = await _fcm.getInitialMessage();
    if (m != null) return pushMessageFromRemote(m).link ?? '';
    final launch = await _local.getNotificationAppLaunchDetails();
    if (launch?.didNotificationLaunchApp ?? false) return launch!.notificationResponse?.payload ?? '';
    return null;
  }
}
