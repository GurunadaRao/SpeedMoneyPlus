import 'package:customer/core/config/app_config.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // The app's .env historically holds ".../api"; request paths already start with /api/, so it must be stripped.
  test('backendOrigin drops a trailing /api or slash so requests are not sent to /api/api/...', () {
    const cases = {
      'http://localhost:8860/api': 'http://localhost:8860',
      'http://localhost:8860/api/': 'http://localhost:8860',
      'http://localhost:8860/': 'http://localhost:8860',
      'http://localhost:8860': 'http://localhost:8860',
      'https://api.speedmoney.in/api': 'https://api.speedmoney.in',
      'https://host.example/v1/api': 'https://host.example/v1', // only the trailing /api goes
    };
    for (final entry in cases.entries) {
      dotenv.loadFromString(envString: 'BACKEND_API_URL=${entry.key}');
      expect(AppConfig.backendOrigin, entry.value, reason: entry.key);
    }
  });
}
