import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:kmstry_frontend/core/network/api_client.dart';
import 'package:kmstry_frontend/core/network/api_exception.dart';
import 'package:kmstry_frontend/features/chat/data/chat_memory_cache.dart';
import 'package:kmstry_frontend/features/chat/data/chat_repository.dart';

class ControlledApi extends ApiClient {
  final gets = <Completer<dynamic>>[];
  final posts = <Completer<dynamic>>[];
  final paths = <String>[];
  @override
  Future<dynamic> get(
    String path, {
    Map<String, String>? headers,
    Duration timeout = const Duration(seconds: 10),
  }) {
    paths.add(path);
    final result = Completer<dynamic>();
    gets.add(result);
    return result.future;
  }

  @override
  Future<dynamic> post(
    String path, {
    Map<String, String>? headers,
    dynamic body,
    Duration timeout = const Duration(seconds: 10),
  }) {
    final result = Completer<dynamic>();
    posts.add(result);
    return result.future;
  }
}

Map<String, dynamic> msg(String id, int minute) => {
  'id': id,
  'message_type': 'image',
  'image_url': 'https://example.com/$id',
  'created_at': DateTime.utc(2026, 9, 9, 10, minute).toIso8601String(),
};
Map<String, dynamic> page(String id, int minute) => {
  'id': 'chat',
  'messages': [msg(id, minute)],
};

void main() {
  late ControlledApi api;
  late ChatMemoryCache cache;
  late ChatRepository repo;
  setUp(() {
    api = ControlledApi();
    cache = ChatMemoryCache();
    repo = ChatRepository(
      api: api,
      cache: cache,
      tokenProvider: () async => 'test-token',
    );
  });
  Future<void> tick() => Future<void>.delayed(Duration.zero);

  Map<String, dynamic> access({bool allowed = true}) => {
    'id': 'chat',
    'is_active': allowed,
    'chat_access': allowed ? 'connection' : 'read_only',
    'chat_expires_at': null,
    'can_send_messages': allowed,
    'is_blocked': false,
    'blocked_me': false,
    'blocked_by_me': false,
    'other_user_unavailable': false,
    'last_message_at': '2026-09-09T10:02:00Z',
  };

  test(
    'access refresh retains history and rejects an older grant after revocation',
    () async {
      final first = repo.getChat('chat', markRead: false);
      await tick();
      api.gets.first.complete({...page('old', 1), ...access()});
      final detail = await first;
      final older = repo.getChatAccess(detail);
      final newer = repo.getChatAccess(detail);
      await tick();
      expect(api.paths.skip(1), ['/chats/chat/access', '/chats/chat/access']);
      api.gets.last.complete(access(allowed: false));
      expect((await newer).state.canSendMessages, isFalse);
      api.gets[1].complete(access());
      await expectLater(older, throwsStateError);
      expect(cache.detail('chat')!.messages.single.id, 'old');
      expect(cache.detail('chat')!.canSendMessages, isFalse);
    },
  );

  test(
    'wrong chat, missing safety flags, invalid expiry and account changes fail closed',
    () async {
      final first = repo.getChat('chat');
      await tick();
      api.gets.first.complete({...page('old', 1), ...access(allowed: false)});
      final detail = await first;
      for (final response in [
        {...access(), 'id': 'unrelated'},
        access()..remove('blocked_me'),
        {...access(), 'chat_access': 'temporary'},
        {...access(), 'blocked_me': true},
      ]) {
        final read = repo.getChatAccess(detail);
        await tick();
        api.gets.last.complete(response);
        await expectLater(read, throwsFormatException);
        expect(cache.detail('chat')!.canSendMessages, isFalse);
      }
      final read = repo.getChatAccess(detail);
      await tick();
      cache.clear();
      api.gets.last.complete(access());
      await expectLater(read, throwsStateError);
      expect(cache.detail('chat'), isNull);
    },
  );

  test(
    'timed out POST confirms only the exact receipt without resending',
    () async {
      final send = repo.sendMessage(
        'chat',
        messageType: 'text',
        text: 'ok',
        clientMessageId: 'local-1',
      );
      await tick();
      api.posts.single.completeError(TimeoutException('lost response'));
      await tick();
      expect(
        api.paths.single,
        '/chats/chat/messages?client_message_id=local-1',
      );
      api.gets.single.complete({
        'items': [
          {
            ...msg('saved', 1),
            'chat_id': 'chat',
            'client_message_id': 'local-1',
            'message_type': 'text',
            'text': 'ok',
          },
        ],
      });
      expect((await send).id, 'saved');
      expect(cache.detail('chat')!.messages.single.id, 'saved');
      expect(api.posts, hasLength(1));
    },
  );

  test('a different receipt cannot confirm a failed send', () async {
    final send = repo.sendMessage(
      'chat',
      messageType: 'text',
      text: 'ok',
      clientMessageId: 'local-1',
    );
    await tick();
    api.posts.single.completeError(TimeoutException('lost response'));
    await tick();
    api.gets.single.complete({
      'items': [
        {
          ...msg('other', 1),
          'chat_id': 'chat',
          'client_message_id': 'local-2',
          'text': 'ok',
        },
      ],
    });
    await expectLater(send, throwsA(isA<TimeoutException>()));
    expect(cache.detail('chat'), isNull);
    expect(api.posts, hasLength(1));
  });

  test(
    'a rejected message does not trigger a receipt lookup or another POST',
    () async {
      final send = repo.sendMessage(
        'chat',
        messageType: 'text',
        text: 'ok',
        clientMessageId: 'local-1',
      );
      await tick();
      api.posts.single.completeError(
        ApiException(statusCode: 403, data: {'errorCode': 'CHAT_READ_ONLY'}),
      );
      await expectLater(send, throwsA(isA<ApiException>()));
      expect(api.gets, isEmpty);
      expect(api.posts, hasLength(1));
    },
  );

  test('list prefetch cannot supersede the open chat access check', () async {
    final active = repo.getChat('chat', markRead: false);
    await tick();
    final background = ChatRepository(
      api: api,
      cache: cache,
      tokenProvider: () async => 'test-token',
    );
    await background.prefetchChat('chat');
    expect(api.gets, hasLength(1));
    api.gets.single.complete({
      ...page('fresh', 1),
      'chat_access': 'connection',
      'can_send_messages': true,
    });
    expect((await active).canSendMessages, isTrue);
    expect(cache.detail('chat')!.canSendMessages, isTrue);
  });

  test(
    'an older temporary response cannot overwrite a newer read-only snapshot',
    () async {
      final older = repo.getChat('chat');
      await tick();
      final newer = repo.getChat('chat');
      await tick();
      api.gets[1].complete({
        ...page('latest', 5),
        'chat_access': 'read_only',
        'can_send_messages': false,
        'chat_expires_at': null,
      });
      await newer;
      api.gets[0].complete({
        ...page('old', 1),
        'chat_access': 'temporary',
        'can_send_messages': true,
        'chat_expires_at': DateTime.now()
            .add(const Duration(hours: 1))
            .toUtc()
            .toIso8601String(),
      });
      expect((await older).canSendMessages, false);
      expect(repo.cachedChat('chat')!.canSendMessages, false);
      expect(repo.cachedChat('chat')!.messages.single.id, 'latest');
    },
  );

  test('older pagination page never replaces latest reopen snapshot', () async {
    final latest = repo.getChat('chat');
    await tick();
    api.gets.last.complete(page('latest', 5));
    await latest;
    final older = repo.getChat('chat', beforeId: 'latest', markRead: false);
    await tick();
    api.gets.last.complete(page('older', 1));
    expect((await older).messages.single.id, 'older');
    expect(repo.cachedChat('chat')!.messages.single.id, 'latest');
  });

  test(
    'missing new access cannot downgrade the cache and unlock a reopened chat',
    () async {
      final initial = repo.getChat('chat');
      await tick();
      api.gets.last.complete({
        ...page('history', 1),
        'chat_access': 'read_only',
        'chat_expires_at': null,
        'can_send_messages': false,
      });
      await initial;
      for (var i = 0; i < 2; i++) {
        final refresh = repo.getChat('chat');
        await tick();
        api.gets.last.complete(page('history', 1));
        expect((await refresh).permitsSendingAt(DateTime.now()), false);
        expect(repo.cachedChat('chat')!.access.isNew, true);
        expect(repo.cachedChat('chat')!.messages.single.id, 'history');
      }
    },
  );

  test(
    'send updates shared detail even without a mounted conversation',
    () async {
      final send = repo.sendMessage(
        'chat',
        messageType: 'image',
        imageUrl: 'https://example.com/photo',
      );
      await tick();
      api.posts.single.complete(msg('photo', 5));
      await send;
      final reopened = ChatRepository(
        api: api,
        cache: cache,
        tokenProvider: () async => 'test-token',
      );
      expect(reopened.cachedChat('chat')!.messages.single.id, 'photo');
    },
  );

  test(
    'prefetch started before send cannot overwrite its confirmation',
    () async {
      final prefetch = repo.getChat('chat', markRead: false);
      await tick();
      final send = repo.sendMessage('chat', messageType: 'text', text: 'hello');
      await tick();
      api.posts.single.complete(msg('new', 5));
      await send;
      api.gets.single.complete(page('old', 1));
      expect((await prefetch).messages.first.id, 'new');
      expect(repo.cachedChat('chat')!.messages.first.id, 'new');
    },
  );

  test(
    'late response after logout cannot repopulate cached private messages',
    () async {
      final request = repo.getChat('chat');
      await tick();
      cache.clear();
      api.gets.single.complete(page('old', 1));
      await request;
      expect(repo.cachedChat('chat'), isNull);
    },
  );

  test(
    'send confirmation after logout cannot repopulate another session',
    () async {
      final send = repo.sendMessage('chat', messageType: 'text', text: 'hello');
      await tick();
      cache.clear();
      api.posts.single.complete(msg('new', 5));
      await send;
      expect(repo.cachedChat('chat'), isNull);
    },
  );
}
