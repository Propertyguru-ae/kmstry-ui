import 'dart:async';
import 'package:kmstry_frontend/features/people/data/interest_command.dart';
import 'package:kmstry_frontend/features/people/data/social_relationship.dart';
import 'connect_fixtures.dart';

class FakeInterestRepository extends FakeConnectRepository {
  final interests = <InterestCommand>[];
  SocialRelationshipRead interestNext = connectRead('05-', version: 2);
  Completer<SocialRelationshipRead>? interestPending;
  Object? interestFailure;
  @override
  Future<SocialRelationshipRead> executeInterest(
    String target,
    InterestCommand command,
  ) async {
    interests.add(command);
    if (interestFailure != null) throw interestFailure!;
    return interestPending == null
        ? interestNext
        : await interestPending!.future;
  }
}
