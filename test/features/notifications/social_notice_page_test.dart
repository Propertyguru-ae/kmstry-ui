import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kmstry_frontend/core/network/api_exception.dart';
import 'package:kmstry_frontend/core/theme/app_theme.dart';
import 'package:kmstry_frontend/features/notifications/data/notification_repository.dart';
import 'package:kmstry_frontend/features/notifications/data/social_notification.dart';
import 'package:kmstry_frontend/features/notifications/presentation/social_notice_page.dart';
import '../../support/social_notice_fixtures.dart';

class _Repo extends NotificationRepository {
  int revision = 1, calls = 0;
  Future<SocialNoticeResolution?> Function(SocialNoticeRef) read = (_) async =>
      null;
  @override
  Object get scope => revision;
  @override
  Future<SocialNoticeResolution?> resolveSocialNotice(SocialNoticeRef ref) {
    calls++;
    return read(ref);
  }
}

void main() {
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
  });
  Future<void> pump(
    WidgetTester tester,
    _Repo repo, {
    String kind = 'connect_requested',
    bool dark = false,
    TargetPlatform platform = TargetPlatform.iOS,
    double scale = 1,
  }) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: (dark ? AppTheme.darkTheme : AppTheme.lightTheme).copyWith(
          platform: platform,
        ),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: SocialNoticePage(
          notice: noticeRef(kind),
          repository: repo,
          expectedScope: repo.scope,
          destinationBuilder: (result) => Scaffold(
            body: Text('${result.notice.kind}: ${result.chatId ?? 'profile'}'),
          ),
        ),
      ),
    );
  }

  for (final kind in socialNotificationKinds) {
    testWidgets(
      '$kind waits for validation, then opens only its confirmed destination',
      (tester) async {
        final response = Completer<SocialNoticeResolution?>();
        final repo = _Repo()..read = (_) => response.future;
        await pump(tester, repo, kind: kind);
        expect(find.text('Checking notification…'), findsOneWidget);
        expect(repo.calls, 1);
        response.complete(noticeResolution(kind));
        await tester.pumpAndSettle();
        expect(
          find.text(
            '$kind: ${noticeRef(kind).isRequest ? 'profile' : 'chat-1'}',
          ),
          findsOneWidget,
        );
        expect(find.byType(CircularProgressIndicator), findsNothing);
      },
    );
    testWidgets(
      '$kind explains an invalid old notification without opening another request',
      (tester) async {
        await pump(tester, _Repo(), kind: kind);
        await tester.pumpAndSettle();
        expect(find.text(noticeRef(kind).unavailableMessage), findsOneWidget);
        expect(find.textContaining(': profile'), findsNothing);
        expect(find.text('Try again'), findsNothing);
      },
    );
  }
  for (final dark in [false, true]) {
    for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
      testWidgets(
        'network failure has usable retry at large text, dark=$dark platform=$platform',
        (tester) async {
          final repo = _Repo()
            ..read = (_) async => throw Exception('synthetic offline');
          await pump(tester, repo, dark: dark, platform: platform, scale: 1.8);
          await tester.pumpAndSettle();
          expect(
            find.text('Could not check this notification. Please try again.'),
            findsOneWidget,
          );
          expect(tester.takeException(), isNull);
          repo.read = (_) async => noticeResolution('connect_requested');
          await tester.tap(find.text('Try again'));
          await tester.pumpAndSettle();
          expect(repo.calls, 2);
          expect(find.text('connect_requested: profile'), findsOneWidget);
        },
      );
    }
  }
  testWidgets(
    'account change during a slow response never opens the old account profile',
    (tester) async {
      final pending = Completer<SocialNoticeResolution?>();
      final repo = _Repo()..read = (_) => pending.future;
      await pump(tester, repo);
      repo.revision++;
      pending.complete(noticeResolution('connect_requested'));
      await tester.pumpAndSettle();
      expect(
        find.text('Your account changed. Open the notification again.'),
        findsOneWidget,
      );
      expect(find.text('connect_requested: profile'), findsNothing);
    },
  );
  testWidgets(
    'venue context is explained without automatically switching accounts',
    (tester) async {
      final repo = _Repo()
        ..read = (_) async => throw ApiException(
          statusCode: 403,
          data: {'errorCode': 'PERSONAL_CONTEXT_REQUIRED'},
        );
      await pump(tester, repo);
      await tester.pumpAndSettle();
      expect(
        find.text('Switch to your personal account to open this notification.'),
        findsOneWidget,
      );
      expect(find.text('Try again'), findsNothing);
    },
  );
  testWidgets('background completion is discarded and resume validates again', (
    tester,
  ) async {
    final pending = Completer<SocialNoticeResolution?>();
    final repo = _Repo()..read = (_) => pending.future;
    await pump(tester, repo);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    pending.complete(noticeResolution('connect_requested'));
    await tester.pump();
    expect(find.text('connect_requested: profile'), findsNothing);
    repo.read = (_) async => null;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(repo.calls, 2);
    expect(find.text('This request is no longer available.'), findsOneWidget);
  });
  testWidgets('leaving while resolving does not navigate after disposal', (
    tester,
  ) async {
    final pending = Completer<SocialNoticeResolution?>();
    final repo = _Repo()..read = (_) => pending.future;
    await pump(tester, repo);
    await tester.pumpWidget(const MaterialApp(home: Text('Elsewhere')));
    pending.complete(noticeResolution('connect_requested'));
    await tester.pumpAndSettle();
    expect(find.text('Elsewhere'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
