import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:kmstry_frontend/core/network/api_client.dart';
import 'package:kmstry_frontend/core/network/api_exception.dart';
import 'package:kmstry_frontend/core/network/request_session.dart';
import 'package:kmstry_frontend/features/people/data/connect_repository.dart';
import 'package:kmstry_frontend/features/people/data/interest_command.dart';
import '../../support/connect_fixtures.dart';

class _Api extends ApiClient {
  String? path;
  Map<String, dynamic>? body;
  Map<String, String>? headers;
  Object? failure;
  Completer<Object>? pending;
  @override
  Future<dynamic> post(
    String path, {
    Map<String, dynamic>? body,
    Map<String, String>? headers,
  }) async {
    this.path = path;
    this.body = body;
    this.headers = headers;
    if (failure != null) throw failure!;
    return pending == null
        ? {'social_relationship': connectPayload('05-')}
        : await pending!.future;
  }
}

class _Scoped extends ConnectRepository {
  _Scoped(_Api api)
    : super(api: api, tokenProvider: () async => 'fixture-token');
  int revision = 1;
  @override
  Object get scope => revision;
}

InterestCommand command(
  InterestAction action, {
  String? request = 'current-request',
}) => InterestCommand(
  action: action,
  operationId: ConnectCommand.newOperationId(),
  pairVersion: 12,
  viewerCheckinId: 'viewer-visit',
  targetCheckinId: 'target-visit',
  requestId: request,
);

void main() {
  for (final action in InterestAction.values) {
    test(
      '$action uses exact B04 route and expected visits without actor identity',
      () async {
        final api = _Api();
        final repo = _Scoped(api);
        final input = command(
          action,
          request: action == InterestAction.send ? null : 'request-1',
        );
        final response = await repo.executeInterest('person-b', input);
        expect(
          api.path,
          '/social/relationships/person-b/interest${action == InterestAction.send ? '' : '/${action.name}'}',
        );
        expect(api.headers, {'Authorization': 'Bearer fixture-token'});
        expect(api.body, {
          'client_operation_id': input.operationId,
          'expected_pair_version': 12,
          'expected_viewer_checkin_id': 'viewer-visit',
          'expected_target_checkin_id': 'target-visit',
          if (input.requestId != null) 'request_id': input.requestId,
        });
        expect(response.value!.interestRequestId, isNotNull);
      },
    );
  }
  test('accept without exact request never reaches API', () async {
    final api = _Api();
    await expectLater(
      _Scoped(api).executeInterest(
        'person-b',
        command(InterestAction.accept, request: null),
      ),
      throwsStateError,
    );
    expect(api.path, isNull);
  });
  test('Pass and its Undo can omit request ID', () async {
    final api = _Api();
    for (final action in [InterestAction.pass, InterestAction.undo]) {
      await _Scoped(
        api,
      ).executeInterest('person-b', command(action, request: null));
      expect(api.body!.containsKey('request_id'), false);
    }
  });
  test('account switch during HTTP discards old response', () async {
    final api = _Api()..pending = Completer();
    final repo = _Scoped(api);
    final result = repo.executeInterest(
      'person-b',
      command(InterestAction.send),
    );
    await Future<void>.delayed(Duration.zero);
    repo.revision++;
    api.pending!.complete({'social_relationship': connectPayload('05-')});
    await expectLater(result, throwsA(isA<RequestSessionChanged>()));
  });
  test('quota and conflict errors reach coordinator unchanged', () async {
    final api = _Api();
    final error = ApiException(
      statusCode: 403,
      data: {'errorCode': 'REWIND_LIMIT_REACHED'},
    );
    api.failure = error;
    await expectLater(
      _Scoped(api).executeInterest('person-b', command(InterestAction.undo)),
      throwsA(same(error)),
    );
  });
}
