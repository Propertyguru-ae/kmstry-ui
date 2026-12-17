import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:kmstry_frontend/core/network/api_client.dart';
import 'package:kmstry_frontend/core/network/request_session.dart';
import 'package:kmstry_frontend/features/people/data/connect_repository.dart';
import 'package:kmstry_frontend/features/people/data/social_relationship.dart';
import '../../support/legacy_connect_fixtures.dart';

class _Api extends ApiClient {
  final calls =
      <
        ({
          String path,
          Map<String, dynamic>? body,
          Map<String, String>? headers,
        })
      >[];
  Completer<dynamic>? pending;
  @override
  Future<dynamic> post(
    String path, {
    Map<String, dynamic>? body,
    Map<String, String>? headers,
  }) async {
    calls.add((path: path, body: body, headers: headers));
    return pending == null ? {'matched': true} : await pending!.future;
  }

  @override
  Future<dynamic> delete(String path, {Map<String, String>? headers}) async {
    calls.add((path: path, body: null, headers: headers));
    return pending == null ? {'success': true} : await pending!.future;
  }
}

class _Repo extends ConnectRepository {
  _Repo(ApiClient api, Future<String?> Function() token)
    : super(api: api, tokenProvider: token);
  int scopeValue = 1;
  @override
  Object get scope => scopeValue;
}

void main() {
  test(
    'legacy parser preserves original expiry and opaque request receipt',
    () {
      final read = legacyRead(
        'incoming_pending',
        expiresIn: const Duration(hours: 1),
      );
      expect(read.encoding, RelationshipEncoding.v1);
      expect(read.value!.legacyRequestVersion, legacyVersion);
      expect(
        read.value!.connectionRequestExpiresAt,
        DateTime.utc(2026, 11, 24, 11),
      );
    },
  );
  for (final malformed in ['short', 'A' * 64, 12]) {
    test('invalid legacy receipt $malformed fails closed', () {
      final payload = legacyPayload('incoming_pending');
      (payload['connection'] as Map)['legacy_request_version'] = malformed;
      expect(parseLegacy(payload).encoding, RelationshipEncoding.invalid);
    });
  }
  test('expired snapshot fails closed; a missing receipt remains readable', () {
    expect(
      legacyRead(
        'incoming_pending',
        expiresIn: const Duration(seconds: -1),
      ).encoding,
      RelationshipEncoding.invalid,
    );
    final read = legacyRead('incoming_pending', omitReceipt: true);
    expect(read.encoding, RelationshipEncoding.v1);
    expect(read.value!.legacyRequestVersion, isNull);
  });
  for (final action in [ConnectAction.accept, ConnectAction.decline]) {
    test('$action sends both original receipts only to feed route', () async {
      final api = _Api();
      final repo = ConnectRepository(
        api: api,
        tokenProvider: () async => 'test-token',
      );
      await repo.executeLegacy(
        'person-b',
        LegacyConnectionCommand(
          action: action,
          requestId: legacyRequestId,
          requestVersion: legacyVersion,
          notice: legacyNotice,
        ),
      );
      expect(api.calls.single.path, '/feed/actions');
      expect(api.calls.single.headers, {'Authorization': 'Bearer test-token'});
      expect(api.calls.single.body, {
        'target_user_id': 'person-b',
        'action': action == ConnectAction.accept ? 'interested' : 'pass',
        'legacy_request_id': legacyRequestId,
        'legacy_request_version': legacyVersion,
        'interest_notification_id': legacyNotice.id,
        'interest_notification_version': legacyNotice.version
            .toUtc()
            .toIso8601String(),
      });
    });
  }
  test('cancel puts exact receipt in encoded DELETE query', () async {
    final api = _Api();
    final repo = ConnectRepository(
      api: api,
      tokenProvider: () async => 'test-token',
    );
    await repo.executeLegacy(
      'person/b',
      LegacyConnectionCommand(
        action: ConnectAction.cancel,
        requestId: legacyRequestId,
        requestVersion: legacyVersion,
      ),
    );
    final url = Uri.parse(api.calls.single.path);
    expect(url.path, '/feed/actions/person%2Fb');
    expect(url.queryParameters, {
      'legacy_request_id': legacyRequestId,
      'legacy_request_version': legacyVersion,
    });
    expect(api.calls.single.body, isNull);
  });
  test(
    'neutral legacy send keeps existing body with no fabricated receipt',
    () async {
      final api = _Api();
      final repo = ConnectRepository(
        api: api,
        tokenProvider: () async => 'test-token',
      );
      await repo.executeLegacy(
        'person-b',
        const LegacyConnectionCommand(action: ConnectAction.send),
      );
      expect(api.calls.single.body, {
        'target_user_id': 'person-b',
        'action': 'interested',
      });
    },
  );
  for (final command in [
    const LegacyConnectionCommand(action: ConnectAction.accept),
    LegacyConnectionCommand(
      action: ConnectAction.cancel,
      requestId: legacyRequestId,
    ),
    LegacyConnectionCommand(
      action: ConnectAction.decline,
      requestId: 'connect-1',
      requestVersion: legacyVersion,
    ),
    LegacyConnectionCommand(
      action: ConnectAction.send,
      requestId: legacyRequestId,
    ),
    const LegacyConnectionCommand(action: ConnectAction.remove),
  ]) {
    test('invalid ${command.action} receipt never sends a mutation', () async {
      final api = _Api();
      final repo = ConnectRepository(
        api: api,
        tokenProvider: () async => 'test-token',
      );
      await expectLater(
        repo.executeLegacy('person-b', command),
        throwsStateError,
      );
      expect(api.calls, isEmpty);
    });
  }
  test('context switch during token lookup prevents legacy mutation', () async {
    final api = _Api();
    final token = Completer<String?>();
    final repo = _Repo(api, () => token.future);
    final work = repo.executeLegacy(
      'person-b',
      const LegacyConnectionCommand(action: ConnectAction.send),
    );
    final check = expectLater(work, throwsA(isA<RequestSessionChanged>()));
    repo.scopeValue++;
    token.complete('test-token');
    await check;
    expect(api.calls, isEmpty);
  });
  test('session switch during response discards legacy completion', () async {
    final api = _Api()..pending = Completer();
    final repo = _Repo(api, () async => 'test-token');
    final work = repo.executeLegacy(
      'person-b',
      const LegacyConnectionCommand(action: ConnectAction.send),
    );
    final check = expectLater(work, throwsA(isA<RequestSessionChanged>()));
    await Future<void>.delayed(Duration.zero);
    repo.scopeValue++;
    api.pending!.complete({'matched': true});
    await check;
    expect(api.calls, hasLength(1));
  });
}
