import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:kmstry_frontend/core/network/api_exception.dart';
import 'package:kmstry_frontend/features/people/data/connect_repository.dart';
import 'package:kmstry_frontend/features/people/data/interest_command.dart';
import 'package:kmstry_frontend/features/people/data/social_relationship.dart';
import 'package:kmstry_frontend/features/people/presentation/connect_profile_controller.dart';
import 'package:kmstry_frontend/features/people/presentation/profile_relationship_state.dart';
import '../../support/connect_fixtures.dart';
import '../../support/interest_fixtures.dart';

void main() {
  late FakeInterestRepository repo;
  late ConnectProfileController c;
  Future<void> start([String prefix = '02-']) async {
    c = ConnectProfileController(
      target: 'person-b',
      repository: repo,
      initial: connectRead(prefix, version: 1),
    );
    addTearDown(c.dispose);
    await c.initialize();
  }

  setUp(() => repo = FakeInterestRepository());

  test(
    'send is fenced to confirmed visit and immediately updates without a second read',
    () async {
      await start();
      repo.interestPending = Completer();
      final sending = c.actOnInterest(InterestAction.send);
      await c.actOnInterest(InterestAction.send);
      await c.act(ConnectAction.send);
      expect(repo.interests, hasLength(1));
      expect(repo.commands, isEmpty);
      expect(c.interestPanel, InterestPanel.choices);
      expect(c.canAct, false);
      final input = repo.interests.single;
      expect(input.viewerCheckinId, 'visit-a');
      expect(input.targetCheckinId, 'visit-b');
      expect(input.requestId, isNull);
      expect(input.pairVersion, 1);
      repo.interestPending!.complete(connectRead('05-', version: 2));
      await sending;
      expect(c.interestPanel, InterestPanel.outgoing);
      expect(c.state.connectionControl, ConnectionControl.connect);
      expect(repo.reads, 0);
    },
  );
  test(
    'incoming accept opens only temporary access and preserves incoming Connect',
    () async {
      await start('08-');
      repo.interestNext = connectRead('11-', version: 2);
      await c.actOnInterest(InterestAction.accept);
      expect(repo.interests.single.requestId, 'interest-1');
      expect(c.interestPanel, InterestPanel.temporaryChat);
      expect(c.state.connectionControl, ConnectionControl.acceptDecline);
      expect(c.state.homeStoriesEligible, false);
      expect(c.chatId, 'chat-1');
      await c.actOnInterest(InterestAction.undo);
      expect(repo.interests, hasLength(1));
      repo.next = connectRead('16-', version: 3);
      await c.act(ConnectAction.accept);
      expect(c.chatId, 'chat-1');
      expect(c.interestPanel, InterestPanel.hidden);
    },
  );
  test('Pass then Undo cannot restore rejected incoming request', () async {
    await start('06-');
    repo.interestNext = connectRead('19-', version: 2);
    await c.actOnInterest(InterestAction.pass);
    expect(repo.interests.single.requestId, 'interest-1');
    expect(c.interestPanel, InterestPanel.passed);
    repo.interestNext = connectRead('02-', version: 3);
    await c.actOnInterest(InterestAction.undo);
    expect(repo.interests.last.requestId, isNull);
    expect(c.interestPanel, InterestPanel.choices);
  });
  test('outgoing Undo keeps Connect pending', () async {
    await start('07-');
    repo.interestNext = connectRead('21-', version: 2);
    await c.actOnInterest(InterestAction.undo);
    expect(repo.interests.single.requestId, 'interest-1');
    expect(c.state.connectionControl, ConnectionControl.requested);
    expect(c.interestPanel, InterestPanel.choices);
  });
  for (final prefix in ['05-', '19-']) {
    test(
      '$prefix quota failure never emits transient Interested/Pass choices',
      () async {
        await start(prefix);
        final states = <InterestPanel>[];
        c.addListener(() => states.add(c.interestPanel));
        repo.interestFailure = ApiException(
          statusCode: 403,
          data: {'errorCode': 'REWIND_LIMIT_REACHED'},
        );
        await c.actOnInterest(InterestAction.undo);
        expect(c.undoLimitReached, true);
        expect(c.canRetry, false);
        expect(c.canAct, true);
        expect(states, isNot(contains(InterestPanel.choices)));
      },
    );
  }
  test(
    'timeout retries original request and visits even after a newer visit appears',
    () async {
      await start('06-');
      repo.interestFailure = TimeoutException('lost response');
      await c.actOnInterest(InterestAction.accept);
      final original = repo.interests.single;
      c.observe(connectRead('23-', version: 3));
      expect(c.canAct, false);
      repo.interestFailure = null;
      repo.interestNext = connectRead('23-', version: 3);
      await c.retry();
      expect(repo.interests.last, same(original));
      expect(c.canRetry, false);
      expect(repo.commands, isEmpty);
    },
  );
  test(
    '409 consumes stale action and displays authoritative state without auto-accept',
    () async {
      await start('06-');
      repo.interestFailure = ApiException(
        statusCode: 409,
        data: {
          'errorCode': 'RELATIONSHIP_CHANGED',
          'social_relationship': connectPayload('09-', version: 3),
        },
      );
      await c.actOnInterest(InterestAction.accept);
      expect(c.interestPanel, InterestPanel.temporaryChat);
      expect(c.chatId, 'chat-1');
      expect(c.canRetry, false);
      expect(repo.interests, hasLength(1));
    },
  );
  test(
    'expired server visit closes only Interested, refresh preserves Connect',
    () async {
      await start('07-');
      repo.interestFailure = ApiException(
        statusCode: 409,
        data: {'errorCode': 'VISIT_ENDED'},
      );
      await c.actOnInterest(InterestAction.undo);
      expect(c.interestPanel, InterestPanel.expired);
      expect(c.state.connectionControl, ConnectionControl.requested);
      expect(c.canActOnInterest, false);
      repo.current = connectRead('13-', version: 2);
      await c.refresh();
      expect(c.canAct, true);
      expect(c.chatId, isNull);
    },
  );
  test(
    'closed request waits for refresh, never becomes a fresh send automatically',
    () async {
      await start('06-');
      repo.interestFailure = ApiException(
        statusCode: 409,
        data: {'errorCode': 'REQUEST_UNAVAILABLE'},
      );
      await c.actOnInterest(InterestAction.accept);
      expect(c.canActOnInterest, false);
      expect(c.interestPanel, InterestPanel.incoming);
      await c.actOnInterest(InterestAction.send);
      expect(repo.interests, hasLength(1));
    },
  );
  test(
    'refresh completing after command cannot restore old pending state',
    () async {
      await start('06-');
      repo.reading = Completer();
      final refresh = c.refresh();
      await Future<void>.delayed(Duration.zero);
      repo.interestNext = connectRead('09-', version: 2);
      await c.actOnInterest(InterestAction.accept);
      repo.reading!.complete(connectRead('06-', version: 1));
      await refresh;
      expect(c.interestPanel, InterestPanel.temporaryChat);
    },
  );
  test('event refresh during mutation is replayed after its result', () async {
    await start('06-');
    repo.interestPending = Completer();
    final sending = c.actOnInterest(InterestAction.accept);
    await c.refresh();
    expect(repo.reads, 0);
    repo.current = connectRead('13-', version: 3);
    repo.interestPending!.complete(connectRead('09-', version: 2));
    await sending;
    await Future<void>.delayed(Duration.zero);
    expect(repo.reads, 1);
    expect(c.chatId, isNull);
  });
  test('Connect command blocks simultaneous Interested mutations', () async {
    await start('02-');
    repo.pending = Completer();
    final connect = c.act(ConnectAction.send);
    await c.actOnInterest(InterestAction.send);
    expect(repo.interests, isEmpty);
    repo.pending!.complete(connectRead('21-', version: 2));
    await connect;
    expect(c.canActOnInterest, true);
  });
  test('session/context change ignores late interest response', () async {
    await start();
    repo.interestPending = Completer();
    final sending = c.actOnInterest(InterestAction.send);
    repo.scopeValue++;
    repo.interestPending!.complete(connectRead('05-', version: 2));
    await sending;
    expect(c.hidden, true);
    expect(c.canRetry, false);
  });
  test(
    'foreground waits for current visit and cannot send stale interest',
    () async {
      await start('06-');
      c.suspend();
      await c.actOnInterest(InterestAction.accept);
      expect(repo.interests, isEmpty);
      repo.reading = Completer();
      final resume = c.resume();
      await Future<void>.delayed(Duration.zero);
      await c.actOnInterest(InterestAction.accept);
      expect(repo.interests, isEmpty);
      repo.reading!.complete(connectRead('14-', version: 2));
      await resume;
      expect(c.interestPanel, InterestPanel.expired);
    },
  );
  for (final prefix in ['01-', '16-', '25-', '26-']) {
    test('$prefix has no new Interested writes', () async {
      await start(prefix);
      for (final action in InterestAction.values) {
        await c.actOnInterest(action);
      }
      expect(repo.interests, isEmpty);
    });
  }
  for (final viewer in [
    const ConnectViewer('person-b', personal: true),
    const ConnectViewer('person-a', personal: false),
  ]) {
    test('suppresses Interested for ${viewer.id}/${viewer.personal}', () async {
      repo.viewer = viewer;
      await start();
      await c.actOnInterest(InterestAction.send);
      expect(repo.interests, isEmpty);
      expect(c.hidden, true);
    });
  }
  test('blocked profile and malformed results fail closed', () async {
    await start();
    repo.interestNext = const SocialRelationshipRead.invalid();
    await c.actOnInterest(InterestAction.send);
    expect(c.canAct, false);
    expect(c.canRetry, true);
    repo.interestFailure = ApiException(
      statusCode: 403,
      data: {'errorCode': 'PROFILE_UNAVAILABLE'},
    );
    await c.retry();
    expect(c.hidden, true);
    expect(c.chatId, isNull);
    expect(c.canRetry, false);
  });

  test(
    'late same-revision visit snapshot cannot restore a completed visit',
    () async {
      await start('07-');
      final ended = connectPayload('13-', version: 2);
      c.observe(
        SocialRelationshipRead.fromPayload(
          ended,
          surface: RelationshipSurface.profile,
        ),
      );
      final earlier = connectPayload('07-', version: 2);
      earlier['evaluated_at'] = DateTime.parse(
        ended['evaluated_at'] as String,
      ).subtract(const Duration(seconds: 1)).toIso8601String();
      c.observe(
        SocialRelationshipRead.fromPayload(
          earlier,
          surface: RelationshipSurface.profile,
        ),
      );
      expect(c.interestPanel, InterestPanel.expired);
      expect(c.chatId, isNull);
      await c.actOnInterest(InterestAction.undo);
      expect(repo.interests, isEmpty);
    },
  );
}
