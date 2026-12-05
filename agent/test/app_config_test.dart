import 'package:agent/core/config/app_config.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('server origin: a trailing /api or / in .env is dropped (paths already start with /api)', () {
    expect(AppConfig.originOf('http://127.0.0.1:8860/api'), 'http://127.0.0.1:8860');
    expect(AppConfig.originOf('http://127.0.0.1:8860/api/'), 'http://127.0.0.1:8860');
    expect(AppConfig.originOf('http://127.0.0.1:8860/'), 'http://127.0.0.1:8860');
    expect(AppConfig.originOf('http://127.0.0.1:8860'), 'http://127.0.0.1:8860');
    expect(AppConfig.originOf('https://api.speedmoneyplus.in'), 'https://api.speedmoneyplus.in', reason: 'an "api" host is not a path');
  });
}
