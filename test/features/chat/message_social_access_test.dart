import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:firebase_core/firebase_core.dart';
// Official local channel adapter; no Firebase project or network is used.
// ignore: depend_on_referenced_packages
import 'package:firebase_core_platform_interface/test.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:kmstry_frontend/core/network/api_exception.dart';
import 'package:kmstry_frontend/core/theme/app_theme.dart';
import 'package:kmstry_frontend/features/chat/data/chat_detail_model.dart';
import 'package:kmstry_frontend/features/chat/data/chat_list_item_model.dart';
import 'package:kmstry_frontend/features/chat/data/chat_memory_cache.dart';
import 'package:kmstry_frontend/features/chat/data/chat_message_model.dart';
import 'package:kmstry_frontend/features/chat/data/chat_repository.dart';
import 'package:kmstry_frontend/features/messageDetail/presentation/message_detail.dart';

ChatDetail detail(String access, {DateTime? expiry}) => ChatDetail.fromJson({
  'id': 'chat',
  'other_user': {'id': 'other', 'full_name': 'Other User'},
  'is_active': access != 'read_only',
  'can_send_messages': access != 'read_only',
  'chat_access': access,
  'chat_expires_at': expiry?.toUtc().toIso8601String(),
  'messages': [
    {
      'id': 'history',
      'sender_id': 'other',
      'is_me': false,
      'message_type': 'text',
      'text': 'Preserved conversation',
      'created_at': DateTime.now().toUtc().toIso8601String(),
    },
  ],
});

class Repo extends ChatRepository {
  Repo(this.current) : super(cache: ChatMemoryCache());
  ChatDetail current;
  Completer<ChatDetail>? nextRead;
  Object? readError;
  Object? sendError;
  final sent = <String>[];
  List<ChatListItem> targets = [];
  int reads = 0;
  @override
  Future<List<ChatListItem>> getChats() async => targets;
  int accessReads = 0;
  @override
  Future<({ChatDetail state, DateTime? lastMessageAt})> getChatAccess(
    ChatDetail current,
  ) async {
    accessReads++;
    final detail = await getChat(current.id, markRead: false);
    return (state: detail.copyWith(messages: []), lastMessageAt: null);
  }

  @override
  Future<ChatDetail> getChat(
    String chatId, {
    bool markRead = true,
    String? beforeId,
    int? take,
  }) async {
    reads++;
    final pending = nextRead;
    nextRead = null;
    if (pending != null) return pending.future;
    if (readError != null) throw readError!;
    return current;
  }

  @override
  Future<void> markChatRead(String chatId) async {}
  @override
  Future<ChatMessage> sendMessage(
    String chatId, {
    required String messageType,
    String? text,
    String? imageUrl,
    String? imageObjectKey,
    int? imageWidth,
    int? imageHeight,
    String? fileUrl,
    String? fileObjectKey,
    String? fileName,
    String? clientMessageId,
    String? replyToId,
    String? venueId,
    File? localUploadedImage,
  }) async {
    sent.add(chatId);
    if (sendError != null) throw sendError!;
    return ChatMessage(
      id: 'sent-${sent.length}',
      messageType: messageType,
      text: text,
      clientMessageId: clientMessageId,
      isMe: true,
      createdAt: DateTime.now(),
    );
  }
}

Future<void> open(
  WidgetTester tester,
  Repo repo, {
  bool dark = false,
  TargetPlatform platform = TargetPlatform.iOS,
  double width = 393,
  double height = 900,
  double scale = 1,
  bool requireSocialAccess = false,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, height);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      theme: (dark ? AppTheme.darkTheme : AppTheme.lightTheme).copyWith(
        platform: platform,
      ),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: RepaintBoundary(
        key: const ValueKey('f04-visual'),
        child: MessageDetailPage(
          chatId: 'chat',
          otherUserId: 'other',
          otherName: 'Other User',
          otherPhotoUrl: '',
          repository: repo,
          requireSocialAccess: requireSocialAccess,
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
}

Future<void> close(WidgetTester tester) async =>
    tester.pumpWidget(const SizedBox.shrink());

Future<void> capture(WidgetTester tester, String name) async {
  const directory = String.fromEnvironment('F04_CAPTURE_DIR');
  if (directory.isEmpty) return;
  await tester.runAsync(() async {
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(const ValueKey('f04-visual')),
    );
    final image = await boundary.toImage();
    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      await Directory(directory).create(recursive: true);
      await File(
        '$directory/$name.png',
      ).writeAsBytes(data!.buffer.asUint8List());
    } finally {
      image.dispose();
    }
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setupFirebaseCoreMocks();
  setUpAll(() async {
    await Firebase.initializeApp();
    // Optional readable local renders. No font asset or QA screen ships.
    const fonts = String.fromEnvironment('F04_FONT_DIR');
    if (fonts.isNotEmpty) {
      final regular = ByteData.sublistView(
        await File('$fonts/Roboto-Regular.ttf').readAsBytes(),
      );
      final bold = ByteData.sublistView(
        await File('$fonts/Roboto-Bold.ttf').readAsBytes(),
      );
      for (final family in [
        'Roboto',
        'Ahem',
        '.SF UI Text',
        '.SF UI Display',
        'CupertinoSystemText',
        'CupertinoSystemDisplay',
      ]) {
        await (FontLoader(family)
              ..addFont(Future.value(regular))
              ..addFont(Future.value(bold)))
            .load();
      }
      final icons = ByteData.sublistView(
        await File('$fonts/MaterialIcons-Regular.otf').readAsBytes(),
      );
      await (FontLoader('MaterialIcons')..addFont(Future.value(icons))).load();
    }
  });
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    ChatMemoryCache.shared.clear();
  });

  for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
    for (final dark in [false, true]) {
      testWidgets(
        'temporary layout $platform dark=$dark supports narrow screens and large text',
        (tester) async {
          final repo = Repo(
            detail(
              'temporary',
              expiry: DateTime.now().add(const Duration(hours: 1)),
            ),
          );
          await open(
            tester,
            repo,
            dark: dark,
            platform: platform,
            width: 320,
            scale: 1.8,
          );
          expect(
            find.byKey(const ValueKey('chat-access-temporary')),
            findsOneWidget,
          );
          expect(find.text('Preserved conversation'), findsOneWidget);
          expect(find.byType(TextField), findsOneWidget);
          expect(tester.takeException(), isNull);
          await capture(
            tester,
            'temporary-${platform.name}-${dark ? 'dark' : 'light'}',
          );
          await close(tester);
        },
      );
    }
  }
  for (final dark in [false, true]) {
    testWidgets('regular temporary chat layout dark=$dark', (tester) async {
      await open(
        tester,
        Repo(
          detail(
            'temporary',
            expiry: DateTime.now().add(const Duration(hours: 1)),
          ),
        ),
        dark: dark,
      );
      expect(find.text('Preserved conversation'), findsOneWidget);
      expect(find.byType(TextField), findsOneWidget);
      expect(tester.takeException(), isNull);
      await capture(tester, 'regular-${dark ? 'dark' : 'light'}');
      await close(tester);
    });
    testWidgets(
      'read-only layout dark=$dark keeps history usable at large text',
      (tester) async {
        await open(
          tester,
          Repo(detail('read_only')),
          dark: dark,
          width: 320,
          scale: 1.8,
        );
        expect(find.text('Preserved conversation'), findsOneWidget);
        expect(find.text('View profile'), findsOneWidget);
        expect(find.byType(TextField), findsNothing);
        expect(tester.takeException(), isNull);
        await capture(tester, 'read-only-${dark ? 'dark' : 'light'}');
        await close(tester);
      },
    );
  }
  testWidgets(
    'temporary notice leaves composer usable with keyboard on a small large-text screen',
    (tester) async {
      await open(
        tester,
        Repo(
          detail(
            'temporary',
            expiry: DateTime.now().add(const Duration(hours: 1)),
          ),
        ),
        width: 320,
        height: 568,
        scale: 1.8,
      );
      tester.view.viewInsets = const FakeViewPadding(bottom: 260);
      addTearDown(tester.view.resetViewInsets);
      await tester.enterText(find.byType(TextField), 'Draft');
      await tester.pumpAndSettle();
      expect(find.byType(TextField).hitTestable(), findsOneWidget);
      expect(find.byTooltip('Gonder').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
      await close(tester);
    },
  );
  testWidgets('a menu covering the poll does not stop later access refreshes', (
    tester,
  ) async {
    final repo = Repo(detail('connection'));
    await open(tester, repo);
    await tester.longPress(find.text('Preserved conversation'));
    await tester.pumpAndSettle();
    repo.current = detail('read_only');
    await tester.pump(const Duration(seconds: 31));
    expect(repo.reads, 1);
    Navigator.of(tester.element(find.text('Copy')), rootNavigator: true).pop();
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 31));
    await tester.pumpAndSettle();
    expect(repo.accessReads, 1);
    expect(repo.reads, 2);
    expect(find.byType(TextField), findsNothing);
    expect(find.text('Preserved conversation'), findsOneWidget);
    await close(tester);
  });
  testWidgets(
    'missing new access after a new-mode response cannot revert to legacy send',
    (tester) async {
      final repo = Repo(detail('connection'));
      await open(tester, repo);
      repo.current = ChatDetail(id: 'chat', messages: repo.current.messages);
      await tester.pump(const Duration(seconds: 31));
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsNothing);
      expect(find.byKey(const ValueKey('chat-access-failed')), findsOneWidget);
      expect(find.text('Could not confirm messaging access'), findsOneWidget);
      expect(find.text('Refresh'), findsOneWidget);
      expect(find.byKey(const ValueKey('chat-access-progress')), findsNothing);
      await close(tester);
    },
  );
  testWidgets(
    'new notification entry cannot use legacy cache or a missing-access response',
    (tester) async {
      final legacy = ChatDetail(
        id: 'chat',
        messages: detail('connection').messages,
      );
      final repo = Repo(legacy)..rememberChat(legacy);
      final pending = Completer<ChatDetail>();
      repo.nextRead = pending;
      await open(tester, repo, requireSocialAccess: true);
      expect(find.text('Preserved conversation'), findsOneWidget);
      expect(find.byType(TextField), findsNothing);
      pending.complete(legacy);
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsNothing);
      repo.current = detail('connection');
      await tester.pump(const Duration(seconds: 31));
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsOneWidget);
      expect(repo.sent, isEmpty);
      await close(tester);
    },
  );

  testWidgets(
    'new notification entry handles first chat read failure without cached data',
    (tester) async {
      final repo = Repo(detail('connection'))..readError = Exception('offline');
      await open(tester, repo, requireSocialAccess: true);
      expect(find.byType(TextField), findsNothing);
      expect(tester.takeException(), isNull);
      await close(tester);
    },
  );

  for (final dark in [false, true]) {
    testWidgets(
      'pending access uses a passive composer in ${dark ? 'dark' : 'light'} mode',
      (tester) async {
        final repo = Repo(detail('connection'));
        repo.rememberChat(repo.current);
        final pending = Completer<ChatDetail>();
        repo.nextRead = pending;
        await open(
          tester,
          repo,
          dark: dark,
          width: 320,
          height: 568,
          scale: 1.6,
        );
        final progress = find.byKey(const ValueKey('chat-access-progress'));
        expect(tester.getSize(progress), const Size.square(18));
        expect(find.text('Message…'), findsOneWidget);
        expect(find.text('Checking messaging access'), findsNothing);
        expect(find.text('Refresh'), findsNothing);
        expect(find.text('View profile'), findsNothing);
        expect(find.byType(TextField), findsNothing);
        expect(find.byTooltip('Gonder'), findsNothing);
        final add = find.ancestor(
          of: find.byIcon(Icons.add_rounded),
          matching: find.byType(IconButton),
        );
        expect(tester.widget<IconButton>(add).onPressed, isNull);
        await tester.tap(find.text('Message…'));
        await tester.pump();
        expect(tester.testTextInput.isVisible, isFalse);
        expect(repo.sent, isEmpty);
        expect(tester.takeException(), isNull);
        pending.complete(repo.current);
        await tester.pumpAndSettle();
        expect(progress, findsNothing);
        expect(find.byType(TextField), findsOneWidget);
        expect(find.byTooltip('Gonder'), findsOneWidget);
        await close(tester);
      },
    );
  }

  testWidgets('warm cached temporary access cannot send until refreshed', (
    tester,
  ) async {
    final repo = Repo(
      detail('temporary', expiry: DateTime.now().add(const Duration(hours: 1))),
    );
    repo.rememberChat(repo.current);
    final waiting = Completer<ChatDetail>();
    repo.nextRead = waiting;
    await open(tester, repo);
    expect(find.text('Preserved conversation'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    expect(find.byKey(const ValueKey('chat-access-checking')), findsOneWidget);
    waiting.complete(detail('read_only'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('chat-access-read-only')), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    expect(repo.sent, isEmpty);
    await close(tester);
  });
  testWidgets(
    'deadline locks composer immediately even if refresh stalls; history and draft survive promotion',
    (tester) async {
      final expiry = DateTime.now().add(const Duration(seconds: 2));
      final repo = Repo(detail('temporary', expiry: expiry));
      await open(tester, repo);
      await tester.enterText(find.byType(TextField), 'Unsent draft');
      final waiting = Completer<ChatDetail>();
      repo.nextRead = waiting;
      await tester.pump(const Duration(seconds: 3));
      expect(find.text('Visit chat ended'), findsOneWidget);
      expect(find.text('Preserved conversation'), findsOneWidget);
      expect(find.byType(TextField), findsNothing);
      waiting.complete(detail('connection'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('chat-access-temporary')), findsNothing);
      expect(find.byType(TextField), findsOneWidget);
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        'Unsent draft',
      );
      await tester.tap(find.byTooltip('Gonder'));
      await tester.pumpAndSettle();
      expect(repo.sent, ['chat']);
      expect(find.text('Unsent draft'), findsOneWidget);
      await close(tester);
    },
  );
  testWidgets('stale server snapshot cannot reopen the same expired deadline', (
    tester,
  ) async {
    final repo = Repo(
      detail(
        'temporary',
        expiry: DateTime.now().add(const Duration(seconds: 1)),
      ),
    );
    await open(tester, repo);
    await tester.pump(const Duration(seconds: 2));
    await tester.pump();
    expect(find.text('Visit chat ended'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    expect(repo.reads, 2);
    await close(tester);
  });
  testWidgets('background/resume revalidates without losing history', (
    tester,
  ) async {
    final repo = Repo(
      detail('temporary', expiry: DateTime.now().add(const Duration(hours: 1))),
    );
    await open(tester, repo);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    final waiting = Completer<ChatDetail>();
    repo.nextRead = waiting;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(find.byType(TextField), findsNothing);
    waiting.complete(detail('read_only'));
    await tester.pumpAndSettle();
    expect(find.text('Preserved conversation'), findsOneWidget);
    expect(find.text('Read-only conversation'), findsOneWidget);
    await close(tester);
  });
  testWidgets(
    '403 CHAT_READ_ONLY is not a retryable send and does not clear history',
    (tester) async {
      final repo = Repo(
        detail(
          'temporary',
          expiry: DateTime.now().add(const Duration(hours: 1)),
        ),
      );
      await open(tester, repo);
      repo.current = detail('read_only');
      repo.sendError = ApiException(
        statusCode: 403,
        data: {
          'errorCode': 'CHAT_READ_ONLY',
          'message': 'This conversation is read-only.',
        },
      );
      await tester.enterText(find.byType(TextField), 'Hello');
      await tester.tap(find.byTooltip('Gonder'));
      await tester.pumpAndSettle();
      expect(repo.sent, ['chat']);
      expect(find.text('Preserved conversation'), findsOneWidget);
      expect(find.byType(TextField), findsNothing);
      expect(find.text('Messaging paused'), findsOneWidget);
      await close(tester);
    },
  );
  testWidgets(
    'read-only message menu keeps Copy/Report but removes Reply and reactions',
    (tester) async {
      final repo = Repo(detail('read_only'));
      await open(tester, repo);
      await tester.longPress(find.text('Preserved conversation'));
      await tester.pumpAndSettle();
      expect(find.text('Reply'), findsNothing);
      expect(find.byIcon(Icons.add_reaction_outlined), findsNothing);
      expect(find.text('Copy'), findsOneWidget);
      expect(find.text('Report'), findsOneWidget);
      await close(tester);
    },
  );
  for (final revoke in [false, true]) {
    testWidgets(
      'forward from history rechecks selected destination access; revoked=$revoke',
      (tester) async {
        final repo = Repo(detail('read_only'));
        repo.targets = [
          for (final name in ['First Target', 'Second Target'])
            ChatListItem.fromJson({
              'id': name,
              'other_user': {'id': name, 'full_name': name},
              'chat_access': 'connection',
              'chat_expires_at': null,
              'can_send_messages': true,
            }),
        ];
        await open(tester, repo);
        await tester.longPress(find.text('Preserved conversation'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Forward'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Forward'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('First Target'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Second Target'));
        await tester.pumpAndSettle();
        if (revoke) {
          for (final target in repo.targets) {
            repo.rememberChat(detail('read_only').copyWith(id: target.id));
          }
        }
        await tester.tap(find.byIcon(Icons.send_rounded));
        await tester.pumpAndSettle();
        expect(repo.sent, revoke ? isEmpty : ['First Target', 'Second Target']);
        expect(find.text('Preserved conversation'), findsOneWidget);
        await close(tester);
      },
    );
  }
  testWidgets(
    'refresh failure fails closed and offers a retry without losing messages',
    (tester) async {
      final repo = Repo(detail('connection'));
      await open(tester, repo);
      await tester.enterText(find.byType(TextField), 'Saved draft');
      repo.readError = StateError('offline');
      await tester.pump(const Duration(seconds: 31));
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsNothing);
      expect(find.text('Could not confirm messaging access'), findsOneWidget);
      expect(find.text('Preserved conversation'), findsOneWidget);
      repo.readError = null;
      final retry = Completer<ChatDetail>();
      repo.nextRead = retry;
      await tester.tap(find.text('Refresh'));
      await tester.pump();
      expect(find.text('Refresh'), findsNothing);
      expect(
        find.byKey(const ValueKey('chat-access-progress')),
        findsOneWidget,
      );
      expect(find.byType(TextField), findsNothing);
      expect(find.text('Saved draft'), findsOneWidget);
      retry.complete(repo.current);
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsOneWidget);
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        'Saved draft',
      );
      expect(repo.sent, isEmpty);
      await close(tester);
    },
  );
  testWidgets('account switch discards an in-flight new-chat response', (
    tester,
  ) async {
    final repo = Repo(detail('connection'));
    final waiting = Completer<ChatDetail>();
    repo.nextRead = waiting;
    await open(tester, repo);
    ChatMemoryCache.shared.clear();
    waiting.complete(repo.current);
    await tester.pump();
    expect(find.text('Preserved conversation'), findsNothing);
    expect(find.byType(TextField), findsNothing);
    await close(tester);
  });
}
