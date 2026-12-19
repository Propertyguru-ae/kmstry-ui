import 'dart:async';
import 'package:kmstry_frontend/features/people/data/connect_repository.dart';
import 'package:kmstry_frontend/features/people/data/social_relationship.dart';
import 'connect_fixtures.dart';

const legacyRequestId = 'abcdef12-1234-4567-8123-123456789abc';
final legacyVersion = 'a' * 64;
final legacyNotice = (
  id: '12345678-1234-4567-8123-123456789abc',
  version: DateTime.parse('2026-11-23T09:00:00Z'),
);

Map<String, dynamic> legacyPayload(
  String state, {
  int seconds = 0,
  String? receipt,
  Duration? expiresIn,
  bool omitReceipt = false,
}) {
  final json = connectPayload(switch (state) {
    'incoming_pending' => '26-',
    'outgoing_pending' => '27-',
    'connected' => '28-',
    _ => '25-',
  });
  final at = DateTime.utc(2026, 11, 24, 10).add(Duration(seconds: seconds));
  json['evaluated_at'] = at.toIso8601String();
  json['pair_version'] = 3; // Legacy actions do not advance the pair revision.
  final connection = json['connection'] as Map;
  if (state.endsWith('_pending')) {
    connection['request_id'] = legacyRequestId;
    if (!omitReceipt) {
      connection['legacy_request_version'] = receipt ?? legacyVersion;
    }
    connection['request_expires_at'] = expiresIn == null
        ? null
        : at.add(expiresIn).toIso8601String();
  }
  return json;
}

SocialRelationshipRead parseLegacy(Map<String, dynamic> payload) =>
    SocialRelationshipRead.fromPayload(
      payload,
      surface: RelationshipSurface.profile,
      targetUserId: 'person-b',
    );
SocialRelationshipRead legacyRead(
  String state, {
  int seconds = 0,
  String? receipt,
  Duration? expiresIn,
  bool omitReceipt = false,
}) => parseLegacy(
  legacyPayload(
    state,
    seconds: seconds,
    receipt: receipt,
    expiresIn: expiresIn,
    omitReceipt: omitReceipt,
  ),
);

class FakeLegacyConnectRepository extends FakeConnectRepository {
  FakeLegacyConnectRepository() {
    current = legacyRead('none', seconds: 1);
  }
  final legacyCommands = <LegacyConnectionCommand>[];
  Completer<void>? legacyPending;
  @override
  Future<void> executeLegacy(
    String target,
    LegacyConnectionCommand command,
  ) async {
    legacyCommands.add(command);
    if (failure != null) throw failure!;
    if (legacyPending != null) await legacyPending!.future;
  }
}
