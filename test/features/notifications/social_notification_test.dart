import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:kmstry_frontend/core/network/api_client.dart';
import 'package:kmstry_frontend/core/network/request_session.dart';
import 'package:kmstry_frontend/features/notifications/data/notification_model.dart';
import 'package:kmstry_frontend/features/notifications/data/notification_repository.dart';
import 'package:kmstry_frontend/features/notifications/data/social_notification.dart';
import '../../support/social_notice_fixtures.dart';

class _Api extends ApiClient {
  final calls = <({String path, Map<String, String>? headers})>[];
  Completer<Object?>? pending;
  Object? result;
  Map<String, dynamic>? sent;
  @override
  Future<dynamic> patch(
    String path, {
    Map<String, String>? headers,
    Map<String, dynamic>? body,
  }) async {
    calls.add((path: path, headers: headers));
    sent = body;
    return pending == null ? result : await pending!.future;
  }

  @override
  Future<dynamic> get(
    String path, {
    Map<String, String>? headers,
    Duration timeout = const Duration(seconds: 10),
  }) async {
    calls.add((path: path, headers: headers));
    return pending == null ? result : await pending!.future;
  }
}

class _Repository extends NotificationRepository {
  _Repository({super.api, super.tokenProvider});
  int revision = 0;
  @override
  Object get scope => revision;
}

void main() {
  test(
    'visible receipt uses the exact displayed version and a server-provided remaining count',
    () async {
      final api = _Api()
        ..result = {
          'updatedIds': ['shown'],
          'unreadCount': 3,
        };
      final repo = _Repository(api: api, tokenProvider: () async => 'token');
      final item = NotificationModel(
        id: 'shown',
        type: 'liked_you',
        title: 'Sender',
        body: '',
        createdAt: DateTime.utc(2026, 7, 20),
      );
      final receipt = await repo.markVisibleAsRead([item]);
      expect(api.calls.single.path, '/notifications/read-visible');
      expect(api.sent, {
        'items': [
          {'id': 'shown', 'createdAt': '2026-07-20T00:00:00.000Z'},
        ],
      });
      expect(receipt.updatedIds, {'shown'});
      expect(receipt.unreadCount, 3);
      api.result = [];
      await repo.getNotifications(before: item);
      expect(Uri.parse(api.calls.last.path).queryParameters, {
        'limit': '50',
        'cursor': '2026-07-20T00:00:00.000Z',
        'cursorId': 'shown',
      });
    },
  );

  test('a late badge response cannot cross accounts', () async {
    final api = _Api()..pending = Completer<Object?>();
    final repo = _Repository(api: api, tokenProvider: () async => 'token');
    final result = repo.getUnreadCount();
    await Future<void>.delayed(Duration.zero);
    expect(api.calls.single.path, '/notifications/unread-count');
    repo.revision++;
    api.pending!.complete({'unreadCount': 2});
    await expectLater(result, throwsA(isA<RequestSessionChanged>()));
  });

  for (final kind in socialNotificationKinds) {
    test('$kind validates its exact source and destination', () {
      final ref = SocialNoticeRef.parse(
        noticeRef(kind).id,
        kind,
        noticeData(kind),
      )!;
      final result = SocialNoticeResolution.parse(noticeResponse(kind), ref)!;
      expect(result.notice.kind, kind);
      expect(result.chatId, ref.isRequest ? null : 'chat-1');
      expect(SocialNoticeResolution.parse({'available': false}, ref), isNull);
    });
    test(
      '$kind rejects malformed, swapped and contradicted source metadata',
      () {
        for (final entry in {
          'request_id': 'another-request',
          'notice_version': 'old-version',
          'actor_user_id': '',
          'social_schema_version': 2,
        }.entries) {
          expect(
            SocialNoticeRef.parse('id', kind, {
              ...noticeData(kind),
              entry.key: entry.value,
            }),
            isNull,
          );
        }
        expect(
          SocialNoticeRef.parse('id', kind, {
            ...noticeData(kind),
            'social_notice': {
              'kind': kind,
              'request_id': 'other',
              'notice_version': 'other:$kind',
              'target_user_id': 'person-b',
            },
          }),
          isNull,
        );
      },
    );
    test(
      '$kind never trusts a different response ID, request, target or destination',
      () {
        for (final entry in {
          'id': 'other',
          'kind': 'unknown',
          'request_id': 'newer',
          'notice_version': 'newer:$kind',
          'target_user_id': 'third-person',
          'destination': 'home',
          'focus': 'other',
          'social_relationship': null,
        }.entries) {
          expect(
            () => SocialNoticeResolution.parse({
              ...noticeResponse(kind),
              entry.key: entry.value,
            }, noticeRef(kind)),
            throwsFormatException,
          );
        }
      },
    );
  }
  test(
    'ended/accepted request snapshots never navigate to another relationship',
    () {
      for (final fixture in ['01-', '05-', '16-', '22-']) {
        expect(
          () => noticeResolution('interest_requested', fixture: fixture),
          throwsFormatException,
        );
      }
      expect(
        () => noticeResolution('connect_requested', fixture: '03-'),
        throwsFormatException,
      );
      expect(
        () => noticeResolution('temporary_chat_started', fixture: '16-'),
        throwsFormatException,
      );
      expect(
        () => noticeResolution('connect_accepted', fixture: '09-'),
        throwsFormatException,
      );
    },
  );
  test(
    'inbox root metadata survives parsing without inventing legacy actions',
    () {
      final ref = noticeRef('connect_requested');
      final model = NotificationModel.fromJson({
        'id': ref.id,
        'type': ref.kind,
        'data': noticeData(ref.kind),
        'social_notice': {
          'kind': ref.kind,
          'request_id': ref.requestId,
          'notice_version': ref.version,
          'target_user_id': ref.targetUserId,
        },
        'relatedUser': {'id': 'person-b', 'fullName': 'Person B'},
      });
      expect(model.socialNotice?.requestId, 'connect-1');
      expect(model.data?['relatedUser'], isNotNull);
      expect(model.data?.containsKey('relationship'), isFalse);
    },
  );
  test(
    'repository encodes only exact notice/version, authenticates, and parses the response',
    () async {
      final api = _Api()..result = noticeResponse('connect_requested');
      final repo = NotificationRepository(
        api: api,
        tokenProvider: () async => 'synthetic-token',
      );
      expect(
        (await repo.resolveSocialNotice(
          noticeRef('connect_requested'),
        ))?.notice.kind,
        'connect_requested',
      );
      final uri = Uri.parse(api.calls.single.path);
      expect(uri.path, '/social/notifications/notice-connect_requested');
      expect(uri.queryParameters, {'version': 'connect-1:connect_requested'});
      expect(api.calls.single.headers, {
        'Authorization': 'Bearer synthetic-token',
      });
    },
  );
  test('account change during token lookup sends no request', () async {
    final api = _Api();
    final token = Completer<String?>();
    final repo = _Repository(api: api, tokenProvider: () => token.future);
    final read = repo.resolveSocialNotice(noticeRef('connect_requested'));
    repo.revision++;
    token.complete('old-token');
    await expectLater(read, throwsA(isA<RequestSessionChanged>()));
    expect(api.calls, isEmpty);
  });
  test('account change during resolution discards the old response', () async {
    final api = _Api()..pending = Completer<Object?>();
    final repo = _Repository(api: api, tokenProvider: () async => 'token');
    final read = repo.resolveSocialNotice(noticeRef('connect_requested'));
    await Future<void>.delayed(Duration.zero);
    repo.revision++;
    api.pending!.complete(noticeResponse('connect_requested'));
    await expectLater(read, throwsA(isA<RequestSessionChanged>()));
  });
}
