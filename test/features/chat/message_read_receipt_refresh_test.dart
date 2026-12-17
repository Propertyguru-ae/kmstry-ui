import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
// Firebase's official local platform-channel adapter; no real project/network.
// ignore: depend_on_referenced_packages
import 'package:firebase_core_platform_interface/test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:socket_io_client/socket_io_client.dart' as io;
import 'package:socket_io_client/src/manager.dart';
import 'package:kmstry_frontend/features/chat/data/chat_detail_model.dart';
import 'package:kmstry_frontend/features/chat/data/chat_memory_cache.dart';
import 'package:kmstry_frontend/features/chat/data/chat_realtime_service.dart';
import 'package:kmstry_frontend/features/chat/data/chat_repository.dart';
import 'package:kmstry_frontend/features/messageDetail/presentation/message_detail.dart';

class _Socket extends io.Socket {
  _Socket(String url, Map<String, dynamic> options)
    : super(Manager(uri: url, options: {'autoConnect': false}), '/', options);

  @override
  io.Socket connect() => this;
  @override
  io.Socket disconnect() => this;
  @override
  void dispose() => clearListeners();
}

ChatDetail _detail(String access) => ChatDetail.fromJson({
  'id': 'chat',
  'other_user': {'id': 'other', 'full_name': 'Other User'},
  'is_active': access != 'read_only',
  'can_send_messages': access != 'read_only',
  'chat_access': access,
  'chat_expires_at': access == 'temporary'
      ? DateTime.now().add(const Duration(hours: 1)).toUtc().toIso8601String()
      : null,
  'messages': [
    {
      'id': 'message',
      'sender_id': 'other',
      'text': 'Existing conversation',
      'created_at': DateTime.now().toUtc().toIso8601String(),
    },
  ],
});

class _Repo extends ChatRepository {
  _Repo(this.current, this.socket) : super(cache: ChatMemoryCache());
  ChatDetail current;
  final _Socket socket;
  int reads = 0;
  int readReceipts = 0;
  Completer<ChatDetail>? nextRead;
  Object? readError;

  @override
  Future<ChatDetail> getChat(
    String chatId, {
    bool markRead = true,
    String? beforeId,
    int? take,
  }) async {
    reads++;
    if (readError != null) throw readError!;
    return nextRead?.future ?? current;
  }

  @override
  Future<void> markChatRead(String chatId) async {
    readReceipts++;
    // Reproduce the server's read -> chat list update, but bound the old
    // feedback loop so a regression fails rather than hanging the test.
    if (readReceipts <= 5) {
      socket.emitEvent([
        'chat.updated',
        {
          'eventId': 'receipt-$readReceipts',
          'chatId': chatId,
          'chat_id': chatId,
          'payloadType': 'chat.updated',
          'unreadCount': 0,
          'lastMessageAt': DateTime.now().toUtc().toIso8601String(),
        },
      ]);
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setupFirebaseCoreMocks();
  setUpAll(() async => Firebase.initializeApp());
  late _Socket socket;
  late ChatRealtimeService realtime;

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    ChatMemoryCache.shared.clear();
    realtime = ChatRealtimeService.forTest(
      tokenProvider: () async => 'local-test-token',
      refreshToken: () async => null,
      deviceTokenProvider: () async => null,
      headerProvider: ({String? accessToken}) async => {},
      socketFactory: (url, options) => socket = _Socket(url, options),
    );
    await realtime.connectWithToken(token: 'local-test-token');
  });
  tearDown(() async => realtime.dispose());

  Future<void> open(WidgetTester tester, _Repo repo) async {
    await tester.pumpWidget(
      MaterialApp(
        home: MessageDetailPage(
          chatId: 'chat',
          otherUserId: 'other',
          otherName: 'Other User',
          otherPhotoUrl: '',
          requireSocialAccess: true,
          repository: repo,
          realtimeService: realtime,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  for (final access in ['temporary', 'connection']) {
    testWidgets('$access read receipt does not repeatedly reload chat', (
      tester,
    ) async {
      final repo = _Repo(_detail(access), socket);
      await open(tester, repo);
      await tester.pump(const Duration(seconds: 5));
      expect(repo.reads, 1);
      expect(repo.readReceipts, 1);
      expect(find.text('Existing conversation'), findsOneWidget);
      expect(find.byType(TextField), findsOneWidget);
      expect(find.text('Could not confirm messaging access'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets(
    'access invalidation still locks and refreshes the current chat',
    (tester) async {
      final repo = _Repo(_detail('temporary'), socket);
      await open(tester, repo);
      final previousReads = repo.reads;
      repo.nextRead = Completer<ChatDetail>();
      socket.emitEvent([
        'chat.updated',
        {'eventId': 'checkout', 'chatId': 'chat', 'accessChanged': true},
      ]);
      await tester.pump();
      // The broadcast socket event arrives in a microtask; render the lock
      // before completing the still-pending authoritative access response.
      await tester.pump();
      expect(repo.reads, previousReads + 1);
      expect(find.byType(TextField), findsNothing);
      repo.nextRead!.complete(_detail('read_only'));
      await tester.pumpAndSettle();
      expect(find.text('Existing conversation'), findsOneWidget);
      expect(find.byType(TextField), findsNothing);
      expect(repo.reads, previousReads + 1);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'another conversation update does not refresh or lock this chat',
    (tester) async {
      final repo = _Repo(_detail('temporary'), socket);
      await open(tester, repo);
      final previousReads = repo.reads;
      socket.emitEvent([
        'chat.updated',
        {'eventId': 'other-chat', 'chatId': 'different', 'accessChanged': true},
      ]);
      await tester.pumpAndSettle();
      expect(repo.reads, previousReads);
      expect(find.byType(TextField), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('Refresh recovers a failed access check without a receipt loop', (
    tester,
  ) async {
    final repo = _Repo(_detail('temporary'), socket);
    repo.rememberChat(repo.current);
    repo.readError = StateError('Too Many Requests');
    await open(tester, repo);
    expect(find.text('Could not confirm messaging access'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    repo.readError = null;
    await tester.tap(find.text('Refresh'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 5));
    expect(repo.reads, 2);
    expect(repo.readReceipts, 1);
    expect(find.text('Could not confirm messaging access'), findsNothing);
    expect(find.byType(TextField), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
