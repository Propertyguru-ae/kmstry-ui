import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:kmstry_frontend/core/network/api_exception.dart';
import 'package:kmstry_frontend/features/people/data/connect_repository.dart';
import 'package:kmstry_frontend/features/people/data/social_relationship.dart';
import 'package:kmstry_frontend/features/people/presentation/connect_profile_controller.dart';
import 'package:kmstry_frontend/features/people/presentation/profile_relationship_state.dart';
import '../../support/connect_fixtures.dart';

void main() {
  late FakeConnectRepository repo;
  late ConnectProfileController controller;
  Future<void> start([String fixture = '01-', int version = 1]) async {
    controller = ConnectProfileController(
      target: 'person-b',
      repository: repo,
      initial: connectRead(fixture, version: version),
    );
    addTearDown(controller.dispose);
    await controller.initialize();
  }

  setUp(() {
    repo = FakeConnectRepository();
  });

  test(
    'send waits for confirmation, deduplicates taps, then shows Requested',
    () async {
      await start();
      repo.pending = Completer();
      final sending = controller.act(ConnectAction.send);
      await controller.act(ConnectAction.send);
      expect(repo.commands, hasLength(1));
      expect(controller.state.connectionControl, ConnectionControl.connect);
      expect(controller.canAct, false);
      expect(repo.commands.single.pairVersion, 1);
      repo.pending!.complete(connectRead('03-', version: 2));
      await sending;
      expect(controller.state.connectionControl, ConnectionControl.requested);
      expect(controller.canAct, true);
      expect(
        repo.reads,
        0,
        reason: 'Mutation response must update without another round trip',
      );
    },
  );
  test(
    'committed accept echo does not block Message or re-read the pair',
    () async {
      await start('04-');
      repo.pending = Completer();
      final pending = controller.act(ConnectAction.accept);
      await controller.invalidateVersion(2);
      expect(controller.chatId, isNull);
      repo.pending!.complete(connectRead('16-', version: 2));
      await pending;
      await controller.invalidateVersion(2);
      expect(controller.chatId, 'chat-1');
      expect(repo.reads, 0);
    },
  );

  test(
    'a fresh authoritative connection resolves a lost acceptance without a replay',
    () async {
      await start('04-');
      repo.failure = TimeoutException('lost response');
      await controller.act(ConnectAction.accept);
      expect(controller.canRetry, true);
      repo.current = connectRead('16-', version: 2);
      await controller.invalidateVersion(2);
      expect(controller.canRetry, false);
      expect(controller.message, isNull);
      expect(controller.chatId, 'chat-1');
      expect(repo.commands, hasLength(1));
    },
  );

  test(
    'newer removal during acceptance wins over the older response',
    () async {
      await start('04-');
      repo.pending = Completer();
      final pending = controller.act(ConnectAction.accept);
      await controller.invalidateVersion(3);
      repo.current = connectRead('01-', version: 3);
      repo.pending!.complete(connectRead('16-', version: 2));
      await pending;
      await Future<void>.delayed(Duration.zero);
      expect(controller.chatId, isNull);
      expect(controller.pairVersion, 3);
      expect(repo.reads, 1);
    },
  );

  test(
    'timeout retry retains exact operation, revision, request and action',
    () async {
      await start('04-');
      repo.failure = TimeoutException('lost response');
      await controller.act(ConnectAction.accept);
      final first = repo.commands.single;
      expect(controller.canRetry, true);
      expect(
        controller.state.connectionControl,
        ConnectionControl.acceptDecline,
      );
      await controller.act(ConnectAction.decline);
      expect(repo.commands, hasLength(1));
      repo.failure = null;
      repo.next = connectRead('16-', version: 2);
      await controller.retry();
      expect(identical(repo.commands.last, first), true);
      expect(controller.canRetry, false);
      expect(controller.chatId, 'chat-1');
      expect(controller.state.connectionControl, ConnectionControl.connected);
    },
  );
  for (final action in [ConnectAction.decline, ConnectAction.cancel]) {
    test(
      '$action preserves temporary Message and uses exact request ID',
      () async {
        await start(action == ConnectAction.cancel ? '10-' : '11-');
        final request = controller.requestId;
        repo.next = connectRead('12-', version: 2);
        await controller.act(action);
        expect(repo.commands.single.requestId, request);
        expect(controller.state.connectionControl, ConnectionControl.connect);
        expect(controller.chatId, 'chat-1');
        expect(controller.state.homeStoriesEligible, false);
      },
    );
  }
  test(
    'accept promotes temporary chat without changing conversation ID',
    () async {
      await start('11-');
      final chat = controller.chatId;
      repo.next = connectRead('16-', version: 2);
      await controller.act(ConnectAction.accept);
      expect(controller.chatId, chat);
      expect(controller.state.homeStoriesEligible, true);
    },
  );
  test(
    '409 replaces controls with latest state and never retries another action',
    () async {
      await start('04-');
      repo.failure = ApiException(
        statusCode: 409,
        data: {
          'errorCode': 'RELATIONSHIP_CHANGED',
          'social_relationship': connectPayload('16-', version: 3),
        },
      );
      await controller.act(ConnectAction.accept);
      expect(controller.state.connectionControl, ConnectionControl.connected);
      expect(controller.chatId, 'chat-1');
      expect(controller.canRetry, false);
      expect(repo.commands, hasLength(1));
    },
  );
  test(
    'wrong/closed request disables actions until explicit refresh',
    () async {
      await start('04-');
      repo.failure = ApiException(
        statusCode: 404,
        data: {'errorCode': 'REQUEST_UNAVAILABLE'},
      );
      await controller.act(ConnectAction.accept);
      expect(controller.hidden, false);
      expect(controller.canAct, false);
      expect(controller.message, contains('no longer available'));
      repo.current = connectRead('01-', version: 2);
      await controller.refresh();
      expect(controller.state.connectionControl, ConnectionControl.connect);
      expect(controller.canAct, true);
    },
  );
  test(
    'refresh finishing after send cannot restore older Connect controls',
    () async {
      await start();
      repo.reading = Completer();
      final refreshing = controller.refresh();
      await Future<void>.delayed(Duration.zero);
      await controller.act(ConnectAction.send);
      repo.reading!.complete(connectRead('01-'));
      await refreshing;
      controller.observe(connectRead('01-', version: 1));
      expect(controller.state.connectionControl, ConnectionControl.requested);
    },
  );
  test('cancel dialog cannot cancel a replacement request', () async {
    await start('03-');
    final oldId = controller.requestId;
    final replacement = connectPayload('03-', version: 3);
    replacement['connection']['request_id'] = 'different-request';
    controller.observe(
      SocialRelationshipRead.fromPayload(
        replacement,
        surface: RelationshipSurface.profile,
      ),
    );
    await controller.act(
      ConnectAction.cancel,
      expectedVersion: 1,
      expectedRequestId: oldId,
    );
    expect(repo.commands, isEmpty);
    expect(controller.message, contains('changed'));
  });
  test(
    'invalid/missing/legacy response never falls back to active legacy buttons',
    () async {
      await start('03-');
      for (final read in [
        const SocialRelationshipRead.invalid(),
        const SocialRelationshipRead.missing(),
        connectRead('25-'),
      ]) {
        controller.observe(read);
        expect(controller.state.connectionControl, ConnectionControl.requested);
        expect(controller.canAct, false);
      }
    },
  );
  for (final code in ['PROFILE_UNAVAILABLE', 'PERSONAL_CONTEXT_REQUIRED']) {
    test('$code removes all personal controls', () async {
      await start();
      repo.failure = ApiException(statusCode: 403, data: {'errorCode': code});
      await controller.act(ConnectAction.send);
      expect(controller.hidden, true);
      expect(controller.chatId, isNull);
    });
  }
  test('self and venue viewers cannot send Connect', () async {
    for (final viewer in [
      const ConnectViewer('person-b', personal: true),
      const ConnectViewer('person-a', personal: false),
    ]) {
      repo.viewer = viewer;
      await start();
      await controller.act(ConnectAction.send);
      expect(controller.hidden, true);
    }
    expect(repo.commands, isEmpty);
  });
  test(
    'session/context switch ignores late completion and disables old actions',
    () async {
      await start();
      repo.pending = Completer();
      final pending = controller.act(ConnectAction.send);
      repo.scopeValue++;
      repo.pending!.complete(connectRead('16-', version: 2));
      await pending;
      expect(controller.hidden, true);
      expect(controller.chatId, isNull);
      await controller.act(ConnectAction.send);
      expect(repo.commands, hasLength(1));
    },
  );
  test('checkout refresh keeps pending Connect but removes Message', () async {
    await start('10-');
    repo.current = connectRead('13-', version: 2);
    await controller.refresh();
    expect(controller.state.connectionControl, ConnectionControl.requested);
    expect(controller.chatId, isNull);
  });
  test('legacy pending IDs are never submitted to new endpoints', () async {
    final raw = connectPayload('04-');
    raw['connection']['source'] = 'legacy_interest';
    await start();
    raw['pair_version'] = 2;
    controller.observe(
      SocialRelationshipRead.fromPayload(
        raw,
        surface: RelationshipSurface.profile,
      ),
    );
    await controller.act(ConnectAction.accept);
    expect(repo.commands, isEmpty);
    expect(controller.canAct, false);
  });
  test(
    'read failure preserves labels but disables mutation until refresh',
    () async {
      await start('03-');
      repo.readFailure = TimeoutException('offline');
      expect(await controller.refresh(), false);
      expect(controller.state.connectionControl, ConnectionControl.requested);
      expect(controller.canAct, false);
      repo.readFailure = null;
      repo.current = connectRead('03-');
      expect(await controller.refresh(), true);
      expect(controller.canAct, true);
    },
  );
}
