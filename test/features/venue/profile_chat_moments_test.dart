import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kmstry_frontend/features/checkin/data/checkin_profile_model.dart';
import 'package:kmstry_frontend/features/checkin/data/checkin_repository.dart';
import 'package:kmstry_frontend/core/network/api_exception.dart';
import 'package:kmstry_frontend/features/notifications/data/notification_realtime_service.dart';
import 'package:kmstry_frontend/features/people/data/friendship_changes.dart';
import 'package:kmstry_frontend/features/people/data/social_relationship.dart';
import 'package:kmstry_frontend/features/venue/data/active_checkin_model.dart';
import 'package:kmstry_frontend/features/venue/data/venue_checkin_reporsitory.dart';
import 'package:kmstry_frontend/features/venue/presentation/profile_preview_page.dart';
import '../../support/connect_fixtures.dart';
import '../../support/interest_fixtures.dart';

const _join =
    'To catch the live vibe and see their moments, join them at the same venue.';

class _Visits extends VenueCheckinRepository {
  ActiveCheckin? active = ActiveCheckin(
    id: 'viewer-visit',
    venueId: 'cafe',
    expiresAt: DateTime.now().add(const Duration(hours: 1)),
  );
  @override
  Future<ActiveCheckin?> getActiveCheckin() async => active;
}

class _Profiles extends CheckinRepository {
  SocialRelationshipRead publicState = connectRead('09-');
  SocialRelationshipRead visitState = connectRead('09-');
  DateTime expiry = DateTime.now().add(const Duration(hours: 1));
  String target = 'person-b';
  String venue = 'cafe';
  int momentReads = 0;
  Object? failure;
  Completer<CheckinProfile>? pending;
  bool hasMoment = true;
  bool hasVisit = true;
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
        socialRelationship: publicState,
        activeCheckin: hasVisit
            ? PublicUserActiveCheckin(
                id: 'target-visit',
                venueId: 'cafe',
                venueName: 'Cafe',
                expiresAt: expiry,
              )
            : null,
      );
  CheckinProfile snapshot() => CheckinProfile(
    user: CheckinProfileUser(
      id: target,
      fullName: 'Person B',
      gender: '',
      isVerified: false,
      isPremium: false,
    ),
    checkin: CheckinProfileCheckin(
      id: 'target-visit',
      venueId: venue,
      vibe: 'Live moment vibe',
      expiresAt: expiry,
    ),
    media: hasMoment
        ? [
            CheckinProfileMedia(
              id: 'moment-1',
              url: '',
              mediaType: MediaType.photo,
              isFeatured: true,
            ),
          ]
        : [],
    isMatched: false,
    socialRelationship: visitState,
  );
  @override
  Future<CheckinProfile> getCheckinProfile(String id) async {
    momentReads++;
    if (failure != null) throw failure!;
    return pending == null ? snapshot() : pending!.future;
  }
}

void main() {
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    FriendshipChanges.changes.value = null;
  });
  Future<void> pump(
    WidgetTester tester,
    _Profiles profiles,
    _Visits visits, {
    String? checkinId,
    bool search = false,
    FakeInterestRepository? relationships,
  }) async {
    tester.view.physicalSize = const Size(800, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: ProfilePreviewPage(
          userId: 'person-b',
          checkinId: checkinId,
          verifyVisitOnOpen: true,
          hideVenueInfo: !search,
          chatIdHint: search ? null : 'existing-chat',
          checkinRepository: profiles,
          venueCheckinRepository: visits,
          connectRepository:
              relationships ??
              (FakeInterestRepository()..current = connectRead('09-')),
          realtimeService: NotificationRealtimeService.forTest(
            events: const Stream.empty(),
            connectionState: const Stream.empty(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  for (final search in [false, true]) {
    testWidgets(
      '${search ? "search" : "chat"} resolves an apparently empty visit before sending',
      (tester) async {
        final profiles = _Profiles()
          ..publicState = connectRead('02-', version: 1)
          ..visitState = connectRead('02-', version: 1);
        final repo = FakeInterestRepository()
          ..reading = Completer<SocialRelationshipRead>();
        await pump(
          tester,
          profiles,
          _Visits(),
          search: search,
          checkinId: search ? 'target-visit' : null,
          relationships: repo,
        );
        expect(repo.reads, 1);
        await tester.tap(find.text('Interested'));
        expect(repo.interests, isEmpty);
        repo.reading!.complete(connectRead('06-', version: 2));
        await tester.pumpAndSettle();
        expect(find.text('Interested in you'), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
      },
    );

    testWidgets(
      '${search ? "search" : "chat"} rechecks missing relationship data without trusting hints',
      (tester) async {
        final profiles = _Profiles()
          ..publicState = const SocialRelationshipRead.missing()
          ..visitState = const SocialRelationshipRead.missing();
        final repo = FakeInterestRepository()..current = connectRead('06-');
        await pump(
          tester,
          profiles,
          _Visits(),
          search: search,
          checkinId: search ? 'target-visit' : null,
          relationships: repo,
        );
        expect(repo.reads, 1);
        expect(find.text('Interested in you'), findsOneWidget);
        expect(find.text('Interested').hitTestable(), findsOneWidget);
        expect(find.text('Pass').hitTestable(), findsOneWidget);
        expect(repo.interests, isEmpty);
        await tester.pumpWidget(const SizedBox());
      },
    );

    testWidgets(
      '${search ? "search" : "chat"} shows the incoming request from the current visit',
      (tester) async {
        final profiles = _Profiles()
          ..publicState = connectRead('02-', version: 1)
          ..visitState = connectRead('06-', version: 2);
        await pump(
          tester,
          profiles,
          _Visits(),
          search: search,
          checkinId: search ? 'target-visit' : null,
        );
        expect(find.text('Interested in you'), findsOneWidget);
        expect(find.text('Pass').hitTestable(), findsOneWidget);
        expect(find.text('Interested').hitTestable(), findsOneWidget);
        expect(
          find.byKey(const ValueKey('visit-interest-explanation')),
          findsOneWidget,
        );
        expect(find.text('Connect'), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets('a newer checkout overrides an older incoming request', (
    tester,
  ) async {
    final profiles = _Profiles()
      ..publicState = connectRead('06-', version: 5)
      ..visitState = connectRead('15-', version: 6);
    await pump(tester, profiles, _Visits());
    expect(find.text('Interested in you'), findsNothing);
    expect(find.text('Interested'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a delayed visit cannot restore an interest after checkout', (
    tester,
  ) async {
    final profiles = _Profiles()
      ..publicState = connectRead('15-', version: 6)
      ..visitState = connectRead('06-', version: 5);
    await pump(tester, profiles, _Visits());
    expect(find.text('Interested in you'), findsNothing);
    expect(find.text('Interested'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('unavailable visit cannot expose the public profile request', (
    tester,
  ) async {
    final profiles = _Profiles()
      ..publicState = connectRead('06-')
      ..visitState = const SocialRelationshipRead.unavailable();
    final repo = FakeInterestRepository()..current = connectRead('06-');
    await pump(tester, profiles, _Visits(), relationships: repo);
    expect(repo.reads, 0);
    expect(find.text('Interested in you'), findsNothing);
    expect(find.text('Interested'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('chat profile loads the current same-venue Moments', (
    tester,
  ) async {
    final profiles = _Profiles();
    await pump(tester, profiles, _Visits());
    expect(profiles.momentReads, 1);
    expect(find.text(_join), findsNothing);
    expect(find.text('No moments yet'), findsNothing);
    expect(find.text('Live moment vibe'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('explicit check-in entry still loads Moments', (tester) async {
    final profiles = _Profiles();
    await pump(tester, profiles, _Visits(), checkinId: 'target-visit');
    expect(profiles.momentReads, 1);
    expect(find.text(_join), findsNothing);
    expect(find.text('No moments yet'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  for (final situation in [
    'different venue',
    'no viewer visit',
    'expired viewer',
    'expired target',
    'no target visit',
  ]) {
    testWidgets('$situation cannot load live Moments from a chat hint', (
      tester,
    ) async {
      final profiles = _Profiles();
      final visits = _Visits();
      switch (situation) {
        case 'different venue':
          visits.active = ActiveCheckin(
            id: 'viewer-visit',
            venueId: 'other-cafe',
          );
        case 'no viewer visit':
          visits.active = null;
        case 'expired viewer':
          visits.active = ActiveCheckin(
            id: 'viewer-visit',
            venueId: 'cafe',
            expiresAt: DateTime.now().subtract(const Duration(seconds: 1)),
          );
        case 'expired target':
          profiles.expiry = DateTime.now().subtract(const Duration(seconds: 1));
        case 'no target visit':
          profiles.hasVisit = false;
      }
      await pump(tester, profiles, visits);
      expect(profiles.momentReads, 0);
      expect(find.text('Live moment vibe'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('same venue without media has an accurate empty state', (
    tester,
  ) async {
    await pump(tester, _Profiles()..hasMoment = false, _Visits());
    expect(find.text('No moments yet'), findsOneWidget);
    expect(
      find.text('No moments have been shared at this venue yet.'),
      findsOneWidget,
    );
    expect(find.text(_join), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'failed Moments read offers retry instead of a join instruction',
    (tester) async {
      final profiles = _Profiles()..failure = TimeoutException('offline');
      await pump(tester, profiles, _Visits());
      expect(
        find.text('Couldn’t load moments. Please try again.'),
        findsOneWidget,
      );
      expect(find.text(_join), findsNothing);
      profiles.failure = null;
      await tester.ensureVisible(find.text('Retry'));
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      expect(find.text('Live moment vibe'), findsOneWidget);
      expect(find.text('Retry'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'late same-venue response cannot restore Moments after checkout refresh',
    (tester) async {
      final profiles = _Profiles();
      final visits = _Visits();
      await pump(tester, profiles, visits);
      final oldSnapshot = profiles.snapshot();
      final delayed = Completer<CheckinProfile>();
      profiles.pending = delayed;
      FriendshipChanges.invalidated('person-b');
      await tester.pump();
      expect(profiles.momentReads, 2);
      visits.active = null;
      FriendshipChanges.invalidated('person-b');
      await tester.pumpAndSettle();
      expect(find.text(_join), findsOneWidget);
      delayed.complete(oldSnapshot);
      await tester.pumpAndSettle();
      expect(find.text(_join), findsOneWidget);
      expect(find.text('Live moment vibe'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'mismatched target response cannot reveal another profile media',
    (tester) async {
      final profiles = _Profiles()..target = 'someone-else';
      await pump(tester, profiles, _Visits());
      expect(find.text('Live moment vibe'), findsNothing);
      expect(
        find.text('Couldn’t load moments. Please try again.'),
        findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('block during Moments load hides media and disables access', (
    tester,
  ) async {
    final profiles = _Profiles()
      ..failure = ApiException(
        statusCode: 403,
        data: {'message': 'Profile unavailable'},
      );
    await pump(tester, profiles, _Visits());
    expect(find.text('Live moment vibe'), findsNothing);
    expect(find.text('Retry'), findsNothing);
    expect(find.text('Message'), findsNothing);
    expect(find.text('Connect'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
}
