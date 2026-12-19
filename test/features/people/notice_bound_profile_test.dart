import 'dart:async';
import 'package:flutter/material.dart' hide ConnectionState;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kmstry_frontend/features/checkin/data/checkin_repository.dart';
import 'package:kmstry_frontend/features/checkin/data/checkin_profile_model.dart';
import 'package:kmstry_frontend/features/chat/data/chat_realtime_service.dart';
import 'package:kmstry_frontend/features/notifications/data/notification_realtime_service.dart';
import 'package:kmstry_frontend/features/people/data/connect_repository.dart';
import 'package:kmstry_frontend/features/people/data/interest_command.dart';
import 'package:kmstry_frontend/features/people/data/social_relationship.dart';
import 'package:kmstry_frontend/features/people/presentation/connect_profile_controller.dart';
import 'package:kmstry_frontend/features/venue/presentation/profile_preview_page.dart';
import '../../support/connect_fixtures.dart';
import '../../support/interest_fixtures.dart';
import '../../support/social_notice_fixtures.dart';

SocialRelationshipRead parseConnect(Map<String, dynamic> json) =>
    SocialRelationshipRead.fromPayload(
      json,
      surface: RelationshipSurface.profile,
      targetUserId: 'person-b',
    );

class _Profiles extends CheckinRepository {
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
        socialRelationship: connectRead('08-'),
      );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
  });
  test(
    'an old Connect notice cannot accept a newer incoming request',
    () async {
      final repo = FakeConnectRepository();
      final c = ConnectProfileController(
        target: 'person-b',
        repository: repo,
        initial: connectRead('04-'),
        notice: noticeRef('connect_requested'),
      );
      addTearDown(c.dispose);
      await c.initialize();
      expect(c.canAct, isTrue);
      final changed = connectPayload('04-', version: 20);
      (changed['connection'] as Map)['request_id'] = 'connect-new';
      c.observe(parseConnect(changed));
      expect(c.noticeUnavailable, isTrue);
      await c.act(ConnectAction.accept);
      expect(repo.commands, isEmpty);
    },
  );
  test(
    'an old Interested notice cannot send or accept a new visit request',
    () async {
      final repo = FakeInterestRepository();
      final c = ConnectProfileController(
        target: 'person-b',
        repository: repo,
        initial: connectRead('06-'),
        notice: noticeRef('interest_requested'),
      );
      addTearDown(c.dispose);
      await c.initialize();
      final changed = connectPayload('06-', version: 20);
      (changed['interest'] as Map)['request_id'] = 'interest-new';
      c.observe(parseConnect(changed));
      expect(c.noticeUnavailable, isTrue);
      await c.actOnInterest(InterestAction.accept);
      expect(repo.interests, isEmpty);
    },
  );
  test(
    'explicit acceptance consumes the notice context and retains the confirmed chat',
    () async {
      final repo = FakeConnectRepository()
        ..next = connectRead('16-', version: 20);
      final c = ConnectProfileController(
        target: 'person-b',
        repository: repo,
        initial: connectRead('04-'),
        notice: noticeRef('connect_requested'),
      );
      addTearDown(c.dispose);
      await c.initialize();
      await c.act(ConnectAction.accept);
      expect(c.noticeUnavailable, isFalse);
      expect(c.chatId, 'chat-1');
    },
  );
  test(
    'accepting Interested retains the independent pending Connect action',
    () async {
      final repo = FakeInterestRepository()
        ..interestNext = connectRead('11-', version: 20);
      final c = ConnectProfileController(
        target: 'person-b',
        repository: repo,
        initial: connectRead('08-'),
        notice: noticeRef('interest_requested'),
      );
      addTearDown(c.dispose);
      await c.initialize();
      await c.actOnInterest(InterestAction.accept);
      expect(c.noticeUnavailable, isFalse);
      expect(c.chatId, 'chat-1');
      expect(c.requestId, 'connect-1');
    },
  );
  test(
    'invalidation disables old actions immediately while keeping their labels stable',
    () async {
      final repo = FakeConnectRepository()..reading = Completer();
      final c = ConnectProfileController(
        target: 'person-b',
        repository: repo,
        initial: connectRead('04-'),
        notice: noticeRef('connect_requested'),
      );
      addTearDown(c.dispose);
      await c.initialize();
      final refresh = c.invalidate();
      expect(c.canAct, isFalse);
      expect(c.requestId, 'connect-1');
      repo.reading!.complete(connectRead('01-', version: 20));
      await refresh;
      expect(c.noticeUnavailable, isTrue);
      expect(c.chatId, isNull);
    },
  );
  testWidgets(
    'Interested entry expands its panel, keeps Connect and bio, and refreshes on matching realtime only',
    (tester) async {
      final events = StreamController<NotificationRealtimeEnvelope>.broadcast();
      final states = StreamController<ChatRealtimeConnectionState>.broadcast();
      addTearDown(events.close);
      addTearDown(states.close);
      final repo = FakeInterestRepository();
      await tester.pumpWidget(
        MaterialApp(
          home: ProfilePreviewPage(
            userId: 'person-b',
            initialSocialRelationship: connectRead('08-'),
            socialNotice: noticeRef('interest_requested'),
            checkinRepository: _Profiles(),
            connectRepository: repo,
            realtimeService: NotificationRealtimeService.forTest(
              events: events.stream,
              connectionState: states.stream,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Accept'), findsOneWidget);
      expect(find.text('Interested'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('visit-interest-explanation')),
        findsOneWidget,
      );
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -280));
      await tester.pumpAndSettle();
      expect(find.text('Profile biography'), findsOneWidget);
      await tester.drag(find.byType(CustomScrollView), const Offset(0, 280));
      await tester.pumpAndSettle();
      events.add(
        const NotificationRealtimeEnvelope(
          event: 'social.relationship.changed',
          payload: {'otherUserId': 'someone-else'},
        ),
      );
      await tester.pump();
      expect(repo.reads, 0);
      repo.current = connectRead('01-', version: 30);
      events.add(
        const NotificationRealtimeEnvelope(
          event: 'social.relationship.changed',
          payload: {'otherUserId': 'person-b'},
        ),
      );
      await tester.pumpAndSettle();
      expect(repo.reads, 1);
      expect(find.text('This request is no longer available.'), findsOneWidget);
      expect(find.text('Interested'), findsNothing);
      await tester.pumpWidget(const SizedBox());
      expect(tester.takeException(), isNull);
    },
  );
}
