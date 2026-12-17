import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:kmstry_frontend/features/people/data/connect_repository.dart';
import 'package:kmstry_frontend/features/people/data/interest_command.dart';
import 'package:kmstry_frontend/features/people/presentation/connect_profile_controller.dart';
import 'package:kmstry_frontend/features/people/presentation/profile_relationship_state.dart';
import '../../support/connect_fixtures.dart';
import '../../support/interest_fixtures.dart';

void main() {
  test(
    'checkout invalidation during acceptance never exposes Message before revalidation',
    () async {
      final repo = FakeInterestRepository()
        ..interestPending = Completer()
        ..reading = Completer();
      final c = ConnectProfileController(
        target: 'person-b',
        repository: repo,
        initial: connectRead('06-', version: 1),
      );
      addTearDown(c.dispose);
      await c.initialize();
      final observed = <({bool enabled, String? chat})>[];
      c.addListener(() {
        if (!c.busy) observed.add((enabled: c.canAct, chat: c.chatId));
      });
      final accept = c.actOnInterest(InterestAction.accept);
      await c
          .invalidate(); // The peer checked out while the response was in flight.
      repo.interestPending!.complete(connectRead('09-', version: 2));
      await accept;
      await Future<void>.delayed(Duration.zero);
      expect(c.canAct, isFalse);
      expect(c.chatId, isNull);
      expect(
        observed.every((state) => !state.enabled && state.chat == null),
        isTrue,
      );
      repo.reading!.complete(connectRead('13-', version: 3));
      await Future<void>.delayed(Duration.zero);
      expect(c.interestPanel, InterestPanel.expired);
      expect(c.chatId, isNull);
      expect(
        c.canAct,
        isTrue,
      ); // Independent durable Connect controls remain usable.
    },
  );

  test(
    'late profile snapshot cannot unlock buttons during foreground revalidation',
    () async {
      final repo = FakeInterestRepository()..reading = Completer();
      final c = ConnectProfileController(
        target: 'person-b',
        repository: repo,
        initial: connectRead('06-', version: 1),
      );
      addTearDown(c.dispose);
      await c.initialize();
      c.suspend();
      final resumed = c.resume();
      await Future<void>.delayed(Duration.zero);
      c.observe(
        connectRead('06-', version: 2),
      ); // A separate profile fetch returns first.
      expect(c.canAct, isFalse);
      await c.actOnInterest(InterestAction.accept);
      expect(repo.interests, isEmpty);
      repo.reading!.complete(connectRead('14-', version: 3));
      await resumed;
      expect(c.interestPanel, InterestPanel.expired);
      expect(c.canAct, isTrue);
    },
  );

  test(
    'queued invalidation during Connect acceptance keeps durable Message gated until read',
    () async {
      final repo = FakeInterestRepository()
        ..pending = Completer()
        ..reading = Completer();
      final c = ConnectProfileController(
        target: 'person-b',
        repository: repo,
        initial: connectRead('04-', version: 1),
      );
      addTearDown(c.dispose);
      await c.initialize();
      final accept = c.act(ConnectAction.accept);
      await c.invalidate();
      repo.pending!.complete(connectRead('16-', version: 2));
      await accept;
      await Future<void>.delayed(Duration.zero);
      expect(c.chatId, isNull);
      expect(c.canAct, isFalse);
      repo.reading!.complete(connectRead('22-', version: 3));
      await Future<void>.delayed(Duration.zero);
      expect(c.state.connectionControl, ConnectionControl.connect);
      expect(c.chatId, isNull);
    },
  );
}
