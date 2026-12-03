import 'package:admin/core/auth/admin_permissions.dart';
import 'package:admin/core/format/money.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('money', () {
    test('formats paise as rupees, with fractions only when needed', () {
      expect(formatPaise(1000000), '₹10,000');
      expect(formatPaise(216667), '₹2,166.67');
      expect(formatPaise(5), '₹0.05');
      expect(formatPaise(10000000), '₹1,00,000'); // Indian digit grouping
    });

    test('parses what a person types, exactly (no float rounding)', () {
      expect(parseRupeesToPaise('10000'), 1000000);
      expect(parseRupeesToPaise(' ₹2,166.67 '), 216667);
      expect(parseRupeesToPaise('0.1'), 10);
      expect(parseRupeesToPaise('19.99'), 1999); // 19.99 * 100 is 1998.999… in floating point
      expect(parseRupeesToPaise('500.'), isNull);
      for (final bad in ['', 'abc', '-5', '1.234', '1e5', '12345678901']) {
        expect(parseRupeesToPaise(bad), isNull, reason: bad);
      }
    });

    test('rates: basis points both ways', () {
      expect(formatBps(3000), '30%');
      expect(formatBps(1450), '14.5%');
      expect(parsePercentToBps('30'), 3000);
      expect(parsePercentToBps('14.5%'), 1450);
      expect(parsePercentToBps('0.05'), 5);
      for (final bad in ['', 'x', '-1', '1.234', '1000']) {
        expect(parsePercentToBps(bad), isNull, reason: bad);
      }
    });
  });

  group('permissions mirror the server (UX only)', () {
    test('support is read-only; underwriters review but cannot move money; admins can do everything', () {
      expect(roleCan('support', AdminPermission.loansRead), isTrue);
      for (final p in [AdminPermission.loansDecide, AdminPermission.piiRead, AdminPermission.loansDisburse, AdminPermission.productsWrite]) {
        expect(roleCan('support', p), isFalse, reason: p);
      }
      expect(roleCan('underwriter', AdminPermission.loansDecide), isTrue);
      expect(roleCan('underwriter', AdminPermission.piiRead), isTrue);
      for (final p in [AdminPermission.loansDisburse, AdminPermission.paymentsRecord, AdminPermission.paymentsReverse, AdminPermission.productsWrite, AdminPermission.chargesWrite]) {
        expect(roleCan('underwriter', p), isFalse, reason: p);
      }
      for (final role in ['admin', 'super_admin']) {
        for (final p in [AdminPermission.loansDisburse, AdminPermission.paymentsReverse, AdminPermission.chargesWrite, AdminPermission.lendingReset]) {
          expect(roleCan(role, p), isTrue, reason: '$role $p');
        }
      }
    });

    test('unknown or missing roles hold nothing', () {
      for (final role in [null, '', 'customer', 'agent', 'hacker', '__proto__']) {
        expect(roleCan(role, AdminPermission.loansRead), isFalse, reason: '$role');
      }
    });
  });
}
