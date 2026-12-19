import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kmstry_frontend/core/network/api_exception.dart';
import 'package:kmstry_frontend/core/theme/app_theme.dart';
import 'package:kmstry_frontend/features/checkin/data/checkin_profile_model.dart';
import 'package:kmstry_frontend/features/checkin/data/checkin_repository.dart';
import 'package:kmstry_frontend/features/people/data/connect_repository.dart';
import 'package:kmstry_frontend/features/people/data/interest_command.dart';
import 'package:kmstry_frontend/features/people/data/social_relationship.dart';
import 'package:kmstry_frontend/features/people/presentation/connect_profile_actions.dart';
import 'package:kmstry_frontend/features/people/presentation/connect_profile_controller.dart';
import 'package:kmstry_frontend/features/people/presentation/visit_interest_panel.dart';
import 'package:kmstry_frontend/features/venue/presentation/profile_preview_page.dart';
import '../../support/connect_fixtures.dart';
import '../../support/interest_fixtures.dart';
import '../../support/legacy_connect_fixtures.dart';

class _OwnedPage extends StatefulWidget {
  const _OwnedPage(this.c);
  final ConnectProfileController c;
  @override
  State<_OwnedPage> createState() => _OwnedPageState();
}

class _OwnedPageState extends State<_OwnedPage> {
  @override
  void dispose() {
    widget.c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Column(
        children: [
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: Column(
                children: [
                  const CircleAvatar(
                    radius: 38,
                    child: Icon(Icons.person, size: 38),
                  ),
                  const SizedBox(height: 12),
                  const Text('@person_b'),
                  const SizedBox(height: 18),
                  ConnectProfileActions(controller: widget.c, onMessage: () {}),
                  const SizedBox(height: 24),
                  const Text('Moments'),
                  const SizedBox(height: 280),
                  const Text('Visit history'),
                ],
              ),
            ),
          ),
          VisitInterestPanel(controller: widget.c),
        ],
      ),
    ),
  );
}

class _Profiles extends CheckinRepository {
  SocialRelationshipRead relationship = connectRead('02-', version: 1);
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));
  Future<ConnectProfileController> pump(
    WidgetTester tester,
    FakeInterestRepository repo,
    String fixture, {
    bool dark = false,
    double width = 390,
    double height = 844,
    double scale = 1,
    TargetPlatform platform = TargetPlatform.iOS,
    SocialRelationshipRead? read,
  }) async {
    final c = ConnectProfileController(
      target: 'person-b',
      repository: repo,
      initial: read ?? connectRead(fixture, version: 1),
    );
    await c.initialize();
    tester.view.physicalSize = Size(width, height);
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
        home: _OwnedPage(c),
      ),
    );
    await tester.pumpAndSettle();
    return c;
  }

  for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
    for (final dark in [false, true]) {
      for (final fixture in ['02-', '06-', '05-', '19-', '10-']) {
        testWidgets(
          '$platform dark=$dark $fixture fits narrow large-text panel',
          (tester) async {
            await pump(
              tester,
              FakeInterestRepository(),
              fixture,
              dark: dark,
              platform: platform,
              width: 320,
              height: 640,
              scale: 1.8,
            );
            final panel = find.byKey(const ValueKey('visit-interest-panel'));
            expect(panel, findsOneWidget);
            expect(tester.getSize(panel).height, lessThanOrEqualTo(640 * .48));
            if (fixture == '06-') {
              expect(find.byIcon(Icons.keyboard_arrow_down), findsOneWidget);
              await tester.tap(find.byIcon(Icons.keyboard_arrow_down));
              await tester.pumpAndSettle();
            }
            await tester.tap(find.byIcon(Icons.keyboard_arrow_up));
            await tester.pumpAndSettle();
            expect(
              find.byKey(const ValueKey('visit-interest-explanation')),
              findsOneWidget,
            );
            expect(tester.takeException(), isNull);
            expect(tester.getSize(panel).height, lessThanOrEqualTo(640 * .48));
          },
        );
      }
    }
  }
  testWidgets(
    'cancelling preserved legacy request then resending shows Requested with Interested and Pass',
    (tester) async {
      final raw = connectPayload('02-', version: 3);
      final initial = legacyRead('outgoing_pending');
      final now = initial.value!.evaluatedAt!;
      raw['evaluated_at'] = now
          .add(const Duration(seconds: 1))
          .toIso8601String();
      raw['interest']['visit']['valid_until'] = now
          .add(const Duration(hours: 1))
          .toIso8601String();
      final pending = connectPayload('03-', version: 4);
      pending['evaluated_at'] = now
          .add(const Duration(seconds: 2))
          .toIso8601String();
      pending['interest'] = raw['interest'];
      final repo = FakeLegacyConnectRepository()
        ..current = SocialRelationshipRead.fromPayload(
          raw,
          surface: RelationshipSurface.profile,
        )
        ..next = SocialRelationshipRead.fromPayload(
          pending,
          surface: RelationshipSurface.profile,
        );
      final c = ConnectProfileController(
        target: 'person-b',
        repository: repo,
        initial: initial,
      );
      await c.initialize();
      await tester.pumpWidget(MaterialApp(home: _OwnedPage(c)));
      await tester.pumpAndSettle();
      expect(find.text('Requested'), findsOneWidget);
      expect(find.text('Interested'), findsNothing);
      await tester.tap(find.text('Requested'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel request'));
      await tester.pumpAndSettle();
      expect(repo.legacyCommands, hasLength(1));
      expect(find.text('Connect'), findsOneWidget);
      expect(find.text('Interested'), findsOneWidget);
      expect(find.text('Pass'), findsOneWidget);
      await tester.tap(find.text('Connect'));
      await tester.pumpAndSettle();
      expect(repo.commands, hasLength(1));
      expect(find.text('Requested'), findsOneWidget);
      expect(find.text('Interested'), findsOneWidget);
      expect(find.text('Pass'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'panel expands by swipe and collapses without covering profile scroll',
    (tester) async {
      await pump(tester, FakeInterestRepository(), '02-');
      final panel = find.byKey(const ValueKey('visit-interest-panel'));
      final scroll = find.ancestor(
        of: find.text('Moments'),
        matching: find.byType(SingleChildScrollView),
      );
      expect(
        tester.getRect(scroll).bottom,
        lessThanOrEqualTo(tester.getRect(panel).top),
      );
      await tester.fling(
        find.text("You're at the same venue"),
        const Offset(0, -100),
        600,
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('visit-interest-explanation')),
        findsOneWidget,
      );
      await tester.tap(find.byIcon(Icons.keyboard_arrow_down));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('visit-interest-explanation')),
        findsNothing,
      );
    },
  );
  testWidgets(
    'send keeps controls stable during request and uses one API call',
    (tester) async {
      final repo = FakeInterestRepository()..interestPending = Completer();
      await pump(tester, repo, '02-');
      await tester.tap(find.text('Interested'));
      await tester.pump();
      await tester.tap(find.text('Interested'));
      await tester.tap(find.text('Connect'));
      expect(repo.interests, hasLength(1));
      expect(repo.commands, isEmpty);
      expect(find.text('Interested'), findsOneWidget);
      repo.interestPending!.complete(connectRead('05-', version: 2));
      await tester.pumpAndSettle();
      expect(find.text('Interest sent'), findsOneWidget);
      expect(find.text('Undo'), findsOneWidget);
      expect(find.text('Connect'), findsOneWidget);
      expect(repo.reads, 0);
    },
  );
  testWidgets('new interest opens once and refreshing respects a collapse', (
    tester,
  ) async {
    final c = await pump(tester, FakeInterestRepository(), '02-');
    final explanation = find.byKey(
      const ValueKey('visit-interest-explanation'),
    );
    expect(explanation, findsNothing);
    c.observe(connectRead('06-', version: 2));
    await tester.pumpAndSettle();
    expect(explanation, findsOneWidget);
    await tester.tap(find.text('Interested in you'));
    await tester.pumpAndSettle();
    c.observe(connectRead('06-', version: 3));
    await tester.pumpAndSettle();
    expect(explanation, findsNothing);
    final another = connectPayload('06-', version: 4);
    another['interest']['request_id'] = 'new-interest';
    c.observe(
      SocialRelationshipRead.fromPayload(
        another,
        surface: RelationshipSurface.profile,
        targetUserId: 'person-b',
      ),
    );
    await tester.pumpAndSettle();
    expect(explanation, findsOneWidget);
  });
  testWidgets(
    'incoming button accepts exact interest; Connect remains independent',
    (tester) async {
      final repo = FakeInterestRepository()
        ..interestNext = connectRead('11-', version: 2);
      await pump(tester, repo, '08-');
      await tester.tap(find.text('Interested'));
      await tester.pumpAndSettle();
      expect(repo.interests.single.action, InterestAction.accept);
      expect(find.text('Accept'), findsOneWidget);
      expect(find.text('Decline'), findsOneWidget);
      expect(find.text('Visit chat is open'), findsOneWidget);
      expect(find.text('Message'), findsOneWidget);
      expect(find.text('Undo'), findsNothing);
    },
  );
  for (final prefix in ['05-', '19-']) {
    testWidgets('$prefix quota dialog never flashes choices', (tester) async {
      final repo = FakeInterestRepository()
        ..interestFailure = ApiException(
          statusCode: 403,
          data: {'errorCode': 'REWIND_LIMIT_REACHED'},
        );
      await pump(tester, repo, prefix);
      await tester.tap(find.text('Undo'));
      await tester.pump();
      expect(find.text('Interested'), findsNothing);
      await tester.pumpAndSettle();
      expect(find.text('Daily Undo limit'), findsOneWidget);
      expect(
        find.text(
          "You've used all 3 daily undos included with your account. Try again tomorrow",
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(find.text('Undo'), findsOneWidget);
      expect(find.text('Interested'), findsNothing);
    });
  }
  testWidgets('network retry keeps operation ID and confirmed state', (
    tester,
  ) async {
    final repo = FakeInterestRepository()
      ..interestFailure = TimeoutException('lost');
    await pump(tester, repo, '05-');
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(find.text('Interest sent'), findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);
    repo.interestFailure = null;
    repo.interestNext = connectRead('02-', version: 2);
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(repo.interests[0], same(repo.interests[1]));
    expect(find.text('Interested'), findsOneWidget);
  });

  testWidgets(
    'quota rejection after a safe retry still shows the limit dialog',
    (tester) async {
      final repo = FakeInterestRepository()
        ..interestFailure = TimeoutException('lost');
      await pump(tester, repo, '05-');
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      repo.interestFailure = ApiException(
        statusCode: 403,
        data: {'errorCode': 'REWIND_LIMIT_REACHED'},
      );
      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();
      expect(find.text('Daily Undo limit'), findsOneWidget);
      expect(find.text('Interested'), findsNothing);
      expect(repo.interests[0], same(repo.interests[1]));
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
    },
  );
  for (final prefix in ['05-', '10-']) {
    testWidgets(
      '$prefix deadline closes panel actions and refreshes without losing Connect',
      (tester) async {
        final raw = connectPayload(prefix, version: 1);
        raw['evaluated_at'] = DateTime.parse(
          raw['interest']['visit']['valid_until'] as String,
        ).subtract(const Duration(seconds: 3)).toIso8601String();
        final repo = FakeInterestRepository()
          ..current = connectRead('13-', version: 2);
        await pump(
          tester,
          repo,
          prefix,
          read: SocialRelationshipRead.fromPayload(
            raw,
            surface: RelationshipSurface.profile,
          ),
        );
        await tester.pump(const Duration(seconds: 4));
        await tester.pumpAndSettle();
        expect(find.text('Undo'), findsNothing);
        expect(find.text('Message'), findsNothing);
        expect(find.text('Requested'), findsOneWidget);
        expect(repo.reads, 1);
        expect(find.text('This visit has ended'), findsOneWidget);
        await tester.tap(find.byTooltip('Dismiss visit notice'));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('visit-interest-panel')),
          findsNothing,
        );
      },
    );
  }
  for (final prefix in ['01-', '16-', '25-', '13-']) {
    testWidgets('$prefix initially has no visit panel', (tester) async {
      await pump(tester, FakeInterestRepository(), prefix);
      expect(find.byKey(const ValueKey('visit-interest-panel')), findsNothing);
    });
  }
  testWidgets(
    'actual profile retains biography and usable Moments/Visited Places tabs',
    (tester) async {
      final repo = FakeInterestRepository();
      await tester.pumpWidget(
        MaterialApp(
          home: ProfilePreviewPage(
            userId: 'person-b',
            userName: 'Person B',
            checkinRepository: _Profiles(),
            connectRepository: repo,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Connect'), findsOneWidget);
      expect(find.text('Interested'), findsOneWidget);
      expect(find.text('Profile biography'), findsOneWidget);
      await tester.ensureVisible(find.text('Visited Places'));
      await tester.tap(find.text('Visited Places'));
      await tester.pumpAndSettle();
      expect(find.text('Visited places are not shared.'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('visit-interest-panel')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  // Optional local visual inspection, with real app font rather than test Ahem.
  // Files stay outside the app assets/build and never ship in a release.
  if (Platform.environment['F03_VISUAL_DIR'] case final String directory) {
    for (final dark in [false, true]) {
      testWidgets('export local F03 preview dark=$dark', (tester) async {
        final fontPath = Platform.environment['F03_VISUAL_FONT']!;
        await tester.runAsync(() async {
          final data = ByteData.sublistView(await File(fontPath).readAsBytes());
          for (final family in [
            'Roboto',
            'Ahem',
            '.SF UI Text',
            '.SF UI Display',
          ]) {
            await (FontLoader(family)..addFont(Future.value(data))).load();
          }
          final icons = ByteData.sublistView(
            await File(
              '${File(fontPath).parent.path}/MaterialIcons-Regular.otf',
            ).readAsBytes(),
          );
          await (FontLoader(
            'MaterialIcons',
          )..addFont(Future.value(icons))).load();
        });
        await pump(tester, FakeInterestRepository(), '06-', dark: dark);
        await tester.tap(find.byIcon(Icons.keyboard_arrow_up));
        await tester.pumpAndSettle();
        final boundary = tester.firstRenderObject<RenderRepaintBoundary>(
          find.byType(RepaintBoundary).first,
        );
        await tester.runAsync(() async {
          final image = await boundary.toImage(pixelRatio: 2);
          final data = await image.toByteData(format: ui.ImageByteFormat.png);
          await Directory(directory).create(recursive: true);
          await File(
            '$directory/interest-${dark ? 'dark' : 'light'}.png',
          ).writeAsBytes(data!.buffer.asUint8List());
          image.dispose();
        });
      });
    }
  }

  group('no blinking between the header and the panel', () {
    Finder buttonOf(String label) => find
        .ancestor(
          of: find.text(label),
          matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
        )
        .first;
    // The colours actually painted now, enabled or not.
    (Color?, Color?) painted(WidgetTester tester, String label) {
      final button = tester.widget<ButtonStyleButton>(buttonOf(label));
      final states = <WidgetState>{
        if (button.onPressed == null) WidgetState.disabled,
      };
      return (
        button.style!.backgroundColor!.resolve(states),
        button.style!.foregroundColor!.resolve(states),
      );
    }

    for (final dark in [false, true]) {
      testWidgets('Connect keeps Pass and Interested steady; dark=$dark', (
        tester,
      ) async {
        final repo = FakeInterestRepository()
          ..pending = Completer<SocialRelationshipRead>()
          ..next = connectRead('10-', version: 2);
        await pump(tester, repo, '02-', dark: dark);
        final interested = painted(tester, 'Interested');
        final pass = painted(tester, 'Pass');

        await tester.tap(find.text('Connect'));
        for (var frame = 0; frame < 3; frame++) {
          await tester.pump(const Duration(milliseconds: 120));
          expect(painted(tester, 'Interested'), interested);
          expect(painted(tester, 'Pass'), pass);
          // Still locked while the Connect request is open.
          expect(
            tester.widget<ButtonStyleButton>(buttonOf('Interested')).onPressed,
            isNull,
          );
        }
        repo.pending!.complete(repo.next);
        await tester.pumpAndSettle();
        expect(repo.interests, isEmpty);
        expect(tester.takeException(), isNull);
      });

      testWidgets('Interested keeps Connect steady; dark=$dark', (
        tester,
      ) async {
        final repo = FakeInterestRepository()
          ..interestPending = Completer<SocialRelationshipRead>();
        await pump(tester, repo, '02-', dark: dark);
        final connect = painted(tester, 'Connect');

        await tester.tap(find.text('Interested'));
        for (var frame = 0; frame < 3; frame++) {
          await tester.pump(const Duration(milliseconds: 120));
          expect(painted(tester, 'Connect'), connect);
          expect(
            tester.widget<ButtonStyleButton>(buttonOf('Connect')).onPressed,
            isNull,
          );
        }
        repo.interestPending!.complete(repo.interestNext);
        await tester.pumpAndSettle();
        expect(painted(tester, 'Connect'), connect);
        expect(repo.commands, isEmpty);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('cancelling a request keeps the panel steady', (tester) async {
      // A Connect request sent while both are still at the same venue.
      final raw = connectPayload('02-', version: 3);
      raw['connection'] = connectPayload('03-')['connection'];
      final requested = SocialRelationshipRead.fromPayload(
        raw,
        surface: RelationshipSurface.profile,
        targetUserId: 'person-b',
      );
      final repo = FakeInterestRepository()
        ..pending = Completer<SocialRelationshipRead>()
        ..next = connectRead('02-', version: 4);
      await pump(tester, repo, '02-', read: requested);
      expect(find.text('Requested'), findsOneWidget);
      expect(find.text('Interested'), findsOneWidget);
      final interested = painted(tester, 'Interested');
      final pass = painted(tester, 'Pass');

      await tester.tap(find.text('Requested'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel request'));
      for (var frame = 0; frame < 3; frame++) {
        await tester.pump(const Duration(milliseconds: 120));
        expect(painted(tester, 'Interested'), interested);
        expect(painted(tester, 'Pass'), pass);
      }
      repo.pending!.complete(repo.next);
      await tester.pumpAndSettle();
      expect(repo.commands.single.action, ConnectAction.cancel);
      expect(find.text('Connect'), findsOneWidget);
      expect(painted(tester, 'Interested'), interested);
      expect(tester.takeException(), isNull);
    });

    testWidgets('an unconfirmed result still dims the locked buttons', (
      tester,
    ) async {
      final repo = FakeInterestRepository()
        ..failure = ApiException(statusCode: 500, data: {'message': 'down'});
      await pump(tester, repo, '02-');
      final interested = painted(tester, 'Interested');
      await tester.tap(find.text('Connect'));
      await tester.pumpAndSettle();
      // Not a short lock any more: the result needs a retry, so it shows.
      expect(
        tester.widget<ButtonStyleButton>(buttonOf('Interested')).onPressed,
        isNull,
      );
      expect(painted(tester, 'Interested'), isNot(interested));
    });
  });
}
