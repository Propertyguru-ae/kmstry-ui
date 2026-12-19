import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:kmstry_frontend/core/network/api_exception.dart';
import 'package:kmstry_frontend/core/theme/app_theme.dart';
import 'package:kmstry_frontend/features/people/data/connect_repository.dart';
import 'package:kmstry_frontend/features/people/data/match_item_model.dart';
import 'package:kmstry_frontend/features/people/data/match_repository.dart';
import 'package:kmstry_frontend/features/people/data/social_relationship.dart'
    as social;
import 'package:kmstry_frontend/features/people/presentation/connect_profile_controller.dart';
import 'package:kmstry_frontend/features/people/presentation/connect_profile_actions.dart';
import 'package:kmstry_frontend/features/people/presentation/friends_list_page.dart';
import 'package:kmstry_frontend/features/people/data/friendship_changes.dart';
import '../../support/connect_fixtures.dart';

class _Friends extends MatchRepository {
  _Friends(this.connect);
  final FakeConnectRepository connect;
  int legacyRemovals = 0;
  @override
  Future<List<MatchItem>> getMatches() async => [
    MatchItem(
      matchId: 'friendship-1',
      userId: 'person-b',
      fullName: 'Person B',
      chatId: 'chat-1',
      socialRelationship: connect.current,
    ),
  ];
  @override
  Future<void> removeFriend(MatchItem match) async {
    legacyRemovals++;
  }
}

void main() {
  late FakeConnectRepository repo;
  late ConnectProfileController c;
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    repo = FakeConnectRepository()
      ..current = connectRead('16-', version: 20)
      ..next = connectRead('22-', version: 21);
    c = ConnectProfileController(
      target: 'person-b',
      repository: repo,
      initial: repo.current,
    );
  });
  tearDown(() {
    c.dispose();
    FriendshipChanges.changes.value = null;
  });

  test(
    'removes exact durable generation, retains read-only history and deduplicates taps',
    () async {
      await c.initialize();
      repo.pending = Completer();
      final sending = c.act(
        ConnectAction.remove,
        expectedVersion: 20,
        expectedFriendshipId: 'friendship-1',
      );
      await c.act(ConnectAction.remove);
      expect(repo.commands, hasLength(1));
      expect(repo.commands.single.friendshipId, 'friendship-1');
      expect(repo.commands.single.pairVersion, 20);
      expect(
        c.chatId,
        'chat-1',
      ); // Confirmed state remains while pending; controls are busy.
      expect(c.canAct, false);
      repo.pending!.complete(repo.next);
      await sending;
      expect(c.friendshipId, isNull);
      expect(c.chatId, isNull);
      expect(c.state.messageEnabled, false);
    },
  );

  test(
    'existing migrated Connected friendship uses new removal, not a legacy request',
    () async {
      c.observe(connectRead('29-', version: 25));
      repo.next = connectRead('22-', version: 26);
      await c.initialize();
      await c.act(ConnectAction.remove);
      expect(repo.commands.single.friendshipId, 'existing-match-1');
    },
  );

  test('stale confirmation cannot remove a reconnected generation', () async {
    await c.initialize();
    c.observe(connectRead('16-', version: 23));
    await c.act(
      ConnectAction.remove,
      expectedVersion: 20,
      expectedFriendshipId: 'friendship-1',
    );
    expect(repo.commands, isEmpty);
    expect(c.message, contains('changed'));
  });

  test(
    'timeout retries identical operation; replay may return a newer connection',
    () async {
      await c.initialize();
      repo.failure = TimeoutException('offline');
      await c.act(ConnectAction.remove);
      expect(c.canRetry, true);
      final original = repo.commands.single;
      repo.failure = null;
      repo.next = connectRead('16-', version: 24);
      await c.retry();
      expect(identical(original, repo.commands.last), true);
      expect(c.friendshipId, 'friendship-1');
      expect(c.chatId, 'chat-1');
    },
  );

  test(
    '409 consumes failed operation and uses current authorized snapshot',
    () async {
      await c.initialize();
      repo.failure = ApiException(
        statusCode: 409,
        data: {
          'errorCode': 'RELATIONSHIP_CHANGED',
          'social_relationship': connectPayload('16-', version: 23),
        },
      );
      await c.act(ConnectAction.remove);
      expect(c.pairVersion, 23);
      expect(c.canRetry, false);
      expect(c.friendshipId, 'friendship-1');
    },
  );

  test(
    'account switch discards late removal result and invalidation',
    () async {
      await c.initialize();
      final before = FriendshipChanges.revision;
      repo.pending = Completer();
      final sending = c.act(ConnectAction.remove);
      repo.scopeValue++;
      repo.pending!.complete(repo.next);
      await sending;
      expect(FriendshipChanges.revision, before);
      expect(c.hidden, true);
    },
  );

  test(
    'temporary, pending and invalid snapshots cannot be treated as friends or removed through legacy endpoint',
    () async {
      for (final prefix in ['09-', '10-', '03-', '22-']) {
        final item = MatchItem(
          matchId: 'friendship-1',
          userId: 'person-b',
          fullName: 'B',
          socialRelationship: connectRead(prefix),
        );
        expect(item.isDurableFriend, false);
        await expectLater(
          MatchRepository().removeFriend(item),
          throwsStateError,
        );
      }
      final malformed = MatchItem.fromJson({
        'match_id': 'friendship-1',
        'user_id': 'person-b',
        'social_relationship': null,
      });
      expect(malformed.isDurableFriend, false);
      await expectLater(
        MatchRepository().removeFriend(malformed),
        throwsStateError,
      );
    },
  );

  Future<void> open(
    WidgetTester tester, {
    bool dark = false,
    TargetPlatform platform = TargetPlatform.iOS,
  }) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await c.initialize();
    await tester.pumpWidget(
      MaterialApp(
        theme: (dark ? AppTheme.darkTheme : AppTheme.lightTheme).copyWith(
          platform: platform,
        ),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: const TextScaler.linear(1.8)),
          child: child!,
        ),
        home: Scaffold(
          body: ConnectProfileActions(
            controller: c,
            onMessage: () {},
            personName: 'Person B',
          ),
        ),
      ),
    );
    await tester.tap(find.text('Connected'));
    await tester.pumpAndSettle();
  }

  for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
    for (final dark in [false, true]) {
      testWidgets('confirmed removal fits $platform dark=$dark at large text', (
        tester,
      ) async {
        await open(tester, dark: dark, platform: platform);
        expect(repo.reads, 1);
        expect(repo.commands, isEmpty);
        expect(find.text('Remove connection?'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.tap(find.text('Remove connection'));
        await tester.pumpAndSettle();
        expect(repo.commands.single.action, ConnectAction.remove);
        expect(find.text('Connect'), findsOneWidget);
        expect(find.text('Message'), findsNothing);
        expect(tester.takeException(), isNull);
      });
    }
  }

  testWidgets('closing confirmation performs no write', (tester) async {
    await open(tester);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(repo.commands, isEmpty);
    expect(find.text('Connected'), findsOneWidget);
  });

  testWidgets('uncertain result keeps dialog and same operation retry', (
    tester,
  ) async {
    await open(tester);
    repo.failure = TimeoutException('lost response');
    await tester.tap(find.text('Remove connection'));
    await tester.pumpAndSettle();
    expect(find.text('Remove connection?'), findsOneWidget);
    final op = repo.commands.single.operationId;
    repo.failure = null;
    await tester.tap(
      find.descendant(
        of: find.byType(Dialog),
        matching: find.text('Try again'),
      ),
    );
    await tester.pumpAndSettle();
    expect(repo.commands.last.operationId, op);
    expect(find.text('Remove connection?'), findsNothing);
  });

  testWidgets(
    'Friends uses new removal route and omits temporary relationships',
    (tester) async {
      final friends = _Friends(repo);
      await tester.pumpWidget(
        MaterialApp(
          home: FriendsListPage(repository: friends, connectRepository: repo),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Friend options'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remove connection'));
      await tester.pumpAndSettle();
      repo.current = repo.next;
      await tester.tap(find.text('Remove connection'));
      await tester.pumpAndSettle();
      expect(repo.commands.single.action, ConnectAction.remove);
      expect(friends.legacyRemovals, 0);
      expect(find.text('No friends yet'), findsOneWidget);
      repo.current = connectRead('09-', version: 22);
      FriendshipChanges.refresh();
      await tester.pumpAndSettle();
      expect(find.text('No friends yet'), findsOneWidget);
      expect(repo.current.value?.connection, social.ConnectionState.none);
    },
  );

  group('opening the removal popup', () {
    Finder headerButton(String label) => find
        .ancestor(
          of: find.text(label),
          matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
        )
        .first;
    Finder inDialog(Finder finder) =>
        find.descendant(of: find.byType(Dialog), matching: finder);
    FilledButton confirm(WidgetTester tester) =>
        tester.widget<FilledButton>(inDialog(find.byType(FilledButton)));

    Future<void> pumpHeader(WidgetTester tester, {bool dark = false}) async {
      await c.initialize();
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: dark ? AppTheme.darkTheme : AppTheme.lightTheme,
          home: Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(20),
              child: ConnectProfileActions(
                controller: c,
                onMessage: () {},
                personName: 'Person B',
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    for (final dark in [false, true]) {
      testWidgets('keeps the header still and the confirm label fixed; '
          'dark=$dark', (tester) async {
        await pumpHeader(tester, dark: dark);
        final connected = tester.getRect(headerButton('Connected'));
        final message = tester.getRect(headerButton('Message'));
        final look = tester
            .widget<ButtonStyleButton>(headerButton('Connected'))
            .style!
            .foregroundColor!
            .resolve(<WidgetState>{});
        repo.reading = Completer();

        await tester.tap(find.text('Connected'));
        for (var frame = 0; frame < 3; frame++) {
          await tester.pump(const Duration(milliseconds: 120));
          expect(tester.getRect(headerButton('Connected')), connected);
          expect(tester.getRect(headerButton('Message')), message);
          // The colour actually painted now, enabled or not, must not fade.
          final button = tester.widget<ButtonStyleButton>(
            headerButton('Connected'),
          );
          expect(
            button.style!.foregroundColor!.resolve(<WidgetState>{
              if (button.onPressed == null) WidgetState.disabled,
            }),
            look,
          );
          expect(inDialog(find.text('Remove connection')), findsOneWidget);
          expect(inDialog(find.text('Refresh')), findsNothing);
          expect(confirm(tester).onPressed, isNull);
          expect(
            inDialog(find.byType(CircularProgressIndicator)),
            findsOneWidget,
          );
        }

        repo.reading!.complete(connectRead('16-', version: 20));
        await tester.pumpAndSettle();
        expect(inDialog(find.text('Remove connection')), findsOneWidget);
        expect(confirm(tester).onPressed, isNotNull);
        expect(inDialog(find.byType(CircularProgressIndicator)), findsNothing);
        expect(tester.getRect(headerButton('Connected')), connected);
        expect(tester.getRect(headerButton('Message')), message);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('a failed check offers Refresh instead of removal', (
      tester,
    ) async {
      await pumpHeader(tester);
      repo.readFailure = TimeoutException('offline');
      await tester.tap(find.text('Connected'));
      await tester.pumpAndSettle();
      expect(inDialog(find.text('Refresh')), findsOneWidget);
      expect(inDialog(find.text('Remove connection')), findsNothing);
      expect(confirm(tester).onPressed, isNotNull);
      expect(repo.commands, isEmpty);
    });

    testWidgets('Connected and Requested show an options arrow', (
      tester,
    ) async {
      await pumpHeader(tester);
      expect(
        find.descendant(
          of: headerButton('Connected'),
          matching: find.byIcon(Icons.keyboard_arrow_down_rounded),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: headerButton('Message'),
          matching: find.byIcon(Icons.keyboard_arrow_down_rounded),
        ),
        findsNothing,
      );
    });
  });
}
