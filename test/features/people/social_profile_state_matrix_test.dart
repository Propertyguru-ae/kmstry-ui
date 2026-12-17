import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kmstry_frontend/core/theme/app_theme.dart';
import 'package:kmstry_frontend/features/people/presentation/connect_profile_actions.dart';
import 'package:kmstry_frontend/features/people/presentation/connect_profile_controller.dart';
import 'package:kmstry_frontend/features/people/presentation/visit_interest_panel.dart';
import '../../support/connect_fixtures.dart';
import '../../support/interest_fixtures.dart';
import '../../support/legacy_connect_fixtures.dart';

class _ActionsPage extends StatefulWidget {
  const _ActionsPage(this.controller);
  final ConnectProfileController controller;

  @override
  State<_ActionsPage> createState() => _ActionsPageState();
}

class _ActionsPageState extends State<_ActionsPage> {
  @override
  void dispose() {
    widget.controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Column(
        children: [
          Expanded(
            child: SingleChildScrollView(
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: ConnectProfileActions(
                      controller: widget.controller,
                      onMessage: () {},
                      onLegacyRemove: () {},
                    ),
                  ),
                  const Text('Profile biography'),
                ],
              ),
            ),
          ),
          VisitInterestPanel(
            controller: widget.controller,
            initiallyExpanded: true,
          ),
        ],
      ),
    ),
  );
}

// Product-visible actions for the approved B01 scenarios. Read-only history
// must never become a Message action; temporary chats must not become friends.
const expectedActions = {
  '01-': 'Connect',
  '02-': 'Connect,Interested,Pass',
  '03-': 'Requested',
  '04-': 'Accept,Decline',
  '05-': 'Connect,Undo',
  '06-': 'Connect,Interested,Pass',
  '07-': 'Requested,Undo',
  '08-': 'Accept,Decline,Interested,Pass',
  '09-': 'Connect,Message',
  '10-': 'Requested,Message',
  '11-': 'Accept,Decline,Message',
  '12-': 'Connect,Message',
  '13-': 'Requested',
  '14-': 'Accept,Decline',
  '15-': 'Requested',
  '16-': 'Connected,Message',
  '17-': 'Connected,Message',
  '18-': 'Connected,Message',
  '19-': 'Connect,Undo',
  '20-': 'Connect,Interested,Pass',
  '21-': 'Requested,Interested,Pass',
  '22-': 'Connect',
  '23-': 'Connect,Interested,Pass',
  '24-': 'Connect,Message',
  '25-': 'Connect',
  '26-': 'Accept,Decline',
  '27-': 'Requested',
  '28-': 'Connected,Message',
  '29-': 'Connected,Message',
  '30-': 'Requested',
};

void main() {
  for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
    for (final dark in [false, true]) {
      for (final entry in expectedActions.entries) {
        testWidgets('${entry.key} profile actions $platform dark=$dark', (
          tester,
        ) async {
          tester.view.physicalSize = const Size(320, 568);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          final c = ConnectProfileController(
            target: 'person-b',
            repository: FakeInterestRepository(),
            initial: switch (entry.key) {
              '26-' => legacyRead('incoming_pending'),
              '27-' => legacyRead('outgoing_pending'),
              _ => connectRead(entry.key),
            },
          );
          await c.initialize();
          await tester.pumpWidget(
            MaterialApp(
              theme: (dark ? AppTheme.darkTheme : AppTheme.lightTheme).copyWith(
                platform: platform,
              ),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: TextScaler.linear(1.8)),
                child: child!,
              ),
              home: _ActionsPage(c),
            ),
          );
          await tester.pumpAndSettle();
          final expected = entry.value.split(',').toSet();
          for (final label in [
            'Connect',
            'Requested',
            'Accept',
            'Decline',
            'Connected',
            'Message',
            'Interested',
            'Pass',
            'Undo',
          ]) {
            expect(
              find.text(label),
              expected.contains(label) ? findsOneWidget : findsNothing,
              reason: entry.key,
            );
            if (expected.contains(label)) {
              final button = tester.widget<ButtonStyleButton>(
                find
                    .ancestor(
                      of: find.text(label),
                      matching: find.byWidgetPredicate(
                        (w) => w is ButtonStyleButton,
                      ),
                    )
                    .first,
              );
              expect(
                button.onPressed,
                isNotNull,
                reason: '${entry.key} $label should be available',
              );
            }
          }
          expect(find.text('Profile biography'), findsOneWidget);
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox());
        });
      }
    }
  }
}
