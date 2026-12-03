import 'dart:async';
import 'dart:convert';

import 'package:admin/core/network/api_client.dart';
import 'package:admin/core/state/app_state.dart';
import 'package:admin/features/push/data/firebase_push_service.dart';
import 'package:admin/features/push/domain/push_links.dart';
import 'package:admin/features/push/domain/push_service.dart';
import 'package:admin/features/push/presentation/push_coordinator.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _FakePush implements PushService {
  String? token = 'tok-1';
  final refreshes = StreamController<String>.broadcast();
  final foreground = StreamController<PushMessage>.broadcast();
  final tapCtrl = StreamController<String>.broadcast();
  final shown = <PushMessage>[];
  int deleted = 0;

  @override
  Future<void> init() async {}
  @override
  Future<String?> requestPermissionAndGetToken() async => token;
  @override
  Stream<String> get tokenRefreshes => refreshes.stream;
  @override
  Future<void> deleteToken() async => deleted++;
  @override
  Stream<PushMessage> get foregroundMessages => foreground.stream;
  @override
  Future<void> showLocal(PushMessage message) async => shown.add(message);
  @override
  Stream<String> get taps => tapCtrl.stream;
  @override
  Future<String?> initialTap() async => null;
}

class _FakeUser implements User {
  @override
  String get uid => 'u1';
  @override
  Future<String> getIdToken([bool forceRefresh = false]) async => 'id';
  @override
  dynamic noSuchMethod(Invocation i) => null;
}

class _FakeAuth implements FirebaseAuth {
  _FakeAuth(this.log);
  final List<String> log;
  @override
  User? get currentUser => _FakeUser();
  @override
  Future<void> signOut() async => log.add('firebase-signOut');
  @override
  dynamic noSuchMethod(Invocation i) => null;
}

typedef _Req = ({String method, String path, Map<String, dynamic> body});

ApiClient _api(List<_Req> log, {int status = 200, List<String>? order}) => ApiClient(
      baseUrl: 'http://test',
      tokenProvider: () async => 'id',
      client: MockClient((r) async {
        log.add((method: r.method, path: r.url.path, body: jsonDecode(r.body) as Map<String, dynamic>));
        order?.add('${r.method} ${r.url.path}');
        return http.Response(status == 200 ? '{}' : '{"error":{"code":"INTERNAL"}}', status);
      }),
    );

Future<void> _settle() => Future<void>.delayed(Duration.zero);

void main() {
  group('routeForPushLink', () {
    test('known links map to real routes', () {
      expect(routeForPushLink('/admin/loans/ln_abc123'), '/admin/requests/ln_abc123');
      expect(routeForPushLink('/admin/requests/per_abc123'), '/admin/profile-requests',
          reason: 'a profile edit request, not a loan');
      expect(routeForPushLink('/admin/notifications'), '/admin/notifications');
    });

    test('unknown or malformed links open the inbox', () {
      for (final bad in [null, '', '/', '/admin', '/admin/loans', '/admin/loans/', '/admin/loans/a/b', '/admin/requests/',
          '/admin/loans/a%20b', 'https://evil.example/admin/loans/x', '//evil/admin/loans/x', '/loans/ln_1', '/profile',
          ':::', '/admin/loans/${'x' * 65}']) {
        expect(routeForPushLink(bad), '/admin/notifications', reason: '$bad');
      }
    });
  });

  test('pushMessageFromRemote keeps only the payload title, body and link', () {
    final m = pushMessageFromRemote(const RemoteMessage(
      notification: RemoteNotification(title: 'Payment update', body: 'Open SpeedMoney to see the details.'),
      data: {'type': 'PAYMENT', 'requestId': 'ln_1', 'notificationId': 'n1', 'link': '/loans/ln_1'},
    ));
    expect((m.title, m.body, m.link), ('Payment update', 'Open SpeedMoney to see the details.', '/loans/ln_1'));
  });

  group('PushCoordinator', () {
    test('token is registered after sign-in with the right endpoint and body', () async {
      final log = <_Req>[];
      final auth = StreamController<User?>();
      final container = ProviderContainer(overrides: [
        pushServiceProvider.overrideWithValue(_FakePush()),
        apiClientProvider.overrideWithValue(_api(log)),
        authStateProvider.overrideWith((ref) => auth.stream),
      ]);
      addTearDown(container.dispose);
      container.listen(pushRegistrationProvider, (_, _) {});

      await _settle();
      expect(log, isEmpty, reason: 'nothing before sign-in');
      auth.add(_FakeUser());
      await _settle();
      await _settle();
      expect(log, hasLength(1));
      expect(log.single.method, 'POST');
      expect(log.single.path, '/api/admin/push-token');
      expect(log.single.body, {'token': 'tok-1', 'platform': 'android'});
    });

    test('a refreshed token is re-registered', () async {
      final log = <_Req>[];
      final push = _FakePush();
      final c = PushCoordinator(push, _api(log));
      await c.register();
      push.refreshes.add('tok-2');
      await _settle();
      expect(log.map((r) => r.body['token']), ['tok-1', 'tok-2']);
      expect(log.every((r) => r.method == 'POST'), isTrue);
    });

    test('sign-out deletes the token on the server before Firebase sign-out, then on the device', () async {
      final log = <_Req>[];
      final order = <String>[];
      final push = _FakePush();
      final container = ProviderContainer(overrides: [
        pushServiceProvider.overrideWithValue(push),
        apiClientProvider.overrideWithValue(_api(log, order: order)),
        firebaseAuthProvider.overrideWithValue(_FakeAuth(order)),
      ]);
      addTearDown(container.dispose);
      await container.read(pushCoordinatorProvider).register();

      await container.read(appSessionProvider.notifier).signOut();
      expect(order, ['POST /api/admin/push-token', 'DELETE /api/admin/push-token', 'firebase-signOut']);
      expect(log.last.body, {'token': 'tok-1'});
      expect(push.deleted, 1);
    });

    test('sign-out still succeeds when the unregister request fails', () async {
      final order = <String>[];
      final push = _FakePush();
      final container = ProviderContainer(overrides: [
        pushServiceProvider.overrideWithValue(push),
        apiClientProvider.overrideWithValue(_api([], status: 500)),
        firebaseAuthProvider.overrideWithValue(_FakeAuth(order)),
      ]);
      addTearDown(container.dispose);
      await container.read(pushCoordinatorProvider).register();

      await container.read(appSessionProvider.notifier).signOut();
      expect(order, contains('firebase-signOut'));
      expect(push.deleted, 1);
    });

    test('a foreground push shows a local notification with the payload text only', () async {
      final push = _FakePush();
      final c = PushCoordinator(push, _api([]));
      await c.start((_) {});
      push.foreground.add(const PushMessage(title: 'Payment update', body: 'Open SpeedMoney to see the details.', link: '/loans/ln_1'));
      await _settle();
      expect(push.shown, hasLength(1));
      expect((push.shown.single.title, push.shown.single.body, push.shown.single.link),
          ('Payment update', 'Open SpeedMoney to see the details.', '/loans/ln_1'));
    });

    test('taps are forwarded with their link', () async {
      final push = _FakePush();
      final taps = <String>[];
      final c = PushCoordinator(push, _api([]));
      await c.start(taps.add);
      push.tapCtrl.add('/profile');
      await _settle();
      expect(taps, ['/profile']);
    });
  });
}
