import 'package:admin/core/config/app_config.dart';
import 'package:admin/core/theme/app_theme.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Admin AppConfig and AppTheme defaults are valid', () {
    expect(AppConfig.appRole, 'admin');
    expect(AppConfig.currencySymbol, '₹');
    expect(AppTheme.lightTheme.useMaterial3, isTrue);
  });
}
