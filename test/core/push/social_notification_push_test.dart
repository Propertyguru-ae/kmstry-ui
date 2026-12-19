import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kmstry_frontend/core/push/push_audience.dart';
import 'package:kmstry_frontend/core/push/push_deep_link_handler.dart';
import 'package:kmstry_frontend/features/notifications/data/notification_repository.dart';
import 'package:kmstry_frontend/features/notifications/data/social_notification.dart';
import 'package:kmstry_frontend/features/notifications/presentation/social_notice_page.dart';
import '../../support/social_notice_fixtures.dart';

class _Notifications extends NotificationRepository {
  final requests = <SocialNoticeRef>[];
  Future<SocialNoticeResolution?> Function() read = () async => null;
  int revision = 0;
  @override
  Object get scope => revision;
  @override
  Future<SocialNoticeResolution?> resolveSocialNotice(SocialNoticeRef ref) {
    requests.add(ref);
    return read();
  }
}

Map<String, dynamic> _push(String kind) => {
  ...noticeData(kind),
  'recipientUserId': 'reviewer',
  'pushSessionId': 'login-one',
};

void main() {
  setUp(() {
    final claims = base64Url.encode(
      utf8.encode(jsonEncode({'sub': 'reviewer'})),
    );
    FlutterSecureStorage.setMockInitialValues({
      'access_token': 'header.$claims.signature',
      'refresh_token': 'refresh',
      'registered_push_session': 'login-one',
    });
    PushAudience.resume();
  });

  for (final kind in socialNotificationKinds) {
    testWidgets(
      '$kind uses the exact authenticated source and explains an ended notice',
      (tester) async {
        final key = GlobalKey<NavigatorState>();
        final repo = _Notifications();
        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: key,
            home: const Scaffold(body: Text('Home')),
          ),
        );
        await PushDeepLinkHandler.forTest(repo).routeFromData(key, _push(kind));
        await tester.pumpAndSettle();
        expect(repo.requests.single.id, 'notice-$kind');
        expect(repo.requests.single.version, noticeRef(kind).version);
        expect(find.text(noticeRef(kind).unavailableMessage), findsOneWidget);
        expect(find.byType(SocialNoticePage), findsOneWidget);
      },
    );
  }

  testWidgets('duplicate push taps share one route and can reopen after Back', (
    tester,
  ) async {
    final key = GlobalKey<NavigatorState>();
    final pending = Completer<SocialNoticeResolution?>();
    final repo = _Notifications()..read = () => pending.future;
    final handler = PushDeepLinkHandler.forTest(repo);
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: key,
        home: const Scaffold(body: Text('Home')),
      ),
    );
    await Future.wait([
      handler.routeFromData(key, _push('connect_requested')),
      handler.routeFromData(key, _push('connect_requested')),
    ]);
    await tester.pump();
    expect(repo.requests, hasLength(1));
    pending.complete(null);
    await tester.pumpAndSettle();
    await handler.routeFromData(key, _push('connect_requested'));
    await tester.pumpAndSettle();
    expect(repo.requests, hasLength(1));
    key.currentState!.pop();
    await tester.pumpAndSettle();
    expect(find.text('Home'), findsOneWidget);
    await handler.routeFromData(key, _push('connect_requested'));
    await tester.pumpAndSettle();
    expect(repo.requests, hasLength(2));
  });

  testWidgets(
    'a different notice opens while a prior notice route is still present',
    (tester) async {
      final key = GlobalKey<NavigatorState>();
      final repo = _Notifications();
      final handler = PushDeepLinkHandler.forTest(repo);
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: key,
          home: const Scaffold(body: Text('Home')),
        ),
      );
      await handler.routeFromData(key, _push('connect_requested'));
      await tester.pumpAndSettle();
      await handler.routeFromData(key, _push('temporary_chat_started'));
      await tester.pumpAndSettle();
      expect(repo.requests.map((r) => r.kind), [
        'connect_requested',
        'temporary_chat_started',
      ]);
      expect(find.text('This visit chat is no longer active.'), findsOneWidget);
      key.currentState!.pop();
      await tester.pumpAndSettle();
      expect(find.text('This request is no longer available.'), findsOneWidget);
      await handler.routeFromData(key, _push('connect_requested'));
      await tester.pumpAndSettle();
      expect(repo.requests, hasLength(2));
    },
  );

  for (final invalid in [
    'different user',
    'old login',
    'no audience',
    'malformed source',
  ]) {
    testWidgets('does not resolve a $invalid push', (tester) async {
      final key = GlobalKey<NavigatorState>();
      final repo = _Notifications();
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: key,
          home: const Scaffold(body: Text('Home')),
        ),
      );
      final data = _push('interest_requested');
      switch (invalid) {
        case 'different user':
          data['recipientUserId'] = 'another';
        case 'old login':
          data['pushSessionId'] = 'old';
        case 'no audience':
          data.remove('recipientUserId');
        case 'malformed source':
          data['notice_version'] = 'another-request';
      }
      await PushDeepLinkHandler.forTest(repo).routeFromData(key, data);
      await tester.pumpAndSettle();
      expect(repo.requests, isEmpty);
      expect(find.text('Home'), findsOneWidget);
    });
  }

  for (final arrivesFirst in [true, false]) {
    testWidgets(
      'cold start routes once whether message precedes shell=$arrivesFirst',
      (tester) async {
        final key = GlobalKey<NavigatorState>();
        final repo = _Notifications();
        final handler = PushDeepLinkHandler.forTest(repo);
        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: key,
            home: const Scaffold(body: Text('Home')),
          ),
        );
        if (arrivesFirst) {
          handler.queueColdStartForTest(key, _push('connect_requested'));
          await tester.pump();
          expect(repo.requests, isEmpty);
          handler.consumePendingColdStart();
        } else {
          handler.consumePendingColdStart();
          handler.queueColdStartForTest(key, _push('connect_requested'));
        }
        await tester.pumpAndSettle();
        expect(repo.requests, hasLength(1));
        handler.consumePendingColdStart();
        await tester.pumpAndSettle();
        expect(repo.requests, hasLength(1));
        expect(find.byType(SocialNoticePage), findsOneWidget);
      },
    );
  }

  testWidgets(
    'a deferred cold-start notice is checked against the current login',
    (tester) async {
      final key = GlobalKey<NavigatorState>();
      final repo = _Notifications();
      final handler = PushDeepLinkHandler.forTest(repo);
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: key,
          home: const Scaffold(body: Text('Home')),
        ),
      );
      handler.queueColdStartForTest(key, _push('connect_requested'));
      FlutterSecureStorage.setMockInitialValues({});
      handler.consumePendingColdStart();
      await tester.pumpAndSettle();
      expect(repo.requests, isEmpty);
      expect(find.text('Home'), findsOneWidget);
    },
  );
}
