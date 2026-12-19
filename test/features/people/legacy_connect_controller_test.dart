import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:kmstry_frontend/core/network/api_exception.dart';
import 'package:kmstry_frontend/features/people/data/connect_repository.dart';
import 'package:kmstry_frontend/features/people/data/interest_command.dart';
import 'package:kmstry_frontend/features/people/presentation/connect_profile_controller.dart';
import 'package:kmstry_frontend/features/people/presentation/profile_relationship_state.dart';
import '../../support/connect_fixtures.dart';
import '../../support/legacy_connect_fixtures.dart';

void main() {
  late FakeLegacyConnectRepository repo;
  late ConnectProfileController c;
  Future<void> start(
    String state, {
    bool notice = false,
    bool missing = false,
    Duration? expiresIn,
  }) async {
    c = ConnectProfileController(
      target: 'person-b',
      repository: repo,
      initial: legacyRead(state, omitReceipt: missing, expiresIn: expiresIn),
      legacyNotice: notice ? legacyNotice : null,
    );
    addTearDown(c.dispose);
    await c.initialize();
  }

  setUp(() {
    repo = FakeLegacyConnectRepository();
  });

  test(
    'legacy accept waits for authoritative permanent connection and preserves IDs',
    () async {
      await start('incoming_pending', notice: true);
      repo.current = legacyRead('connected', seconds: 1);
      repo.legacyPending = Completer();
      final accepting = c.act(ConnectAction.accept);
      await c.act(ConnectAction.accept);
      expect(repo.legacyCommands, hasLength(1));
      expect(c.chatId, isNull);
      expect(c.canAct, isFalse);
      repo.legacyPending!.complete();
      await accepting;
      expect(c.state.connectionControl, ConnectionControl.connected);
      expect(c.chatId, repo.current.value!.chatId);
      expect(c.friendshipId, repo.current.value!.friendshipId);
      expect(c.state.homeStoriesEligible, isTrue);
      expect(c.interestPanel, InterestPanel.hidden);
      expect(c.noticeUnavailable, isFalse);
      final command = repo.legacyCommands.single;
      expect(command.requestId, legacyRequestId);
      expect(command.requestVersion, legacyVersion);
      expect(command.notice, legacyNotice);
      expect(repo.commands, isEmpty);
    },
  );

  for (final action in [ConnectAction.decline, ConnectAction.cancel]) {
    test(
      '$action consumes only the original request through legacy adapter',
      () async {
        await start(
          action == ConnectAction.cancel
              ? 'outgoing_pending'
              : 'incoming_pending',
        );
        await c.act(action);
        expect(repo.legacyCommands.single.action, action);
        expect(repo.legacyCommands.single.requestVersion, legacyVersion);
        expect(c.state.connectionControl, ConnectionControl.connect);
        expect(c.chatId, isNull);
        expect(c.state.homeStoriesEligible, isFalse);
        expect(repo.commands, isEmpty);
      },
    );
  }
  test(
    'legacy neutral send retains old route; no visit actions can be sent',
    () async {
      await start('none');
      repo.current = legacyRead('outgoing_pending', seconds: 1);
      await c.actOnInterest(InterestAction.send);
      await c.act(ConnectAction.send);
      expect(repo.legacyCommands, hasLength(1));
      expect(repo.legacyCommands.single.requestId, isNull);
      expect(c.state.connectionControl, ConnectionControl.requested);
      expect(repo.commands, isEmpty);
    },
  );
  test(
    'quota rejection keeps Requested and its original receipt without flash',
    () async {
      await start('outgoing_pending');
      final controls = <ConnectionControl>[];
      c.addListener(() => controls.add(c.state.connectionControl));
      repo.failure = ApiException(
        statusCode: 403,
        data: {'error': 'REWIND_LIMIT_REACHED'},
      );
      await c.act(ConnectAction.cancel);
      expect(
        controls.every((control) => control == ConnectionControl.requested),
        isTrue,
      );
      expect(c.requestId, legacyRequestId);
      expect(c.legacyRequestVersion, legacyVersion);
      expect(c.undoLimitReached, isTrue);
      expect(c.canRetry, isFalse);
      expect(
        c.message,
        "You've used all 3 daily undos included with your account. Try again tomorrow.",
      );
    },
  );
  test(
    'same request ID with changed receipt cannot be cancelled from old dialog',
    () async {
      await start('outgoing_pending');
      final version = c.pairVersion;
      c.observe(legacyRead('outgoing_pending', seconds: 1, receipt: 'b' * 64));
      await c.act(
        ConnectAction.cancel,
        expectedVersion: version,
        expectedRequestId: legacyRequestId,
        expectedLegacyVersion: legacyVersion,
      );
      expect(repo.legacyCommands, isEmpty);
      expect(c.message, contains('changed'));
    },
  );
  for (final afterCommit in [false, true]) {
    test(
      'uncertain legacy result retries READ only, afterCommit=$afterCommit',
      () async {
        await start('incoming_pending');
        if (afterCommit) {
          repo.readFailure = TimeoutException('read lost');
        } else {
          repo.failure = TimeoutException('write response lost');
        }
        await c.act(ConnectAction.accept);
        expect(c.canRetry, isTrue);
        expect(c.canAct, isFalse);
        await c.act(ConnectAction.decline);
        repo.failure = null;
        repo.readFailure = null;
        repo.current = legacyRead(
          'incoming_pending',
          seconds: 2,
          receipt: 'c' * 64,
        );
        await c.retry();
        expect(repo.legacyCommands, hasLength(1));
        expect(c.legacyRequestVersion, 'c' * 64);
        expect(c.canRetry, isFalse);
        expect(c.canAct, isTrue);
        expect(c.chatId, isNull);
      },
    );
  }
  for (final code in [
    'INTEREST_UNAVAILABLE',
    'LEGACY_REQUEST_RECEIPT_REQUIRED',
    'SOCIAL_UPDATE_REQUIRED',
  ]) {
    test(
      '$code disables stale controls until fresh read, never falls back',
      () async {
        await start('incoming_pending');
        repo.failure = ApiException(
          statusCode: code == 'SOCIAL_UPDATE_REQUIRED' ? 426 : 409,
          data: {'errorCode': code},
        );
        await c.act(ConnectAction.accept);
        expect(c.canAct, isFalse);
        expect(c.canRetry, isFalse);
        expect(c.state.connectionControl, ConnectionControl.acceptDecline);
        await c.act(ConnectAction.accept);
        expect(repo.legacyCommands, hasLength(1));
        repo.current = connectRead('01-', version: 20);
        await c.refresh();
        expect(c.legacyMode, isFalse);
        expect(c.canAct, isTrue);
        expect(repo.commands, isEmpty);
      },
    );
  }
  test(
    'rejected old notification stays invalid even when another incoming request exists',
    () async {
      await start('incoming_pending', notice: true);
      repo.failure = ApiException(
        statusCode: 409,
        data: {'errorCode': 'INTEREST_UNAVAILABLE'},
      );
      await c.act(ConnectAction.accept);
      repo.current = legacyRead(
        'incoming_pending',
        seconds: 3,
        receipt: 'd' * 64,
      );
      await c.refresh();
      expect(c.noticeUnavailable, isTrue);
      expect(c.canAct, isFalse);
      await c.act(ConnectAction.accept);
      expect(repo.legacyCommands, hasLength(1));
    },
  );
  test(
    'old notification cannot accept a newly activated Connect request',
    () async {
      await start('incoming_pending', notice: true);
      c.observe(connectRead('04-', version: 30));
      expect(c.noticeUnavailable, isTrue);
      await c.act(ConnectAction.accept);
      expect(repo.commands, isEmpty);
      expect(repo.legacyCommands, isEmpty);
    },
  );
  test(
    'legacy-to-connect can advance; subsequent legacy data cannot downgrade it',
    () async {
      await start('incoming_pending');
      repo.current = connectRead('29-', version: 20);
      await c.act(ConnectAction.accept);
      expect(c.legacyMode, isFalse);
      final chat = c.chatId;
      expect(c.observe(legacyRead('none', seconds: 100)), isFalse);
      expect(c.state.connectionControl, ConnectionControl.connected);
      expect(chat, isNotNull);
      expect(c.canAct, isFalse);
    },
  );
  test(
    'older server missing guard shows request but cannot mutate it',
    () async {
      await start('incoming_pending', missing: true);
      expect(c.state.connectionControl, ConnectionControl.acceptDecline);
      expect(c.canAct, isFalse);
      await c.act(ConnectAction.accept);
      expect(repo.legacyCommands, isEmpty);
      repo.current = legacyRead(
        'incoming_pending',
        omitReceipt: true,
        seconds: 1,
      );
      await c.refresh();
      expect(c.canAct, isFalse);
      expect(c.message, contains('Refresh this profile'));
    },
  );
  testWidgets(
    'original server expiry disables pending controls even when refresh fails',
    (tester) async {
      await start('incoming_pending', expiresIn: const Duration(seconds: 2));
      repo.readFailure = TimeoutException('offline');
      await tester.pump(const Duration(seconds: 3));
      expect(c.canAct, isFalse);
      await c.act(ConnectAction.accept);
      expect(repo.legacyCommands, isEmpty);
      expect(c.chatId, isNull);
    },
  );
  for (final viewer in [
    const ConnectViewer('venue', personal: false),
    const ConnectViewer('person-b', personal: true),
  ]) {
    test(
      'self or venue context cannot respond to legacy request: ${viewer.id}',
      () async {
        repo.viewer = viewer;
        await start('incoming_pending');
        await c.act(ConnectAction.accept);
        expect(c.hidden, isTrue);
        expect(repo.legacyCommands, isEmpty);
      },
    );
  }
  test(
    'session switch discards in-flight legacy response and avoids follow-up read',
    () async {
      await start('incoming_pending');
      repo.legacyPending = Completer();
      final work = c.act(ConnectAction.accept);
      repo.scopeValue++;
      repo.legacyPending!.complete();
      await work;
      expect(c.hidden, isTrue);
      expect(repo.reads, 0);
    },
  );
  test('401 after successful legacy write hides controls', () async {
    await start('incoming_pending');
    repo.readFailure = ApiException(statusCode: 401, data: {});
    await c.act(ConnectAction.accept);
    expect(c.hidden, isTrue);
    expect(c.canRetry, isFalse);
  });
  test(
    'server-only legacy friendship removal is not sent to Connect',
    () async {
      await start('connected');
      await c.act(ConnectAction.remove);
      expect(repo.legacyCommands, isEmpty);
      expect(repo.commands, isEmpty);
    },
  );
}
