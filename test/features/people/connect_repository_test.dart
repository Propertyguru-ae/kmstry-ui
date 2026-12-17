import 'package:flutter_test/flutter_test.dart';
import 'package:kmstry_frontend/core/network/api_client.dart';
import 'package:kmstry_frontend/core/network/api_exception.dart';
import 'package:kmstry_frontend/features/people/data/connect_repository.dart';
import '../../support/connect_fixtures.dart';

class _Api extends ApiClient {
  final calls =
      <
        ({
          String path,
          Map<String, dynamic>? body,
          Map<String, String>? headers,
        })
      >[];
  Object? error;
  @override
  Future<dynamic> get(
    String path, {
    Map<String, String>? headers,
    Duration timeout = const Duration(seconds: 10),
  }) async {
    calls.add((path: path, body: null, headers: headers));
    return {'social_relationship': connectPayload('01-')};
  }

  @override
  Future<dynamic> post(
    String path, {
    Map<String, dynamic>? body,
    Map<String, String>? headers,
  }) async {
    calls.add((path: path, body: body, headers: headers));
    if (error != null) throw error!;
    return {'social_relationship': connectPayload('03-')};
  }
}

void main() {
  test('reads authenticated canonical relationship endpoint', () async {
    final api = _Api();
    final repo = ConnectRepository(
      api: api,
      tokenProvider: () async => 'test-token',
    );
    final read = await repo.read('person-b');
    expect(read.value!.targetUserId, 'person-b');
    expect(api.calls.single.path, '/social/relationships/person-b');
    expect(api.calls.single.headers, {'Authorization': 'Bearer test-token'});
  });
  for (final action in ConnectAction.values) {
    test(
      '$action matches B03 route and strict body without actor/visit data',
      () async {
        final api = _Api();
        final repo = ConnectRepository(
          api: api,
          tokenProvider: () async => 'test-token',
        );
        final command = ConnectCommand(
          action: action,
          operationId: ConnectCommand.newOperationId(),
          pairVersion: 23,
          requestId: action == ConnectAction.send ? null : 'request/with-slash',
          friendshipId: action == ConnectAction.remove
              ? 'friendship/one'
              : null,
        );
        await repo.execute('person-b', command);
        expect(
          api.calls.single.path,
          action == ConnectAction.remove
              ? '/social/relationships/person-b/connections/friendship%2Fone/remove'
              : '/social/relationships/person-b/connect${action == ConnectAction.send ? '' : '/request%2Fwith-slash/${action.name}'}',
        );
        expect(api.calls.single.body, {
          'client_operation_id': command.operationId,
          'expected_pair_version': 23,
        });
        expect(
          command.operationId,
          matches(
            RegExp(
              r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
            ),
          ),
        );
      },
    );
  }
  test('missing request ID and missing token send no HTTP mutation', () async {
    final api = _Api();
    final repo = ConnectRepository(api: api, tokenProvider: () async => null);
    await expectLater(
      repo.execute(
        'person-b',
        const ConnectCommand(
          action: ConnectAction.accept,
          operationId: 'op',
          pairVersion: 1,
        ),
      ),
      throwsStateError,
    );
    await expectLater(
      repo.execute(
        'person-b',
        const ConnectCommand(
          action: ConnectAction.send,
          operationId: 'op',
          pairVersion: 1,
        ),
      ),
      throwsStateError,
    );
    expect(api.calls, isEmpty);
  });
  test('conflict snapshot remains accessible to coordinator', () async {
    final api = _Api();
    final error = ApiException(
      statusCode: 409,
      data: {
        'errorCode': 'RELATIONSHIP_CHANGED',
        'social_relationship': connectPayload('16-'),
      },
    );
    api.error = error;
    final repo = ConnectRepository(
      api: api,
      tokenProvider: () async => 'test-token',
    );
    await expectLater(
      repo.execute(
        'person-b',
        const ConnectCommand(
          action: ConnectAction.send,
          operationId: 'op',
          pairVersion: 1,
        ),
      ),
      throwsA(same(error)),
    );
  });
}
