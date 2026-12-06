import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:setflow/data/business_repository.dart';
import 'package:setflow/data/supabase_business_repository.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _userId = '11111111-1111-4111-8111-111111111111';
const _checkId = '22222222-2222-4222-8222-222222222222';
const _applicationId = '33333333-3333-4333-8333-333333333333';
const _documentId = '44444444-4444-4444-8444-444444444444';

void main() {
  test(
    'verification sends corrected inputs and preserves leading zeroes',
    () async {
      final requests = <http.Request>[];
      final client = await _client((request) async {
        requests.add(request);
        return _json({
          'id': _checkId,
          'status': 'administrative_action',
          'message': '추가 심사가 필요해요.',
          'checked_at': '2026-10-27T03:00:00Z',
          'details': ['자격정지'],
        });
      });
      final result = await SupabaseBusinessRepository(client)
          .verifyTrainerCredential(
            holderName: ' 홍길동 ',
            credentialNumber: ' 00123456 ',
            qualification: TrainerQualification.lifestyle2,
          );
      expect(
        requests.single.url.path,
        '/functions/v1/verify-trainer-credential',
      );
      expect(jsonDecode(requests.single.body), {
        'holderName': '홍길동',
        'credentialNumber': '00123456',
        'qualificationCode': 'LSC2',
      });
      expect(result.id, _checkId);
      expect(result.status, TrainerCredentialStatus.administrativeAction);
      expect(result.details, ['자격정지']);
      expect(result.checkedAt, DateTime.utc(2026, 10, 27, 3));
    },
  );

  test(
    'invalid number and long names never reach the external function',
    () async {
      var calls = 0;
      final client = await _client((request) async {
        calls++;
        return _json({});
      });
      final repository = SupabaseBusinessRepository(client);
      for (final number in ['123456789', '1234-5678', '']) {
        await expectLater(
          repository.verifyTrainerCredential(
            holderName: '홍길동',
            credentialNumber: number,
            qualification: TrainerQualification.lifestyle2,
          ),
          throwsArgumentError,
        );
      }
      await expectLater(
        repository.verifyTrainerCredential(
          holderName: '가' * 21,
          credentialNumber: '00123456',
          qualification: TrainerQualification.lifestyle2,
        ),
        throwsArgumentError,
      );
      expect(calls, 0);
    },
  );

  test(
    'server errors cannot masquerade as a negative credential match',
    () async {
      final client = await _client(
        (request) async => _json({'message': '조회가 잦아요.'}, 429),
      );
      await expectLater(
        SupabaseBusinessRepository(client).verifyTrainerCredential(
          holderName: '홍길동',
          credentialNumber: '00123456',
          qualification: TrainerQualification.lifestyle2,
        ),
        throwsA(isA<FunctionException>()),
      );
    },
  );

  test(
    'submission links only a server verification id, not client results',
    () async {
      Map<String, dynamic>? submitted;
      final client = await _client((request) async {
        if (request.url.path.startsWith('/storage/v1/object/')) {
          return _json({'Key': 'trainer-documents/test', 'Id': _documentId});
        }
        expect(
          request.url.path,
          '/rest/v1/rpc/submit_trainer_application_verified',
        );
        submitted = jsonDecode(request.body) as Map<String, dynamic>;
        return _json({
          'id': _applicationId,
          'status': 'pending',
          'name': '홍길동',
        });
      });
      final png = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
      );
      final result = await SupabaseBusinessRepository(client)
          .submitTrainerApplication(
            TrainerApplicationInput(
              displayName: '홍길동',
              credentialNumber: '00123456',
              qualification: TrainerQualification.lifestyle2,
              credentialVerificationId: _checkId,
              documents: [
                for (final type in [
                  TrainerApplicationDocumentType.nationalCertificate,
                  TrainerApplicationDocumentType.identity,
                ])
                  TrainerApplicationDocumentInput(
                    type: type,
                    bytes: png,
                    fileName: 'document.png',
                    contentType: 'image/png',
                  ),
              ],
            ),
          );
      expect(result.status, BusinessApplicationStatus.pending);
      expect(submitted!['credential_verification_id'], _checkId);
      expect(submitted!['qualification_code'], 'LSC2');
      expect(submitted!['certification_number'], '00123456');
      expect(
        submitted!.keys,
        unorderedEquals([
          'name',
          'certification_number',
          'documents',
          'qualification_code',
          'credential_verification_id',
        ]),
      );
      for (final document in submitted!['documents'] as List) {
        expect(document['file_path'], startsWith('$_userId/pending/'));
        expect(document['file_path'], isNot(contains('https://')));
      }
    },
  );

  test('admin evidence survives a failed private image URL request', () async {
    var signAttempts = 0;
    final client = await _client((request) async {
      if (request.url.path.endsWith('get_my_business_access')) {
        return _json({
          'user': {'id': _userId, 'role': 'admin'},
          'available_roles': ['member', 'admin'],
        });
      }
      if (request.url.path.endsWith('trainer_applications')) {
        expect(
          request.url.queryParameters['select'],
          contains('credential_verification:'),
        );
        return _json([
          {
            'id': _applicationId,
            'status': 'pending',
            'name': '홍길동',
            'qualification_code': 'LSC2',
            'credential_number': '00123456',
            'credential_verification': {
              'id': _checkId,
              'status': 'matched',
              'message': '확인됐어요.',
              'details': ['보디빌딩'],
            },
            'trainer_documents': [
              {
                'id': _documentId,
                'doc_type': 'national',
                'file_path': '$_userId/pending/request/national.jpg',
              },
            ],
          },
        ]);
      }
      if (request.url.path.endsWith('gym_applications')) return _json([]);
      if (request.url.path.startsWith('/storage/v1/object/sign/')) {
        signAttempts++;
        return _json({'message': 'object missing'}, 404);
      }
      fail('Unexpected request ${request.url}');
    });
    final application = (await SupabaseBusinessRepository(
      client,
    ).listApplications()).single;
    expect(
      application.credentialVerification?.status,
      TrainerCredentialStatus.matched,
    );
    expect(application.credentialNumber, '00123456');
    expect(application.qualification, TrainerQualification.lifestyle2);
    expect(application.documents.single.id, _documentId);
    expect(application.documents.single.imageUrl, isNull);
    expect(signAttempts, 1);
  });
}

http.Response _json(Object data, [int status = 200]) => http.Response(
  jsonEncode(data),
  status,
  headers: {'content-type': 'application/json'},
);

Future<SupabaseClient> _client(
  Future<http.Response> Function(http.Request) handle,
) async {
  final client = SupabaseClient(
    'https://example.supabase.co',
    'test-anon-key',
    httpClient: MockClient((request) async {
      final response = await handle(request);
      return http.Response.bytes(
        response.bodyBytes,
        response.statusCode,
        headers: response.headers,
        request: request,
      );
    }),
    authOptions: const AuthClientOptions(autoRefreshToken: false),
    postgrestOptions: const PostgrestClientOptions(retryEnabled: false),
  );
  addTearDown(client.dispose);
  await client.auth.recoverSession(
    jsonEncode({
      'access_token': 'test-access-token',
      'refresh_token': 'test-refresh-token',
      'token_type': 'bearer',
      'expires_in': 3600,
      'user': {
        'id': _userId,
        'email': 'trainer@example.com',
        'app_metadata': {},
        'user_metadata': {},
        'aud': 'authenticated',
        'created_at': '2026-10-27T00:00:00Z',
      },
    }),
  );
  return client;
}
