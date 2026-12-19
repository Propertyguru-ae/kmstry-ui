import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kmstry_frontend/core/theme/app_colors.dart';
import 'package:kmstry_frontend/core/theme/app_theme.dart';
import 'package:kmstry_frontend/core/ui/primary_button.dart';
import 'package:kmstry_frontend/features/checkin/data/checkin_profile_model.dart';
import 'package:kmstry_frontend/features/checkin/data/checkin_repository.dart';
import 'package:kmstry_frontend/features/people/data/connect_repository.dart';
import 'package:kmstry_frontend/features/people/data/social_relationship.dart';
import 'package:kmstry_frontend/features/people/data/match_item_model.dart';
import 'package:kmstry_frontend/features/people/data/match_repository.dart';
import 'package:kmstry_frontend/features/people/presentation/connect_profile_actions.dart';
import 'package:kmstry_frontend/features/people/presentation/connect_profile_controller.dart';
import 'package:kmstry_frontend/features/venue/presentation/profile_preview_page.dart';
import '../../support/connect_fixtures.dart';

class _Profiles extends CheckinRepository {
  SocialRelationshipRead relationship = connectRead('01-');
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
        socialRelationship: relationship,
      );
}

class _Matches extends MatchRepository {
  int reads = 0;
  @override
  Future<MatchItem?> getFriendship(String userId) async {
    reads++;
    return null;
  }
}

class _OwnedActions extends StatefulWidget {
  const _OwnedActions(this.controller, this.onMessage);
  final ConnectProfileController controller;
  final VoidCallback onMessage;
  @override
  State<_OwnedActions> createState() => _OwnedActionsState();
}

class _OwnedActionsState extends State<_OwnedActions> {
  @override
  void dispose() {
    widget.controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ConnectProfileActions(
    controller: widget.controller,
    onMessage: widget.onMessage,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
  });
  Future<ConnectProfileController> pump(
    WidgetTester tester,
    FakeConnectRepository repo,
    String fixture, {
    bool dark = false,
    double scale = 1,
    double width = 390,
    VoidCallback? message,
    SocialRelationshipRead? read,
  }) async {
    final c = ConnectProfileController(
      target: 'person-b',
      repository: repo,
      initial: read ?? connectRead(fixture),
    );
    await c.initialize();
    tester.view.physicalSize = Size(width, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: dark ? AppTheme.darkTheme : AppTheme.lightTheme,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(20),
            child: _OwnedActions(c, message ?? () {}),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return c;
  }

  for (final dark in [false, true]) {
    for (final fixture in ['01-', '03-', '04-', '10-', '11-', '16-']) {
      testWidgets('$fixture fits narrow profile and large text, dark=$dark', (
        tester,
      ) async {
        await pump(
          tester,
          FakeConnectRepository(),
          fixture,
          dark: dark,
          scale: 1.8,
          width: 320,
        );
        expect(tester.takeException(), isNull);
        expect(find.text('Interested'), findsNothing);
        expect(find.text('Pass'), findsNothing);
        final label = switch (fixture) {
          '01-' => 'Connect',
          '03-' || '10-' => 'Requested',
          '04-' || '11-' => 'Accept',
          _ => 'Connected',
        };
        expect(find.text(label), findsOneWidget);
        expect(
          find.text('Message'),
          ['10-', '11-', '16-'].contains(fixture)
              ? findsOneWidget
              : findsNothing,
        );
      });
    }
  }
  testWidgets('Requested asks before cancel, keep leaves it unchanged', (
    tester,
  ) async {
    final repo = FakeConnectRepository();
    repo.next = connectRead('01-', version: 20);
    await pump(tester, repo, '03-');
    await tester.tap(find.text('Requested'));
    await tester.pumpAndSettle();
    // The app's blue confirmation, not a plain Material dialog.
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('Cancel connection request?'), findsOneWidget);
    expect(
      find.widgetWithText(PrimaryButton, 'Cancel request'),
      findsOneWidget,
    );
    // Like the app's other popups, the icon tile never shows a close (X) icon.
    expect(find.byIcon(Icons.close_rounded), findsNothing);
    expect(find.byIcon(Icons.person_add_disabled_outlined), findsOneWidget);
    await tester.tap(find.text('Keep request'));
    await tester.pumpAndSettle();
    expect(repo.commands, isEmpty);
    await tester.tap(find.text('Requested'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel request'));
    await tester.pumpAndSettle();
    expect(repo.commands.single.action, ConnectAction.cancel);
    expect(find.text('Connect'), findsOneWidget);
  });
  testWidgets(
    'accept keeps stable buttons during slow request then shows Message',
    (tester) async {
      final repo = FakeConnectRepository();
      repo.pending = Completer();
      await pump(tester, repo, '04-');
      await tester.tap(find.text('Accept'));
      await tester.pump();
      await tester.tap(find.text('Accept'));
      expect(repo.commands, hasLength(1));
      expect(find.text('Accept'), findsOneWidget);
      expect(find.text('Connect'), findsNothing);
      repo.pending!.complete(connectRead('16-', version: 30));
      await tester.pumpAndSettle();
      expect(find.text('Connected'), findsOneWidget);
      expect(find.text('Message'), findsOneWidget);
    },
  );
  testWidgets(
    'failed send offers safe retry without flashing Interested/Pass',
    (tester) async {
      final repo = FakeConnectRepository();
      repo.failure = TimeoutException('offline');
      await pump(tester, repo, '01-');
      await tester.tap(find.text('Connect'));
      await tester.pumpAndSettle();
      expect(find.text('Try again'), findsOneWidget);
      expect(find.text('Interested'), findsNothing);
      repo.failure = null;
      repo.next = connectRead('03-', version: 20);
      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();
      expect(repo.commands[0].operationId, repo.commands[1].operationId);
      expect(find.text('Requested'), findsOneWidget);
    },
  );
  testWidgets('temporary expiry removes Message while retaining Requested', (
    tester,
  ) async {
    final repo = FakeConnectRepository();
    final raw = connectPayload('10-');
    raw['evaluated_at'] = DateTime.parse(
      raw['chat']['expires_at'] as String,
    ).subtract(const Duration(seconds: 3)).toIso8601String();
    final read = SocialRelationshipRead.fromPayload(
      raw,
      surface: RelationshipSurface.profile,
    );
    await pump(tester, repo, '10-', read: read);
    expect(find.text('Message'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
    expect(find.text('Message'), findsNothing);
    expect(find.text('Requested'), findsOneWidget);
  });
  for (final viewer in [
    const ConnectViewer('person-b', personal: true),
    const ConnectViewer('venue-owner', personal: false),
  ]) {
    testWidgets('no personal controls for viewer ${viewer.id}', (tester) async {
      final repo = FakeConnectRepository()..viewer = viewer;
      await pump(tester, repo, '16-');
      expect(find.text('Connected'), findsNothing);
      expect(find.text('Message'), findsNothing);
    });
  }
  for (final notice in [false, true]) {
    testWidgets(
      'actual profile ${notice ? 'notification' : 'search'} entry uses new header without legacy lookup',
      (tester) async {
        final repo = FakeConnectRepository();
        final profiles = _Profiles()
          ..relationship = connectRead(notice ? '04-' : '01-');
        final matches = _Matches();
        await tester.pumpWidget(
          MaterialApp(
            home: ProfilePreviewPage(
              userId: 'person-b',
              userName: 'Person B',
              checkinRepository: profiles,
              matchRepository: matches,
              connectRepository: repo,
              actionStateHint: notice
                  ? ProfileActionState.incomingInterested
                  : null,
              interestNotice: notice
                  ? (id: 'old-notice', version: DateTime.utc(2026))
                  : null,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text(notice ? 'Accept' : 'Connect'), findsOneWidget);
        expect(find.text('Interested'), findsNothing);
        expect(find.text('Profile biography'), findsOneWidget);
        expect(find.text('Moments'), findsOneWidget);
        expect(matches.reads, 0);
        expect(repo.reads, 0);
        expect(tester.takeException(), isNull);
      },
    );
  }
  testWidgets(
    'legacy profile still uses original Interested and no Connect network calls',
    (tester) async {
      final profiles = _Profiles()
        ..relationship = const SocialRelationshipRead.missing();
      final repo = FakeConnectRepository();
      final matches = _Matches();
      await tester.pumpWidget(
        MaterialApp(
          home: ProfilePreviewPage(
            userId: 'person-b',
            checkinRepository: profiles,
            matchRepository: matches,
            connectRepository: repo,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Connect'), findsNothing);
      expect(find.text('Interested'), findsOneWidget);
      expect(matches.reads, 1);
      expect(repo.commands, isEmpty);
      expect(repo.reads, 0);
    },
  );

  testWidgets('Message callback is available beside a pending Connect', (
    tester,
  ) async {
    var opened = 0;
    await pump(tester, FakeConnectRepository(), '10-', message: () => opened++);
    await tester.tap(find.text('Message'));
    expect(opened, 1);
    expect(find.text('Requested'), findsOneWidget);
  });

  testWidgets(
    'profile rechecks temporary access before opening a conversation',
    (tester) async {
      final repo = FakeConnectRepository()
        ..current = connectRead('13-', version: 40);
      final profiles = _Profiles()..relationship = connectRead('10-');
      await tester.pumpWidget(
        MaterialApp(
          home: ProfilePreviewPage(
            userId: 'person-b',
            checkinRepository: profiles,
            matchRepository: _Matches(),
            connectRepository: repo,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Message'));
      await tester.pumpAndSettle();
      expect(repo.reads, 1);
      expect(find.byType(ProfilePreviewPage), findsOneWidget);
      expect(find.text('Message'), findsNothing);
      expect(find.text('Requested'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  group('button design', () {
    ButtonStyleButton button(WidgetTester tester, String label) =>
        tester.widget<ButtonStyleButton>(
          find
              .ancestor(
                of: find.text(label),
                matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
              )
              .first,
        );
    Color? background(WidgetTester tester, String label) =>
        button(tester, label).style?.backgroundColor?.resolve(<WidgetState>{});

    for (final fixture in ['16-', '17-', '18-']) {
      testWidgets(
        '$fixture keeps Connected and Message stable while verifying the viewer',
        (tester) async {
          final viewer = Completer<ConnectViewer>();
          final repo = FakeConnectRepository()..viewerPending = viewer;
          final controller = ConnectProfileController(
            target: 'person-b',
            repository: repo,
            initial: connectRead(fixture),
          );
          final pending = controller.initialize();
          var opens = 0;
          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: SizedBox(
                  width: 360,
                  child: _OwnedActions(controller, () => opens++),
                ),
              ),
            ),
          );

          Rect bounds(String label) =>
              tester.getRect(find.byWidget(button(tester, label)));
          final connected = bounds('Connected');
          final message = bounds('Message');
          expect(connected.width, message.width);
          expect(connected.right, lessThan(message.left));
          expect(button(tester, 'Connected').onPressed, isNull);
          expect(button(tester, 'Message').onPressed, isNull);
          await tester.tap(find.text('Message'));
          expect(opens, 0);

          viewer.complete(repo.viewer);
          await tester.pump();
          await pending;
          expect(bounds('Connected'), connected);
          expect(bounds('Message'), message);
          await tester.tap(find.text('Message'));
          expect(opens, 1);
        },
      );
    }

    for (final dark in [false, true]) {
      testWidgets('a received request: Accept is the blue one; dark=$dark', (
        tester,
      ) async {
        await pump(tester, FakeConnectRepository(), '11-', dark: dark);
        expect(background(tester, 'Accept'), AppColors.blue);
        expect(background(tester, 'Decline'), isNot(AppColors.blue));
        expect(background(tester, 'Message'), isNot(AppColors.blue));
        expect(
          button(tester, 'Decline').style?.side?.resolve(<WidgetState>{}),
          isNotNull,
        );

        final decline = tester.getRect(
          find.byWidget(button(tester, 'Decline')),
        );
        final accept = tester.getRect(find.byWidget(button(tester, 'Accept')));
        final message = tester.getRect(
          find.byWidget(button(tester, 'Message')),
        );
        expect(decline.height, 48);
        expect(accept.size, decline.size);
        expect(decline.right, lessThan(accept.left));
        expect(message.top, greaterThan(accept.bottom));
        expect(message.width, closeTo(decline.width * 2 + 10, 1));
        expect(tester.takeException(), isNull);
      });
    }

    for (final (fixture, blue) in [
      ('01-', 'Connect'),
      ('04-', 'Accept'),
      ('10-', 'Message'),
      ('11-', 'Accept'),
      ('16-', 'Message'),
    ]) {
      testWidgets('$fixture has exactly one blue button: $blue', (
        tester,
      ) async {
        await pump(tester, FakeConnectRepository(), fixture);
        final blues = tester
            .widgetList<ButtonStyleButton>(
              find.byWidgetPredicate((w) => w is ButtonStyleButton),
            )
            .where(
              (b) =>
                  b.style?.backgroundColor?.resolve(<WidgetState>{}) ==
                  AppColors.blue,
            );
        expect(blues, hasLength(1));
        expect(background(tester, blue), AppColors.blue);
      });
    }

    testWidgets(
      'a disabled button keeps the app colours, not the theme black',
      (tester) async {
        await pump(tester, FakeConnectRepository(), '11-');
        final style = button(tester, 'Decline').style!;
        final disabled = <WidgetState>{WidgetState.disabled};
        expect(
          style.backgroundColor?.resolve(disabled),
          const Color(0xFFF4F7FB),
        );
        final accent = button(tester, 'Accept').style!;
        expect(
          accent.backgroundColor?.resolve(disabled),
          AppColors.blue.withValues(alpha: 0.45),
        );
      },
    );
  });
}
