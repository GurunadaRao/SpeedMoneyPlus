/// What the app shows for a push: the payload's generic title/body and the in-app link. Never personal data.
class PushMessage {
  const PushMessage({this.title, this.body, this.link});

  final String? title;
  final String? body;
  final String? link;
}

/// Device-side push plumbing (FCM + local notifications). Implemented over Firebase in `data/`, faked in tests.
abstract interface class PushService {
  /// Creates the `updates` channel and starts listening for notification taps. Call once at startup.
  Future<void> init();

  /// Asks for notification permission (Android 13+) and returns this device's push token, or null.
  Future<String?> requestPermissionAndGetToken();

  Stream<String> get tokenRefreshes;

  Future<void> deleteToken();

  /// Pushes received while the app is in the foreground (the system does not display those).
  Stream<PushMessage> get foregroundMessages;

  Future<void> showLocal(PushMessage message);

  /// Links of tapped notifications while the app runs ('' when the push had no link).
  Stream<String> get taps;

  /// The link of the notification that launched the app ('' when it had none), or null if no notification did.
  Future<String?> initialTap();
}
