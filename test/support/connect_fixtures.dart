import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:kmstry_frontend/features/people/data/connect_repository.dart';
import 'package:kmstry_frontend/features/people/data/social_relationship.dart';

Map<String, dynamic> connectPayload(String prefix, {int? version}) {
  final fixtures =
      jsonDecode(
            File(
              'test/fixtures/social_connections/B01-relationship-examples.json',
            ).readAsStringSync(),
          )
          as Map;
  final response = Map<String, dynamic>.from(
    (fixtures['cases'] as List).firstWhere(
          (entry) => (entry['id'] as String).startsWith(prefix),
        )['response']
        as Map,
  );
  if (version != null) response['pair_version'] = version;
  return response;
}

SocialRelationshipRead connectRead(String prefix, {int? version}) =>
    SocialRelationshipRead.fromPayload(
      connectPayload(prefix, version: version),
      surface: RelationshipSurface.profile,
      targetUserId: 'person-b',
    );

class FakeConnectRepository extends ConnectRepository {
  int scopeValue = 1;
  @override
  Object get scope => scopeValue;
  ConnectViewer viewer = const ConnectViewer('person-a', personal: true);
  Completer<ConnectViewer>? viewerPending;
  @override
  Future<ConnectViewer> readViewer() async =>
      viewerPending == null ? viewer : await viewerPending!.future;
  SocialRelationshipRead next = connectRead('03-', version: 2);
  SocialRelationshipRead current = connectRead('01-', version: 1);
  Object? failure;
  Object? readFailure;
  Completer<SocialRelationshipRead>? pending;
  Completer<SocialRelationshipRead>? reading;
  int reads = 0;
  final commands = <ConnectCommand>[];
  @override
  Future<SocialRelationshipRead> execute(
    String target,
    ConnectCommand command,
  ) async {
    commands.add(command);
    if (failure != null) throw failure!;
    return pending == null ? next : await pending!.future;
  }

  @override
  Future<SocialRelationshipRead> read(String target) async {
    reads++;
    if (readFailure != null) throw readFailure!;
    return reading == null ? current : await reading!.future;
  }
}
