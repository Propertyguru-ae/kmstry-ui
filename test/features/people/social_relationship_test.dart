import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kmstry_frontend/features/people/data/social_relationship.dart';
import 'package:kmstry_frontend/features/people/presentation/profile_relationship_state.dart';
import 'package:kmstry_frontend/features/people/data/username_search_item_model.dart';
import 'package:kmstry_frontend/features/people/data/match_item_model.dart';
import 'package:kmstry_frontend/features/checkin/data/checkin_profile_model.dart';
import 'package:kmstry_frontend/features/chat/data/chat_detail_model.dart';
import 'package:kmstry_frontend/features/chat/data/chat_list_item_model.dart';

final _fixtures =
    jsonDecode(
          File(
            'test/fixtures/social_connections/B01-relationship-examples.json',
          ).readAsStringSync(),
        )
        as Map<String, dynamic>;
final _now = DateTime.utc(2026, 11, 23, 10);
Map<String, dynamic> _case(String prefix) =>
    jsonDecode(
          jsonEncode(
            (_fixtures['cases'] as List).firstWhere(
              (e) => (e['id'] as String).startsWith(prefix),
            )['response'],
          ),
        )
        as Map<String, dynamic>;
SocialRelationshipRead _read(Map<String, dynamic> json) =>
    SocialRelationshipRead.fromPayload(
      json,
      surface: RelationshipSurface.profile,
      targetUserId: 'person-b',
    );
ProfileRelationshipState _ui(SocialRelationshipRead read, [DateTime? now]) =>
    ProfileRelationshipState.fromRead(read, serverTime: now ?? _now);

void main() {
  group('B01 complete fixtures', () {
    for (final entry in _fixtures['cases'] as List) {
      test(entry['id'] as String, () {
        final raw = Map<String, dynamic>.from(entry['response'] as Map);
        final read = _read(raw);
        expect(read.encoding, RelationshipEncoding.v1);
        final value = read.value!;
        expect(value.pairVersion, raw['pair_version']);
        expect(value.targetUserId, raw['target_user_id']);
        expect(value.connectionRequestId, raw['connection']['request_id']);
        expect(value.friendshipId, raw['connection']['friendship_id']);
        expect(value.interestRequestId, raw['interest']['request_id']);
        expect(value.chatId, raw['chat']['id']);
        expect(value.canSend, raw['chat']['can_send']);
        expect(value.homeStoriesEligible, raw['home_stories_eligible']);
        expect(
          value.visit?.viewerCheckinId,
          raw['interest']['visit']?['viewer_checkin_id'],
        );
        expect(
          value.visit?.targetCheckinId,
          raw['interest']['visit']?['target_checkin_id'],
        );
      });
    }
    for (final entry in _fixtures['error_cases'] as List) {
      test(entry['id'] as String, () {
        final result = RelationshipFailureRead.fromResponse(
          entry['status'] as int,
          entry['body'],
          targetUserId: 'person-b',
        );
        expect(result.failure, isNot(RelationshipFailure.unknown));
        if (entry['id'] == '31-stale-pair') {
          expect(result.latest.value!.connection, ConnectionState.connected);
          expect(result.latest.value!.chatId, 'chat-1');
        } else {
          expect(result.latest.value, isNull);
        }
      });
    }
  });

  group('independent profile controls', () {
    test('Connect pending does not hide an active temporary Message', () {
      final state = _ui(_read(_case('10-')));
      expect(state.connectionControl, ConnectionControl.requested);
      expect(state.interestPanel, InterestPanel.temporaryChat);
      expect(state.messageEnabled, isTrue);
      expect(state.homeStoriesEligible, isFalse);
      final recipient = _ui(_read(_case('11-')));
      expect(recipient.connectionControl, ConnectionControl.acceptDecline);
      expect(recipient.messageEnabled, isTrue);
    });
    test('same venue is necessary for choices; not for Connect', () {
      final outside = _ui(_read(_case('01-')));
      expect(outside.connectionControl, ConnectionControl.connect);
      expect(outside.interestPanel, InterestPanel.hidden);
      final inside = _ui(_read(_case('02-')));
      expect(inside.connectionControl, ConnectionControl.connect);
      expect(inside.interestPanel, InterestPanel.choices);
    });
    test('request directions and Pass are distinct', () {
      expect(_ui(_read(_case('05-'))).interestPanel, InterestPanel.outgoing);
      expect(_ui(_read(_case('06-'))).interestPanel, InterestPanel.incoming);
      expect(_ui(_read(_case('19-'))).interestPanel, InterestPanel.passed);
      expect(
        _ui(_read(_case('07-'))).connectionControl,
        ConnectionControl.requested,
      );
      expect(
        _ui(_read(_case('08-'))).connectionControl,
        ConnectionControl.acceptDecline,
      );
    });
    test('either checkout removes sending but keeps independent Connect', () {
      for (final prefix in ['13-', '14-']) {
        final read = _read(_case(prefix));
        expect(read.value!.chatId, 'chat-1');
        expect(read.value!.chatAccess, ChatAccess.readOnly);
        expect(_ui(read).messageEnabled, isFalse);
        expect(_ui(read).interestPanel, InterestPanel.expired);
        expect(
          _ui(read).connectionControl,
          prefix == '13-'
              ? ConnectionControl.requested
              : ConnectionControl.acceptDecline,
        );
      }
    });
    test('exact deadline stops temporary UI before a job/event arrives', () {
      final read = _read(_case('10-'));
      final end = read.value!.chatExpiresAt!;
      expect(
        _ui(read, end.subtract(const Duration(microseconds: 1))).messageEnabled,
        isTrue,
      );
      expect(_ui(read, end).messageEnabled, isFalse);
      expect(_ui(read, end).interestPanel, InterestPanel.expired);
      expect(_ui(read, end).connectionControl, ConnectionControl.requested);
      expect(
        _ui(_read(_case('05-')), end).interestPanel,
        InterestPanel.expired,
      );
    });
    test(
      'promotion preserves chat ID and grants durable story eligibility',
      () {
        final temporary = _read(_case('10-')).value!;
        final durable = _read(_case('16-'));
        expect(durable.value!.chatId, temporary.chatId);
        expect(_ui(durable).connectionControl, ConnectionControl.connected);
        expect(_ui(durable).interestPanel, InterestPanel.hidden);
        expect(_ui(durable).homeStoriesEligible, isTrue);
        expect(_ui(durable, DateTime.utc(2027)).messageEnabled, isTrue);
        expect(_ui(_read(_case('22-'))).messageEnabled, isFalse);
      },
    );
    test('new visit keeps history but needs new mutual consent', () {
      expect(
        _ui(_read(_case('23-')), DateTime.utc(2026, 11, 24, 10)).messageEnabled,
        isFalse,
      );
      final first = _read(_case('10-')).value!;
      final next = _read(_case('24-')).value!;
      expect(next.chatId, first.chatId);
      expect(next.interestRequestId, isNot(first.interestRequestId));
      expect(next.visit!.viewerCheckinId, isNot(first.visit!.viewerCheckinId));
      expect(next.visit!.targetCheckinId, isNot(first.visit!.targetCheckinId));
    });
    test('self and venue context never expose personal actions', () {
      final read = _read(_case('16-'));
      for (final state in [
        ProfileRelationshipState.fromRead(
          read,
          serverTime: _now,
          personalContext: false,
        ),
        ProfileRelationshipState.fromRead(read, serverTime: _now, isSelf: true),
      ]) {
        expect(state.connectionControl, ConnectionControl.hidden);
        expect(state.interestPanel, InterestPanel.hidden);
        expect(state.messageEnabled, isFalse);
      }
    });
  });

  group('unknown data and stale response protection', () {
    test('missing profile state is unresolved, never Connect/Interested', () {
      final read = _read({'id': 'person-b'});
      expect(read.encoding, RelationshipEncoding.missing);
      expect(_ui(read).connectionControl, ConnectionControl.unresolved);
      expect(_ui(read).interestPanel, InterestPanel.hidden);
      expect(_ui(read).messageEnabled, isFalse);
    });
    for (final payload in [
      null,
      [],
      {'schema_version': 2},
      {'schema_version': '1'},
    ]) {
      test(
        'new invalid/unsupported payload $payload cannot fall back to matched',
        () {
          final read = _read({
            'social_relationship': payload,
            'relationship': {
              'status': 'matched',
              'match': {'id': 'm', 'chatId': 'c'},
            },
          });
          expect(read.value, isNull);
          expect(_ui(read).messageEnabled, isFalse);
        },
      );
    }
    final corruptions = <String, void Function(Map<String, dynamic>)>{
      'unknown connection': (j) => j['connection']['state'] = 'future_state',
      'unknown interest': (j) => j['interest']['state'] = 'future_state',
      'unknown access': (j) => j['chat']['access'] = 'future_state',
      'missing boolean': (j) => (j['chat'] as Map).remove('can_send'),
      'string boolean': (j) => j['chat']['can_send'] = 'true',
      'missing visit ID': (j) =>
          (j['interest']['visit'] as Map).remove('target_checkin_id'),
      'same visit IDs': (j) =>
          j['interest']['visit']['target_checkin_id'] = 'visit-a',
      'pending without request': (j) => j['connection']['request_id'] = null,
      'temporary masquerades as permanent': (j) =>
          j['chat']['access'] = 'connection',
      'temporary grants stories': (j) => j['home_stories_eligible'] = true,
      'inconsistent expiry': (j) =>
          j['chat']['expires_at'] = '2026-11-23T12:00:00.000Z',
      'expiry already elapsed at evaluation': (j) =>
          j['evaluated_at'] = '2026-11-23T11:00:00.000Z',
      'invalid calendar date': (j) =>
          j['evaluated_at'] = '2026-11-35T10:00:00.000Z',
      'local datetime': (j) => j['evaluated_at'] = '2026-11-23T10:00:00.000',
      'negative revision': (j) => j['pair_version'] = -1,
      'fractional revision': (j) => j['pair_version'] = 1.5,
      'wrong user': (j) => j['target_user_id'] = 'someone-else',
    };
    for (final entry in corruptions.entries) {
      test('reject ${entry.key} safely', () {
        final json = _case('10-');
        entry.value(json);
        final read = _read(json);
        expect(read.encoding, RelationshipEncoding.invalid);
        expect(_ui(read).messageEnabled, isFalse);
        expect(_ui(read).connectionControl, ConnectionControl.unresolved);
      });
    }
    test('new revision wins; expiry evaluation wins at equal revision', () {
      final previous = _read(_case('10-')).value!;
      final promoted = _read(_case('16-')).value!;
      final expired = _read(_case('15-')).value!;
      expect(promoted.isNewerThan(previous), isTrue);
      expect(previous.isNewerThan(promoted), isFalse);
      expect(expired.isNewerThan(previous), isTrue);
      expect(previous.isNewerThan(expired), isFalse);
      final other = _case('16-')..['target_user_id'] = 'other';
      expect(
        SocialRelationshipRead.fromPayload(
          other,
          surface: RelationshipSurface.profile,
        ).value!.isNewerThan(previous),
        isFalse,
      );
    });
    test('blocked response overrides an otherwise valid relationship', () {
      final read = _read({
        'social_relationship': _case('16-'),
        'is_blocked': true,
      });
      expect(read.encoding, RelationshipEncoding.unavailable);
      expect(_ui(read).connectionControl, ConnectionControl.hidden);
      final error = RelationshipFailureRead.fromResponse(403, {
        'social_relationship': _case('16-'),
      });
      expect(error.latest.value, isNull);
    });
  });

  group('legacy response adapters', () {
    test('old search match keeps IDs and durable semantics', () {
      final read = _read({
        'relationship': {
          'status': 'matched',
          'match': {'id': 'old-match', 'chatId': 'old-chat'},
        },
      });
      expect(read.encoding, RelationshipEncoding.legacy);
      expect(read.value!.friendshipId, 'old-match');
      expect(read.value!.chatId, 'old-chat');
      expect(read.value!.chatAccess, ChatAccess.connection);
      expect(read.value!.homeStoriesEligible, isTrue);
      expect(_ui(read).usesLegacyFlow, isTrue);
      expect(_ui(read).interestPanel, InterestPanel.hidden);
    });
    for (final status in [
      'none',
      'incoming_interested',
      'outgoing_interested',
      'incoming_pass',
      'outgoing_pass',
    ]) {
      test('old search $status does not become temporary interest', () {
        final read = _read({
          'relationship': {'status': status},
        });
        expect(read.encoding, RelationshipEncoding.legacy);
        expect(read.value!.legacyStatus, status);
        expect(read.value!.interest, InterestState.unavailable);
        expect(read.value!.canSend, isFalse);
        expect(read.value!.pairVersion, isNull);
      });
    }
    test('old check-in profile relationship and flat fields', () {
      for (final json in [
        {
          'relationship': {
            'isMatched': false,
            'myActionAtThisVenue': null,
            'theirActionAtThisVenue': 'interested',
          },
        },
        {'isMatched': false, 'feedAction': 'interested'},
      ]) {
        expect(_read(json).encoding, RelationshipEncoding.legacy);
        expect(
          _read(json).value!.connection,
          isIn([
            ConnectionState.incomingPending,
            ConnectionState.outgoingPending,
          ]),
        );
      }
      expect(
        _read({'isMatched': true, 'chatId': 'old-chat'}).value!.chatId,
        'old-chat',
      );
    });
    test('old Pass only yields to a newer incoming decision', () {
      final rel = {
        'isMatched': false,
        'myActionAtThisVenue': 'pass',
        'theirActionAtThisVenue': 'interested',
        'myActionCreatedAt': '2026-11-23T10:00:00.000Z',
        'theirActionCreatedAt': '2026-11-23T09:00:00.000Z',
      };
      expect(_read({'relationship': rel}).value!.legacyStatus, 'outgoing_pass');
      rel['theirActionCreatedAt'] = '2026-11-23T10:01:00.000Z';
      expect(
        _read({'relationship': rel}).value!.connection,
        ConnectionState.incomingPending,
      );
      rel.remove('myActionCreatedAt');
      expect(
        _read({'relationship': rel}).encoding,
        RelationshipEncoding.missing,
      );
    });
    test(
      'friendship null alone is insufficient to infer no pending request',
      () {
        expect(
          SocialRelationshipRead.fromPayload({
            'friendship': null,
          }, surface: RelationshipSurface.friendship).encoding,
          RelationshipEncoding.missing,
        );
      },
    );
    test(
      'old action response and returned friendship are read independently',
      () {
        final sent = SocialRelationshipRead.fromPayload({
          'id': 'action-1',
          'action': 'interested',
          'friendship': null,
        }, surface: RelationshipSurface.request);
        expect(sent.value!.connection, ConnectionState.outgoingPending);
        expect(sent.value!.connectionRequestId, 'action-1');
        final accepted = SocialRelationshipRead.fromPayload({
          'id': 'action-1',
          'action': 'interested',
          'friendship': {'match_id': 'm', 'chat_id': 'c'},
        }, surface: RelationshipSurface.request);
        expect(accepted.value!.connection, ConnectionState.connected);
        expect(accepted.value!.chatId, 'c');
      },
    );
    test(
      'old chat access is explicit and read-only does not mean unrelated',
      () {
        SocialRelationshipRead chat(Map<String, dynamic> json) =>
            SocialRelationshipRead.fromPayload(
              json,
              surface: RelationshipSurface.chat,
            );
        expect(chat({'id': 'c'}).encoding, RelationshipEncoding.missing);
        expect(
          chat({'id': 'c', 'is_active': true}).value!.chatAccess,
          ChatAccess.connection,
        );
        expect(
          chat({
            'id': 'c',
            'is_active': false,
            'can_send_messages': true,
          }).value!.canSend,
          isFalse,
        );
        final ended = chat({'id': 'c', 'can_send_messages': false});
        expect(ended.value!.connection, ConnectionState.unknown);
        expect(ended.value!.chatAccess, ChatAccess.readOnly);
        expect(
          chat({
            'id': 'c',
            'can_send_messages': true,
            'blocked_me': true,
          }).encoding,
          RelationshipEncoding.unavailable,
        );
      },
    );
    test(
      'legacy error and unknown failures do not create an unrelated state',
      () {
        expect(
          RelationshipFailureRead.fromResponse(409, {
            'errorCode': 'INTEREST_UNAVAILABLE',
          }).failure,
          RelationshipFailure.requestUnavailable,
        );
        final offline = RelationshipFailureRead.fromResponse(503, {});
        expect(offline.failure, RelationshipFailure.unknown);
        expect(offline.latest.value, isNull);
      },
    );
  });

  group('existing DTOs retain additive state', () {
    test('local cache revocation cannot retain an enabled new snapshot', () {
      final detail = ChatDetail.fromJson({
        'id': 'chat-1',
        'messages': <dynamic>[],
        'social_relationship': _case('16-'),
      });
      expect(
        detail.copyWith(canSendMessages: false).socialRelationship.encoding,
        RelationshipEncoding.missing,
      );
      expect(
        detail.copyWith(isBlocked: true).socialRelationship.encoding,
        RelationshipEncoding.unavailable,
      );
      expect(
        detail.copyWith(messages: []).socialRelationship,
        same(detail.socialRelationship),
      );
    });
    test(
      'legacy request for another person is not assigned to the open profile',
      () {
        final read = SocialRelationshipRead.fromPayload(
          {
            'id': 'action-a',
            'target_user_id': 'someone-else',
            'action': 'interested',
          },
          surface: RelationshipSurface.request,
          targetUserId: 'person-b',
        );
        expect(read.encoding, RelationshipEncoding.invalid);
      },
    );
    test('profile/search/check-in readers share the same v1 snapshot', () {
      final json = {
        'id': 'person-b',
        'username': 'test',
        'social_relationship': _case('10-'),
      };
      final reads = [
        PublicUserProfile.fromJson(json).socialRelationship,
        UsernameSearchItem.fromJson(json).socialRelationship,
        CheckinProfile.fromJson({
          ...json,
          'user': {'id': 'person-b'},
        }).socialRelationship,
      ];
      for (final read in reads) {
        expect(read.value!.connection, ConnectionState.outgoingPending);
        expect(read.value!.chatAccess, ChatAccess.temporary);
      }
    });
    test(
      'chat detail, copy and list keep v1 state without changing legacy fields',
      () {
        final json = {
          'id': 'chat-1',
          'messages': <dynamic>[],
          'other_user': {'id': 'person-b'},
          'is_active': true,
          'can_send_messages': false,
          'social_relationship': _case('13-'),
        };
        final detail = ChatDetail.fromJson(json);
        expect(
          detail.socialRelationship.value!.chatAccess,
          ChatAccess.readOnly,
        );
        expect(
          detail.copyWith(messages: []).socialRelationship,
          same(detail.socialRelationship),
        );
        expect(
          ChatListItem.fromJson(json).socialRelationship.value!.chatAccess,
          ChatAccess.readOnly,
        );
        expect(detail.canSendMessages, isFalse);
        expect(
          ChatDetail.fromJson({
            ...json,
            'id': 'wrong-chat',
          }).socialRelationship.encoding,
          RelationshipEncoding.invalid,
        );
      },
    );
    test('old MatchItem and chat payloads remain usable', () {
      final match = MatchItem.fromJson({
        'match_id': 'm',
        'chat_id': 'c',
        'user_id': 'b',
        'full_name': 'B',
      });
      expect(match.matchId, 'm');
      expect(match.socialRelationship.value!.friendshipId, 'm');
      final detail = ChatDetail.fromJson({
        'id': 'c',
        'is_active': true,
        'messages': [],
      });
      expect(detail.canSendMessages, isTrue);
      expect(detail.socialRelationship.encoding, RelationshipEncoding.legacy);
      final oldSearch = UsernameSearchItem.fromJson({
        'id': 'b',
        'username': 'b',
        'relationship': {
          'status': 'matched',
          'match': {'id': 'm', 'chatId': 'c'},
        },
      });
      expect(oldSearch.isMatched, isTrue);
      expect(oldSearch.chatId, 'c');
    });
  });
}
