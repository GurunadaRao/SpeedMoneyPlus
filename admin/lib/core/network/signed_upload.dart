import 'package:http/http.dart' as http;

import 'api_client.dart';

/// PUTs [bytes] to the signed upload target a `…/sign` endpoint returned (`{url, method, headers}`). Uses a plain
/// client: no API base URL and no auth header (the link itself is the permission). Any failure is
/// `ApiException(…, 'FILE_NOT_UPLOADED')`.
Future<void> putSignedUpload(http.Client client, Object? target, List<int> bytes) async {
  final t = (target as Map?)?.cast<String, dynamic>() ?? const {};
  final url = Uri.tryParse(t['url'] as String? ?? '');
  if (url == null || !url.hasScheme) throw ApiException(0, 'FILE_NOT_UPLOADED');
  final headers = {for (final e in ((t['headers'] as Map?) ?? const {}).entries) '${e.key}': '${e.value}'};
  try {
    final res = await client.put(url, headers: headers, body: bytes).timeout(const Duration(seconds: 60));
    if (res.statusCode < 200 || res.statusCode >= 300) throw ApiException(res.statusCode, 'FILE_NOT_UPLOADED');
  } on ApiException {
    rethrow;
  } catch (_) {
    throw ApiException(0, 'FILE_NOT_UPLOADED');
  }
}
