import 'package:flutter_test/flutter_test.dart';
import 'package:kmstry_frontend/features/chat/data/chat_access_snapshot.dart';
import 'package:kmstry_frontend/features/chat/data/chat_detail_model.dart';
import 'package:kmstry_frontend/features/chat/data/chat_list_item_model.dart';
import 'package:kmstry_frontend/features/chat/data/chat_memory_cache.dart';
import 'package:kmstry_frontend/features/chat/data/chat_message_model.dart';
import 'package:kmstry_frontend/features/chat/data/chat_repository.dart';

Map<String, dynamic> payload(String kind, {String? expiry, bool? send}) => {
  'id': 'chat',
  'other_user': {'id': 'other'},
  'messages': [],
  'chat_access': kind,
  'chat_expires_at': expiry,
  'can_send_messages': send ?? (kind != 'read_only'),
};

void main() {
  final until = DateTime.utc(2026, 12, 1, 12);
  test('legacy response keeps its existing send and inactive behavior', () {
    final old = ChatDetail.fromJson({
      'id': 'chat',
      'messages': [],
      'is_active': true,
    });
    expect(old.access.kind, ChatAccessKind.legacy);
    expect(old.permitsSendingAt(until), true);
    expect(old.copyWith(canSendMessages: false).permitsSendingAt(until), false);
  });
  test(
    'temporary permission ends at the exact deadline in detail and list',
    () {
      final data = payload('temporary', expiry: until.toIso8601String());
      final detail = ChatDetail.fromJson(data);
      final row = ChatListItem.fromJson(data);
      for (final maySend in [detail.permitsSendingAt, row.permitsSendingAt]) {
        expect(maySend(until.subtract(const Duration(milliseconds: 1))), true);
        expect(maySend(until), false);
        expect(maySend(until.add(const Duration(days: 1))), false);
      }
    },
  );
  test('durable connection has no visit deadline; read-only never sends', () {
    expect(
      ChatDetail.fromJson(payload('connection')).permitsSendingAt(until),
      true,
    );
    expect(
      ChatDetail.fromJson(payload('read_only')).permitsSendingAt(until),
      false,
    );
  });
  for (final data in [
    payload('future-access'),
    payload('temporary'),
    {...payload('connection'), 'can_send_messages': 'yes'},
    payload('temporary', expiry: 'invalid'),
    payload('temporary', expiry: '2026-12-01T12:00:00'),
    payload('temporary', expiry: until.toIso8601String(), send: false),
    payload('connection', expiry: until.toIso8601String()),
    payload('connection', send: false),
    payload('read_only', send: true),
    payload('read_only', expiry: until.toIso8601String()),
    {
      ...payload('connection'),
      'social_relationship': {'schema_version': 99},
    },
    {...payload('connection'), 'social_relationship': null},
    {'id': 'chat', 'chat_expires_at': null, 'can_send_messages': true},
  ]) {
    test('unknown/inconsistent new access fails closed: $data', () {
      final detail = ChatDetail.fromJson(data);
      expect(detail.access.isNew, true);
      expect(detail.permitsSendingAt(until), false);
      expect(ChatListItem.fromJson(data).permitsSendingAt(until), false);
    });
  }
  for (final safety in [
    'is_blocked',
    'blocked_by_me',
    'blocked_me',
    'other_user_unavailable',
  ]) {
    test('$safety overrides temporary and durable access', () {
      final detail = ChatDetail.fromJson({
        ...payload('connection'),
        safety: true,
      });
      expect(detail.permitsSendingAt(until), false);
    });
  }
  test(
    'message-only copies preserve temporary metadata; revocation cannot reopen it',
    () {
      final detail = ChatDetail.fromJson(
        payload('temporary', expiry: until.toIso8601String()),
      );
      expect(detail.copyWith(messages: []).access, same(detail.access));
      expect(
        detail
            .copyWith(canSendMessages: false)
            .copyWith(messages: [])
            .permitsSendingAt(until.subtract(const Duration(hours: 1))),
        false,
      );
    },
  );
  test(
    'cache message patches and list reconciliation retain access and deadline',
    () {
      final cache = ChatMemoryCache();
      final data = payload('temporary', expiry: until.toIso8601String());
      final detail = ChatDetail.fromJson(data);
      final row = ChatListItem.fromJson(data);
      cache.remember(detail);
      cache.acceptRows([row]);
      cache.confirmedMessage(
        'chat',
        ChatMessage(
          id: 'message',
          messageType: 'text',
          text: 'Confirmed',
          createdAt: until.subtract(const Duration(minutes: 1)),
        ),
      );
      expect(cache.detail('chat')!.access, same(detail.access));
      expect(cache.chats!.single.access, same(row.access));
      final reconciled = ChatMemoryCache.reconcileRows([row], cache.chats!);
      expect(reconciled.single.access, same(row.access));
      cache.invalidateFriendship('other');
      expect(cache.detail('chat')!.canSendMessages, false);
      expect(cache.chats!.single.access, same(row.access));
    },
  );
  test(
    'forward targets cannot use an expired or revoked cached permission',
    () {
      final cache = ChatMemoryCache();
      final repo = ChatRepository(cache: cache);
      final expired = ChatListItem.fromJson(
        payload(
          'temporary',
          expiry: DateTime.now()
              .subtract(const Duration(seconds: 1))
              .toUtc()
              .toIso8601String(),
        ),
      );
      expect(repo.canMessage(expired), false);
      final connected = ChatListItem.fromJson(payload('connection'));
      cache.remember(ChatDetail.fromJson(payload('read_only')));
      expect(repo.canMessage(connected), false);
      cache.remember(ChatDetail.fromJson(payload('connection')));
      expect(repo.canMessage(connected), true);
    },
  );
}
