import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../../../core/state/app_state.dart';
import '../data/firebase_push_service.dart';
import '../domain/push_service.dart';

/// Server endpoint that stores this device's push token for the signed-in user.
const pushTokenPath = '/api/notifications/push-token';

/// Registers the device token with the server, keeps it current, removes it on sign-out, shows foreground
/// pushes and forwards taps. The token itself is never logged.
class PushCoordinator {
  PushCoordinator(this._service, this._api);

  final PushService _service;
  final ApiClient _api;
  final _subs = <StreamSubscription<Object?>>[];
  StreamSubscription<String>? _refreshSub;
  String? _token;

  /// Startup wiring: channel, foreground display, taps. [onTap] gets the tapped link ('' if none).
  Future<void> start(void Function(String link) onTap) async {
    try {
      await _service.init();
      _subs
        ..add(_service.foregroundMessages.listen(_showForeground))
        ..add(_service.taps.listen(onTap));
      final initial = await _service.initialTap();
      if (initial != null) onTap(initial);
    } catch (e) {
      if (kDebugMode) debugPrint('[push] start failed: ${e.runtimeType}');
    }
  }

  void _showForeground(PushMessage m) {
    if (m.title == null && m.body == null) return;
    unawaited(_service.showLocal(PushMessage(title: m.title, body: m.body, link: m.link)));
  }

  /// After sign-in: ask permission, send the token, and re-send whenever FCM rotates it.
  Future<void> register() async {
    try {
      final token = await _service.requestPermissionAndGetToken();
      if (token == null) return;
      _token = token;
      _refreshSub ??= _service.tokenRefreshes.listen((t) {
        _token = t;
        unawaited(_send(t));
      });
      await _send(token);
    } catch (e) {
      if (kDebugMode) debugPrint('[push] register failed: ${e.runtimeType}');
    }
  }

  Future<void> _send(String token) async {
    try {
      await _api.post(pushTokenPath, body: {'token': token, 'platform': 'android'});
    } catch (e) {
      if (kDebugMode) debugPrint('[push] token upload failed: ${e.runtimeType}');
    }
  }

  /// Before sign-out (while the session still authenticates): drop the token on the server, then on the device.
  /// Best effort and bounded: a failure here never keeps anyone signed in.
  Future<void> unregister() async {
    await _refreshSub?.cancel();
    _refreshSub = null;
    final token = _token;
    _token = null;
    if (token == null) return;
    try {
      await _api.delete(pushTokenPath, body: {'token': token}).timeout(const Duration(seconds: 5));
    } catch (_) {}
    try {
      await _service.deleteToken().timeout(const Duration(seconds: 5));
    } catch (_) {}
  }

  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    _refreshSub?.cancel();
  }
}

final pushServiceProvider = Provider<PushService>((ref) => FirebasePushService());

final pushCoordinatorProvider = Provider<PushCoordinator>((ref) {
  final c = PushCoordinator(ref.watch(pushServiceProvider), ref.watch(apiClientProvider));
  ref.onDispose(c.dispose);
  return c;
});

/// Registers the push token whenever a user signs in (including a session restored at startup).
final pushRegistrationProvider = Provider<void>((ref) {
  final push = ref.watch(pushCoordinatorProvider);
  ref.listen(authStateProvider.select((a) => a.asData?.value?.uid), (prev, uid) {
    if (uid != null && uid != prev) unawaited(push.register());
  }, fireImmediately: true);
});
