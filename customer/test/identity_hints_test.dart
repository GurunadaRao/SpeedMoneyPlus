import 'package:customer/core/platform/identity_hints.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('speedmoney/identity_hints');
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  String? answer;
  setUp(() => messenger.setMockMethodCallHandler(channel, (_) async => answer));
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('phone hint keeps the 10-digit mobile from E.164 / trunk forms', () async {
    for (final raw in ['+919876543210', '09876543210', '+91 98765 43210', '9876543210']) {
      answer = raw;
      expect(await const IdentityHints().phone(), '9876543210', reason: raw);
    }
    answer = '12345';
    expect(await const IdentityHints().phone(), isNull);
    answer = null; // dismissed
    expect(await const IdentityHints().phone(), isNull);
  });

  test('fillFromDevice fills only an empty field', () async {
    answer = 'a@b.in';
    final field = TextEditingController();
    var filled = 0;
    await fillFromDevice(field, const IdentityHints().email, onFilled: () => filled++);
    expect((field.text, filled), ('a@b.in', 1));

    answer = 'other@b.in';
    await fillFromDevice(field, const IdentityHints().email, onFilled: () => filled++);
    expect((field.text, filled), ('a@b.in', 1));
  });
}
