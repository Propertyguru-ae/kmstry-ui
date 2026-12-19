import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kmstry_frontend/features/people/presentation/connect_profile_actions.dart';
import 'package:kmstry_frontend/features/people/presentation/connect_profile_controller.dart';
import '../../support/connect_fixtures.dart';

void main() {
  for (final fixture in ['03-', '16-']) {
    testWidgets('$fixture rapid header taps open one confirmation only', (
      tester,
    ) async {
      final repo = FakeConnectRepository()..current = connectRead(fixture);
      final c = ConnectProfileController(
        target: 'person-b',
        repository: repo,
        initial: connectRead(fixture),
      );
      addTearDown(c.dispose);
      await c.initialize();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ConnectProfileActions(controller: c, onMessage: () {}),
          ),
        ),
      );
      final label = fixture == '03-' ? 'Requested' : 'Connected';
      await tester.tap(find.text(label));
      // The modal barrier must absorb a second physical tap before a frame.
      await tester.tap(find.text(label), warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(find.byType(Dialog, skipOffstage: false), findsOneWidget);
      expect(repo.commands, isEmpty);
      await tester.tap(find.text(fixture == '03-' ? 'Keep request' : 'Cancel'));
      await tester.pumpAndSettle();
      expect(find.byType(Dialog, skipOffstage: false), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });
  }
}
