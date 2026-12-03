import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';

import '../../../core/network/api_client.dart';
import '../domain/notary_models.dart';

/// Admin-only notary documents kept under a customer (`/api/admin/customers/:uid/notary`, `/api/admin/notary/*`).
abstract interface class NotaryRepository {
  Future<List<NotaryDocument>> list(String uid);

  /// Signs, uploads the bytes, then records the document. Throws [ApiException] (e.g. `FILE_NOT_UPLOADED`).
  Future<NotaryDocument> upload(String uid, {required NotaryFile file, required String title, required NotaryCategory category, String? note});

  /// A short-lived signed link to the file.
  Future<Uri> viewUrl(String docId);
  Future<void> remove(String docId, {required String reason});
}

class NotaryApiRepository implements NotaryRepository {
  NotaryApiRepository(this._api, this._http);

  final ApiClient _api;

  /// Plain client for the signed PUT: no API base URL and no auth header.
  final http.Client _http;

  @override
  Future<List<NotaryDocument>> list(String uid) async {
    final res = await _api.get('/api/admin/customers/$uid/notary');
    return [for (final d in (res['documents'] as List? ?? const [])) if (d is Map) NotaryDocument.fromJson(d.cast<String, dynamic>())];
  }

  @override
  Future<NotaryDocument> upload(String uid, {required NotaryFile file, required String title, required NotaryCategory category, String? note}) async {
    final mime = file.mime ?? (throw ApiException(422, 'UNSUPPORTED_FILE_TYPE'));
    final sign = await _api.post('/api/admin/customers/$uid/notary/sign', body: {'mime': mime, 'sizeBytes': file.size});
    final target = (sign['upload'] as Map?)?.cast<String, dynamic>() ?? const {};
    final url = Uri.tryParse(target['url'] as String? ?? '');
    if (url == null || !url.hasScheme) throw ApiException(0, 'FILE_NOT_UPLOADED');
    final headers = {for (final e in ((target['headers'] as Map?) ?? const {}).entries) '${e.key}': '${e.value}'};
    try {
      final res = await _http.put(url, headers: headers, body: file.bytes).timeout(const Duration(seconds: 60));
      if (res.statusCode < 200 || res.statusCode >= 300) throw ApiException(res.statusCode, 'FILE_NOT_UPLOADED');
    } on ApiException {
      rethrow;
    } catch (_) {
      throw ApiException(0, 'FILE_NOT_UPLOADED');
    }
    final created = await _api.post('/api/admin/customers/$uid/notary', body: {
      'docId': sign['docId'],
      'fileRef': sign['fileRef'],
      'title': title.trim(),
      'category': category.code,
      if (note != null && note.trim().isNotEmpty) 'note': note.trim(),
    });
    return NotaryDocument.fromJson(created);
  }

  @override
  Future<Uri> viewUrl(String docId) async {
    final res = await _api.get('/api/admin/notary/$docId/url');
    return Uri.parse(res['url'] as String? ?? '');
  }

  @override
  Future<void> remove(String docId, {required String reason}) => _api.post('/api/admin/notary/$docId/remove', body: {'reason': reason});
}

final notaryHttpClientProvider = Provider<http.Client>((ref) => http.Client());

final notaryRepositoryProvider = Provider<NotaryRepository>((ref) => NotaryApiRepository(ref.watch(apiClientProvider), ref.watch(notaryHttpClientProvider)));

final notaryDocumentsProvider = FutureProvider.autoDispose.family<List<NotaryDocument>, String>(
  (ref, uid) => ref.watch(notaryRepositoryProvider).list(uid),
  retry: (_, _) => null,
);

/// Opens a link outside the app. Overridable so tests never reach the platform.
final externalLinkLauncherProvider = Provider<Future<bool> Function(Uri)>((ref) => (uri) => launchUrl(uri, mode: LaunchMode.externalApplication));

/// Lets the admin choose a file. Overridable in tests.
final notaryFilePickerProvider = Provider<Future<NotaryFile?> Function()>((ref) => () async {
      final files = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: const ['pdf', 'jpg', 'jpeg', 'png']);
      if (files.isEmpty) return null;
      return NotaryFile(name: files.first.name, bytes: await files.first.readAsBytes());
    });
