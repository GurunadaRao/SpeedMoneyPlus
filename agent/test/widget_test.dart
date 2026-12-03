import 'package:agent/core/config/app_config.dart';
import 'package:agent/core/theme/app_theme.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Agent AppConfig and AppTheme defaults are valid', () {
    expect(AppConfig.appRole, 'agent');
    expect(AppConfig.currencySymbol, '₹');
    expect(AppTheme.light.useMaterial3, isTrue);
  });
}
