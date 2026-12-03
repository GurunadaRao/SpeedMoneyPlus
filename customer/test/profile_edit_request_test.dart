import 'dart:convert';

import 'package:customer/core/network/api_client.dart';
import 'package:customer/features/profile/data/profile_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  test('an edit-access request sends the fields, the reason category and the reason (the server requires all three)', () async {
    late Map<String, dynamic> sent;
    final api = ApiClient(
      baseUrl: 'http://test',
      tokenProvider: () async => 't',
      client: MockClient((r) async {
        sent = jsonDecode(r.body) as Map<String, dynamic>;
        expect('${r.method} ${r.url.path}', 'POST /api/profile/edit-requests');
        return http.Response(jsonEncode({'requestId': 'per_1'}), 201);
      }),
    );
    await ProfileRepository(api).createEditRequest(fields: ['firstName', 'lastName'], category: 'name_correction', reason: 'My surname is misspelt');
    expect(sent, {
      'requestedFields': ['firstName', 'lastName'],
      'reasonCategory': 'name_correction',
      'reason': 'My surname is misspelt',
    });
  });

  test('a pending request is explained in plain words', () {
    expect(ApiException(409, 'PENDING_REQUEST_EXISTS').message, 'You already have an edit request waiting for review.');
  });
}
