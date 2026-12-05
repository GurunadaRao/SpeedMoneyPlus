import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

/// Device pickers from Google Play services (android/.../IdentityHints.kt): the Google Identity Services Phone Number
/// Hint sheet and the Google account chooser. Each returns null when the user dismisses the sheet or the device can't
/// show it (web, iOS, no SIM number, no Play services); the field then stays open for typing.
class IdentityHints {
  const IdentityHints();

  static const _channel = MethodChannel('speedmoney/identity_hints');

  /// The chosen SIM number as a 10-digit Indian mobile (country code / trunk 0 dropped), or null.
  Future<String?> phone() async {
    final raw = await _call('phoneHint');
    if (raw == null) return null;
    final digits = raw.replaceAll(RegExp(r'\D'), '');
    return digits.length >= 10 ? digits.substring(digits.length - 10) : null;
  }

  /// The chosen Google account's email, or null.
  Future<String?> email() => _call('emailHint');

  Future<String?> _call(String method) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return null;
    try {
      return await _channel.invokeMethod<String>(method);
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }
}

final identityHintsProvider = Provider<IdentityHints>((ref) => const IdentityHints());

/// Field `onTap`: while [field] is empty, show [pick]'s device sheet and fill the field with the choice.
Future<void> fillFromDevice(TextEditingController field, Future<String?> Function() pick, {VoidCallback? onFilled}) async {
  if (field.text.isNotEmpty) return;
  final value = await pick();
  if (value == null || value.isEmpty || field.text.isNotEmpty) return;
  field.text = value;
  onFilled?.call();
}
