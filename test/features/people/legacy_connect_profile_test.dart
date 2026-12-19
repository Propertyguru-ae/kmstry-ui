import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kmstry_frontend/core/network/api_exception.dart';
import 'package:kmstry_frontend/core/theme/app_theme.dart';
import 'package:kmstry_frontend/features/chat/data/chat_realtime_service.dart';
import 'package:kmstry_frontend/features/checkin/data/checkin_profile_model.dart';
import 'package:kmstry_frontend/features/checkin/data/checkin_repository.dart';
import 'package:kmstry_frontend/features/notifications/data/notification_realtime_service.dart';
import 'package:kmstry_frontend/features/people/data/match_item_model.dart';
import 'package:kmstry_frontend/features/people/data/match_repository.dart';
import 'package:kmstry_frontend/features/people/data/social_relationship.dart';
import 'package:kmstry_frontend/features/people/presentation/connect_profile_actions.dart';
import 'package:kmstry_frontend/features/people/presentation/connect_profile_controller.dart';
import 'package:kmstry_frontend/features/venue/presentation/profile_preview_page.dart';
import '../../support/legacy_connect_fixtures.dart';

class _Profiles extends CheckinRepository {
  _Profiles(this.read);
  final SocialRelationshipRead read;
  @override
  Future<Set<String>> getBlockedUserIds() async => {};
  @override
  Future<PublicUserProfile> getPublicUserProfile(String id) async =>
      PublicUserProfile(
        id: id,
        fullName: 'Person B',
        gender: '',
        isVerified: false,
        isPremium: false,
        friendCount: 0,
        followedVenueCount: 0,
        bio: 'Profile biography',
        socialRelationship: read,
      );
}

class _Matches extends MatchRepository {
  MatchItem? item;
  final removed = <MatchItem>[];
  VoidCallback? onRemove;
  @override
  Future<MatchItem?> getFriendship(String userId) async => item;
  @override
  Future<void> removeFriend(MatchItem match) async {
    removed.add(match);
    onRemove?.call();
  }
}

void main() {
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
  });
  Future<ConnectProfileController> controls(
    WidgetTester tester,
    FakeLegacyConnectRepository repo,
    String state, {
    bool dark = false,
  }) async {
    final c = ConnectProfileController(
      target: 'person-b',
      repository: repo,
      initial: legacyRead(state),
    );
    addTearDown(c.dispose);
    await c.initialize();
    tester.view.physicalSize = const Size(320, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: dark ? AppTheme.darkTheme : AppTheme.lightTheme,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(1.8)),
          child: child!,
        ),
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(16),
            child: ConnectProfileActions(controller: c, onMessage: () {}),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return c;
  }

  for (final dark in [false, true]) {
    for (final state in [
      'none',
      'incoming_pending',
      'outgoing_pending',
      'connected',
    ]) {
      testWidgets('legacy $state fits narrow profile/large text dark=$dark', (
        tester,
      ) async {
        await controls(
          tester,
          FakeLegacyConnectRepository(),
          state,
          dark: dark,
        );
        expect(
          find.text(switch (state) {
            'incoming_pending' => 'Accept',
            'outgoing_pending' => 'Requested',
            'connected' => 'Connected',
            _ => 'Connect',
          }),
          findsOneWidget,
        );
        expect(find.text('Interested'), findsNothing);
        expect(find.text('Pass'), findsNothing);
        expect(
          find.text('Message'),
          state == 'connected' ? findsOneWidget : findsNothing,
        );
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      });
    }
  }
  testWidgets(
    'cancel shows allowance; quota rejection keeps Requested with approved copy',
    (tester) async {
      final repo = FakeLegacyConnectRepository()
        ..failure = ApiException(
          statusCode: 403,
          data: {'error': 'REWIND_LIMIT_REACHED'},
        );
      await controls(tester, repo, 'outgoing_pending');
      await tester.tap(find.text('Requested'));
      await tester.pumpAndSettle();
      expect(find.textContaining('existing Undo allowance'), findsOneWidget);
      await tester.tap(find.text('Cancel request'));
      await tester.pumpAndSettle();
      expect(find.text('Requested'), findsOneWidget);
      expect(find.text('Connect'), findsNothing);
      expect(
        find.text(
          "You've used all 3 daily undos included with your account. Try again tomorrow.",
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'cancel confirmation refuses a replaced receipt with the same request ID',
    (tester) async {
      final repo = FakeLegacyConnectRepository();
      final c = await controls(tester, repo, 'outgoing_pending');
      await tester.tap(find.text('Requested'));
      await tester.pumpAndSettle();
      c.observe(legacyRead('outgoing_pending', seconds: 2, receipt: 'f' * 64));
      await tester.tap(find.text('Cancel request'));
      await tester.pumpAndSettle();
      expect(repo.legacyCommands, isEmpty);
      expect(find.text('Requested'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );

  Future<void> profile(
    WidgetTester tester,
    FakeLegacyConnectRepository repo,
    SocialRelationshipRead read, {
    bool notice = false,
    _Matches? matches,
    Stream<NotificationRealtimeEnvelope>? events,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: ProfilePreviewPage(
          userId: 'person-b',
          checkinRepository: _Profiles(read),
          connectRepository: repo,
          matchRepository: matches ?? _Matches(),
          interestNotice: notice ? legacyNotice : null,
          realtimeService: NotificationRealtimeService.forTest(
            events: events ?? const Stream.empty(),
            connectionState: const Stream<ChatRealtimeConnectionState>.empty(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets(
    'old notification opens full profile with Connect intent and sends original receipt',
    (tester) async {
      final repo = FakeLegacyConnectRepository()
        ..current = legacyRead('connected', seconds: 2);
      await profile(tester, repo, legacyRead('incoming_pending'), notice: true);
      expect(find.text('Accept'), findsOneWidget);
      expect(
        find.text('Accept to connect and keep chatting after checkout.'),
        findsOneWidget,
      );
      expect(find.text('Interested'), findsNothing);
      expect(
        find.byKey(const ValueKey('visit-interest-explanation')),
        findsNothing,
      );
      await tester.tap(find.text('Accept'));
      await tester.pumpAndSettle();
      expect(repo.legacyCommands.single.notice, legacyNotice);
      expect(find.text('Connected'), findsOneWidget);
      expect(find.text('Message'), findsOneWidget);
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -240));
      await tester.pumpAndSettle();
      expect(find.text('Profile biography'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'old invalidation rereads legacy profile and hides stale notification controls',
    (tester) async {
      final repo = FakeLegacyConnectRepository();
      final events = StreamController<NotificationRealtimeEnvelope>.broadcast();
      addTearDown(events.close);
      await profile(
        tester,
        repo,
        legacyRead('incoming_pending'),
        notice: true,
        events: events.stream,
      );
      events.add(
        const NotificationRealtimeEnvelope(
          event: 'friendship.changed',
          payload: {'otherUserId': 'someone-else'},
        ),
      );
      await tester.pump();
      expect(repo.reads, 0);
      events.add(
        const NotificationRealtimeEnvelope(
          event: 'notification.invalidated',
          payload: {},
        ),
      );
      await tester.pumpAndSettle();
      expect(repo.reads, 1);
      expect(find.text('This request is no longer available.'), findsOneWidget);
      final connect = tester.widget<ButtonStyleButton>(
        find
            .ancestor(
              of: find.text('Connect'),
              matching: find.byWidgetPredicate(
                (widget) => widget is ButtonStyleButton,
              ),
            )
            .first,
      );
      expect(connect.onPressed, isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
  for (final switchScope in [false, true]) {
    testWidgets(
      'legacy removal uses exact old version, scopeSwitch=$switchScope',
      (tester) async {
        final read = legacyRead('connected');
        final repo = FakeLegacyConnectRepository()..current = read;
        final matches = _Matches()
          ..item = MatchItem(
            matchId: read.value!.friendshipId!,
            userId: 'person-b',
            fullName: 'Person B',
            connectionVersion: 'original-version',
            socialRelationship: read,
          );
        matches.onRemove = () {
          repo.current = legacyRead('none', seconds: 2);
        };
        await profile(tester, repo, read, matches: matches);
        await tester.tap(find.text('Connected'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.text('Remove connection?'), findsOneWidget);
        if (switchScope) repo.scopeValue++;
        await tester.tap(find.text('Remove connection'));
        await tester.pumpAndSettle();
        expect(matches.removed, switchScope ? isEmpty : hasLength(1));
        if (!switchScope) {
          expect(matches.removed.single.connectionVersion, 'original-version');
          expect(find.text('Connect'), findsOneWidget);
        }
        expect(repo.commands, isEmpty);
        expect(repo.legacyCommands, isEmpty);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }
}
