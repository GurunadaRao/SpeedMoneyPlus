import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/network/api_client.dart';

/// Collects technical device facts (no PII) and talks to `/api/devices/heartbeat`.
/// The server issues a fallback device id when the client has none (decision #6); we persist it.
class DeviceRepository {
  DeviceRepository(this._api);

  static const _idKey = 'device_id';
  final ApiClient _api;

  Future<Map<String, dynamic>> describe({required bool biometricCapable, required bool biometricEnabled}) async {
    final prefs = await SharedPreferences.getInstance();
    final app = await PackageInfo.fromPlatform();
    final plugin = DeviceInfoPlugin();

    final String platform, model, os;
    if (kIsWeb) {
      // Dev/testing in Chrome only. The server's platform enum is android|ios, so web is reported as android.
      final w = await plugin.webBrowserInfo;
      (platform, model, os) = ('android', w.browserName.name, w.platform ?? 'web');
    } else if (defaultTargetPlatform == TargetPlatform.iOS) {
      final i = await plugin.iosInfo;
      (platform, model, os) = ('ios', i.utsname.machine, i.systemVersion);
    } else {
      // Android is the primary target; other platforms (desktop/web dev) are reported as android.
      final a = await plugin.androidInfo;
      (platform, model, os) = ('android', a.model, a.version.release);
    }

    final id = prefs.getString(_idKey);
    return {
      'deviceId': ?id,
      'platform': platform,
      'model': model,
      'osVersion': os,
      'appVersion': app.version,
      'biometricCapable': biometricCapable,
      'biometricEnabledOnDevice': biometricEnabled,
    };
  }

  Future<void> rememberDeviceId(String? id) async {
    if (id == null) return;
    await (await SharedPreferences.getInstance()).setString(_idKey, id);
  }

  Future<void> heartbeat({required bool biometricCapable, required bool biometricEnabled, String event = 'app_open'}) async {
    final body = await describe(biometricCapable: biometricCapable, biometricEnabled: biometricEnabled);
    final res = await _api.post('/api/devices/heartbeat', body: {...body, 'event': event});
    await rememberDeviceId(res['deviceId'] as String?);
  }
}

final deviceRepositoryProvider = Provider<DeviceRepository>((ref) => DeviceRepository(ref.watch(apiClientProvider)));
