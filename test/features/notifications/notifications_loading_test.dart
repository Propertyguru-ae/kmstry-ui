import 'dart:async';
import 'package:firebase_core/firebase_core.dart';
// Official platform adapter for the active notice opening MessageDetailPage.
// ignore: depend_on_referenced_packages
import 'package:firebase_core_platform_interface/test.dart';
import 'package:kmstry_frontend/features/messageDetail/presentation/message_detail.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:kmstry_frontend/core/venue/venue_session.dart';
import 'package:kmstry_frontend/features/auth/data/auth_repository.dart';
import 'package:kmstry_frontend/features/chat/data/chat_realtime_service.dart';
import 'package:kmstry_frontend/features/content_moderation/data/pending_public_media.dart';
import 'package:kmstry_frontend/features/notifications/data/notification_model.dart';
import 'package:kmstry_frontend/features/notifications/data/social_notification.dart';
import 'package:kmstry_frontend/features/notifications/presentation/social_notice_page.dart';
import '../../support/social_notice_fixtures.dart';
import 'package:kmstry_frontend/features/notifications/data/notification_repository.dart';
import 'package:kmstry_frontend/features/notifications/data/notification_realtime_service.dart';
import 'package:kmstry_frontend/features/notifications/presentation/notifications.dart';
import 'package:kmstry_frontend/features/notifications/presentation/notification_unread_scope.dart';
import 'package:kmstry_frontend/features/people/data/match_item_model.dart';
import 'package:kmstry_frontend/features/people/data/match_repository.dart';

class _Auth extends AuthRepository {
  int calls = 0;
  Future<Map<String, dynamic>> Function() read = () async => {
    'lastActiveContext': 'PERSONAL',
  };
  @override
  Future<Map<String, dynamic>> getMe({bool forceRefresh = false}) {
    calls++;
    return read();
  }
}

class _Notifications extends NotificationRepository {
  final socialRequests = <SocialNoticeRef>[];
  Future<SocialNoticeResolution?> Function() socialRead = () async => null;
  @override
  Future<SocialNoticeResolution?> resolveSocialNotice(SocialNoticeRef ref) {
    socialRequests.add(ref);
    return socialRead();
  }

  int calls = 0;
  int receipts = 0;
  Future<ConnectionNoticeTarget?> Function(String, String?, DateTime?)?
  connection;
  @override
  Future<ConnectionNoticeTarget?> resolveConnectionNotice(
    String id, {
    String? version,
    DateTime? seenAt,
  }) => connection!(id, version, seenAt);
  Future<bool> Function(String, String?, DateTime?)? check;
  @override
  Future<bool> isPendingInterest(
    String sender, {
    String? id,
    DateTime? version,
  }) => check!(sender, id, version);
  Future<List<NotificationModel>> Function() read = () async => [
    _item('First update'),
  ];
  Future<void> Function() receipt = () async {};
  @override
  Future<List<NotificationModel>> getNotifications({
    int limit = 50,
    NotificationModel? before,
  }) {
    cursor = before;
    calls++;
    return read();
  }

  NotificationModel? cursor;
  final seen = <String>{};
  int remaining = 0;
  @override
  Future<NoticeReceipt> markVisibleAsRead(List<NotificationModel> items) async {
    receipts++;
    final ids = items.map((n) => n.id).toSet();
    seen.addAll(ids);
    await receipt();
    return (updatedIds: ids, unreadCount: remaining);
  }
}

class _Matches extends MatchRepository {
  int calls = 0;
  Future<List<MatchItem>> Function() read = () async => [];
  @override
  Future<List<MatchItem>> getMatches() {
    calls++;
    return read();
  }
}

NotificationModel _item(String title, {String? venue}) => NotificationModel(
  id: title,
  type: 'venue_member_response',
  title: title,
  body: 'Account update',
  contextType: venue == null ? 'PERSONAL' : 'VENUE',
  venueId: venue,
  createdAt: DateTime.now(),
);
Widget _page(
  _Auth auth,
  _Notifications repo,
  _Matches matches, {
  void Function(int)? unread,
  NotificationRealtimeService? realtime,
}) => MaterialApp(
  home: NotificationUnreadScope(
    unreadCount: 7,
    updateUnreadCount: unread ?? (_) {},
    child: NotificationPage(
      authRepository: auth,
      repository: repo,
      matchRepository: matches,
      realtimeService: realtime,
    ),
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setupFirebaseCoreMocks();
  setUpAll(() async => Firebase.initializeApp());
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    PendingPublicMediaService.instance.clear();
    VenueSession.instance.clear();
  });
  tearDown(() => PendingPublicMediaService.instance.clear());

  for (final kind in ['interest_requested', 'connect_requested']) {
    for (final usernameOnly in [false, true]) {
      testWidgets(
        '$kind shows the verified sender (username fallback=$usernameOnly) and keeps tap routing',
        (tester) async {
          final json = <String, dynamic>{
            'id': 'notice-$kind',
            'type': kind,
            'title': kind == 'interest_requested'
                ? 'Interested in you'
                : 'Connect request',
            'body':
                'Someone at your venue is interested. Open KMSTRY to respond.',
            'data': noticeData(kind),
            'contextType': 'PERSONAL',
            'relatedUser': {
              'id': 'person-b',
              'fullName': usernameOnly ? '  ' : 'Handan Krkc',
              'username': 'handan',
            },
            'created_at': DateTime.now().toIso8601String(),
          };
          final item = NotificationModel.fromJson(json);
          final repo = _Notifications()..read = () async => [item];
          await tester.pumpWidget(_page(_Auth(), repo, _Matches()));
          await tester.pumpAndSettle();
          final name = usernameOnly ? 'handan' : 'Handan Krkc';
          expect(find.text(name), findsOneWidget);
          expect(
            find.text(
              kind == 'interest_requested'
                  ? 'Is interested in you at this venue.'
                  : 'Sent you a connection request.',
            ),
            findsOneWidget,
          );
          expect(find.textContaining('Someone'), findsNothing);
          expect(find.textContaining('Open KMSTRY'), findsNothing);
          // Presentation must not rewrite the payload used by routing/push.
          expect(item.title, json['title']);
          expect(item.body, json['body']);
          expect(item.socialNotice?.targetUserId, 'person-b');
          await tester.tap(find.text(name));
          await tester.pumpAndSettle();
          expect(repo.socialRequests.single.kind, kind);
          expect(repo.socialRequests.single.targetUserId, 'person-b');
          expect(find.byType(SocialNoticePage), findsOneWidget);
          await tester.pumpWidget(const SizedBox());
        },
      );
    }
  }

  testWidgets(
    'inbox does not label a social request with an unrelated profile name',
    (tester) async {
      final repo = _Notifications()
        ..read = () async => [
          NotificationModel.fromJson({
            'id': 'notice-interest_requested',
            'type': 'interest_requested',
            'title': 'Interested in you',
            'body': 'Someone at your venue is interested.',
            'data': noticeData('interest_requested'),
            'relatedUser': {
              'id': 'different-person',
              'fullName': 'Wrong sender',
            },
            'contextType': 'PERSONAL',
            'createdAt': DateTime.now().toIso8601String(),
          }),
        ];
      await tester.pumpWidget(_page(_Auth(), repo, _Matches()));
      await tester.pumpAndSettle();
      expect(find.text('Wrong sender'), findsNothing);
      expect(find.text('Interested in you'), findsOneWidget);
    },
  );

  testWidgets(
    'realtime generic social event refreshes the sender and removes an ended request',
    (tester) async {
      final events = StreamController<NotificationRealtimeEnvelope>.broadcast();
      addTearDown(events.close);
      final repo = _Notifications()..read = () async => [];
      await tester.pumpWidget(
        _page(
          _Auth(),
          repo,
          _Matches(),
          realtime: NotificationRealtimeService.forTest(
            events: events.stream,
            connectionState: const Stream.empty(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final payload = <String, dynamic>{
        'id': 'notice-interest_requested',
        'type': 'interest_requested',
        'title': 'Interested in you',
        'body': 'Someone at your venue is interested. Open KMSTRY to respond.',
        'data': noticeData('interest_requested'),
        'createdAt': DateTime.now().toIso8601String(),
        'contextType': 'PERSONAL',
      };
      repo.read = () async => [
        NotificationModel.fromJson({
          ...payload,
          'relatedUser': {'id': 'person-b', 'fullName': 'Handan'},
        }),
      ];
      events.add(
        NotificationRealtimeEnvelope(
          event: 'notification.created',
          payload: payload,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Handan'), findsOneWidget);
      expect(find.text('Is interested in you at this venue.'), findsOneWidget);
      expect(find.textContaining('Someone'), findsNothing);
      repo.read = () async => [];
      events.add(
        const NotificationRealtimeEnvelope(
          event: 'notification.invalidated',
          payload: {},
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Handan'), findsNothing);
      // A late generic event still cannot resurrect the old sender/request.
      events.add(
        NotificationRealtimeEnvelope(
          event: 'notification.created',
          payload: payload,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Handan'), findsNothing);
      expect(find.textContaining('Someone'), findsNothing);
    },
  );

  for (final kind in socialNotificationKinds) {
    testWidgets(
      '$kind inbox tap shares validated routing and prevents duplicate pages',
      (tester) async {
        final item = NotificationModel(
          id: 'notice-$kind',
          type: kind,
          title: 'New social request',
          body: 'A test notification',
          data: noticeData(kind),
          contextType: 'PERSONAL',
          createdAt: DateTime.now(),
        );
        final repo = _Notifications()..read = () async => [item, item];
        final pending = Completer<SocialNoticeResolution?>();
        repo.socialRead = () => pending.future;
        await tester.pumpWidget(_page(_Auth(), repo, _Matches()));
        await tester.pumpAndSettle();
        expect(find.text('New social request'), findsOneWidget);
        final tap = tester
            .widget<InkWell>(
              find
                  .ancestor(
                    of: find.text('New social request'),
                    matching: find.byType(InkWell),
                  )
                  .first,
            )
            .onTap!;
        tap();
        tap();
        await tester.pump();
        expect(repo.socialRequests, hasLength(1));
        expect(repo.socialRequests.single.kind, kind);
        pending.complete(null);
        await tester.pumpAndSettle();
        expect(find.byType(SocialNoticePage), findsOneWidget);
        expect(
          find.text(item.socialNotice!.unavailableMessage),
          findsOneWidget,
        );
        Navigator.of(tester.element(find.byType(SocialNoticePage))).pop();
        await tester.pumpAndSettle();
        expect(repo.calls, 2);
        expect(find.text('New social request'), findsOneWidget);
      },
    );

    testWidgets(
      'late $kind event cannot revive a row or use an old unread count',
      (tester) async {
        final events =
            StreamController<NotificationRealtimeEnvelope>.broadcast();
        final states =
            StreamController<ChatRealtimeConnectionState>.broadcast();
        addTearDown(events.close);
        addTearDown(states.close);
        final pending = Completer<List<NotificationModel>>();
        final repo = _Notifications()..read = () => pending.future;
        final unread = <int>[];
        await tester.pumpWidget(
          _page(
            _Auth(),
            repo,
            _Matches(),
            unread: unread.add,
            realtime: NotificationRealtimeService.forTest(
              events: events.stream,
              connectionState: states.stream,
            ),
          ),
        );
        events.add(
          NotificationRealtimeEnvelope(
            event: 'notification.created',
            payload: {
              'unreadCount': 45,
              'notification': {
                'id': 'notice-$kind',
                'type': kind,
                'title': 'Stale social request',
                'data': noticeData(kind),
                'createdAt': DateTime.now().toIso8601String(),
              },
            },
          ),
        );
        await tester.pump();
        repo.read = () async => [];
        pending.complete([
          NotificationModel(
            id: 'notice-$kind',
            type: kind,
            title: 'Old snapshot',
            body: '',
            createdAt: DateTime.now(),
          ),
        ]);
        await tester.pumpAndSettle();
        expect(repo.calls, 2);
        expect(find.text('Stale social request'), findsNothing);
        expect(find.text('Old snapshot'), findsNothing);
        expect(unread, isNot(contains(45)));
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets(
    'social invalidation during refresh discards the old list and resume reloads',
    (tester) async {
      final events = StreamController<NotificationRealtimeEnvelope>.broadcast();
      final states = StreamController<ChatRealtimeConnectionState>.broadcast();
      addTearDown(events.close);
      addTearDown(states.close);
      final repo = _Notifications();
      await tester.pumpWidget(
        _page(
          _Auth(),
          repo,
          _Matches(),
          realtime: NotificationRealtimeService.forTest(
            events: events.stream,
            connectionState: states.stream,
          ),
        ),
      );
      await tester.pumpAndSettle();
      final pending = Completer<List<NotificationModel>>();
      repo.read = () => pending.future;
      final refresh = tester
          .widget<RefreshIndicator>(find.byType(RefreshIndicator))
          .onRefresh();
      events.add(
        const NotificationRealtimeEnvelope(
          event: 'social.relationship.changed',
          payload: {'otherUserId': 'person-b'},
        ),
      );
      await tester.pump();
      repo.read = () async => [];
      pending.complete([_item('Superseded snapshot')]);
      await refresh;
      await tester.pumpAndSettle();
      expect(repo.calls, 3);
      expect(find.text('Superseded snapshot'), findsNothing);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(repo.calls, 4);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'connection events join the initial read; a new venue event survives the older snapshot',
    (tester) async {
      final events = StreamController<NotificationRealtimeEnvelope>.broadcast();
      final states = StreamController<ChatRealtimeConnectionState>.broadcast();
      addTearDown(events.close);
      addTearDown(states.close);
      final realtime = NotificationRealtimeService.forTest(
        events: events.stream,
        connectionState: states.stream,
      );
      final me = Completer<Map<String, dynamic>>();
      final list = Completer<List<NotificationModel>>();
      final auth = _Auth()..read = () => me.future;
      final repo = _Notifications()..read = () => list.future;
      await tester.pumpWidget(
        _page(auth, repo, _Matches(), realtime: realtime),
      );
      states.add(ChatRealtimeConnectionState.connected);
      states.add(ChatRealtimeConnectionState.reconnecting);
      events.add(
        const NotificationRealtimeEnvelope(
          event: 'socket.reconnected',
          payload: {},
        ),
      );
      events.add(
        NotificationRealtimeEnvelope(
          event: 'notification.created',
          payload: {
            'notification': {
              'id': 'new',
              'type': 'venue_member_response',
              'title': 'New venue notification',
              'body': 'New account update',
              'contextType': 'VENUE',
              'venueId': 'a',
              'createdAt': DateTime.now().toIso8601String(),
            },
          },
        ),
      );
      await tester.pump();
      expect(repo.calls, 1);
      expect(find.text('New venue notification'), findsNothing);
      me.complete({'lastActiveContext': 'VENUE', 'activeVenueId': 'a'});
      list.complete([_item('Snapshot venue notification', venue: 'a')]);
      await tester.pumpAndSettle();
      expect(find.text('New venue notification'), findsOneWidget);
      expect(find.text('Snapshot venue notification'), findsOneWidget);
      expect(repo.calls, 1);
      await tester.pumpWidget(const SizedBox());
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'a newer realtime unread count is never cleared by a late receipt',
    (tester) async {
      final events = StreamController<NotificationRealtimeEnvelope>.broadcast();
      final states = StreamController<ChatRealtimeConnectionState>.broadcast();
      addTearDown(events.close);
      addTearDown(states.close);
      final realtime = NotificationRealtimeService.forTest(
        events: events.stream,
        connectionState: states.stream,
      );
      final receipt = Completer<void>();
      final repo = _Notifications()..receipt = () => receipt.future;
      final unread = <int>[];
      await tester.pumpWidget(
        _page(
          _Auth(),
          repo,
          _Matches(),
          realtime: realtime,
          unread: unread.add,
        ),
      );
      await tester.pumpAndSettle();
      events.add(
        const NotificationRealtimeEnvelope(
          event: 'notification.read',
          payload: {'unreadCount': 1},
        ),
      );
      await tester.pump();
      receipt.complete();
      await tester.pumpAndSettle();
      expect(unread, [1]);
      await tester.pumpWidget(const SizedBox());
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'starts all reads together and paints before read receipt completes',
    (tester) async {
      final me = Completer<Map<String, dynamic>>();
      final list = Completer<List<NotificationModel>>();
      final matches = Completer<List<MatchItem>>();
      final receipt = Completer<void>();
      final auth = _Auth()..read = () => me.future;
      final repo = _Notifications();
      repo.read = () => list.future;
      repo.receipt = () => receipt.future;
      final matchRepo = _Matches()..read = () => matches.future;
      final unread = <int>[];
      await tester.pumpWidget(_page(auth, repo, matchRepo, unread: unread.add));
      expect([auth.calls, repo.calls, matchRepo.calls], [1, 1, 1]);
      list.complete([_item('Visible update')]);
      matches.complete([]);
      await tester.pump();
      expect(find.text('Visible update'), findsNothing);
      me.complete({'lastActiveContext': 'PERSONAL'});
      await tester.pumpAndSettle();
      expect(find.text('Visible update'), findsOneWidget);
      expect(repo.receipts, 1);
      expect(unread, isEmpty);
      receipt.complete();
      await tester.pumpAndSettle();
      expect(unread, [0]);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'refresh retains existing notifications and coalesces simultaneous reads',
    (tester) async {
      final auth = _Auth();
      final repo = _Notifications();
      final matches = _Matches();
      await tester.pumpWidget(_page(auth, repo, matches));
      await tester.pumpAndSettle();
      final delayed = Completer<List<NotificationModel>>();
      repo.read = () => delayed.future;
      final refresh = tester
          .widget<RefreshIndicator>(find.byType(RefreshIndicator))
          .onRefresh;
      final first = refresh();
      final second = refresh();
      await tester.pump();
      expect(repo.calls, 2);
      expect(auth.calls, 2);
      expect(matches.calls, 2);
      expect(find.text('First update'), findsOneWidget);
      delayed.complete([_item('Fresh update')]);
      await Future.wait([first, second]);
      await tester.pumpAndSettle();
      expect(find.text('Fresh update'), findsOneWidget);
      expect(find.text('First update'), findsNothing);
    },
  );

  testWidgets(
    'match enrichment failure or receipt failure does not hide the list',
    (tester) async {
      final unread = <int>[];
      final repo = _Notifications()
        ..receipt = () async => throw StateError('receipt offline');
      final matches = _Matches()
        ..read = () async => throw StateError('matches offline');
      await tester.pumpWidget(
        _page(_Auth(), repo, matches, unread: unread.add),
      );
      await tester.pumpAndSettle();
      expect(find.text('First update'), findsOneWidget);
      expect(unread, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'failed account validation cannot publish or mark notifications as read',
    (tester) async {
      final auth = _Auth()..read = () async => throw StateError('unauthorized');
      final repo = _Notifications();
      await tester.pumpWidget(_page(auth, repo, _Matches()));
      await tester.pumpAndSettle();
      expect(find.text('Could not load notifications'), findsOneWidget);
      expect(find.text('First update'), findsNothing);
      expect(repo.receipts, 0);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'late response after logout cannot paint the old account or write receipts',
    (tester) async {
      final delayed = Completer<List<NotificationModel>>();
      final repo = _Notifications()..read = () => delayed.future;
      await tester.pumpWidget(_page(_Auth(), repo, _Matches()));
      PendingPublicMediaService.instance.clear();
      delayed.complete([_item('Old account private update')]);
      await tester.pump();
      expect(find.text('Old account private update'), findsNothing);
      expect(repo.receipts, 0);
      await tester.pumpWidget(const SizedBox());
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'personal and other venue notifications are excluded from venue context',
    (tester) async {
      final auth = _Auth()
        ..read = () async => {
          'lastActiveContext': 'VENUE',
          'activeVenueId': 'a',
        };
      final repo = _Notifications()
        ..read = () async => [
          _item('Personal'),
          _item('Other venue', venue: 'b'),
          _item('Current venue', venue: 'a'),
        ];
      await tester.pumpWidget(_page(auth, repo, _Matches()));
      await tester.pumpAndSettle();
      expect(find.text('Current venue'), findsOneWidget);
      expect(find.text('Other venue'), findsNothing);
      expect(find.text('Personal'), findsNothing);
    },
  );

  testWidgets(
    'old pending friendships survive the window, other old rows and DMs stay unread',
    (tester) async {
      final old = DateTime.now().subtract(const Duration(days: 150));
      final repo = _Notifications()
        ..read = () async => [
          for (final kind in [
            'connect_requested',
            'liked_you',
            'report_update',
            'interest_requested',
            'match_created',
          ])
            NotificationModel(
              id: kind,
              type: kind,
              title: kind,
              body: 'test',
              createdAt: old,
              data: kind == 'connect_requested' ? noticeData(kind) : null,
            ),
          NotificationModel(
            id: 'dm',
            type: 'new_message',
            title: 'chat',
            body: 'text',
            createdAt: DateTime.now(),
          ),
          _item('venue-only', venue: 'abc'),
        ];
      await tester.pumpWidget(_page(_Auth(), repo, _Matches()));
      await tester.pumpAndSettle();
      expect(repo.seen, {'connect_requested', 'liked_you'});
      expect(find.text('report_update'), findsNothing);
      expect(find.text('venue-only'), findsNothing);
      expect(find.text('chat'), findsNothing);
      expect(find.text('Sent you a connection request.'), findsWidgets);
    },
  );

  testWidgets(
    'only on-screen rows are acknowledged and the server count is preserved',
    (tester) async {
      final now = DateTime.now();
      final rows = List.generate(
        24,
        (i) => NotificationModel(
          id: 'row-$i',
          type: 'report_update',
          title: 'Notice $i',
          body: 'Update',
          createdAt: now.subtract(Duration(minutes: i)),
        ),
      );
      final repo = _Notifications()..remaining = 12;
      repo.read = () async => rows;
      final counts = <int>[];
      await tester.pumpWidget(
        _page(_Auth(), repo, _Matches(), unread: counts.add),
      );
      await tester.pumpAndSettle();
      expect(repo.seen, contains('row-0'));
      expect(repo.seen, isNot(contains('row-23')));
      expect(counts.last, 12);
      await tester.drag(find.byType(ListView), const Offset(0, -4000));
      await tester.pumpAndSettle();
      expect(repo.seen, contains('row-23'));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('a request after the first 50 rows remains accessible', (
    tester,
  ) async {
    final now = DateTime.now();
    final first = List.generate(
      50,
      (i) => NotificationModel(
        id: 'row-$i',
        type: 'report_update',
        title: 'Notice $i',
        body: 'Update',
        isRead: true,
        createdAt: now.subtract(Duration(minutes: i)),
      ),
    );
    final repo = _Notifications()..read = () async => first;
    await tester.pumpWidget(_page(_Auth(), repo, _Matches()));
    await tester.pumpAndSettle();
    expect(repo.receipts, 0);
    repo.read = () async => [
      NotificationModel(
        id: 'last',
        type: 'liked_you',
        title: 'Pending sender',
        body: '',
        createdAt: now.subtract(const Duration(days: 80)),
      ),
    ];
    await tester.scrollUntilVisible(find.text('Load more'), 400);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Load more'));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView), const Offset(0, -400));
    await tester.pumpAndSettle();
    expect(repo.cursor?.id, 'row-49');
    expect(find.text('Pending sender'), findsOneWidget);
    expect(repo.seen, {'last'});
  });

  testWidgets('a legacy interest is presented as a pending Connect request', (
    tester,
  ) async {
    final repo = _Notifications()
      ..read = () async => [
        NotificationModel(
          id: 'interest',
          type: 'liked_you',
          title: 'zeynep cilantro',
          body: 'Interested in you',
          contextType: 'PERSONAL',
          createdAt: DateTime.now(),
        ),
      ];
    await tester.pumpWidget(_page(_Auth(), repo, _Matches()));
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Sent you a connection request.'), findsOneWidget);
    expect(find.text('Interested in you'), findsNothing);
    expect(find.byIcon(Icons.person_add_alt_1_rounded), findsOneWidget);
    expect(find.byIcon(Icons.favorite_rounded), findsNothing);
    expect(find.byIcon(Icons.visibility_rounded), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('temporary Interested keeps its own wording and heart icon', (
    tester,
  ) async {
    final repo = _Notifications()
      ..read = () async => [
        NotificationModel(
          id: 'temporary-interest',
          type: 'interest_requested',
          title: 'Handan',
          body: 'Interested in you',
          contextType: 'PERSONAL',
          createdAt: DateTime.now(),
          data: noticeData('interest_requested'),
        ),
      ];
    await tester.pumpWidget(_page(_Auth(), repo, _Matches()));
    await tester.pumpAndSettle();
    expect(find.text('Interested in you'), findsOneWidget);
    expect(find.byIcon(Icons.favorite_rounded), findsOneWidget);
    expect(find.text('Sent you a connection request.'), findsNothing);
    expect(find.byIcon(Icons.person_add_alt_1_rounded), findsNothing);
  });

  testWidgets(
    'realtime legacy requests use Connect copy without duplicate cards',
    (tester) async {
      final events = StreamController<NotificationRealtimeEnvelope>.broadcast();
      addTearDown(events.close);
      final repo = _Notifications()..read = () async => [];
      await tester.pumpWidget(
        _page(
          _Auth(),
          repo,
          _Matches(),
          realtime: NotificationRealtimeService.forTest(
            events: events.stream,
            connectionState: const Stream.empty(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      repo.read = () async => [
        NotificationModel(
          id: 'legacy-realtime',
          type: 'liked_you',
          title: 'Handan',
          body: 'Interested in you',
          createdAt: DateTime.now(),
        ),
      ];
      for (final event in ['notification.created', 'notification.updated']) {
        events.add(
          NotificationRealtimeEnvelope(
            event: event,
            payload: {
              'id': 'legacy-realtime',
              'type': 'liked_you',
              'title': 'Handan',
              'body': 'Interested in you',
              'contextType': 'PERSONAL',
              'createdAt': DateTime.now().toUtc().toIso8601String(),
              'data': {'actor_user_id': 'handan'},
            },
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Sent you a connection request.'), findsOneWidget);
        expect(find.text('Interested in you'), findsNothing);
        expect(find.text('Handan'), findsOneWidget);
      }
    },
  );

  testWidgets('a withdrawn cached request shows only the unavailable message', (
    tester,
  ) async {
    final sent = DateTime.now().toUtc().subtract(const Duration(days: 25));
    final row = NotificationModel(
      id: 'old',
      type: 'liked_you',
      title: 'Zeynep',
      body: 'Interested in you',
      data: {'actor_user_id': 'z'},
      createdAt: sent,
    );
    var active = true;
    final repo = _Notifications();
    repo.read = () async => active ? [row] : [];
    repo.check = (sender, id, version) async {
      expect(sender, 'z');
      expect(id, 'old');
      expect(version, sent);
      return active;
    };
    await tester.pumpWidget(_page(_Auth(), repo, _Matches()));
    await tester.pumpAndSettle();
    active = false;
    await tester.tap(find.text('Sent you a connection request.'));
    await tester.pumpAndSettle();
    expect(find.text('This request is no longer available.'), findsOneWidget);
    expect(find.text('Zeynep'), findsNothing);
    expect(find.text('Pass'), findsNothing);
  });
  for (final active in [false, true]) {
    testWidgets(
      'a cached Connection made opens chat only while its own match is active ($active)',
      (tester) async {
        final now = DateTime.now().toUtc();
        final row = NotificationModel(
          id: 'notice',
          type: 'match_created',
          title: 'Connection made',
          body: 'Connected',
          createdAt: now,
          data: {
            'userId': 'peer',
            'matchId': 'match',
            'connection_version': 'first',
            'relatedUser': {'id': 'peer', 'fullName': 'Handan'},
          },
        );
        final repo = _Notifications();
        repo.read = () async => [row];
        final validation = Completer<void>();
        int checks = 0;
        repo.connection = (id, version, seenAt) async {
          checks++;
          await validation.future;
          expect(id, 'notice');
          expect(version, 'first');
          expect(seenAt, now);
          repo.read = () async => [];
          return active
              ? (chatId: 'chat', otherUserId: 'peer', otherName: 'Handan')
              : null;
        };
        await tester.pumpWidget(_page(_Auth(), repo, _Matches()));
        await tester.pumpAndSettle();
        expect(find.textContaining('You and Handan'), findsOneWidget);
        expect(find.textContaining('You and Connection made'), findsNothing);
        await tester.tap(find.text('Connection made'));
        await tester.pump();
        expect(
          find.byWidgetPredicate(
            (w) =>
                w is CircularProgressIndicator &&
                w.semanticsLabel == 'Opening notification',
          ),
          findsOneWidget,
        );
        await tester.tap(find.text('Connection made'));
        expect(checks, 1);
        validation.complete();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        if (active) {
          final page = tester.widget<MessageDetailPage>(
            find.byType(MessageDetailPage),
          );
          expect(page.chatId, 'chat');
          expect(page.otherUserId, 'peer');
        } else {
          expect(find.byType(MessageDetailPage), findsNothing);
          expect(
            find.text('This connection is no longer active.'),
            findsOneWidget,
          );
          expect(find.text('Connection made'), findsNothing);
        }
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets(
    'removal removes the card immediately; a delayed match event cannot restore it',
    (tester) async {
      final events = StreamController<NotificationRealtimeEnvelope>.broadcast();
      addTearDown(events.close);
      final repo = _Notifications();
      repo.read = () async => [
        NotificationModel(
          id: 'old',
          type: 'match_created',
          title: 'Connection made',
          body: '',
          createdAt: DateTime.now(),
          data: {'userId': 'peer', 'matchId': 'match'},
        ),
      ];
      await tester.pumpWidget(
        _page(
          _Auth(),
          repo,
          _Matches(),
          realtime: NotificationRealtimeService.forTest(
            events: events.stream,
            connectionState: const Stream.empty(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('You and Connection made'), findsNothing);
      final refresh = Completer<List<NotificationModel>>();
      repo.read = () => refresh.future;
      events.add(
        const NotificationRealtimeEnvelope(
          event: 'friendship.changed',
          payload: {'otherUserId': 'peer', 'active': false},
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(find.text('Connection made'), findsNothing);
      events.add(
        const NotificationRealtimeEnvelope(
          event: 'notification.created',
          payload: {
            'id': 'old',
            'type': 'match_created',
            'title': 'Connection made',
            'data': {'userId': 'peer'},
            'unreadCount': 1,
          },
        ),
      );
      await tester.pump();
      refresh.complete([]);
      await tester.pumpAndSettle();
      expect(find.text('Connection made'), findsNothing);
    },
  );
}
