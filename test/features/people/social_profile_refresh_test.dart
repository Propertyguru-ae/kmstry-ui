import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kmstry_frontend/features/checkin/data/checkin_repository.dart';
import 'package:kmstry_frontend/features/checkin/data/checkin_profile_model.dart';
import 'package:kmstry_frontend/features/notifications/data/notification_realtime_service.dart';
import 'package:kmstry_frontend/features/people/data/connect_repository.dart';
import 'package:kmstry_frontend/features/people/data/friendship_changes.dart';
import 'package:kmstry_frontend/features/people/data/social_relationship.dart';
import 'package:kmstry_frontend/features/people/presentation/connect_profile_actions.dart';
import 'package:kmstry_frontend/features/people/presentation/connect_profile_controller.dart';
import 'package:kmstry_frontend/features/venue/presentation/profile_preview_page.dart';
import '../../support/connect_fixtures.dart';
import '../../support/interest_fixtures.dart';

class _Profiles extends CheckinRepository {
  SocialRelationshipRead state = connectRead('09-', version: 1);
  bool offline = false;
  int friendCount = 0;
  int reads = 0;
  final pendingReads = <Completer<PublicUserProfile>>[];
  @override
  Future<Set<String>> getBlockedUserIds() async => {};
  @override
  Future<PublicUserProfile> getPublicUserProfile(String id) async {
    reads++;
    if (offline) throw TimeoutException('synthetic offline');
    if (pendingReads.isNotEmpty) return pendingReads.removeAt(0).future;
    return snapshot(id);
  }

  PublicUserProfile snapshot(String id) => PublicUserProfile(
    id: id,
    fullName: 'Person B',
    gender: '',
    isVerified: false,
    isPremium: false,
    friendCount: friendCount,
    followedVenueCount: 0,
    bio: 'Profile biography',
    socialRelationship: state,
  );
}

void expectFriendCount(int count) {
  final stat = find
      .ancestor(of: find.text('Friends'), matching: find.byType(Column))
      .first;
  expect(
    find.descendant(of: stat, matching: find.text('$count')),
    findsOneWidget,
  );
}

/// The Message button if shown; it may stay visible but disabled during a read.
ButtonStyleButton? _messageButton(WidgetTester tester) {
  final finder = find.ancestor(
    of: find.text('Message'),
    matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
  );
  return finder.evaluate().isEmpty
      ? null
      : tester.widget<ButtonStyleButton>(finder.first);
}

void main() {
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    FriendshipChanges.changes.value = null;
  });
  Future<ConnectProfileController> pump(
    WidgetTester tester,
    FakeInterestRepository repo,
    _Profiles profiles,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: ProfilePreviewPage(
          userId: 'person-b',
          connectRepository: repo,
          checkinRepository: profiles,
          realtimeService: NotificationRealtimeService.forTest(
            events: const Stream.empty(),
            connectionState: const Stream.empty(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return tester
        .widget<ConnectProfileActions>(find.byType(ConnectProfileActions))
        .controller;
  }

  for (final removing in [false, true]) {
    testWidgets(
      'confirmed ${removing ? "removal" : "acceptance"} updates Friends before slow profile data',
      (tester) async {
        final profiles = _Profiles()
          ..state = connectRead(removing ? '17-' : '04-', version: 1)
          ..friendCount = removing ? 4 : 2;
        final response = SocialRelationshipRead.fromPayload(
          connectPayload(removing ? '22-' : '17-', version: 2)
            ..['target_friend_count'] = 3,
          surface: RelationshipSurface.profile,
          targetUserId: 'person-b',
        );
        final repo = FakeInterestRepository()
          ..next = response
          ..current = response;
        final controller = await pump(tester, repo, profiles);
        final slow = Completer<PublicUserProfile>();
        profiles.pendingReads.add(slow);
        await controller.act(
          removing ? ConnectAction.remove : ConnectAction.accept,
        );
        await tester.pump();
        expectFriendCount(3);
        FriendshipChanges.invalidated('person-b', pairVersion: 2);
        await tester.pump();
        expectFriendCount(3);
        profiles
          ..state = response
          ..friendCount = 3;
        slow.complete(profiles.snapshot('person-b'));
        await tester.pumpAndSettle();
        expectFriendCount(3);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets('accept refreshes the open profile count from the server', (
    tester,
  ) async {
    final profiles = _Profiles()..state = connectRead('04-', version: 1);
    final repo = FakeInterestRepository()
      ..next = connectRead('17-', version: 2)
      ..current = connectRead('17-', version: 2);
    await pump(tester, repo, profiles);
    expectFriendCount(0);
    profiles
      ..friendCount = 1
      ..state = repo.next;
    await tester.tap(find.text('Accept'));
    await tester.pumpAndSettle();
    expectFriendCount(1);
    expect(find.text('Connected'), findsOneWidget);
    expect(find.text('Message'), findsOneWidget);
    expect(profiles.reads, 2);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'open Requested profile switches to Connected and Message for the correct peer',
    (tester) async {
      final profiles = _Profiles()..state = connectRead('03-', version: 1);
      final repo = FakeInterestRepository()
        ..current = connectRead('17-', version: 2);
      await pump(tester, repo, profiles);
      expect(find.text('Requested'), findsOneWidget);
      FriendshipChanges.invalidated('third', eventId: 'unrelated');
      await tester.pumpAndSettle();
      expect(repo.reads, 0);
      profiles
        ..state = repo.current
        ..friendCount = 1;
      FriendshipChanges.invalidated(
        'person-b',
        eventId: 'accepted',
        pairVersion: 2,
      );
      await tester.pumpAndSettle();
      expect(find.text('Requested'), findsNothing);
      expect(find.text('Connected'), findsOneWidget);
      expect(find.text('Message'), findsOneWidget);
      expectFriendCount(1);
      expect(repo.reads, 1);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'repeated relationship invalidations refresh counts without incrementing them',
    (tester) async {
      final profiles = _Profiles()..state = connectRead('03-', version: 1);
      final repo = FakeInterestRepository()
        ..current = connectRead('17-', version: 2);
      await pump(tester, repo, profiles);
      profiles
        ..friendCount = 1
        ..state = repo.current;
      FriendshipChanges.invalidated('person-b');
      await tester.pumpAndSettle();
      expectFriendCount(1);
      FriendshipChanges.invalidated('person-b');
      await tester.pumpAndSettle();
      expectFriendCount(1);
      expect(profiles.reads, 3);

      // A later removal must still reach the same open profile.
      repo.current = connectRead('22-', version: 3);
      profiles
        ..friendCount = 0
        ..state = repo.current;
      FriendshipChanges.invalidated('person-b');
      await tester.pumpAndSettle();
      expectFriendCount(0);
      expect(find.text('Connect'), findsOneWidget);
      expect(find.text('Message'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('local removal refreshes the count on the existing profile', (
    tester,
  ) async {
    final profiles = _Profiles()
      ..state = connectRead('17-', version: 1)
      ..friendCount = 1;
    final repo = FakeInterestRepository()
      ..next = connectRead('22-', version: 2)
      ..current = connectRead('22-', version: 2);
    final controller = await pump(tester, repo, profiles);
    expectFriendCount(1);
    profiles
      ..state = repo.next
      ..friendCount = 0;
    await controller.act(ConnectAction.remove);
    await tester.pumpAndSettle();
    expectFriendCount(0);
    expect(find.text('Connect'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('an older profile read cannot restore an outdated count', (
    tester,
  ) async {
    final profiles = _Profiles()..state = connectRead('03-', version: 1);
    final repo = FakeInterestRepository()
      ..current = connectRead('17-', version: 2);
    await pump(tester, repo, profiles);
    final stale = profiles.snapshot('person-b');
    final delayed = Completer<PublicUserProfile>();
    profiles.pendingReads.add(delayed);
    FriendshipChanges.invalidated('person-b');
    await tester.pump();
    profiles
      ..state = repo.current
      ..friendCount = 1;
    FriendshipChanges.invalidated('person-b');
    await tester.pumpAndSettle();
    expectFriendCount(1);
    delayed.complete(stale);
    await tester.pumpAndSettle();
    expectFriendCount(1);
    expect(find.text('Connected'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'local relationship invalidation gates Message until current state arrives',
    (tester) async {
      final repo = FakeInterestRepository()..reading = Completer();
      final c = await pump(tester, repo, _Profiles());
      expect(find.text('Message'), findsOneWidget);
      FriendshipChanges.invalidated('person-b');
      await tester.pump();
      expect(c.canAct, isFalse);
      // Message keeps its place during the read but cannot be used.
      expect(_messageButton(tester)?.onPressed, isNull);
      repo.reading!.complete(connectRead('22-', version: 3));
      await tester.pumpAndSettle();
      expect(c.canAct, isTrue);
      expect(find.text('Message'), findsNothing);
      expect(find.text('Connect'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('failed pull refresh keeps stale actions disabled with a retry', (
    tester,
  ) async {
    final repo = FakeInterestRepository()
      ..readFailure = TimeoutException('synthetic offline');
    final profiles = _Profiles();
    final c = await pump(tester, repo, profiles);
    profiles.offline = true;
    await tester
        .widget<RefreshIndicator>(find.byType(RefreshIndicator))
        .onRefresh();
    await tester.pumpAndSettle();
    expect(c.canAct, isFalse);
    expect(find.text('Message'), findsNothing);
    expect(find.text('Refresh'), findsOneWidget);
    expect(
      repo.reads,
      0,
    ); // Failed profile response already disabled the controls.
    repo.readFailure = null;
    repo.current = connectRead('17-', version: 5);
    await tester.tap(find.text('Refresh'));
    await tester.pumpAndSettle();
    expect(find.text('Message'), findsOneWidget);
    expect(
      repo.reads,
      1,
    ); // Explicit retry uses the authoritative relationship.
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'actual profile resume ignores an earlier profile response until canonical read completes',
    (tester) async {
      final repo = FakeInterestRepository()..reading = Completer();
      final profiles = _Profiles();
      final c = await pump(tester, repo, profiles);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      expect(c.canAct, isFalse);
      profiles.state = connectRead('09-', version: 2);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(c.canAct, isFalse);
      expect(_messageButton(tester)?.onPressed, isNull);
      repo.reading!.complete(connectRead('13-', version: 3));
      await tester.pumpAndSettle();
      expect(find.text('Message'), findsNothing);
      expect(find.text('Requested'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
