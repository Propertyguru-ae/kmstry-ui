import 'package:kmstry_frontend/features/people/data/friendship_changes.dart';
import 'package:kmstry_frontend/features/people/presentation/block_user_dialog.dart';
import 'package:kmstry_frontend/features/people/presentation/user_actions_sheet.dart';
import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:ui';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:open_filex/open_filex.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:kmstry_frontend/main.dart' show navigatorKey;
import 'package:kmstry_frontend/core/network/network_error.dart';
import 'package:kmstry_frontend/core/network/api_exception.dart';
import 'package:kmstry_frontend/core/ui/app_back_button.dart';
import 'package:kmstry_frontend/core/ui/cached_image.dart';
import 'package:kmstry_frontend/core/media/media_reference.dart';
import 'package:kmstry_frontend/core/media/signed_media_resolver.dart';
import 'package:kmstry_frontend/features/venue/presentation/profile_preview_page.dart';
import 'package:kmstry_frontend/features/venue/data/reservation_phone.dart';
import 'package:kmstry_frontend/features/venue/data/venue_context_repository.dart';
import 'package:kmstry_frontend/features/venue/data/venue_model.dart';
import 'package:kmstry_frontend/features/venue/presentation/google_place_photo.dart';
import 'package:kmstry_frontend/features/venue/presentation/venue_detail_page.dart';
import 'package:kmstry_frontend/features/venue/presentation/venue_phone_call.dart';
import 'package:kmstry_frontend/core/ui/premium_feedback.dart';
import 'package:kmstry_frontend/core/push/push_manager.dart';
import 'package:kmstry_frontend/core/theme/app_colors.dart';
import 'package:kmstry_frontend/core/theme/app_theme.dart';
import 'package:kmstry_frontend/features/auth/data/auth_repository.dart';
import 'package:kmstry_frontend/core/storage/secure_storage.dart';
import 'package:kmstry_frontend/features/chat/data/chat_detail_model.dart';
import 'package:kmstry_frontend/features/chat/data/chat_access_snapshot.dart';
import 'package:kmstry_frontend/features/chat/presentation/chat_access_notice.dart';
import 'package:kmstry_frontend/features/chat/data/chat_list_item_model.dart';
import 'package:kmstry_frontend/features/chat/data/chat_message_model.dart';
import 'package:kmstry_frontend/features/chat/data/chat_realtime_service.dart';
import 'package:kmstry_frontend/features/chat/data/chat_repository.dart';
import 'package:kmstry_frontend/features/chat/data/chat_memory_cache.dart';
import 'package:kmstry_frontend/features/chat/data/chat_pdf_preview_service.dart';
import 'package:kmstry_frontend/features/chat/presentation/chat_document_preview_page.dart';
import 'package:kmstry_frontend/features/chat/presentation/chat_document_card.dart';
import 'package:kmstry_frontend/features/chat/presentation/chat_media_frame.dart';
import 'package:kmstry_frontend/features/checkin/data/checkin_repository.dart';
import 'package:kmstry_frontend/features/media/media_compressor.dart';
import 'package:kmstry_frontend/features/reports/presentation/report_user_sheet.dart';
import 'package:kmstry_frontend/features/camera/presentation/camera_screen.dart';
import 'package:kmstry_frontend/features/camera/presentation/camera_route.dart';
import 'package:kmstry_frontend/features/camera/presentation/preview_screen.dart';
import 'package:kmstry_frontend/core/ui/destructive_confirmation_dialog.dart';

class MessageDetailPage extends StatefulWidget {
  /// When null, this is a new conversation; first send will create the chat.
  final String? chatId;
  final String otherUserId;
  final String otherName;
  final String otherPhotoUrl;

  /// Sohbet listesinden gelen okunmamış sayısı — "Unread messages" ayracını
  /// ilk okunmamış mesajın üstüne koymak için (0 = ayraç yok).
  final int initialUnreadCount;

  /// A confirmed Social Connections entry must never fall back to legacy
  /// sending permissions if a later chat response is missing access metadata.
  final bool requireSocialAccess;
  final ChatRepository? repository;
  final ChatRealtimeService? realtimeService;
  final VenueContextRepository? venueContextRepository;
  final GooglePhotoLinkLauncher? phoneLinkLauncher;
  final CheckinRepository? checkinRepository;

  const MessageDetailPage({
    super.key,
    this.chatId,
    required this.otherUserId,
    required this.otherName,
    required this.otherPhotoUrl,
    this.initialUnreadCount = 0,
    this.requireSocialAccess = false,
    this.repository,
    this.realtimeService,
    this.venueContextRepository,
    this.phoneLinkLauncher,
    this.checkinRepository,
  });

  @override
  State<MessageDetailPage> createState() => _MessageDetailPageState();
}

class _MessageDetailPageState extends State<MessageDetailPage>
    with WidgetsBindingObserver {
  late final ChatRepository _repo = widget.repository ?? ChatRepository();
  late final VenueContextRepository _venueContextRepo =
      widget.venueContextRepository ?? VenueContextRepository();
  String? _venuePhoneLookupId;
  final TextEditingController _messageController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  late final ChatRealtimeService _realtime =
      widget.realtimeService ?? ChatRealtimeService();

  ChatDetail? _chat;
  bool _safetyActionBusy = false;
  bool _accessVerified = false;
  bool _accessRefreshFailed = false;
  bool _accessSuspended = false;
  DateTime? _expiredAccessDeadline;
  Timer? _accessDeadlineTimer;
  Timer? _accessRefreshTimer;
  late final Object _accountScope;
  Object get _currentAccountScope => (
    SecureStorage.sessionRevision,
    AuthRepository.contextRevision,
    ChatMemoryCache.shared.generation,
  );
  bool get _scopeCurrent => mounted && _accountScope == _currentAccountScope;
  bool get _newChatAccess =>
      _chat != null && (widget.requireSocialAccess || _chat!.access.isNew);
  bool get _visitChatEnded {
    final access = _chat?.access;
    return access?.kind == ChatAccessKind.temporary &&
        (!access!.permitsSendingAt(DateTime.now()) ||
            (_expiredAccessDeadline != null &&
                !access.expiresAt!.isAfter(_expiredAccessDeadline!)));
  }

  bool get _canWrite =>
      _scopeCurrent &&
      !_accessSuspended &&
      _chat?.permitsSendingAt(DateTime.now()) == true &&
      (!_newChatAccess || (_accessVerified && !_visitChatEnded));

  void _stopComposing() {
    _typingStartDebounce?.cancel();
    _typingStopDebounce?.cancel();
    _remoteTypingTimeout?.cancel();
    _emitTypingStopIfNeeded();
    _isOtherTyping = false;
    _replyingTo = null;
    // Keep the unsent draft; never automatically resend after Connect.
  }

  void _scheduleAccessChecks() {
    _accessDeadlineTimer?.cancel();
    _accessRefreshTimer?.cancel();
    if (!_scopeCurrent ||
        _accessSuspended ||
        !_newChatAccess ||
        _chat == null) {
      return;
    }
    final deadline = _chat!.access.expiresAt;
    if (deadline != null && !_visitChatEnded) {
      final delay = deadline.difference(DateTime.now());
      _accessDeadlineTimer = Timer(
        delay.isNegative ? Duration.zero : delay,
        () {
          if (!mounted || !_scopeCurrent) return;
          setState(() {
            _expiredAccessDeadline = deadline;
            _accessVerified = false;
            _stopComposing();
          });
          unawaited(
            _loadChat(silent: true, preserveScroll: true, accessOnly: true),
          );
        },
      );
    }
    // B06 owns new lifecycle events. Refresh while visible as a fallback;
    // every send remains server-authorized even before a checkout event arrives.
    _accessRefreshTimer = Timer(const Duration(seconds: 30), () {
      if (!_scopeCurrent) return;
      if (ModalRoute.of(context)?.isCurrent != true) {
        // A picker/menu may cover the chat when this fires. Keep the next
        // access check scheduled even if that route is dismissed without a send.
        _scheduleAccessChecks();
        return;
      }
      unawaited(
        _loadChat(silent: true, preserveScroll: true, accessOnly: true),
      );
    });
  }

  void _pauseNewChatAccess() {
    if (!_newChatAccess) return;
    setState(() {
      _accessVerified = false;
      _stopComposing();
    });
  }

  void _denyChatWrite(Object error) {
    if (!mounted || !_scopeCurrent) return;
    setState(() {
      _accessVerified = false;
      _chat = _chat?.copyWith(canSendMessages: false);
      _stopComposing();
    });
    unawaited(_loadChat(silent: true, preserveScroll: true, accessOnly: true));
  }

  /// Effective chat id: widget.chatId or set after createChat on first send.
  String? _chatId;
  bool _loading = true;
  String? _error;
  String? _currentUserId;
  bool _loadingMore = false;
  bool _hasReachedEndOfMessages = false;
  bool _messageListReady = false;
  // Jump-to-bottom FAB: yukarı kaydırınca beliren, okunmamış rozetli aşağı-ok.
  bool _showJumpToBottom = false;
  int _unreadWhileScrolledUp = 0;
  bool _conversationReversed = true;
  // "Unread messages" ayracı: ilk okunmamış mesajın id'si (bir kez hesaplanır).
  String? _firstUnreadMessageId;
  bool _unreadDividerResolved = false;
  final Set<String> _deletingMessageIds = <String>{};
  StreamSubscription<ChatRealtimeEnvelope>? _realtimeEventsSub;
  StreamSubscription<ChatRealtimeConnectionState>? _realtimeStateSub;
  Timer? _typingStartDebounce;
  Timer? _typingStopDebounce;
  Timer? _remoteTypingTimeout;
  Timer? _readReceiptDebounce;
  Timer? _activeChatRefreshTimer;
  Timer? _floatingDateHideTimer;
  DateTime? _lastCursor;
  bool _typingStartSent = false;
  bool _isOtherTyping = false;
  bool _isOtherOnline = false;
  bool _isSocketConnected = false;
  bool _isSocketReconnecting = false;
  int _localMessageCounter = 0;
  static const Duration _messageEditWindow = Duration(minutes: 15);
  static const String _recentReactionEmojisKey = 'recent_reaction_emojis';

  // Mesaj balonlarının ekrandaki gerçek pozisyonunu yakalamak için
  // (uzun basma overlay'inde "aynı yerde" vurgulama yapabilmek amacıyla).
  final Map<String, GlobalKey> _bubbleKeys = {};
  GlobalKey _keyFor(String id) =>
      _bubbleKeys.putIfAbsent(id, () => GlobalKey());
  final Map<String, GlobalKey> _messageItemKeys = {};
  GlobalKey _itemKeyFor(String id) =>
      _messageItemKeys.putIfAbsent(id, () => GlobalKey());
  String? _floatingDateText;
  bool _showFloatingDate = false;

  /// Alıntı balonuna dokununca zıplanan orijinal mesaj kısa süre vurgulanır.
  String? _highlightedMessageId;
  StreamSubscription<String>? _cacheChangesSub;
  int _chatLoadRequest = 0;
  bool _markReadInFlight = false;
  final Map<String, String> _confirmedImagePreviews = {};
  final Map<String, String> _confirmedDocumentPreviews = {};
  final ChatPdfPreviewService _pdfPreviews = ChatPdfPreviewService();
  bool _openingDocument = false;

  // Reply: alıntı balonu için görünür metne referans satırı gömülür VE yapısal
  // reply_to_id gönderilir (balona dokununca orijinale zıplamak için).
  ChatMessage? _replyingTo;
  bool _forwardSelectionMode = false;
  final Set<String> _forwardSelectedMessageIds = <String>{};

  @override
  void initState() {
    super.initState();
    // Capture before the first asynchronous read, never after an account switch.
    _accountScope = _currentAccountScope;
    FriendshipChanges.changes.addListener(_onFriendshipChanged);
    WidgetsBinding.instance.addObserver(this);
    debugPrint('💬 [Detail] Listener baglaniyor');
    _chatId = _normalizeChatId(widget.chatId);
    _cacheChangesSub = _repo.cacheChanges.listen((id) {
      if (!_scopeCurrent || id != _chatId) return;
      final cached = _repo.cachedChat(id);
      if (cached == null) return;
      if (!cached.permitsSendingAt(DateTime.now())) {
        setState(() {
          _accessVerified = false;
          _chat = _chat?.copyWith(canSendMessages: false);
          _stopComposing();
        });
      }
      final visibleIds = _chat?.messages.map((m) => m.id).toSet() ?? <String>{};
      final shouldScroll = _isNearBottom();
      for (final message in cached.messages) {
        if (!visibleIds.contains(message.id)) {
          _mergeOrInsertMessage(message, shouldScroll: shouldScroll);
        }
      }
    });
    _bindRealtimeStreams();
    _loadCurrentUser();
    _scrollController.addListener(_onScroll);
    if (_chatId != null) {
      final cachedChat = _repo.cachedChat(_chatId!);
      if (cachedChat != null) {
        _chat = cachedChat;
        _loading = false;
        _messageListReady = true;
        _isOtherOnline = cachedChat.otherUser?.isOnline ?? false;
        _refreshCursorFromMessages(cachedChat.messages);
      }
      _loadChat(silent: cachedChat != null);
      unawaited(_connectRealtimeIfPossible());
    } else {
      setState(() {
        _loading = false;
        _messageListReady = true;
      });
    }
  }

  bool _viewingProfile = false;
  String? _lastRelationshipEvent;

  void _onFriendshipChanged() {
    final change = FriendshipChanges.changes.value;
    if (!mounted || !_scopeCurrent || change == null) return;
    final target = widget.otherUserId.isNotEmpty
        ? widget.otherUserId
        : _chat?.otherUser?.id;
    final peer = change.invalidatedPeer ?? change.userId;
    if (peer.isNotEmpty &&
        target != null &&
        target.isNotEmpty &&
        peer != target) {
      return;
    }
    _lastRelationshipEvent = change.eventId;
    setState(() {
      _accessVerified = false;
      _chat = _chat?.copyWith(isActive: false, canSendMessages: false);
      _stopComposing();
    });
    unawaited(_loadChat(silent: true, preserveScroll: true, accessOnly: true));
  }

  @override
  void dispose() {
    FriendshipChanges.changes.removeListener(_onFriendshipChanged);
    _pdfPreviews.dispose();
    _accessDeadlineTimer?.cancel();
    _accessRefreshTimer?.cancel();
    _cacheChangesSub?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    debugPrint('💬 [Detail] Listener temizleniyor');
    final cid = _chatId;
    if (cid != null && cid.isNotEmpty) {
      PushManager.instance.markChatHidden(cid);
      debugPrint('💬 [Detail] chat.leave => $cid');
      _realtime.leaveChat(cid);
    }
    _typingStartDebounce?.cancel();
    _typingStopDebounce?.cancel();
    _remoteTypingTimeout?.cancel();
    _readReceiptDebounce?.cancel();
    _activeChatRefreshTimer?.cancel();
    _floatingDateHideTimer?.cancel();
    _realtimeEventsSub?.cancel();
    _realtimeStateSub?.cancel();
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    _messageController.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!mounted || !_scopeCurrent) return;
    final cid = _chatId;
    if (state == AppLifecycleState.resumed) {
      _accessSuspended = false;
      if (cid != null && cid.isNotEmpty) {
        PushManager.instance.markChatVisible(cid);
      }
      unawaited(_connectRealtimeIfPossible());
      // Resume sonrası yeni mesajları GÜVENİLİR şekilde göster:
      // - Kullanıcı en alttaysa (son mesajları okuyorsa) → tam sessiz yeniden
      //   yükleme: getChat en güncel mesajları kesin getirir, okundu işaretler,
      //   alta kaydırır. (Kırılgan artımlı catch-up'a bel bağlamaz.)
      // - Yukarıda geçmiş okuyorsa → görünümü zıplatmadan artımlı catch-up.
      if (_newChatAccess) {
        _pauseNewChatAccess();
        unawaited(_loadChat(silent: true, preserveScroll: true));
      } else if (_isNearBottom()) {
        unawaited(_loadChat(silent: true));
      } else {
        unawaited(_catchUpMessages());
      }
      return;
    }
    final shouldClearActiveChat =
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached ||
        state == AppLifecycleState.hidden;
    if (shouldClearActiveChat && cid != null && cid.isNotEmpty) {
      setState(() {
        _accessSuspended = true;
        _stopComposing();
      });
      _accessDeadlineTimer?.cancel();
      _accessRefreshTimer?.cancel();
      PushManager.instance.markChatHidden(cid);
      _realtime.leaveChat(cid);
      _activeChatRefreshTimer?.cancel();
      _activeChatRefreshTimer = null;
    }
  }

  @override
  void didChangeMetrics() {
    super.didChangeMetrics();
    if (!mounted) return;
    _scrollToBottom(animated: true);
  }

  /// widget.otherUserId bildirimden boş gelirse yüklenen chat'ten kullan.
  /// Başlıktaki isme/avatara dokununca karşı kullanıcının profilini açar.
  Future<void> _openOtherProfile() async {
    if (!mounted || !_scopeCurrent) return;
    final userId = _effectiveOtherUserId;
    if (userId.isEmpty) return;
    _viewingProfile = true;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ProfilePreviewPage(
          userId: userId,
          userName: widget.otherName,
          userPhoto: widget.otherPhotoUrl.isNotEmpty
              ? widget.otherPhotoUrl
              : null,
          chatIdHint: _chatId,
          verifyVisitOnOpen: _newChatAccess,
          isMatchedHint:
              _chat?.isActive == true &&
              (!_newChatAccess ||
                  _chat?.access.kind == ChatAccessKind.connection),
          hideVenueInfo: true,
        ),
      ),
    );
    _viewingProfile = false;
    // Profilde block/unblock yapılmış olabilir — dönünce sohbet durumunu
    // (canSendMessages / isBlocked) tazele ki input doğru kilitlensin.
    if (_scopeCurrent) {
      _pauseNewChatAccess();
      unawaited(
        _loadChat(silent: true, preserveScroll: true, accessOnly: true),
      );
    }
  }

  String get _effectiveOtherUserId => widget.otherUserId.isNotEmpty
      ? widget.otherUserId
      : (_chat?.displayOtherUser?.id ?? '');

  bool _isMessageSentByMe(ChatMessage message) {
    if (message.isMe != null) return message.isMe!;

    final currentUserId = _currentUserId;
    if (currentUserId != null && currentUserId.isNotEmpty) {
      return message.isSentByMe(currentUserId);
    }

    final otherUserId = _effectiveOtherUserId;
    final senderId = message.senderId;
    if (senderId == null || senderId.isEmpty || otherUserId.isEmpty) {
      return false;
    }
    return senderId != otherUserId;
  }

  void _bindRealtimeStreams() {
    _realtimeEventsSub = _realtime.events.listen(_handleRealtimeEvent);
    _realtimeStateSub = _realtime.connectionState.listen((state) {
      if (!mounted || !_scopeCurrent) return;
      setState(() {
        _isSocketConnected = state == ChatRealtimeConnectionState.connected;
        _isSocketReconnecting =
            state == ChatRealtimeConnectionState.reconnecting;
      });
    });
  }

  void _onScroll() {
    _updateFloatingDateForScroll();
    _updateJumpToBottomVisibility();
    if (!_messageListReady ||
        _loadingMore ||
        _loading ||
        _chat == null ||
        _hasReachedEndOfMessages) {
      return;
    }
    final position = _scrollController.position;
    if (position.pixels >= position.maxScrollExtent - 100) {
      _loadMoreMessages();
    }
  }

  void _updateFloatingDateForScroll() {
    if (!_scrollController.hasClients || _chat == null) return;
    final messages = List<ChatMessage>.from(_chat!.messages)
      ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
    if (messages.isEmpty) return;

    final threshold = MediaQuery.of(context).padding.top + kToolbarHeight + 28;
    ChatMessage? visibleMessage;
    for (final message in messages) {
      final itemContext = _messageItemKeys[message.id]?.currentContext;
      if (itemContext == null) continue;
      final box = itemContext.findRenderObject() as RenderBox?;
      if (box == null || !box.attached) continue;
      final position = box.localToGlobal(Offset.zero);
      if (position.dy + box.size.height >= threshold) {
        visibleMessage = message;
        break;
      }
    }
    visibleMessage ??= messages.last;

    final nextText = _formatDateSeparator(visibleMessage.createdAt);
    if (_floatingDateText != nextText || !_showFloatingDate) {
      setState(() {
        _floatingDateText = nextText;
        _showFloatingDate = true;
      });
    }

    _floatingDateHideTimer?.cancel();
    _floatingDateHideTimer = Timer(const Duration(milliseconds: 1200), () {
      if (!mounted) return;
      if (_scrollController.hasClients &&
          _scrollController.position.isScrollingNotifier.value) {
        return;
      }
      setState(() => _showFloatingDate = false);
    });
  }

  void _scrollToBottom({bool animated = false}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scrollController.hasClients) return;
      const target = 0.0;
      if (animated) {
        final distance = _scrollController.offset.abs();
        if (distance > 0 && distance < 600) {
          _scrollController.animateTo(
            target,
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOut,
          );
          return;
        }
      }
      _scrollController.jumpTo(target);
    });
  }

  // Composer (input/banner) Column'da liste ile KARDEŞ; listeyi örtmüyor.
  // Bu yüzden listeye composer yüksekliği kadar alt boşluk EKLENMEZ — aksi
  // halde klavye açıkken son mesaj ile klavye arasında büyük boşluk oluşur.
  // Klavye zaten resizeToAvoidBottomInset ile ele alınıyor; sadece küçük bir
  // nefes payı yeterli.
  double _messageListBottomPadding() => 12;

  /// Sabit fotoğraf çerçevesi (dikey/kare/yatay); fotoğraf çerçeveyi
  /// dolduracak şekilde yakınlaştırılır. Bkz. [chatMediaFrameSize].
  Size _messageImagePreviewSize({int? imageWidth, int? imageHeight}) =>
      chatMediaFrameSize(
        MediaQuery.sizeOf(context),
        imageWidth: imageWidth,
        imageHeight: imageHeight,
      );

  double _estimatedMessageHeight(ChatMessage message) {
    if (_hasImageMedia(message)) {
      return _messageImagePreviewSize(
            imageWidth: message.imageWidth,
            imageHeight: message.imageHeight,
          ).height +
          8 +
          12;
    }
    if (message.messageType == 'file') {
      // Bilgi paneli (~62) + saat satırı (~22) + balon boşlukları (~13);
      // PDF'te üstte sabit önizleme alanı da var.
      return isChatPdf(message.fileName ?? '')
          ? ChatDocumentCard.previewHeight + 97
          : 97;
    }
    if (message.messageType == 'venue') return 305;

    final body = _visibleMessageBody(message.text ?? '');
    final lineCount = (body.length / 34).ceil().clamp(1, 8);
    final replyPreviewExtra = _parseReplyMessage(message.text ?? '') != null
        ? 58
        : 0;
    return 34 + (lineCount * 22) + replyPreviewExtra + 12;
  }

  bool _shouldTopAlignConversation(
    List<ChatMessage> orderedMessages,
    double viewportHeight,
  ) {
    if (_loadingMore ||
        orderedMessages.isEmpty ||
        orderedMessages.length > 12) {
      return false;
    }

    var estimatedHeight = 14.0 + _messageListBottomPadding();
    DateTime? previousDate;
    for (final message in orderedMessages) {
      if (previousDate == null ||
          !_isSameDay(previousDate, message.createdAt)) {
        estimatedHeight += 56;
      }
      estimatedHeight += _estimatedMessageHeight(message);
      previousDate = message.createdAt;
    }

    return estimatedHeight < viewportHeight - 18;
  }

  Future<void> _loadCurrentUser() async {
    try {
      final me = await AuthRepository().getMe();
      if (!mounted || !_scopeCurrent) return;
      setState(() {
        _currentUserId = me['id'] as String?;
      });
    } catch (_) {}
  }

  /// Boş string veya sadece boşluk gelen chatId'yi yok say.
  String? _normalizeChatId(String? id) {
    if (id == null) return null;
    final t = id.trim();
    return t.isEmpty ? null : t;
  }

  String _nextClientMessageId() {
    _localMessageCounter += 1;
    final random = Random.secure();
    String hex(int length) {
      const chars = '0123456789abcdef';
      return List<String>.generate(
        length,
        (_) => chars[random.nextInt(chars.length)],
      ).join();
    }

    final timePart = DateTime.now().microsecondsSinceEpoch
        .toRadixString(16)
        .padLeft(12, '0');
    final counterPart = _localMessageCounter.toRadixString(16).padLeft(4, '0');
    // UUID-benzeri format: 8-4-4-4-12
    return '${hex(8)}-${hex(4)}-4${hex(3)}-${hex(4)}-$timePart$counterPart';
  }

  DateTime? _parseIsoDateTime(dynamic value) {
    if (value == null) return null;
    return DateTime.tryParse(value.toString());
  }

  String? _readStringField(Map<String, dynamic> map, List<String> keys) {
    for (final key in keys) {
      final value = map[key];
      final text = value?.toString().trim();
      if (text != null && text.isNotEmpty) return text;
    }
    return null;
  }

  void _touchCursor(DateTime? ts) {
    if (ts == null) return;
    if (_lastCursor == null || ts.isAfter(_lastCursor!)) {
      _lastCursor = ts;
    }
  }

  void _refreshCursorFromMessages(List<ChatMessage> messages) {
    for (final message in messages) {
      _touchCursor(message.createdAt);
    }
  }

  Future<void> _connectRealtimeIfPossible() async {
    final cid = _chatId;
    if (!_scopeCurrent || _accessSuspended || cid == null || cid.isEmpty) {
      return;
    }
    final token = await SecureStorage.getAccessToken();
    if (!mounted || !_scopeCurrent || _accessSuspended) return;
    if (token == null || token.isEmpty) return;
    await _realtime.connectWithToken(token: token);
    if (!mounted || !_scopeCurrent || _accessSuspended || _chatId != cid) {
      return;
    }
    debugPrint('💬 [Detail] chat.join => $cid');
    PushManager.instance.markChatVisible(cid);
    _realtime.joinChat(cid);
    _startActiveChatRefresh(cid);
  }

  Future<void> _markDisplayedChatRead(String cid) async {
    if (!mounted ||
        !_scopeCurrent ||
        _accessSuspended ||
        _chatId != cid ||
        _markReadInFlight ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    _markReadInFlight = true;
    try {
      await _repo.markChatRead(cid);
    } catch (_) {
      // Keep loaded messages usable; resume/next refresh retries the read.
    } finally {
      _markReadInFlight = false;
    }
  }

  void _startActiveChatRefresh(String cid) {
    _activeChatRefreshTimer?.cancel();
    _activeChatRefreshTimer = Timer.periodic(const Duration(seconds: 45), (_) {
      if (!mounted || !_scopeCurrent || _accessSuspended) return;
      PushManager.instance.markChatVisible(cid);
      _realtime.joinChat(cid);
    });
  }

  // A read receipt or presence event may advance the socket cursor past a
  // delivery we missed. Only confirmed messages establish the recovery point.
  DateTime? get _lastConfirmedMessageAt {
    DateTime? latest;
    for (final m in _chat!.messages) {
      if (m.id.startsWith('temp-')) continue;
      if (latest == null || m.createdAt.isAfter(latest)) latest = m.createdAt;
    }
    return latest;
  }

  Future<void> _catchUpMessages() async {
    final cid = _chatId;
    if (!_scopeCurrent || cid == null || cid.isEmpty) return;

    try {
      // Kaydırmadan önce kullanıcı en altta (son mesajları okurken) mıydı?
      // Öyleyse resume'da yeni mesajları görünür kılmak için alta kaydırırız;
      // yukarıda geçmişi okuyorsa görünümü zıplatmayız (WhatsApp davranışı).
      final wasAtBottom = _isNearBottom();
      var insertedAny = false;

      final since = _newChatAccess ? _lastConfirmedMessageAt : _lastCursor;
      String? cursor = since?.toUtc().toIso8601String();
      var loops = 0;
      while (loops < 6) {
        loops += 1;
        final page = await _repo.getMessagesSince(
          cid,
          cursor: cursor,
          limit: 100,
        );
        if (!mounted || !_scopeCurrent || _chatId != cid) return;
        if (page.items.isEmpty) break;
        for (final message in page.items) {
          final before = _chat?.messages.length ?? 0;
          _mergeOrInsertMessage(message, shouldScroll: false);
          if ((_chat?.messages.length ?? 0) > before) insertedAny = true;
        }
        if (page.nextCursor == null || page.nextCursor!.isEmpty) break;
        cursor = page.nextCursor;
        _touchCursor(_parseIsoDateTime(page.nextCursor));
      }

      // Yeni mesaj geldiyse ve kullanıcı zaten en alttaysa → alta kaydır ki
      // resume sonrası yeni mesajlar ekranda görünsün.
      if (insertedAny && wasAtBottom && mounted) {
        _scrollToBottom(animated: true);
      }
    } catch (_) {}
  }

  /// Reversed listede "en yeni" (görsel dip) offset≈0'dır. 150px'den fazla
  /// yukarıdaysa jump-to-bottom FAB'ı göster; dibe dönünce gizle + okunmamış
  /// sayacını sıfırla.
  void _updateJumpToBottomVisibility() {
    if (!_scrollController.hasClients) return;
    final atNewest = !_conversationReversed || _scrollController.offset <= 150;
    final show = _conversationReversed && !atNewest;
    if (show != _showJumpToBottom ||
        (atNewest && _unreadWhileScrolledUp != 0)) {
      setState(() {
        _showJumpToBottom = show;
        if (atNewest) _unreadWhileScrolledUp = 0;
      });
    }
  }

  /// Liste en alta yakın mı (son mesajlar görünüyor mu)?
  bool _isNearBottom() {
    if (!_scrollController.hasClients) return true;
    final pos = _scrollController.position;
    return (pos.maxScrollExtent - pos.pixels) < 200;
  }

  void _handleRealtimeEvent(ChatRealtimeEnvelope envelope) {
    if (!mounted || !_scopeCurrent) return;
    final payload = envelope.payload;
    final eventChatId = _readStringField(payload, const ['chatId', 'chat_id']);
    final activeChatId = _chatId;
    final isChatEvent =
        envelope.event.startsWith('message.') ||
        envelope.event == 'chat.updated' ||
        envelope.event == 'chat.read' ||
        envelope.event.startsWith('typing.');

    if (isChatEvent &&
        activeChatId != null &&
        eventChatId != null &&
        eventChatId != activeChatId) {
      return;
    }

    _touchCursor(
      _parseIsoDateTime(
        payload['serverTimestamp'] ?? payload['server_timestamp'],
      ),
    );

    switch (envelope.event) {
      case 'socket.reconnected':
        if (_newChatAccess) {
          _pauseNewChatAccess();
          unawaited(
            _loadChat(silent: true, preserveScroll: true, accessOnly: true),
          );
        }
        unawaited(_catchUpMessages());
        return;
      case 'message.created':
        final rawMessage = payload['message'];
        if (rawMessage is! Map) return;
        final message = ChatMessage.fromJson(
          Map<String, dynamic>.from(rawMessage),
        );
        _mergeOrInsertMessage(message);
        if (!_isMessageSentByMe(message)) {
          // A delivered message ends the peer's typing indicator. Failed
          // sends and older clients still have the timeout/stop fallback.
          _remoteTypingTimeout?.cancel();
          if (_isOtherTyping) setState(() => _isOtherTyping = false);
          _scheduleReadReceipt();
          // Kullanıcı yukarıda geçmişi okuyorsa yeni gelen mesajı FAB rozetinde say.
          if (_conversationReversed &&
              _scrollController.hasClients &&
              _scrollController.offset > 150) {
            setState(() => _unreadWhileScrolledUp += 1);
          }
        }
        return;
      case 'message.updated':
        final rawUpdated = payload['message'];
        if (rawUpdated is! Map) return;
        // Sunucu edit eventinde kısmi alan gönderir (id/text/edited_at) —
        // mevcut mesajın üzerine merge et, komple değiştirme.
        final updatedMap = Map<String, dynamic>.from(rawUpdated);
        final updatedId = (updatedMap['id'] ?? '').toString();
        if (updatedId.isEmpty || _chat == null) return;
        final nextMessages = _chat!.messages.map((m) {
          if (m.id != updatedId) return m;
          return m.copyWith(
            text: updatedMap['text'] as String? ?? m.text,
            imageUrl: updatedMap['image_url'] as String? ?? m.imageUrl,
            editedAt: _parseIsoDateTime(updatedMap['edited_at']) ?? m.editedAt,
          );
        }).toList();
        setState(() => _chat = _chat!.copyWith(messages: nextMessages));
        return;
      case 'message.reaction':
        final messageId = _readStringField(payload, const [
          'messageId',
          'message_id',
        ]);
        final rawReactions = payload['reactions'];
        if (messageId == null || rawReactions is! List) return;
        _applyReactions(
          messageId,
          rawReactions
              .whereType<Map>()
              .map(
                (e) => MessageReaction.fromJson(Map<String, dynamic>.from(e)),
              )
              .where((r) => r.emoji.isNotEmpty)
              .toList(),
        );
        return;
      case 'message.deleted':
        final messageId = _readStringField(payload, const [
          'messageId',
          'message_id',
        ]);
        if (messageId == null || messageId.isEmpty) return;
        _removeMessageById(messageId);
        return;
      case 'chat.updated':
        // markChatRead also emits chat.updated for the unread badge. Reloading
        // on that list-only event creates a GET -> read -> update -> GET loop.
        // Access invalidations are explicitly tagged by the social lifecycle.
        final alreadyChecking =
            _lastRelationshipEvent != null &&
            payload['relationshipEventId'] == _lastRelationshipEvent;
        if (_newChatAccess &&
            payload['accessChanged'] == true &&
            !alreadyChecking) {
          _pauseNewChatAccess();
          unawaited(
            _loadChat(silent: true, preserveScroll: true, accessOnly: true),
          );
        }
        _touchCursor(
          _parseIsoDateTime(
            payload['lastMessageAt'] ?? payload['last_message_at'],
          ),
        );
        return;
      case 'chat.read':
        final userId = _readStringField(payload, const ['userId', 'user_id']);
        if (userId == null || userId != _effectiveOtherUserId) return;
        final readAt = _parseIsoDateTime(
          payload['readAt'] ?? payload['read_at'],
        );
        if (readAt == null) return;
        final idsRaw = payload['messageIds'] ?? payload['message_ids'];
        final readIds = idsRaw is List
            ? idsRaw.map((e) => e.toString()).toSet()
            : <String>{};
        if (readIds.isEmpty) return;
        _markMessagesRead(readIds, readAt);
        return;
      case 'presence.online':
      case 'presence.offline':
        final userId = _readStringField(payload, const ['userId', 'user_id']);
        if (userId == null || userId != _effectiveOtherUserId) return;
        if (!mounted) return;
        setState(() {
          _isOtherOnline = envelope.event == 'presence.online';
        });
        return;
      case 'typing.start':
        if (!mounted || !_canWrite) return;
        final userId = _readStringField(payload, const ['userId', 'user_id']);
        if (userId == null || userId != _effectiveOtherUserId) return;
        _remoteTypingTimeout?.cancel();
        setState(() => _isOtherTyping = true);
        _remoteTypingTimeout = Timer(const Duration(seconds: 4), () {
          if (!mounted) return;
          setState(() => _isOtherTyping = false);
        });
        return;
      case 'typing.stop':
        final userId = _readStringField(payload, const ['userId', 'user_id']);
        if (userId == null || userId != _effectiveOtherUserId) return;
        _remoteTypingTimeout?.cancel();
        setState(() => _isOtherTyping = false);
        return;
      default:
        return;
    }
  }

  void _removeMessageById(String messageId) {
    if (messageId.isEmpty || _chat == null) return;
    final next = _chat!.messages.where((m) => m.id != messageId).toList();
    setState(() {
      _chat = _chat!.copyWith(messages: next);
    });
    _repo.rememberChat(_chat!);
  }

  /// Stamp the given messages as read (per-message "Seen"), keeping the earliest
  /// read time already present. Called on a realtime chat.read event.
  void _markMessagesRead(Set<String> ids, DateTime readAt) {
    if (_chat == null || ids.isEmpty || !mounted) return;
    var changed = false;
    final next = _chat!.messages.map((m) {
      if (ids.contains(m.id) && m.readAt == null) {
        changed = true;
        return m.copyWith(readAt: readAt);
      }
      return m;
    }).toList();
    if (!changed) return;
    setState(() {
      _chat = _chat!.copyWith(messages: next);
    });
  }

  /// Mesajın reaction listesini yenile (realtime event ya da toggle sonucu).
  void _applyReactions(String messageId, List<MessageReaction> reactions) {
    if (_chat == null || messageId.isEmpty || !mounted) return;
    final next = _chat!.messages.map((m) {
      if (m.id != messageId) return m;
      return m.copyWith(reactions: reactions);
    }).toList();
    setState(() => _chat = _chat!.copyWith(messages: next));
  }

  void _mergeOrInsertMessage(ChatMessage incoming, {bool shouldScroll = true}) {
    final current = _chat;
    if (incoming.messageType == 'image' &&
        !incoming.id.startsWith('temp-') &&
        _isMessageSentByMe(incoming) &&
        incoming.clientMessageId != null &&
        current != null) {
      for (final pending in current.messages) {
        if (pending.id.startsWith('temp-') &&
            pending.clientMessageId == incoming.clientMessageId &&
            pending.imageUrl != null &&
            !pending.imageUrl!.startsWith('http')) {
          _confirmedImagePreviews[incoming.id] = pending.imageUrl!;
          break;
        }
      }
    }
    if (current == null) {
      setState(() {
        _chat = ChatDetail(
          id: _chatId ?? '',
          messages: [incoming],
          otherUser: ChatListItemUser(
            id: _effectiveOtherUserId,
            fullName: widget.otherName,
            photo: widget.otherPhotoUrl,
          ),
          participants: null,
        );
      });
      _touchCursor(incoming.createdAt);
      _repo.rememberChat(_chat!);
      if (shouldScroll) _scrollToBottom(animated: true);
      return;
    }

    final messages = List<ChatMessage>.from(current.messages);
    var replaced = false;
    for (var i = 0; i < messages.length; i++) {
      if (messages[i].id == incoming.id && incoming.id.isNotEmpty) {
        messages[i] = incoming;
        replaced = true;
        break;
      }
    }
    if (!replaced &&
        _isMessageSentByMe(incoming) &&
        incoming.clientMessageId != null &&
        incoming.clientMessageId!.isNotEmpty) {
      for (var i = 0; i < messages.length; i++) {
        if (messages[i].id.startsWith('temp-') &&
            messages[i].clientMessageId == incoming.clientMessageId) {
          messages[i] = incoming;
          replaced = true;
          break;
        }
      }
    }
    if (!replaced) {
      messages.add(incoming);
    }

    setState(() {
      _chat = current.copyWith(messages: messages);
    });
    _repo.rememberChat(_chat!);
    if (!incoming.id.startsWith('temp-')) _touchCursor(incoming.createdAt);
    if (shouldScroll) _scrollToBottom(animated: true);
  }

  /// Okundu bilgisini socket ile işaretle (kısa debounce ile ardışık mesajları
  /// birleştirir). Ekran mounted → kullanıcı mesajı görüyor demektir → anlık seen.
  void _scheduleReadReceipt() {
    final cid = _chatId;
    if (cid == null || cid.isEmpty) return;
    _readReceiptDebounce?.cancel();
    _readReceiptDebounce = Timer(const Duration(milliseconds: 250), () {
      if (!mounted) return;
      final id = _chatId;
      if (id == null || id.isEmpty) return;
      _realtime.sendChatRead(chatId: id);
    });
  }

  void _emitTypingStopIfNeeded() {
    final cid = _chatId;
    if (!_typingStartSent || cid == null || cid.isEmpty) return;
    _typingStartSent = false;
    _realtime.sendTypingStop(chatId: cid);
  }

  void _onMessageTextChanged(String raw) {
    if (!mounted || !_canWrite) return;
    final cid = _chatId;
    if (cid == null || cid.isEmpty) return;

    final hasText = raw.trim().isNotEmpty;
    if (!hasText) {
      _typingStartDebounce?.cancel();
      _typingStopDebounce?.cancel();
      _emitTypingStopIfNeeded();
      return;
    }

    if (!_typingStartSent) {
      _typingStartDebounce?.cancel();
      _typingStartDebounce = Timer(const Duration(milliseconds: 250), () {
        if (!mounted || !_canWrite) return;
        if (_messageController.text.trim().isEmpty) return;
        _typingStartSent = true;
        _realtime.sendTypingStart(chatId: cid);
      });
    }

    _typingStopDebounce?.cancel();
    _typingStopDebounce = Timer(const Duration(milliseconds: 1400), () {
      _emitTypingStopIfNeeded();
    });
  }

  Future<void> _loadChat({
    bool accessOnly = false,
    bool silent = false,
    bool preserveScroll = false,
  }) async {
    if (!mounted || !_scopeCurrent) return;
    final cid = _chatId;
    if (cid == null) return;
    final request = ++_chatLoadRequest;
    // A profile can trigger several invalidations. Keep writing locked and
    // verify once when the profile closes, instead of competing with its reads.
    if (_viewingProfile && silent) return;
    // A retry is in progress. Do not leave a second Refresh action enabled.
    if (_newChatAccess &&
        (_accessRefreshFailed ||
            _chat!.access.kind == ChatAccessKind.unavailable)) {
      setState(() {
        _accessVerified = false;
        _accessRefreshFailed = false;
      });
    }
    final isInitialLoad = _chat == null;
    // silent: mevcut mesajları ekranda tutarak arka planda tazele (resume'da
    // spinner flicker'ı olmasın). Sadece ilk yüklemede tam loading gösterilir.
    if (!silent || _chat == null) {
      setState(() {
        _loading = true;
        _error = null;
        if (isInitialLoad) _messageListReady = false;
      });
    }
    try {
      if (accessOnly && _newChatAccess && !_loading) {
        final snapshot = await _repo.getChatAccess(_chat!);
        if (!_scopeCurrent || request != _chatLoadRequest || _chat == null) {
          return;
        }
        if (!snapshot.state.access.isNew || snapshot.state.id != cid) {
          throw StateError('Missing social chat access');
        }
        setState(() {
          _chat = _chat!.withAccessFrom(snapshot.state);
          _accessVerified = true;
          _accessRefreshFailed = false;
          if (!_canWrite) {
            _isOtherOnline = false;
            _stopComposing();
          }
        });
        _scheduleAccessChecks();
        // Recover missed deliveries without fetching history on every poll.
        final last = snapshot.lastMessageAt;
        final confirmed = _lastConfirmedMessageAt;
        if (last != null && (confirmed == null || last.isAfter(confirmed))) {
          unawaited(_catchUpMessages());
        }
        return;
      }
      // Reading messages must not wait for the separate multi-query read receipt.
      final timer = Stopwatch()..start();
      var detail = await _repo.getChat(cid, markRead: false, take: 30);
      if (kDebugMode) {
        debugPrint('[Perf] chat_open ${timer.elapsedMilliseconds}ms');
      }
      if (!_scopeCurrent || request != _chatLoadRequest) return;
      if (detail.id != cid) throw StateError('Conversation response mismatch');
      if ((widget.requireSocialAccess || _newChatAccess) &&
          !detail.access.isNew) {
        detail = detail.copyWith(
          access: const ChatAccessSnapshot.unavailable(),
          canSendMessages: false,
        );
      }
      setState(() {
        // Per-message read_at is carried on each message, so "Seen" persists
        // across reopens with no extra hydration.
        final pending =
            _chat?.messages
                .where(
                  (m) =>
                      m.id.startsWith('temp-') &&
                      !detail.messages.any(
                        (confirmed) =>
                            m.clientMessageId != null &&
                            _isMessageSentByMe(confirmed) &&
                            confirmed.clientMessageId == m.clientMessageId,
                      ),
                )
                .toList() ??
            <ChatMessage>[];
        final oldestFresh = detail.messages.isEmpty
            ? null
            : detail.messages
                  .map((m) => m.createdAt)
                  .reduce((a, b) => a.isBefore(b) ? a : b);
        final history = preserveScroll && oldestFresh != null
            ? (_chat?.messages
                      .where(
                        (m) =>
                            !m.id.startsWith('temp-') &&
                            m.createdAt.isBefore(oldestFresh) &&
                            !detail.messages.any((fresh) => fresh.id == m.id),
                      )
                      .toList() ??
                  <ChatMessage>[])
            : <ChatMessage>[];
        _chat = detail.copyWith(
          messages: [...detail.messages, ...history, ...pending],
        );
        _accessVerified = true;
        _accessRefreshFailed = false;
        if (!_canWrite) _stopComposing();
        _loading = false;
        // Sunucudan gelen gerçek presence — sayfa yeni açıldığında henüz bir
        // realtime presence eventi gelmemiş olabilir, varsayılan "true" yanlış
        // gösterirdi.
        _isOtherOnline = detail.otherUser?.isOnline ?? false;
      });
      _refreshCursorFromMessages(detail.messages);
      _resolveUnreadDivider(detail.messages);
      _messageListReady = true;
      if (!preserveScroll) _scrollToBottom();
      _scheduleAccessChecks();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        unawaited(_markDisplayedChatRead(cid));
      });
    } catch (e) {
      debugPrint('❌ getChat error: $e');
      if (!_scopeCurrent || request != _chatLoadRequest) return;
      setState(() {
        if (_chat == null) _error = e.toString();
        _loading = false;
        if (_newChatAccess) {
          _accessVerified = false;
          _accessRefreshFailed = true;
          _stopComposing();
        }
      });
      _scheduleAccessChecks();
    }
  }

  /// İlk açılışta "Unread messages" ayracının konumunu bir kez hesaplar:
  /// sohbet listesinden gelen okunmamış sayısı kadar SON GELEN (karşı taraf)
  /// mesajın en eskisinin üstüne konur. Yalnızca ilk yükleme; sonradan gelen
  /// realtime mesajlar ayracı kaydırmaz.
  void _resolveUnreadDivider(List<ChatMessage> messages) {
    if (_unreadDividerResolved) return;
    _unreadDividerResolved = true;
    final count = widget.initialUnreadCount;
    if (count <= 0) return;
    final ordered = List<ChatMessage>.from(messages)
      ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
    // Yalnızca karşı tarafın mesajları okunmamış sayılır.
    final incoming = ordered.where((m) => !_isMessageSentByMe(m)).toList();
    if (incoming.length < count) return;
    _firstUnreadMessageId = incoming[incoming.length - count].id;
  }

  /// Pagination: load older messages when user scrolls to top using before_id.
  Future<void> _loadMoreMessages() async {
    final cid = _chatId;
    if (!_scopeCurrent ||
        cid == null ||
        _loadingMore ||
        _chat == null ||
        _hasReachedEndOfMessages) {
      return;
    }
    final messages = _chat!.messages;
    if (messages.isEmpty) {
      _hasReachedEndOfMessages = true;
      return;
    }
    final ordered = List<ChatMessage>.from(messages)
      ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
    final oldestId = ordered.first.id;

    setState(() => _loadingMore = true);
    try {
      final detail = await _repo.getChat(
        cid,
        markRead: false,
        beforeId: oldestId,
        take: 30,
      );
      if (!mounted || !_scopeCurrent) return;
      if (detail.id != cid) throw StateError('Conversation response mismatch');
      final existingIds = _chat!.messages.map((m) => m.id).toSet();
      final older = detail.messages
          .where((m) => !existingIds.contains(m.id))
          .toList();
      if (older.isEmpty) {
        if (mounted) {
          setState(() {
            _hasReachedEndOfMessages = true;
            _loadingMore = false;
          });
        }
        return;
      }
      final merged = [...older, ..._chat!.messages];
      if (mounted) {
        setState(() {
          _chat = _chat!.copyWith(messages: merged);
          _loadingMore = false;
        });
      }
    } catch (_) {
      if (mounted && _scopeCurrent) setState(() => _loadingMore = false);
    }
  }

  /// Instant send: the optimistic bubble is placed and the input is cleared
  /// synchronously, then the network round-trip runs in the background. The
  /// send button is never gated on the request — chat must feel immediate.
  /// Reads the intrinsic pixel size of an image file (best-effort). Returns
  /// (null, null) if it can't be decoded.
  Future<(int?, int?)> _decodeImageSize(File file) async {
    try {
      final bytes = await file.readAsBytes();
      final descriptor = await ImageDescriptor.encoded(
        await ImmutableBuffer.fromUint8List(bytes),
      );
      final w = descriptor.width;
      final h = descriptor.height;
      descriptor.dispose();
      if (w > 0 && h > 0) return (w, h);
    } catch (_) {}
    return (null, null);
  }

  void _sendMessage() {
    if (!mounted || !_canWrite) return;
    final rawText = _messageController.text.trim();
    if (rawText.isEmpty) return;
    final cid = _normalizeChatId(_chatId);
    if (cid == null) {
      unawaited(
        showPremiumErrorDialog(
          context,
          message:
              'This chat is not ready yet. Open the active conversation to send a message.',
        ),
      );
      return;
    }

    final replyTarget = _replyingTo;
    final text = replyTarget == null
        ? rawText
        : '${_replyQuoteLine(replyTarget)}\n$rawText';
    // Yapısal reply id: alıntı balonuna dokununca orijinale zıplamak için.
    final replyToId = replyTarget?.id;

    _messageController.clear();
    if (replyTarget != null) setState(() => _replyingTo = null);
    // Do not queue a separate typing.stop ahead of the message on the same
    // server-side relationship lock. The receiver handles message.created.
    _typingStartDebounce?.cancel();
    _typingStopDebounce?.cancel();
    _typingStartSent = false;

    final clientMessageId = _nextClientMessageId();
    final optimisticTempId = 'temp-$clientMessageId';
    _mergeOrInsertMessage(
      ChatMessage(
        id: optimisticTempId,
        messageType: 'text',
        text: text,
        imageUrl: null,
        createdAt: DateTime.now(),
        senderId: _currentUserId,
        isMe: true,
        clientMessageId: clientMessageId,
        replyToId: replyToId,
      ),
    );

    unawaited(
      _deliverMessage(cid, text, clientMessageId, optimisticTempId, replyToId),
    );
  }

  Future<void> _deliverMessage(
    String cid,
    String text,
    String clientMessageId,
    String optimisticTempId,
    String? replyToId,
  ) async {
    if (!mounted || !_canWrite) return;
    try {
      final sentMessage = await _repo.sendMessage(
        cid,
        messageType: 'text',
        text: text,
        clientMessageId: clientMessageId,
        replyToId: replyToId,
      );
      if (!mounted || !_scopeCurrent) return;
      _removeMessageById(optimisticTempId);
      _mergeOrInsertMessage(sentMessage);
    } catch (e) {
      debugPrint('❌ sendMessage error: $e');
      if (!mounted || !_scopeCurrent || cid != _chatId) return;
      // A socket acknowledgement or history refresh can win the HTTP race.
      if (_chat?.messages.any((m) => m.id == optimisticTempId) != true) return;
      // Blok / inaktif sohbet: retry işe yaramaz → balonu kaldır, metni geri ver,
      // sohbeti tazele (input kilitlensin) ve anlaşılır uyarı göster.
      if (_isBlockedOrInactiveError(e)) {
        final accountUnavailable = _isRecipientUnavailableError(e);
        _removeMessageById(optimisticTempId);
        _messageController.text = text;
        _denyChatWrite(e);
        await showPremiumErrorDialog(
          context,
          title: accountUnavailable
              ? 'Account unavailable'
              : 'Messaging paused',
          message: accountUnavailable
              ? 'This account can no longer receive new messages. You can still view your chat history.'
              : 'This chat is unavailable for new messages. Your chat history is still available.',
        );
        return;
      }
      // Diğer tüm hatalar (ağ/timeout/5xx/429): WhatsApp gibi balonu KORU ve
      // "başarısız" işaretle → kullanıcı kırmızı "!"ye dokunup tekrar gönderir.
      // Metin input'a geri atılmaz, dialog çıkmaz — mesaj "kaybolmaz".
      _markMessageFailed(optimisticTempId);
    }
  }

  /// Optimistik mesajı "gönderilemedi" işaretler (balon kalır).
  void _markMessageFailed(String messageId) {
    final chat = _chat;
    if (chat == null) return;
    final next = chat.messages
        .map((m) => m.id == messageId ? m.copyWith(sendFailed: true) : m)
        .toList();
    setState(() => _chat = chat.copyWith(messages: next));
  }

  /// Başarısız bir mesajı yeniden gönderir: aynı client_message_id ile (backend
  /// idempotent dedupe eder), balonu "gönderiliyor" durumuna alıp tekrar dener.
  Future<void> _retryFailedMessage(ChatMessage message) async {
    if (!mounted || !_canWrite) return;
    final cid = _normalizeChatId(_chatId);
    if (cid == null || !message.sendFailed) return;
    // "Gönderiliyor" durumuna al (kırmızı "!" kaybolsun).
    final chat = _chat;
    if (chat != null) {
      final next = chat.messages
          .map((m) => m.id == message.id ? m.copyWith(sendFailed: false) : m)
          .toList();
      setState(() => _chat = chat.copyWith(messages: next));
    }
    if (message.messageType == 'text') {
      unawaited(
        _deliverMessage(
          cid,
          message.text ?? '',
          message.clientMessageId ?? _nextClientMessageId(),
          message.id,
          message.replyToId,
        ),
      );
    }
  }

  /// Backend, block/inaktif sohbette 403 "cannot send messages while blocked"
  /// veya "Chat is not active" döndürür — bunları generic hatadan ayırır.
  bool _isBlockedOrInactiveError(Object e) {
    if (e is ApiException &&
        (e.statusCode == 403 ||
            e.statusCode == 404 ||
            e.data['errorCode'] == 'CHAT_READ_ONLY' ||
            e.data['errorCode'] == 'VISIT_ENDED')) {
      return true;
    }
    final s = e.toString().toLowerCase();
    return s.contains('block') ||
        s.contains('not active') ||
        s.contains('no longer friends') ||
        s.contains('403') ||
        s.contains('forbidden');
  }

  bool _isRecipientUnavailableError(Object e) {
    final s = e.toString().toLowerCase();
    return s.contains('recipient_account_unavailable') ||
        s.contains('cannot receive new messages');
  }

  /// Alıntı balonuna dokununca yapısal reply_to_id ile orijinal mesaja zıplar
  /// ve kısa bir vurgu (highlight) uygular. Hedef eski bir sayfadaysa önce o
  /// sayfalar yüklenir; ListView hedef satırı henüz oluşturmamışsa tahmini
  /// konumuna gidilerek satır oluşturulduktan sonra kesin hizalama yapılır.
  Future<void> _jumpToMessage(String messageId) async {
    final targetId = messageId.trim();
    if (targetId.isEmpty || _chat == null) return;

    var containsTarget = _chat!.messages.any((m) => m.id == targetId);
    var pagesLoaded = 0;
    while (!containsTarget && !_hasReachedEndOfMessages && pagesLoaded < 20) {
      final beforeCount = _chat!.messages.length;
      await _loadMoreMessages();
      if (!mounted || _chat == null) return;
      pagesLoaded += 1;
      containsTarget = _chat!.messages.any((m) => m.id == targetId);
      if (_chat!.messages.length == beforeCount) break;
    }
    if (!containsTarget || !mounted) return;

    await _revealMessageItem(targetId);
    if (!mounted) return;
    final ctx = _messageItemKeys[targetId]?.currentContext;
    if (ctx == null || !ctx.mounted) return;
    await Scrollable.ensureVisible(
      ctx,
      duration: const Duration(milliseconds: 320),
      curve: Curves.easeInOut,
      alignment: 0.3,
    );
    if (!mounted) return;
    setState(() => _highlightedMessageId = targetId);
    await Future.delayed(const Duration(milliseconds: 1300));
    if (mounted && _highlightedMessageId == targetId) {
      setState(() => _highlightedMessageId = null);
    }
  }

  /// `ListView.builder` ekran dışındaki mesajları üretmediği için doğrudan
  /// ensureVisible yeterli değildir. Gerçekte oluşturulmuş mesaj indekslerini
  /// izleyip hedefe doğru viewport adımlarıyla ilerler; dinamik balon yükseklikleri
  /// nedeniyle tahmini offset'in yanlış mesaja düşmesini önler.
  Future<void> _revealMessageItem(String messageId) async {
    if (_messageItemKeys[messageId]?.currentContext != null ||
        !_scrollController.hasClients ||
        _chat == null) {
      return;
    }

    final ordered = List<ChatMessage>.from(_chat!.messages)
      ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
    final rendered = _conversationReversed
        ? ordered.reversed.toList(growable: false)
        : ordered;
    final targetIndex = rendered.indexWhere(
      (message) => message.id == messageId,
    );
    if (targetIndex < 0) return;

    for (var attempt = 0; attempt < 120; attempt += 1) {
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted || _messageItemKeys[messageId]?.currentContext != null) {
        return;
      }
      if (!_scrollController.hasClients) return;

      final builtIndices = <int>[];
      for (var index = 0; index < rendered.length; index += 1) {
        if (_messageItemKeys[rendered[index].id]?.currentContext != null) {
          builtIndices.add(index);
        }
      }

      final position = _scrollController.position;
      if (builtIndices.isEmpty) {
        final fraction = rendered.length <= 1
            ? 0.0
            : targetIndex / (rendered.length - 1);
        _scrollController.jumpTo(
          (position.maxScrollExtent * fraction).clamp(
            position.minScrollExtent,
            position.maxScrollExtent,
          ),
        );
        continue;
      }

      final direction = targetIndex > builtIndices.last
          ? 1.0
          : targetIndex < builtIndices.first
          ? -1.0
          : 0.0;
      if (direction == 0) continue;

      final nextOffset =
          (position.pixels + direction * position.viewportDimension * 0.82)
              .clamp(position.minScrollExtent, position.maxScrollExtent);
      if ((nextOffset - position.pixels).abs() < 0.5) return;
      _scrollController.jumpTo(nextOffset);
    }
  }

  void _setReplyTarget(ChatMessage message) {
    if (!mounted || !_canWrite) return;
    if (!mounted) return;
    setState(() => _replyingTo = message);
  }

  void _cancelReply() {
    if (!mounted) return;
    setState(() => _replyingTo = null);
  }

  /// Alıntı balonunun GÖRÜNEN metnini üretir (gönderen etiketi + kısa alıntı),
  /// mesaj metnine gömülür. Zıplama ise ayrı taşınan yapısal reply_to_id ile
  /// yapılır — bu satır yalnızca görsel alıntıyı sağlar.
  String _replyQuoteLine(ChatMessage target) {
    final senderLabel = _isMessageSentByMe(target)
        ? 'You'
        : widget.otherName.split(' ').first;
    final snippet = target.messageType == 'image'
        ? '[Photo]'
        : target.messageType == 'file'
        ? '[Document]'
        : target.messageType == 'venue'
        ? '[Venue] ${target.venue?.name ?? ''}'.trim()
        : _visibleMessageBody(target.text ?? '');
    final compact = snippet.replaceAll(RegExp(r'\s+'), ' ');
    final trimmed = compact.length > 80
        ? '${compact.substring(0, 80)}...'
        : compact;
    return '↩️ $senderLabel: $trimmed';
  }

  /// Replying to an existing reply must quote the selected bubble's visible
  /// body, not copy its embedded quote again. This keeps reply chains flat,
  /// matching WhatsApp-style behaviour, and also cleans up legacy nested
  /// client-side quotes when users reply to them.
  String _visibleMessageBody(String rawMessage) {
    var visible = rawMessage.trim();
    for (var depth = 0; depth < 8; depth++) {
      final parsed = _parseReplyMessage(visible);
      if (parsed == null) break;
      visible = parsed.body.trim();
    }
    return visible;
  }

  /// WhatsApp tarzı mesaj seçme moduna gir: kullanıcı isterse ek mesajları da
  /// seçip alttaki forward barından hedef sohbetleri seçer.
  Future<void> _forwardMessage(ChatMessage message) {
    _enterForwardSelection(message);
    return Future.value();
  }

  void _enterForwardSelection(ChatMessage message) {
    HapticFeedback.selectionClick();
    setState(() {
      _forwardSelectionMode = true;
      _forwardSelectedMessageIds
        ..clear()
        ..add(message.id);
    });
  }

  void _exitForwardSelection() {
    setState(() {
      _forwardSelectionMode = false;
      _forwardSelectedMessageIds.clear();
    });
  }

  void _toggleForwardSelection(ChatMessage message) {
    setState(() {
      if (!_forwardSelectedMessageIds.add(message.id)) {
        _forwardSelectedMessageIds.remove(message.id);
      }
      if (_forwardSelectedMessageIds.isEmpty) {
        _forwardSelectionMode = false;
      }
    });
  }

  List<ChatMessage> _selectedForwardMessages() {
    final messages = _chat?.messages ?? const <ChatMessage>[];
    final selected =
        messages
            .where((m) => _forwardSelectedMessageIds.contains(m.id))
            .toList()
          ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
    return selected;
  }

  Future<void> _forwardSelectedMessages() async {
    if (!_scopeCurrent) return;
    final messages = _selectedForwardMessages();
    if (messages.isEmpty) return;
    final selection = await _openForwardRecipientSheet(messages);
    if (!mounted || !_scopeCurrent) return;
    _exitForwardSelection();
    if (selection == null) return;
    final (targets, note) = selection;
    if (targets.isEmpty) return;

    // Optimistik & hızlı: tek hedefte anında o sohbete geç. Teslimat arka
    // planda; kullanıcı gönderimin bitmesini beklemez.
    if (targets.length == 1) {
      _openForwardedChat(targets.first);
    }
    unawaited(_deliverForward(targets, messages, note));
  }

  /// Başka sohbete ilet: hedef sohbetleri seçtirir; SEÇİMİ döndürür (gönderim
  /// çağıran tarafta, arka planda yapılır).
  Future<(List<ChatListItem>, String)?> _openForwardRecipientSheet(
    List<ChatMessage> messages,
  ) async {
    // Sheet'i beklemeden hemen aç, sohbet listesi arka planda gelsin — önceden
    // burada `await`, ağ isteği bitene kadar sheet'in hiç açılmamasına (yani
    // "yavaş" hissine) yol açıyordu.
    final chatsFuture = _repo.getChats();

    final noteController = TextEditingController();
    final searchController = TextEditingController();
    final selectedIds = <String>{};
    var query = '';

    final targets = await showModalBottomSheet<List<ChatListItem>>(
      context: context,
      isScrollControlled: true,
      backgroundColor: _composerBackground,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (sheetContext) {
        return AnimatedBuilder(
          animation: FriendshipChanges.changes,
          builder: (_, _) => FutureBuilder<List<ChatListItem>>(
            future: chatsFuture,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return SizedBox(
                  height: 260,
                  child: Center(
                    child: CircularProgressIndicator(
                      color: AppTheme.brandPrimary,
                    ),
                  ),
                );
              }
              if (snapshot.hasError) {
                return SizedBox(
                  height: 200,
                  child: Center(
                    child: Text(
                      'Could not load chats.',
                      style: TextStyle(color: _mutedTextColor),
                    ),
                  ),
                );
              }
              final chats = (snapshot.data ?? const <ChatListItem>[])
                  // Bloklu sohbetlere mesaj gönderilemez → forward hedefi olarak
                  // hiç gösterme (mevcut sohbeti de listeden çıkar).
                  .where((c) => c.id != _chatId && _repo.canMessage(c))
                  .toList();
              if (chats.isEmpty) {
                return SizedBox(
                  height: 200,
                  child: Center(
                    child: Text(
                      'No other chats to forward to.',
                      style: TextStyle(color: _mutedTextColor),
                    ),
                  ),
                );
              }
              return StatefulBuilder(
                builder: (context, setSheetState) {
                  final filteredChats = chats.where((chat) {
                    final name = _forwardChatName(chat).toLowerCase();
                    final preview = (chat.lastMessagePreview ?? '')
                        .toLowerCase();
                    final q = query.trim().toLowerCase();
                    return q.isEmpty || name.contains(q) || preview.contains(q);
                  }).toList();
                  final selectedChats = chats
                      .where((chat) => selectedIds.contains(chat.id))
                      .toList();

                  void toggle(ChatListItem chat) {
                    setSheetState(() {
                      if (!selectedIds.add(chat.id)) {
                        selectedIds.remove(chat.id);
                      }
                    });
                  }

                  return FractionallySizedBox(
                    heightFactor: 0.94,
                    child: SafeArea(
                      child: Column(
                        children: [
                          Container(
                            margin: const EdgeInsets.only(top: 10, bottom: 2),
                            width: 40,
                            height: 4,
                            decoration: BoxDecoration(
                              color: _mutedTextColor.withValues(alpha: 0.35),
                              borderRadius: BorderRadius.circular(3),
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
                            child: Row(
                              children: [
                                _buildForwardCircleButton(
                                  icon: Icons.close_rounded,
                                  onPressed: () {
                                    FocusManager.instance.primaryFocus
                                        ?.unfocus();
                                    Navigator.pop(sheetContext);
                                  },
                                ),
                                const SizedBox(width: 4),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      ShaderMask(
                                        shaderCallback: (rect) =>
                                            const LinearGradient(
                                              colors: [
                                                AppColors.blue,
                                                AppColors.magenta,
                                              ],
                                            ).createShader(rect),
                                        child: const Text(
                                          'Forward to',
                                          style: TextStyle(
                                            color: Colors.white,
                                            fontSize: 19,
                                            fontWeight: FontWeight.w800,
                                            letterSpacing: -0.2,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        messages.length == 1
                                            ? '1 message selected'
                                            : '${messages.length} messages selected',
                                        style: TextStyle(
                                          color: _mutedTextColor,
                                          fontSize: 12.5,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                Container(
                                  padding: const EdgeInsets.all(9),
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: AppColors.blue.withValues(
                                      alpha: _isDarkMode ? 0.16 : 0.10,
                                    ),
                                  ),
                                  child: const Icon(
                                    Icons.forward_rounded,
                                    color: AppColors.blue,
                                    size: 20,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(18, 4, 18, 16),
                            child: TextField(
                              controller: searchController,
                              onChanged: (value) =>
                                  setSheetState(() => query = value),
                              style: TextStyle(
                                color: Theme.of(context).colorScheme.onSurface,
                                fontSize: 16,
                              ),
                              decoration: InputDecoration(
                                hintText: 'Search',
                                hintStyle: TextStyle(color: _mutedTextColor),
                                prefixIcon: Icon(
                                  Icons.search_rounded,
                                  color: _mutedTextColor,
                                ),
                                filled: true,
                                fillColor: _isDarkMode
                                    ? Colors.white.withValues(alpha: 0.1)
                                    : const Color(0xFFF0F4F8),
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 16,
                                  vertical: 14,
                                ),
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(26),
                                  borderSide: BorderSide(color: _dividerColor),
                                ),
                                enabledBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(26),
                                  borderSide: BorderSide(color: _dividerColor),
                                ),
                                focusedBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(26),
                                  borderSide: BorderSide(
                                    color: AppTheme.brandPrimary.withValues(
                                      alpha: 0.75,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                          Expanded(
                            child: ListView(
                              padding: const EdgeInsets.fromLTRB(18, 0, 18, 16),
                              children: [
                                _buildForwardSectionTitle('Recent chats'),
                                DecoratedBox(
                                  decoration: BoxDecoration(
                                    color: _isDarkMode
                                        ? Colors.white.withValues(alpha: 0.06)
                                        : Colors.white,
                                    borderRadius: BorderRadius.circular(22),
                                    border: Border.all(color: _dividerColor),
                                  ),
                                  child: Column(
                                    children: [
                                      for (
                                        var i = 0;
                                        i < filteredChats.length;
                                        i++
                                      )
                                        _buildForwardChatTile(
                                          filteredChats[i],
                                          selected: selectedIds.contains(
                                            filteredChats[i].id,
                                          ),
                                          showDivider:
                                              i != filteredChats.length - 1,
                                          onTap: () => toggle(filteredChats[i]),
                                        ),
                                      if (filteredChats.isEmpty)
                                        Padding(
                                          padding: const EdgeInsets.all(22),
                                          child: Text(
                                            'Sohbet bulunamadi.',
                                            style: TextStyle(
                                              color: _mutedTextColor,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                          AnimatedContainer(
                            duration: const Duration(milliseconds: 180),
                            padding: EdgeInsets.fromLTRB(
                              18,
                              selectedChats.isEmpty ? 0 : 12,
                              18,
                              selectedChats.isEmpty ? 0 : 14,
                            ),
                            decoration: BoxDecoration(
                              color: _composerBackground,
                              border: selectedChats.isEmpty
                                  ? null
                                  : Border(
                                      top: BorderSide(color: _dividerColor),
                                    ),
                            ),
                            child: selectedChats.isEmpty
                                ? const SizedBox.shrink()
                                : Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      SizedBox(
                                        height: 66,
                                        child: ListView.separated(
                                          scrollDirection: Axis.horizontal,
                                          padding: const EdgeInsets.only(
                                            bottom: 2,
                                          ),
                                          itemCount: selectedChats.length,
                                          separatorBuilder: (_, index) =>
                                              const SizedBox(width: 14),
                                          itemBuilder: (_, i) {
                                            final chat = selectedChats[i];
                                            final chatName = _forwardChatName(
                                              chat,
                                            );
                                            return _buildForwardSelectedChip(
                                              name: chatName,
                                              photoUrl:
                                                  chat
                                                      .getDisplayUser(
                                                        _currentUserId,
                                                      )
                                                      ?.photo ??
                                                  '',
                                              onRemove: () => toggle(chat),
                                            );
                                          },
                                        ),
                                      ),
                                      const SizedBox(height: 8),
                                      Row(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.end,
                                        children: [
                                          Expanded(
                                            child: TextField(
                                              controller: noteController,
                                              minLines: 1,
                                              maxLines: 3,
                                              style: TextStyle(
                                                color: Theme.of(
                                                  context,
                                                ).colorScheme.onSurface,
                                                fontSize: 15.5,
                                              ),
                                              decoration: InputDecoration(
                                                hintText: 'Add a message...',
                                                hintStyle: TextStyle(
                                                  color: _mutedTextColor,
                                                ),
                                                filled: true,
                                                fillColor: _isDarkMode
                                                    ? Colors.white.withValues(
                                                        alpha: 0.08,
                                                      )
                                                    : const Color(0xFFF0F4F8),
                                                border: OutlineInputBorder(
                                                  borderRadius:
                                                      BorderRadius.circular(24),
                                                  borderSide: BorderSide.none,
                                                ),
                                                contentPadding:
                                                    const EdgeInsets.symmetric(
                                                      horizontal: 18,
                                                      vertical: 13,
                                                    ),
                                              ),
                                            ),
                                          ),
                                          const SizedBox(width: 10),
                                          _buildForwardSendButton(
                                            count: selectedChats.length,
                                            onTap: () {
                                              // Odaklı not alanı hâlâ ağaçtayken
                                              // sheet pop + pushReplacement,
                                              // InheritedWidget teardown'ında
                                              // "_dependents.isEmpty" assert'ine
                                              // yol açıyordu. Önce klavyeyi kapat.
                                              FocusManager.instance.primaryFocus
                                                  ?.unfocus();
                                              Navigator.pop(
                                                sheetContext,
                                                selectedChats,
                                              );
                                            },
                                          ),
                                        ],
                                      ),
                                    ],
                                  ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              );
            },
          ),
        );
      },
    );
    final note = noteController.text.trim();
    // Sheet kapanış animasyonu bitene kadar TextField'lar hâlâ ağaçta kalabilir;
    // controller'ları hemen dispose etmek disposed-controller kullanımına ve
    // InheritedWidget teardown assert'ine yol açıyordu. Bir sonraki frame'de,
    // route tamamen ayrıldıktan sonra dispose et.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      searchController.dispose();
      noteController.dispose();
    });
    if (targets == null || targets.isEmpty) return null;
    // Gönderimi burada BEKLEMİYORUZ: seçimi döndür, çağıran taraf hedefe anında
    // geçip teslimatı arka planda yapsın (WhatsApp gibi anlık his).
    return (targets, note);
  }

  /// Seçilen hedeflere forward'u ARKA PLANDA teslim eder. Tek hedefte sayfa
  /// zaten o sohbete geçtiği için bu State dispose olabilir; bu yüzden context'e
  /// bağlı kalmadan (repo + kök navigator messenger) çalışır. Yalnızca hata
  /// olursa premium koyu bir toast gösterir; başarıda ekstra gösterge yok —
  /// açılan sohbet zaten geri bildirimdir.
  Future<void> _deliverForward(
    List<ChatListItem> targets,
    List<ChatMessage> messages,
    String note,
  ) async {
    final failures = <String>[];
    Object? firstError;
    await Future.wait(
      targets.map((target) async {
        try {
          _assertForwardAccess(target);
          await Future.wait(
            messages.map((message) => _sendForwardedMessage(target, message)),
          );
          if (note.isNotEmpty) {
            _assertForwardAccess(target);
            await _repo.sendMessage(target.id, messageType: 'text', text: note);
          }
        } catch (e) {
          firstError ??= e;
          failures.add(_forwardChatName(target));
        }
      }),
    );

    if (failures.isEmpty || _accountScope != _currentAccountScope) return;
    _showRootForwardError(
      _forwardErrorMessage(
        firstError,
        failedNames: failures,
        totalTargets: targets.length,
      ),
    );
  }

  /// Forward hatasını kullanıcı dostu İngilizce metne çevirir. Backend'in
  /// gerçek sebebini (eşleşme pasif / engel) korur, teknik jargonu gizler.
  String _forwardErrorMessage(
    Object? error, {
    required List<String> failedNames,
    required int totalTargets,
  }) {
    final raw = (error?.toString() ?? '').toLowerCase();
    final who = failedNames.length == 1 ? failedNames.first : null;

    if (isOfflineError(error)) {
      return "You're offline. Check your connection and try again.";
    }
    if (error is ApiException && error.data['errorCode'] == 'CHAT_READ_ONLY') {
      return who != null
          ? "This conversation with $who is read-only. The message wasn't sent."
          : "Some conversations are read-only, so the message wasn't sent.";
    }
    if (raw.contains('not active') || raw.contains('no longer friends')) {
      return who != null
          ? "You can't message $who anymore — you're no longer matched."
          : "Some chats are no longer active, so the message wasn't sent.";
    }
    if (raw.contains('cannot receive new messages') ||
        raw.contains('recipient_account_unavailable')) {
      return who != null
          ? "$who's account can no longer receive new messages."
          : "Some accounts can no longer receive new messages.";
    }
    if (raw.contains('block')) {
      return who != null
          ? "You can't message $who because of a block."
          : "Some messages couldn't be sent because of a block.";
    }
    if (failedNames.length == totalTargets) {
      return who != null
          ? "Couldn't send to $who. Please try again."
          : "Couldn't forward the message. Please try again.";
    }
    return "Couldn't send to ${failedNames.join(', ')}.";
  }

  /// Premium koyu (beyaz kart değil) floating hata toast'ı. Kök navigator
  /// context'i üzerinden gösterilir: forward sonrası bu sayfa başka sohbete
  /// geçip dispose olsa bile toast doğru yerde belirir.
  void _showRootForwardError(String message) {
    final ctx = navigatorKey.currentContext ?? (mounted ? context : null);
    if (ctx == null) return;
    final isDark = Theme.of(ctx).brightness == Brightness.dark;
    final messenger = ScaffoldMessenger.of(ctx);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        backgroundColor: Colors.transparent,
        elevation: 0,
        duration: const Duration(seconds: 4),
        margin: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        padding: EdgeInsets.zero,
        content: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF1C222E) : const Color(0xFF14161B),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: Colors.white.withValues(alpha: 0.06)),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.35),
                blurRadius: 20,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          child: Row(
            children: [
              Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: const Color(0xFFE85D55).withValues(alpha: 0.16),
                ),
                child: const Icon(
                  Icons.error_outline_rounded,
                  color: Color(0xFFF08A83),
                  size: 18,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  message,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    height: 1.3,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _openForwardedChat(ChatListItem target) {
    final user = target.getDisplayUser(_currentUserId);
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(
        builder: (_) => MessageDetailPage(
          chatId: target.id,
          otherUserId: user?.id ?? '',
          otherName: _forwardChatName(target),
          otherPhotoUrl: user?.photo ?? '',
        ),
      ),
    );
  }

  void _assertForwardAccess(ChatListItem target) {
    // Delivery intentionally survives the source route's replacement, but
    // never an account change or an expired/revoked destination permission.
    if (_accountScope != _currentAccountScope) {
      throw StateError('Account changed');
    }
    if (!_repo.canMessage(target)) {
      throw ApiException(
        statusCode: 403,
        data: {
          'errorCode': 'CHAT_READ_ONLY',
          'message': 'This conversation is read-only.',
        },
      );
    }
  }

  Future<void> _sendForwardedMessage(ChatListItem target, ChatMessage message) {
    _assertForwardAccess(target);
    final targetChatId = target.id;
    if (message.messageType == 'venue' && message.venueId != null) {
      return _repo.sendMessage(
        targetChatId,
        messageType: 'venue',
        venueId: message.venueId,
      );
    }
    if (message.messageType == 'image' && message.imageUrl != null) {
      return _repo.sendMessage(
        targetChatId,
        messageType: 'image',
        imageUrl: message.imageUrl,
        // Preserve the original size metadata when forwarding. Only the chat
        // thumbnail is cropped; the uploaded image itself stays unchanged.
        imageWidth: message.imageWidth,
        imageHeight: message.imageHeight,
      );
    }
    if (message.messageType == 'file' && message.fileUrl != null) {
      return _repo.sendMessage(
        targetChatId,
        messageType: 'file',
        fileUrl: message.fileUrl,
        fileName: message.fileName,
      );
    }
    return _repo.sendMessage(
      targetChatId,
      messageType: 'text',
      text: message.text ?? '',
    );
  }

  String _forwardChatName(ChatListItem chat) {
    final user = chat.getDisplayUser(_currentUserId);
    final name = user?.fullName?.trim();
    return name != null && name.isNotEmpty ? name : 'Unknown';
  }

  Widget _buildForwardSectionTitle(String title) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
      child: Text(
        title,
        style: TextStyle(
          color: _mutedTextColor,
          fontSize: 16,
          fontWeight: FontWeight.w800,
        ),
      ),
    );
  }

  Widget _buildForwardCircleButton({
    required IconData icon,
    required VoidCallback onPressed,
  }) {
    return SizedBox(
      width: 48,
      height: 48,
      child: DecoratedBox(
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: _isDarkMode
              ? Colors.white.withValues(alpha: 0.08)
              : const Color(0xFFF0F4F8),
          border: Border.all(color: _dividerColor),
        ),
        child: IconButton(
          icon: Icon(icon, color: Theme.of(context).colorScheme.onSurface),
          onPressed: onPressed,
        ),
      ),
    );
  }

  Widget _buildForwardChatTile(
    ChatListItem chat, {
    required bool selected,
    required bool showDivider,
    required VoidCallback onTap,
  }) {
    final user = chat.getDisplayUser(_currentUserId);
    final name = _forwardChatName(chat);
    final photo = user?.photo ?? '';
    final preview = chat.lastMessagePreview?.trim();
    return InkWell(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        color: selected
            ? AppColors.blue.withValues(alpha: _isDarkMode ? 0.10 : 0.06)
            : Colors.transparent,
        padding: const EdgeInsets.only(left: 12),
        child: Row(
          children: [
            _buildForwardAvatar(name: name, photoUrl: photo),
            const SizedBox(width: 14),
            Expanded(
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 11),
                decoration: BoxDecoration(
                  border: showDivider
                      ? Border(bottom: BorderSide(color: _dividerColor))
                      : null,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: Theme.of(context).colorScheme.onSurface,
                              fontSize: 17,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            preview != null && preview.isNotEmpty
                                ? preview
                                : 'Recent chat',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: _mutedTextColor,
                              fontSize: 13,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 160),
                      curve: Curves.easeOut,
                      width: 28,
                      height: 28,
                      margin: const EdgeInsets.only(right: 14),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: selected
                            ? const LinearGradient(
                                colors: [AppColors.blue, AppColors.blueLight],
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                              )
                            : null,
                        border: selected
                            ? null
                            : Border.all(
                                color: _mutedTextColor.withValues(alpha: 0.5),
                                width: 2,
                              ),
                        boxShadow: selected
                            ? [
                                BoxShadow(
                                  color: AppColors.blue.withValues(alpha: 0.35),
                                  blurRadius: 8,
                                  offset: const Offset(0, 2),
                                ),
                              ]
                            : null,
                      ),
                      child: selected
                          ? const Icon(
                              Icons.check_rounded,
                              color: Colors.white,
                              size: 18,
                            )
                          : null,
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildForwardAvatar({
    required String name,
    required String photoUrl,
    double radius = 25,
  }) {
    final hasPhoto = photoUrl.trim().isNotEmpty;
    final avatarColor = _avatarColor(name);
    final initial = name.trim().isNotEmpty ? name.trim()[0].toUpperCase() : '?';
    return CircleAvatar(
      radius: radius,
      backgroundColor: avatarColor.withValues(alpha: 0.18),
      backgroundImage: hasPhoto ? NetworkImage(photoUrl) : null,
      child: hasPhoto
          ? null
          : Text(
              initial,
              style: TextStyle(
                color: avatarColor,
                fontWeight: FontWeight.w800,
                fontSize: radius * 0.68,
              ),
            ),
    );
  }

  /// Alt bardaki seçili sohbet göstergesi: avatar + üstünde kaldır (x) rozeti,
  /// altında kısaltılmış isim. WhatsApp'ın "send to" barındaki chip'in premium
  /// hali.
  Widget _buildForwardSelectedChip({
    required String name,
    required String photoUrl,
    required VoidCallback onRemove,
  }) {
    final firstName = name.trim().split(RegExp(r'\s+')).first;
    return SizedBox(
      width: 52,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Stack(
            clipBehavior: Clip.none,
            children: [
              _buildForwardAvatar(name: name, photoUrl: photoUrl, radius: 21),
              Positioned(
                top: -2,
                right: -2,
                child: GestureDetector(
                  onTap: onRemove,
                  child: Container(
                    padding: const EdgeInsets.all(2),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: _composerBackground,
                    ),
                    child: const CircleAvatar(
                      radius: 8.5,
                      backgroundColor: Color(0xFF6B7280),
                      child: Icon(
                        Icons.close_rounded,
                        color: Colors.white,
                        size: 12,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            firstName,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: _mutedTextColor,
              fontSize: 11,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }

  /// Premium gradient gönder butonu: seçili sohbet sayısını rozet olarak
  /// gösterir, uygulamanın mavi kimliğiyle uyumlu.
  Widget _buildForwardSendButton({
    required int count,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        height: 48,
        padding: const EdgeInsets.symmetric(horizontal: 18),
        decoration: BoxDecoration(
          color: AppColors.blue,
          borderRadius: BorderRadius.circular(14),
          boxShadow: [
            BoxShadow(
              color: AppColors.blue.withValues(alpha: 0.30),
              blurRadius: 14,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.send_rounded, color: Colors.white, size: 19),
            if (count > 1) ...[
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.22),
                  borderRadius: BorderRadius.circular(11),
                ),
                child: Text(
                  '$count',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Future<void> _deleteMessage(ChatMessage message) async {
    final cid = _chatId;
    if (cid == null || _chat == null) return;
    if (_deletingMessageIds.contains(message.id)) return;

    final previous = _chat!;
    final reducedMessages = previous.messages
        .where((m) => m.id != message.id)
        .toList();
    setState(() {
      _deletingMessageIds.add(message.id);
      _chat = previous.copyWith(messages: reducedMessages);
    });

    try {
      await _repo.deleteMessage(cid, message.id);
      if (!mounted) return;
      setState(() {
        _deletingMessageIds.remove(message.id);
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _deletingMessageIds.remove(message.id);
        _chat = previous;
      });
      await showPremiumErrorDialog(
        context,
        message:
            'Message could not be deleted: ${e.toString().replaceAll(RegExp(r'^Exception:?\\s*'), '')}',
      );
    }
  }

  Future<bool> _confirmDeleteMessage() async {
    return showDestructiveConfirmationDialog(
      context,
      title: 'Delete this message?',
      message:
          'This message will be removed from the conversation for everyone. This action cannot be undone.',
      confirmLabel: 'Delete message',
      icon: Icons.delete_outline_rounded,
    );
  }

  static const List<String> _reactionEmojis = [
    '👍',
    '❤️',
    '😂',
    '😮',
    '😢',
    '🙏',
  ];

  /// WhatsApp tarzı uzun-basma overlay'i: arka plan blur+karartılır, seçilen
  /// balon kendi ekran konumunda net kalır, üstünde reaction barı, konuma göre
  /// üstte/altta aksiyon menüsü açılır. Geri tuşu/dışına dokunma kapatır.
  Future<void> _openMessageOverlay(ChatMessage message, bool isMe) async {
    final renderObject = _bubbleKeys[message.id]?.currentContext
        ?.findRenderObject();
    if (renderObject is! RenderBox || !renderObject.attached) return;
    final origin = renderObject.localToGlobal(Offset.zero);
    final size = renderObject.size;

    FocusManager.instance.primaryFocus?.unfocus();
    HapticFeedback.mediumImpact();

    final canEdit = _canEditMessage(message, isMe);
    final canCopy =
        message.messageType == 'text' && (message.text?.isNotEmpty ?? false);

    await showGeneralDialog<void>(
      context: context,
      barrierLabel: 'message-actions',
      barrierColor: Colors.transparent,
      barrierDismissible: true,
      transitionDuration: const Duration(milliseconds: 220),
      pageBuilder: (dialogContext, animation, secondaryAnimation) {
        return _MessageActionOverlay(
          animation: animation,
          bubbleOrigin: origin,
          bubbleSize: size,
          isMe: isMe,
          bubbleChild: _buildBubbleClone(message, isMe),
          reactionEmojis: _reactionEmojis,
          canInteract: _canWrite,
          myReaction: _myReactionOf(message)?.emoji,
          onReaction: (emoji) {
            Navigator.of(dialogContext).pop();
            unawaited(_toggleReaction(message, emoji));
          },
          onMoreReactions: () {
            Navigator.of(dialogContext).pop();
            unawaited(_showMoreReactionsPicker(message));
          },
          onReply: () {
            Navigator.of(dialogContext).pop();
            _setReplyTarget(message);
          },
          onForward: () {
            Navigator.of(dialogContext).pop();
            unawaited(_forwardMessage(message));
          },
          canCopy: canCopy,
          onCopy: () async {
            Navigator.of(dialogContext).pop();
            await Clipboard.setData(ClipboardData(text: message.text ?? ''));
          },
          canEdit: canEdit,
          onEdit: () {
            Navigator.of(dialogContext).pop();
            unawaited(_startEditMessage(message));
          },
          canDelete: isMe,
          onDelete: () async {
            Navigator.of(dialogContext).pop();
            final confirmed = await _confirmDeleteMessage();
            if (!confirmed) return;
            await _deleteMessage(message);
          },
          canReport: !isMe,
          onReport: () {
            Navigator.of(dialogContext).pop();
            unawaited(_openReportMessageSheet(message: message));
          },
        );
      },
      transitionBuilder: (ctx, animation, secondaryAnimation, child) => child,
    );
  }

  Future<void> _openSafetyActions() {
    FocusManager.instance.primaryFocus?.unfocus();
    final blockedByMe = _chat?.blockedByMe == true;
    return showUserActionsSheet(
      context,
      isBlocked: blockedByMe,
      onReport: () => unawaited(_openReportMessageSheet()),
      onToggleBlock: () =>
          unawaited(blockedByMe ? _unblockChatUser() : _blockChatUser()),
    );
  }

  Future<void> _openReportMessageSheet({ChatMessage? message}) async {
    final targetUserId = _effectiveOtherUserId;
    if (targetUserId.isEmpty || _safetyActionBusy) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _safetyActionBusy = true);
    try {
      final reported = await showReportUserSheet(
        context,
        targetUserId: targetUserId,
        messageId: message?.id,
        repository: widget.checkinRepository,
      );
      if (!mounted || !reported) return;
      if (message == null) _applySafetyBlock();
    } finally {
      if (mounted) setState(() => _safetyActionBusy = false);
    }
  }

  void _applySafetyBlock() {
    // Invalidate a pre-block refresh so it cannot re-enable the composer.
    _chatLoadRequest++;
    setState(() {
      _loading = false;
      _chat = (_chat ?? ChatDetail(id: _chatId ?? '', messages: [])).copyWith(
        isBlocked: true,
        blockedByMe: true,
        canSendMessages: false,
      );
    });
    unawaited(_loadChat(silent: true));
  }

  Future<void> _blockChatUser() async {
    final targetUserId = _effectiveOtherUserId;
    if (targetUserId.isEmpty || _safetyActionBusy) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _safetyActionBusy = true);
    try {
      final blocked = await confirmAndBlockUser(
        context,
        repository: widget.checkinRepository ?? CheckinRepository(),
        targetUserId: targetUserId,
      );
      if (blocked && mounted) _applySafetyBlock();
    } finally {
      if (mounted) setState(() => _safetyActionBusy = false);
    }
  }

  /// Sohbet, engel kalkınca arkadaşlık yenilemesiyle sunucudan tekrar yüklenir.
  Future<void> _unblockChatUser() async {
    final targetUserId = _effectiveOtherUserId;
    if (targetUserId.isEmpty || _safetyActionBusy) return;
    setState(() => _safetyActionBusy = true);
    try {
      await confirmAndUnblockUser(
        context,
        repository: widget.checkinRepository ?? CheckinRepository(),
        targetUserId: targetUserId,
      );
    } finally {
      if (mounted) setState(() => _safetyActionBusy = false);
    }
  }

  bool _canEditMessage(ChatMessage message, bool isMe) {
    if (!_canWrite) return false;
    if (!isMe) return false;
    if (message.messageType != 'text') return false;
    if ((message.text ?? '').trim().isEmpty) return false;
    if (message.id.startsWith('temp-')) return false;
    final sentAt = message.createdAt.toLocal();
    final age = DateTime.now().difference(sentAt);
    return !age.isNegative && age <= _messageEditWindow;
  }

  bool _hasImageMedia(ChatMessage message) =>
      message.messageType == 'image' &&
      (message.imageUrl != null || message.imageMedia?.canRefresh == true);

  bool _hasFileMedia(ChatMessage message) =>
      message.messageType == 'file' &&
      (message.fileUrl != null || message.fileMedia?.canRefresh == true);

  String _imageSource(ChatMessage message) =>
      message.imageUrl ?? message.imageMedia?.url ?? '';

  String _fileSource(ChatMessage message) =>
      message.fileUrl ?? message.fileMedia?.url ?? '';

  /// Overlay'de gösterilecek balonun görsel kopyası (aynı builder'lar, key yok
  /// — orijinal balonla GlobalKey çakışmasını önlemek için).
  Widget _buildBubbleClone(ChatMessage message, bool isMe) {
    final time = _formatTime(message.createdAt);
    final isSeenByOther = isMe && message.readAt != null;
    if (_hasImageMedia(message)) {
      return _buildImageBubble(
        _imageSource(message),
        isMe,
        time,
        isSeenByOther,
        imageWidth: message.imageWidth,
        imageHeight: message.imageHeight,
        imageMedia: message.imageMedia,
        localPreviewPath: _confirmedImagePreviews[message.id],
      );
    }
    if (_hasFileMedia(message)) {
      return _buildFileBubble(
        fileUrl: _fileSource(message),
        fileMedia: message.fileMedia,
        localPreviewPath: _confirmedDocumentPreviews[message.id],
        fileName: message.fileName ?? 'Document',
        isMe: isMe,
        time: time,
        isSeenByOther: isSeenByOther,
      );
    }
    if (message.messageType == 'venue' && message.venue != null) {
      return _buildVenueBubble(
        venue: message.venue!,
        isMe: isMe,
        time: time,
        isSeenByOther: isSeenByOther,
        bubbleKey: const ValueKey('venue-overlay-preview'),
        highlighted: true,
        showActions: false,
      );
    }
    return _buildMessageBubble(
      message: message.text ?? '',
      isMe: isMe,
      time: time,
      isSeenByOther: isSeenByOther,
      edited: message.editedAt != null,
    );
  }

  Future<List<String>> _loadRecentReactionEmojis() async {
    final raw = await SecureStorage.read(_recentReactionEmojisKey);
    if (raw == null || raw.trim().isEmpty) return const <String>[];
    return raw
        .split(',')
        .map((emoji) => emoji.trim())
        .where((emoji) => emoji.isNotEmpty)
        .toList();
  }

  Future<void> _rememberReactionEmoji(String emoji) async {
    final recent = await _loadRecentReactionEmojis();
    final next = <String>[
      emoji,
      ...recent.where((item) => item != emoji),
    ].take(14).toList();
    await SecureStorage.write(_recentReactionEmojisKey, next.join(','));
  }

  /// Genişletilmiş emoji seçici ("+" reaction butonu).
  Future<void> _showMoreReactionsPicker(ChatMessage message) async {
    if (!mounted || !_canWrite) return;
    final recent = await _loadRecentReactionEmojis();
    const fallbackRecent = ['💜', '😁', '😀', '😂', '😍', '😙', '😣'];
    const smileys = [
      '😀',
      '😃',
      '😁',
      '😄',
      '😆',
      '🥹',
      '😅',
      '😂',
      '🤣',
      '🥲',
      '☺️',
      '😊',
      '🙂',
      '🙃',
      '😉',
      '😌',
      '😍',
      '🥰',
      '😘',
      '😗',
      '😙',
      '😚',
      '😋',
      '😛',
      '😜',
      '🤪',
      '😝',
      '🤗',
      '🤭',
      '🫢',
      '🤫',
      '🤔',
      '🫡',
      '🤐',
      '😐',
      '😑',
      '😶',
      '😏',
      '😒',
      '🙄',
      '😬',
      '😮‍💨',
      '🤥',
      '😌',
      '😔',
      '😪',
      '🤤',
      '😴',
      '😷',
      '🤒',
      '🤕',
      '🤢',
      '🤮',
      '🥵',
      '🥶',
      '🥴',
      '😵',
      '🤯',
      '🥳',
      '😎',
      '🤓',
      '🧐',
      '😕',
      '🫤',
      '😟',
      '🙁',
      '☹️',
      '😮',
      '😯',
      '😲',
      '😳',
      '🥺',
      '😦',
      '😧',
      '😨',
      '😰',
      '😥',
      '😢',
      '😭',
      '😱',
      '😖',
      '😣',
      '😞',
      '😓',
      '😩',
      '😫',
      '😤',
      '😡',
      '😠',
      '🤬',
      '👍',
      '👎',
      '👏',
      '🙌',
      '🙏',
      '👌',
      '💯',
      '🎉',
      '✨',
    ];
    const animals = [
      '🐶',
      '🐱',
      '🐭',
      '🐹',
      '🐰',
      '🦊',
      '🐻',
      '🐼',
      '🐨',
      '🐯',
      '🦁',
      '🐮',
      '🐷',
      '🐸',
      '🐵',
      '🐔',
      '🐧',
      '🐦',
      '🐤',
      '🦆',
      '🦅',
      '🦉',
      '🦋',
      '🐌',
      '🐞',
      '🐢',
      '🐍',
      '🐙',
      '🐠',
      '🐳',
      '🦕',
    ];
    const food = [
      '🍏',
      '🍎',
      '🍐',
      '🍊',
      '🍋',
      '🍌',
      '🍉',
      '🍇',
      '🍓',
      '🫐',
      '🍒',
      '🍑',
      '🥝',
      '🍅',
      '🥑',
      '🍕',
      '🍔',
      '🍟',
      '🌮',
      '🍣',
      '🍰',
      '🍫',
      '☕',
      '🍻',
    ];
    const activities = [
      '⚽',
      '🏀',
      '🏈',
      '⚾',
      '🎾',
      '🏐',
      '🎱',
      '🏓',
      '🏆',
      '🎮',
      '🎲',
      '🎯',
      '🎤',
      '🎧',
      '🎬',
      '🎨',
      '🎭',
      '🎪',
      '🎉',
      '🎁',
    ];
    const travel = [
      '🚗',
      '🚕',
      '🚌',
      '🏎️',
      '🚓',
      '🚑',
      '🚒',
      '🚲',
      '✈️',
      '🚀',
      '⛵',
      '🚢',
      '🏝️',
      '🏔️',
      '🌆',
      '🌃',
      '🗺️',
      '🧳',
    ];
    const objects = [
      '💡',
      '📱',
      '💻',
      '⌚',
      '📷',
      '🎥',
      '🔋',
      '🔌',
      '💎',
      '🔑',
      '🎈',
      '🧸',
      '🛍️',
      '📌',
      '📎',
      '✏️',
      '📚',
      '💰',
    ];
    const symbols = [
      '❤️',
      '🧡',
      '💛',
      '💚',
      '💙',
      '💜',
      '🖤',
      '🤍',
      '💔',
      '❣️',
      '💕',
      '💞',
      '✨',
      '🔥',
      '💯',
      '✅',
      '❌',
      '⭐',
      '⚡',
      '☀️',
    ];
    final categories = <_EmojiCategory>[
      _EmojiCategory(
        title: 'Recently used',
        icon: Icons.access_time_rounded,
        emojis: recent.isEmpty ? fallbackRecent : recent,
      ),
      const _EmojiCategory(
        title: 'Smileys & people',
        icon: Icons.sentiment_satisfied_alt_rounded,
        emojis: smileys,
      ),
      const _EmojiCategory(
        title: 'Animals & nature',
        icon: Icons.pets_rounded,
        emojis: animals,
      ),
      const _EmojiCategory(
        title: 'Food & drink',
        icon: Icons.local_cafe_rounded,
        emojis: food,
      ),
      const _EmojiCategory(
        title: 'Activities',
        icon: Icons.sports_soccer_rounded,
        emojis: activities,
      ),
      const _EmojiCategory(
        title: 'Travel & places',
        icon: Icons.directions_car_rounded,
        emojis: travel,
      ),
      const _EmojiCategory(
        title: 'Objects',
        icon: Icons.lightbulb_outline_rounded,
        emojis: objects,
      ),
      const _EmojiCategory(
        title: 'Symbols',
        icon: Icons.tag_rounded,
        emojis: symbols,
      ),
    ];

    if (!mounted) return;
    final emojiScrollController = ScrollController();
    final sectionKeys = List<GlobalKey>.generate(
      categories.length,
      (_) => GlobalKey(),
    );
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: _composerBackground,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (sheetContext) {
        var selectedCategory = 0;
        return StatefulBuilder(
          builder: (context, setSheetState) {
            void updateCategoryFromScroll() {
              var activeIndex = selectedCategory;
              var lastVisibleTop = -double.infinity;
              var firstFutureIndex = -1;
              var firstFutureTop = double.infinity;
              final panelTop = MediaQuery.of(context).size.height * 0.48 + 28;
              for (var i = 0; i < sectionKeys.length; i++) {
                final currentContext = sectionKeys[i].currentContext;
                if (currentContext == null) continue;
                final renderObject = currentContext.findRenderObject();
                if (renderObject is! RenderBox || !renderObject.attached) {
                  continue;
                }
                final dy = renderObject.localToGlobal(Offset.zero).dy;
                if (dy <= panelTop && dy > lastVisibleTop) {
                  lastVisibleTop = dy;
                  activeIndex = i;
                } else if (dy > panelTop && dy < firstFutureTop) {
                  firstFutureTop = dy;
                  firstFutureIndex = i;
                }
              }
              if (lastVisibleTop == -double.infinity &&
                  firstFutureIndex != -1) {
                activeIndex = firstFutureIndex;
              }
              if (activeIndex != selectedCategory) {
                setSheetState(() => selectedCategory = activeIndex);
              }
            }

            void scrollToCategory(int index) {
              setSheetState(() => selectedCategory = index);
              WidgetsBinding.instance.addPostFrameCallback((_) {
                final targetContext = sectionKeys[index].currentContext;
                if (targetContext == null) return;
                Scrollable.ensureVisible(
                  targetContext,
                  duration: const Duration(milliseconds: 260),
                  curve: Curves.easeOutCubic,
                  alignment: 0.02,
                );
              });
            }

            return FractionallySizedBox(
              heightFactor: 0.52,
              child: SafeArea(
                top: false,
                child: Column(
                  children: [
                    const SizedBox(height: 8),
                    Container(
                      width: 48,
                      height: 5,
                      decoration: BoxDecoration(
                        color: _mutedTextColor.withValues(alpha: 0.45),
                        borderRadius: BorderRadius.circular(99),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Expanded(
                      child: NotificationListener<ScrollNotification>(
                        onNotification: (notification) {
                          if (notification is ScrollUpdateNotification ||
                              notification is UserScrollNotification ||
                              notification is ScrollEndNotification) {
                            updateCategoryFromScroll();
                          }
                          return false;
                        },
                        child: ListView(
                          controller: emojiScrollController,
                          padding: const EdgeInsets.fromLTRB(18, 0, 18, 14),
                          children: [
                            for (var i = 0; i < categories.length; i++) ...[
                              KeyedSubtree(
                                key: sectionKeys[i],
                                child: _buildEmojiPickerTitle(
                                  categories[i].title,
                                ),
                              ),
                              _buildEmojiGrid(categories[i].emojis, message),
                              if (i != categories.length - 1)
                                const SizedBox(height: 18),
                            ],
                          ],
                        ),
                      ),
                    ),
                    _buildEmojiCategoryBar(
                      categories: categories,
                      selectedIndex: selectedCategory,
                      onSelected: scrollToCategory,
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
    emojiScrollController.dispose();
  }

  Widget _buildEmojiPickerTitle(String title) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(0, 10, 0, 8),
      child: Text(
        title,
        style: TextStyle(
          color: _mutedTextColor,
          fontSize: 13,
          fontWeight: FontWeight.w800,
          letterSpacing: 0.6,
        ),
      ),
    );
  }

  Widget _buildEmojiGrid(List<String> emojis, ChatMessage message) {
    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      padding: EdgeInsets.zero,
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 7,
        mainAxisSpacing: 9,
        crossAxisSpacing: 4,
        childAspectRatio: 1,
      ),
      itemCount: emojis.length,
      itemBuilder: (context, index) {
        final emoji = emojis[index];
        return InkWell(
          borderRadius: BorderRadius.circular(22),
          onTap: () {
            Navigator.of(context).pop();
            unawaited(_rememberReactionEmoji(emoji));
            unawaited(_toggleReaction(message, emoji));
          },
          child: Center(
            child: Text(emoji, style: const TextStyle(fontSize: 28)),
          ),
        );
      },
    );
  }

  Widget _buildEmojiCategoryBar({
    required List<_EmojiCategory> categories,
    required int selectedIndex,
    required ValueChanged<int> onSelected,
  }) {
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: _dividerColor)),
      ),
      child: SizedBox(
        height: 56,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 18),
          itemBuilder: (context, index) {
            final active = index == selectedIndex;
            return InkWell(
              borderRadius: BorderRadius.circular(24),
              onTap: () => onSelected(index),
              child: Container(
                width: 42,
                height: 42,
                margin: const EdgeInsets.symmetric(vertical: 7),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: active
                      ? _mutedTextColor.withValues(alpha: 0.18)
                      : Colors.transparent,
                ),
                child: Icon(
                  categories[index].icon,
                  color: active
                      ? Theme.of(context).colorScheme.onSurface
                      : _mutedTextColor,
                  size: 23,
                ),
              ),
            );
          },
          separatorBuilder: (_, index) => const SizedBox(width: 8),
          itemCount: categories.length,
        ),
      ),
    );
  }

  /// Kullanıcının bu mesaja bıraktığı reaction (yoksa null).
  MessageReaction? _myReactionOf(ChatMessage message) {
    final me = _currentUserId;
    if (me == null) return null;
    for (final r in message.reactions) {
      if (r.userId == me) return r;
    }
    return null;
  }

  /// Reaction toggle — optimistic: UI anında güncellenir, hatada geri alınır.
  Future<void> _toggleReaction(ChatMessage message, String emoji) async {
    if (!mounted || !_canWrite) return;
    final cid = _normalizeChatId(_chatId);
    final me = _currentUserId;
    if (cid == null || me == null || message.id.startsWith('temp-')) return;

    final previous = message.reactions;
    final mine = _myReactionOf(message);
    final List<MessageReaction> optimistic;
    if (mine != null && mine.emoji == emoji) {
      optimistic = previous.where((r) => r.userId != me).toList();
    } else {
      optimistic = [
        ...previous.where((r) => r.userId != me),
        MessageReaction(userId: me, emoji: emoji),
      ];
    }
    _applyReactions(message.id, optimistic);

    try {
      final serverReactions = await _repo.toggleReaction(
        cid,
        message.id,
        emoji,
      );
      if (!mounted || !_scopeCurrent) return;
      _applyReactions(message.id, serverReactions);
    } catch (e) {
      debugPrint('❌ toggleReaction error: $e');
      if (!mounted || !_scopeCurrent) return;
      _applyReactions(message.id, previous);
      if (_isBlockedOrInactiveError(e)) _denyChatWrite(e);
    }
  }

  /// Kendi text mesajını düzenle: WhatsApp tarzı inline edit composer →
  /// optimistic güncelle → PATCH.
  Future<void> _startEditMessage(ChatMessage message) async {
    if (!mounted || !_canWrite) return;
    final cid = _normalizeChatId(_chatId);
    if (cid == null || message.id.startsWith('temp-')) return;

    final newText = await showGeneralDialog<String>(
      context: context,
      barrierLabel: 'edit-message',
      barrierDismissible: true,
      barrierColor: Colors.transparent,
      transitionDuration: const Duration(milliseconds: 180),
      pageBuilder: (dialogContext, animation, secondaryAnimation) {
        return _EditMessageComposerOverlay(
          animation: animation,
          initialText: message.text ?? '',
          bubblePreview: _buildBubbleClone(message, true),
        );
      },
      transitionBuilder: (ctx, animation, secondaryAnimation, child) => child,
    );
    if (newText == null || newText.isEmpty || newText == message.text) return;
    if (!mounted || !_canWrite) return;

    final previousText = message.text;
    final previousEditedAt = message.editedAt;
    _mergeOrInsertMessage(
      message.copyWith(text: newText, editedAt: DateTime.now()),
      shouldScroll: false,
    );

    try {
      await _repo.editMessage(cid, message.id, text: newText);
    } catch (e) {
      debugPrint('❌ editMessage error: $e');
      if (!mounted || !_scopeCurrent) return;
      _mergeOrInsertMessage(
        message.copyWith(text: previousText, editedAt: previousEditedAt),
        shouldScroll: false,
      );
      if (_isBlockedOrInactiveError(e)) _denyChatWrite(e);
      await showPremiumErrorDialog(
        context,
        message:
            'Message could not be edited: ${e.toString().replaceAll(RegExp(r'^Exception:?\s*'), '')}',
      );
    }
  }

  Color _avatarColor(String seed) {
    final colors = <Color>[
      AppTheme.brandPrimary,
      const Color(0xFF0EA5E9),
      const Color(0xFF10B981),
      const Color(0xFFF59E0B),
      const Color(0xFFEF4444),
      AppTheme.brandPrimary,
      AppTheme.brandPrimary,
    ];

    final index = seed.hashCode.abs() % colors.length;
    return colors[index];
  }

  bool get _isDarkMode => Theme.of(context).brightness == Brightness.dark;

  Color get _chatBackground =>
      _isDarkMode ? AppColors.darkBg : const Color(0xFFF4F7FB);

  Color get _headerBackground =>
      _isDarkMode ? const Color(0xFF080F17) : Colors.white;

  Color get _composerBackground =>
      _isDarkMode ? const Color(0xFF080F17) : Colors.white;

  Color get _incomingBubbleColor =>
      _isDarkMode ? const Color(0xFF121B25) : Colors.white;

  Color get _incomingTextColor => _isDarkMode
      ? Colors.white.withValues(alpha: 0.94)
      : const Color(0xFF142033);

  Color get _mutedTextColor => _isDarkMode
      ? Colors.white.withValues(alpha: 0.56)
      : const Color(0xFF65758B);

  Color get _outgoingTextColor =>
      _isDarkMode ? Colors.white : const Color(0xFF0F2A4A);

  Color get _dividerColor => _isDarkMode
      ? Colors.white.withValues(alpha: 0.08)
      : const Color(0xFFE3EAF3);

  String _statusText(String name) {
    if (_isOtherTyping) return '${name.split(' ').first} is typing...';
    if (_isSocketReconnecting) return 'Baglaniyor...';
    if (_isSocketConnected && _isOtherOnline) return 'Online';
    if (_isOtherOnline) return 'Online';
    return 'Offline';
  }

  Color _statusColor() {
    if (_isOtherTyping) return AppTheme.brandPrimary;
    if (_isOtherOnline) return const Color(0xFF22C55E);
    return _mutedTextColor;
  }

  Widget _buildHeaderAvatar({
    required String avatarSeed,
    required Color avatarColor,
    required bool hasPhoto,
    required String photoUrl,
    MediaReference? mediaReference,
  }) {
    final initial = avatarSeed.trim().isNotEmpty
        ? avatarSeed.trim()[0].toUpperCase()
        : '?';
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Container(
          width: 44,
          height: 44,
          clipBehavior: Clip.antiAlias,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: avatarColor.withValues(alpha: 0.18),
            borderRadius: BorderRadius.circular(13),
          ),
          child: hasPhoto
              ? CachedImage(
                  photoUrl,
                  width: 44,
                  height: 44,
                  fit: BoxFit.cover,
                  mediaReference: mediaReference,
                  errorWidget: (_) => Text(
                    initial,
                    style: TextStyle(
                      color: avatarColor,
                      fontWeight: FontWeight.w800,
                      fontSize: 17,
                    ),
                  ),
                )
              : Text(
                  initial,
                  style: TextStyle(
                    color: avatarColor,
                    fontWeight: FontWeight.w800,
                    fontSize: 17,
                  ),
                ),
        ),
        Positioned(
          right: -2,
          bottom: -2,
          child: Container(
            width: 12,
            height: 12,
            decoration: BoxDecoration(
              color: _isOtherOnline
                  ? const Color(0xFF22C55E)
                  : const Color(0xFF94A3B8),
              shape: BoxShape.circle,
              border: Border.all(color: _headerBackground, width: 2),
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final name = _chat?.displayOtherUser?.fullName ?? widget.otherName;
    final photoUrl = _chat?.displayOtherUser?.photo ?? widget.otherPhotoUrl;
    final photoReference = _chat?.displayOtherUser?.photoReference;
    final avatarSeed = name.isNotEmpty ? name : _effectiveOtherUserId;
    final avatarColor = _avatarColor(avatarSeed);
    final hasPhoto = photoUrl.isNotEmpty;
    return Scaffold(
      resizeToAvoidBottomInset: true,
      backgroundColor: _chatBackground,
      appBar: AppBar(
        automaticallyImplyLeading: false,
        backgroundColor: _headerBackground,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        iconTheme: IconThemeData(color: colors.onSurface),
        titleSpacing: 8,
        toolbarHeight: 72,
        shape: Border(bottom: BorderSide(color: _dividerColor, width: 1)),
        title: Row(
          children: [
            if (!_forwardSelectionMode) ...[
              const AppBackButton(),
              const SizedBox(width: 8),
            ],
            Expanded(
              child: GestureDetector(
                onTap: _forwardSelectionMode ? null : _openOtherProfile,
                behavior: HitTestBehavior.opaque,
                child: Padding(
                  padding: const EdgeInsets.only(right: 12),
                  child: Row(
                    children: [
                      _buildHeaderAvatar(
                        avatarSeed: avatarSeed,
                        avatarColor: avatarColor,
                        hasPhoto: hasPhoto,
                        photoUrl: photoUrl,
                        mediaReference: photoReference,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: colors.onSurface,
                                fontSize: 18,
                                fontWeight: FontWeight.w800,
                                height: 1.05,
                              ),
                            ),
                            const SizedBox(height: 5),
                            AnimatedSwitcher(
                              duration: const Duration(milliseconds: 150),
                              transitionBuilder: (child, animation) =>
                                  FadeTransition(
                                    opacity: animation,
                                    child: child,
                                  ),
                              child: Text(
                                _statusText(name),
                                key: ValueKey(_statusText(name)),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: _statusColor(),
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
        actions: _forwardSelectionMode
            ? [
                IconButton(
                  tooltip: 'Kapat',
                  icon: const Icon(Icons.close_rounded, size: 30),
                  onPressed: _exitForwardSelection,
                ),
                const SizedBox(width: 8),
              ]
            : [
                IconButton(
                  tooltip: 'Conversation options',
                  onPressed:
                      !_safetyActionBusy && _effectiveOtherUserId.isNotEmpty
                      ? () => unawaited(_openSafetyActions())
                      : null,
                  icon: _safetyActionBusy
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.more_horiz_rounded),
                ),
                const SizedBox(width: 8),
              ],
      ),
      body: DecoratedBox(
        decoration: BoxDecoration(color: _chatBackground),
        child: LayoutBuilder(
          builder: (context, constraints) => Column(
            children: [
              if (_newChatAccess &&
                  _canWrite &&
                  _chat!.access.kind == ChatAccessKind.temporary)
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: constraints.maxHeight * .30,
                  ),
                  child: SingleChildScrollView(
                    child: ChatAccessNotice(access: _chat!.access),
                  ),
                ),
              Expanded(
                // Mesaj listesine dokununca klavye kapansın (WhatsApp davranışı).
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => FocusManager.instance.primaryFocus?.unfocus(),
                  child: _buildMessageList(),
                ),
              ),
              _forwardSelectionMode
                  ? _buildForwardSelectionBar()
                  : !_canWrite
                  ? _newChatAccess
                        ? ConstrainedBox(
                            constraints: BoxConstraints(
                              maxHeight: constraints.maxHeight * .45,
                            ),
                            child: SingleChildScrollView(
                              child: _buildInactiveBanner(),
                            ),
                          )
                        : _buildInactiveBanner()
                  : _buildMessageInput(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildMessageList() {
    if (_loading && _chat == null && _chatId != null) {
      return Padding(
        key: const ValueKey('chat-opening-placeholder'),
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: List.generate(
            3,
            (index) => Align(
              alignment: index == 1
                  ? Alignment.centerRight
                  : Alignment.centerLeft,
              child: Container(
                width: index == 1 ? 140 : 200,
                height: 44,
                margin: const EdgeInsets.only(bottom: 14),
                decoration: BoxDecoration(
                  color: Theme.of(
                    context,
                  ).colorScheme.onSurface.withValues(alpha: 0.06),
                  borderRadius: BorderRadius.circular(16),
                ),
              ),
            ),
          ),
        ),
      );
    }
    if (_error != null && _chat == null && _chatId != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24.0),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                'Could not load chat',
                style: TextStyle(
                  color: Theme.of(
                    context,
                  ).colorScheme.onSurface.withValues(alpha: 0.75),
                ),
              ),
              const SizedBox(height: 12),
              TextButton(onPressed: _loadChat, child: const Text('Retry')),
            ],
          ),
        ),
      );
    }

    final messages = _chat?.messages ?? [];
    if (_chatId == null && messages.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            'Start the conversation.',
            textAlign: TextAlign.center,
            style: TextStyle(color: _mutedTextColor),
          ),
        ),
      );
    }
    final ordered = List<ChatMessage>.from(messages)
      ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
    final visibleMessages = ordered.reversed.toList(growable: false);
    return LayoutBuilder(
      builder: (context, constraints) {
        final topAlignConversation = _shouldTopAlignConversation(
          ordered,
          constraints.maxHeight,
        );
        final renderedMessages = topAlignConversation
            ? ordered
            : visibleMessages;
        // FAB görünürlük mantığı reverse durumuna bağlı (offset≈0 = en yeni).
        _conversationReversed = !topAlignConversation;

        return Stack(
          children: [
            ListView.builder(
              controller: _scrollController,
              reverse: !topAlignConversation,
              // Listede kaydırma başlayınca klavyeyi kapat (WhatsApp davranışı).
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding: EdgeInsets.fromLTRB(
                14,
                14,
                14,
                _messageListBottomPadding(),
              ),
              itemCount: renderedMessages.length + (_loadingMore ? 1 : 0),
              itemBuilder: (context, index) {
                if (_loadingMore && index == renderedMessages.length) {
                  return const Padding(
                    padding: EdgeInsets.symmetric(vertical: 12),
                    child: Center(
                      child: SizedBox(
                        height: 24,
                        width: 24,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    ),
                  );
                }
                final msgIndex = index;
                final msg = renderedMessages[msgIndex];
                final isMe = _isMessageSentByMe(msg);
                final time = _formatTime(msg.createdAt);
                // Per-message read receipt: each of my messages shows "Seen" only when
                // the recipient actually read *that* message (read_at set). No shared
                // pointer, so reads made with receipts off never leak.
                final isSeenByOther = isMe && msg.readAt != null;
                final content = _hasImageMedia(msg)
                    ? _imageSource(msg)
                    : (msg.text ?? '');
                final showDate = topAlignConversation
                    ? msgIndex == 0 ||
                          !_isSameDay(
                            renderedMessages[msgIndex - 1].createdAt,
                            msg.createdAt,
                          )
                    : msgIndex == renderedMessages.length - 1 ||
                          !_isSameDay(
                            renderedMessages[msgIndex + 1].createdAt,
                            msg.createdAt,
                          );
                final bubbleKey = _keyFor(msg.id);
                final highlighted = _highlightedMessageId == msg.id;
                final bubble = msg.messageType == 'venue' && msg.venue != null
                    ? GestureDetector(
                        onLongPress: _forwardSelectionMode
                            ? null
                            : () => _openMessageOverlay(msg, isMe),
                        onTap: _forwardSelectionMode
                            ? null
                            : () => Navigator.of(context).push(
                                MaterialPageRoute(
                                  builder: (_) =>
                                      VenueDetailPage(venue: msg.venue!),
                                ),
                              ),
                        child: _buildVenueBubble(
                          venue: msg.venue!,
                          isMe: isMe,
                          time: time,
                          isSeenByOther: isSeenByOther,
                          bubbleKey: bubbleKey,
                          highlighted: highlighted,
                        ),
                      )
                    : _hasImageMedia(msg)
                    ? GestureDetector(
                        onLongPress: _forwardSelectionMode
                            ? null
                            : () => _openMessageOverlay(msg, isMe),
                        onTap: _forwardSelectionMode
                            ? null
                            : () => _openFullscreenImage(
                                _imageSource(msg),
                                mediaReference: msg.imageMedia,
                                heroTag: 'chat-media-${msg.id}',
                              ),
                        child: _buildImageBubble(
                          _imageSource(msg),
                          isMe,
                          time,
                          isSeenByOther,
                          bubbleKey: bubbleKey,
                          heroTag: 'chat-media-${msg.id}',
                          imageWidth: msg.imageWidth,
                          imageHeight: msg.imageHeight,
                          imageMedia: msg.imageMedia,
                          localPreviewPath: _confirmedImagePreviews[msg.id],
                          highlighted: highlighted,
                        ),
                      )
                    : _hasFileMedia(msg)
                    ? GestureDetector(
                        onLongPress: _forwardSelectionMode
                            ? null
                            : () => _openMessageOverlay(msg, isMe),
                        onTap: _forwardSelectionMode
                            ? null
                            : () => unawaited(_openDocument(msg)),
                        child: _buildFileBubble(
                          fileUrl: _fileSource(msg),
                          fileMedia: msg.fileMedia,
                          localPreviewPath: _confirmedDocumentPreviews[msg.id],
                          fileName: msg.fileName ?? 'Document',
                          isMe: isMe,
                          time: time,
                          isSeenByOther: isSeenByOther,
                          bubbleKey: bubbleKey,
                          highlighted: highlighted,
                        ),
                      )
                    : GestureDetector(
                        onLongPress: _forwardSelectionMode
                            ? null
                            : () => _openMessageOverlay(msg, isMe),
                        child: _buildMessageBubble(
                          message: content,
                          isMe: isMe,
                          time: time,
                          isSeenByOther: isSeenByOther,
                          edited: msg.editedAt != null,
                          failed: msg.sendFailed,
                          onRetry: () => unawaited(_retryFailedMessage(msg)),
                          bubbleKey: bubbleKey,
                          replyToId: msg.replyToId,
                          highlighted: highlighted,
                        ),
                      );
                // Reaction chip'leri balonun altına hafif bindirilmiş gösterilir.
                final bubbleWithReactions = msg.reactions.isEmpty
                    ? bubble
                    : Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: isMe
                            ? CrossAxisAlignment.end
                            : CrossAxisAlignment.start,
                        children: [
                          bubble,
                          Transform.translate(
                            offset: const Offset(0, -14),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                              ),
                              child: _buildReactionChips(msg),
                            ),
                          ),
                        ],
                      );
                final selectableBubble = _forwardSelectionMode
                    ? GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () => _toggleForwardSelection(msg),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Padding(
                              padding: const EdgeInsets.only(top: 10, right: 8),
                              child: _buildForwardMessageSelector(
                                selected: _forwardSelectedMessageIds.contains(
                                  msg.id,
                                ),
                              ),
                            ),
                            Expanded(child: bubbleWithReactions),
                          ],
                        ),
                      )
                    : _SwipeToReply(
                        enabled: _canWrite,
                        onReply: () => _setReplyTarget(msg),
                        child: bubbleWithReactions,
                      );
                final baseItem = showDate
                    ? Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _buildDateSeparator(msg.createdAt),
                          selectableBubble,
                        ],
                      )
                    : selectableBubble;
                // "Unread messages" ayracı: ilk okunmamış mesajın ÜSTÜNE.
                final item = (msg.id == _firstUnreadMessageId)
                    ? Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [_buildUnreadDivider(), baseItem],
                      )
                    : baseItem;
                return KeyedSubtree(key: _itemKeyFor(msg.id), child: item);
              },
            ),
            if (_floatingDateText != null)
              Positioned(
                top: 12,
                left: 0,
                right: 0,
                child: IgnorePointer(
                  child: AnimatedOpacity(
                    opacity: _showFloatingDate ? 1 : 0,
                    duration: const Duration(milliseconds: 140),
                    child: Center(
                      child: _buildFloatingDateChip(_floatingDateText!),
                    ),
                  ),
                ),
              ),
            // Jump-to-bottom FAB (okunmamış rozetli) — yukarı kaydırınca belirir.
            if (_showJumpToBottom)
              Positioned(
                right: 14,
                bottom: 14,
                child: _buildJumpToBottomButton(),
              ),
          ],
        );
      },
    );
  }

  Widget _buildJumpToBottomButton() {
    final unread = _unreadWhileScrolledUp;
    return GestureDetector(
      onTap: () {
        setState(() {
          _unreadWhileScrolledUp = 0;
          _showJumpToBottom = false;
        });
        if (_scrollController.hasClients) {
          _scrollController.animateTo(
            0,
            duration: const Duration(milliseconds: 260),
            curve: Curves.easeOut,
          );
        }
      },
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: _isDarkMode ? const Color(0xFF1C222E) : Colors.white,
              border: Border.all(color: _dividerColor),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(
                    alpha: _isDarkMode ? 0.4 : 0.15,
                  ),
                  blurRadius: 12,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: Icon(
              Icons.keyboard_arrow_down_rounded,
              color: Theme.of(context).colorScheme.onSurface,
              size: 26,
            ),
          ),
          if (unread > 0)
            Positioned(
              top: -4,
              right: -2,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                constraints: const BoxConstraints(minWidth: 20),
                decoration: BoxDecoration(
                  color: AppColors.blue,
                  borderRadius: BorderRadius.circular(11),
                  border: Border.all(
                    color: _isDarkMode ? const Color(0xFF0B0F17) : Colors.white,
                    width: 2,
                  ),
                ),
                child: Text(
                  unread > 99 ? '99+' : '$unread',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  bool _isSameDay(DateTime a, DateTime b) {
    final left = a.toLocal();
    final right = b.toLocal();
    return left.year == right.year &&
        left.month == right.month &&
        left.day == right.day;
  }

  Widget _buildUnreadDivider() {
    final count = widget.initialUnreadCount;
    final label = count == 1 ? '1 unread message' : '$count unread messages';
    final color = AppColors.blue;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        children: [
          Expanded(
            child: Divider(color: color.withValues(alpha: 0.35), height: 1),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Text(
              label,
              style: TextStyle(
                color: color,
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          Expanded(
            child: Divider(color: color.withValues(alpha: 0.35), height: 1),
          ),
        ],
      ),
    );
  }

  Widget _buildDateSeparator(DateTime date) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(0, 4, 0, 18),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: _isDarkMode
              ? const Color(0xFF111B25).withValues(alpha: 0.92)
              : Colors.white.withValues(alpha: 0.92),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: _dividerColor),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
          child: Text(
            _formatDateSeparator(date),
            style: TextStyle(
              color: _mutedTextColor,
              fontSize: 13,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildFloatingDateChip(String text) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: _isDarkMode
            ? Colors.black.withValues(alpha: 0.74)
            : const Color(0xFF111827).withValues(alpha: 0.78),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.white.withValues(alpha: 0.10)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: _isDarkMode ? 0.26 : 0.16),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
        child: Text(
          text,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 13,
            fontWeight: FontWeight.w800,
            height: 1.1,
          ),
        ),
      ),
    );
  }

  Widget _buildForwardMessageSelector({required bool selected}) {
    // Seçili: marka gradyanı (light: mavi → mor, dark: parlak mavi →
    // magenta) + beyaz tik. Boş: light'ta gri kenarlık + beyaz dolgu,
    // dark'ta yarı saydam beyaz kenarlık — her iki zeminde de görünür.
    final brandColors = _isDarkMode
        ? AppColors.gradientDark
        : AppColors.gradientLight;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 160),
      width: 28,
      height: 28,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: selected
            ? null
            : (_isDarkMode
                  ? Colors.white.withValues(alpha: 0.06)
                  : Colors.white),
        gradient: selected
            ? LinearGradient(
                colors: brandColors,
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              )
            : null,
        border: Border.all(
          color: selected
              ? Colors.transparent
              : (_isDarkMode
                    ? Colors.white.withValues(alpha: 0.42)
                    : const Color(0xFF8E9BAE)),
          width: 2,
        ),
        boxShadow: selected
            ? [
                BoxShadow(
                  color: brandColors.first.withValues(
                    alpha: _isDarkMode ? 0.35 : 0.30,
                  ),
                  blurRadius: 8,
                  offset: const Offset(0, 2),
                ),
              ]
            : _isDarkMode
            ? null
            : [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.08),
                  blurRadius: 4,
                  offset: const Offset(0, 1),
                ),
              ],
      ),
      child: selected
          ? const Icon(Icons.check_rounded, color: Colors.white, size: 18)
          : null,
    );
  }

  Widget _buildForwardSelectionBar() {
    final count = _forwardSelectedMessageIds.length;
    return Container(
      padding: const EdgeInsets.fromLTRB(18, 10, 18, 12),
      decoration: BoxDecoration(
        color: _composerBackground.withValues(alpha: _isDarkMode ? 0.88 : 0.96),
        border: Border(top: BorderSide(color: _dividerColor)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: _isDarkMode ? 0.26 : 0.08),
            blurRadius: 18,
            offset: const Offset(0, -8),
          ),
        ],
      ),
      child: SafeArea(
        child: Row(
          children: [
            GestureDetector(
              onTap: _exitForwardSelection,
              behavior: HitTestBehavior.opaque,
              child: Padding(
                padding: const EdgeInsets.all(6),
                child: Icon(
                  Icons.close_rounded,
                  size: 22,
                  color: _mutedTextColor,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                count == 1 ? '1 selected' : '$count selected',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: Theme.of(context).colorScheme.onSurface,
                  fontSize: 15.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            // Gölge Ink'te olursa Material dikdörtgenine kırpılır.
            DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(14),
                boxShadow: [
                  BoxShadow(
                    color: AppColors.blue.withValues(alpha: 0.30),
                    blurRadius: 14,
                    offset: const Offset(0, 6),
                  ),
                ],
              ),
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  borderRadius: BorderRadius.circular(14),
                  onTap: count == 0 ? null : _forwardSelectedMessages,
                  child: AnimatedOpacity(
                    duration: const Duration(milliseconds: 150),
                    opacity: count == 0 ? 0.5 : 1,
                    child: Ink(
                      decoration: BoxDecoration(
                        color: AppColors.blue,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Container(
                        height: 40,
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        alignment: Alignment.center,
                        child: const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              'Forward',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 14.5,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            SizedBox(width: 8),
                            Icon(
                              Icons.arrow_forward_rounded,
                              color: Colors.white,
                              size: 17,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Emoji bazında gruplanmış reaction chip'leri (örn. "❤️ 2").
  Widget _buildReactionChips(ChatMessage msg) {
    final grouped = <String, int>{};
    for (final r in msg.reactions) {
      grouped[r.emoji] = (grouped[r.emoji] ?? 0) + 1;
    }
    return Wrap(
      spacing: 4,
      children: [
        for (final entry in grouped.entries)
          InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: () => unawaited(_toggleReaction(msg, entry.key)),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: _composerBackground,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: _dividerColor),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(
                      alpha: _isDarkMode ? 0.24 : 0.08,
                    ),
                    blurRadius: 6,
                    offset: const Offset(0, 2),
                  ),
                ],
              ),
              child: Text(
                entry.value > 1 ? '${entry.key} ${entry.value}' : entry.key,
                style: TextStyle(
                  fontSize: 14,
                  color: _mutedTextColor,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildVenueBubble({
    required Venue venue,
    required bool isMe,
    required String time,
    required bool isSeenByOther,
    required Key bubbleKey,
    required bool highlighted,
    bool showActions = true,
  }) {
    final radius = _messageBubbleRadius(isMe);
    final about = venue.description?.trim().isNotEmpty == true
        ? venue.description!.trim()
        : [
            venue.address.trim(),
            venue.city.trim(),
          ].where((value) => value.isNotEmpty).toSet().join(', ');
    final textColor = isMe ? _outgoingTextColor : _incomingTextColor;
    return Align(
      alignment: isMe ? Alignment.centerRight : Alignment.centerLeft,
      child: _buildStyledBubbleContainer(
        key: bubbleKey,
        isMe: isMe,
        borderRadius: radius,
        constraints: BoxConstraints(
          minWidth: 230,
          maxWidth: MediaQuery.of(context).size.width * 0.76,
        ),
        padding: EdgeInsets.zero,
        highlighted: highlighted,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ClipRRect(
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(14),
              ),
              child: SizedBox(
                width: double.infinity,
                height: 126,
                child: venue.photoUrl.trim().isNotEmpty
                    ? CachedImage(
                        venue.photoUrl,
                        fit: BoxFit.cover,
                        errorWidget: (_) => _venueCardFallback(),
                      )
                    : _venueCardFallback(),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 10, 7),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    venue.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: textColor,
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 5),
                  Text(
                    'ABOUT',
                    style: TextStyle(
                      color: AppColors.blue,
                      fontSize: 10,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 1.1,
                    ),
                  ),
                  if (about.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      about,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: textColor.withValues(alpha: 0.74),
                        fontSize: 12.5,
                        height: 1.3,
                      ),
                    ),
                  ],
                  if (showActions) ...[
                    const SizedBox(height: 10),
                    IntrinsicHeight(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Expanded(
                            child: _venueCardAction(
                              label: 'View details',
                              icon: Icons.storefront_rounded,
                              isMe: isMe,
                              onTap: () => Navigator.of(context).push(
                                MaterialPageRoute(
                                  builder: (_) => VenueDetailPage(venue: venue),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 7),
                          _venueCardAction(
                            label: 'Directions',
                            icon: Icons.directions_rounded,
                            isMe: isMe,
                            iconOnly: true,
                            onTap: () => unawaited(_openVenueDirections(venue)),
                          ),
                          const SizedBox(width: 7),
                          _venueCardAction(
                            label: 'Call',
                            icon: Icons.call_rounded,
                            isMe: isMe,
                            iconOnly: true,
                            busy: _venuePhoneLookupId == venue.id,
                            onTap: () => unawaited(_callSharedVenue(venue)),
                          ),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 6),
                  Align(
                    alignment: Alignment.centerRight,
                    child: _buildMessageMeta(
                      time: time,
                      isMe: isMe,
                      isSeenByOther: isSeenByOther,
                      textColor: textColor,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _venueCardAction({
    required String label,
    required IconData icon,
    required bool isMe,
    required VoidCallback onTap,
    bool iconOnly = false,
    bool busy = false,
  }) {
    final color = isMe ? _outgoingTextColor : AppColors.blue;
    final indicator = busy
        ? SizedBox(
            width: 15,
            height: 15,
            child: CircularProgressIndicator(strokeWidth: 2, color: color),
          )
        : Icon(icon, color: color, size: iconOnly ? 17 : 15);
    final button = Material(
      color: color.withValues(alpha: 0.10),
      borderRadius: BorderRadius.circular(11),
      child: InkWell(
        // Meşgulken de null olmaz: dokunuş karta geçip detay sayfasını açardı.
        onTap: onTap,
        borderRadius: BorderRadius.circular(11),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 9),
          child: iconOnly
              ? Center(child: indicator)
              : Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    indicator,
                    const SizedBox(width: 5),
                    Flexible(
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: color,
                          fontSize: 11.5,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ],
                ),
        ),
      ),
    );
    if (!iconOnly) return button;
    return SizedBox(
      width: 44,
      child: Tooltip(message: label, child: button),
    );
  }

  /// Numara dokununca sorulur: sohbetteki her kart için Google'a istek atılmaz.
  Future<void> _callSharedVenue(Venue venue) async {
    if (_venuePhoneLookupId != null) return;
    setState(() => _venuePhoneLookupId = venue.id);
    VenuePhone? phone;
    try {
      phone = await _venueContextRepo.getVenuePhone(venueId: venue.id);
    } catch (_) {
      /* Reported below; a failed lookup must not look like a missing number. */
    }
    if (!mounted) return;
    setState(() => _venuePhoneLookupId = null);
    if (phone?.phone == null) {
      showVenuePhoneUnavailable(context, failed: phone == null);
      return;
    }
    await dialVenuePhone(context, phone!, launcher: widget.phoneLinkLauncher);
  }

  Future<void> _openVenueDirections(Venue venue) async {
    final nativeUri = Platform.isIOS
        ? Uri.parse(
            'comgooglemaps://?daddr=${venue.latitude},${venue.longitude}&directionsmode=driving',
          )
        : Uri.parse(
            'google.navigation:q=${venue.latitude},${venue.longitude}&mode=d',
          );
    if (await canLaunchUrl(nativeUri)) {
      await launchUrl(nativeUri, mode: LaunchMode.externalApplication);
      return;
    }
    final webUri = Uri.https('www.google.com', '/maps/dir/', {
      'api': '1',
      'destination': '${venue.latitude},${venue.longitude}',
      if (venue.placeId?.trim().isNotEmpty == true)
        'destination_place_id': venue.placeId!.trim(),
    });
    await launchUrl(webUri, mode: LaunchMode.externalApplication);
  }

  Widget _venueCardFallback() {
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [
            AppColors.blue.withValues(alpha: _isDarkMode ? 0.32 : 0.18),
            AppColors.magenta.withValues(alpha: _isDarkMode ? 0.25 : 0.14),
          ],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      child: const Center(
        child: Icon(Icons.storefront_rounded, color: Colors.white, size: 42),
      ),
    );
  }

  Widget _buildMessageBubble({
    required String message,
    required bool isMe,
    required String time,
    required bool isSeenByOther,
    bool edited = false,
    bool failed = false,
    VoidCallback? onRetry,
    Key? bubbleKey,
    bool highlighted = false,
    // Yapısal reply hedefi: verilirse alıntı balonu tıklanabilir olur ve
    // dokununca o mesaja zıplar.
    String? replyToId,
  }) {
    final textColor = isMe ? _outgoingTextColor : _incomingTextColor;
    final reply = _parseReplyMessage(message);
    final displayMessage = reply?.body ?? message;
    final isEmojiOnly = reply == null && _isEmojiOnlyMessage(displayMessage);
    final emojiCount = isEmojiOnly ? _emojiMessageCount(displayMessage) : 0;
    final messageFontSize = isEmojiOnly
        ? (emojiCount <= 3 ? 34.0 : 28.0)
        : 15.0;
    final screenWidth = MediaQuery.of(context).size.width;
    final bubbleRadius = _messageBubbleRadius(isMe);
    final bubbleChild = Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        if (reply != null) ...[
          (replyToId != null && replyToId.isNotEmpty)
              ? GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => unawaited(_jumpToMessage(replyToId)),
                  child: _buildInlineReplyQuote(reply, isMe: isMe),
                )
              : _buildInlineReplyQuote(reply, isMe: isMe),
          const SizedBox(height: 6),
        ],
        Align(
          alignment: Alignment.centerLeft,
          widthFactor: reply == null ? 1 : null,
          child: Text(
            displayMessage,
            textAlign: TextAlign.left,
            style: TextStyle(
              color: textColor,
              fontSize: messageFontSize,
              height: isEmojiOnly ? 1.14 : 1.26,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
        SizedBox(height: isEmojiOnly ? 2 : 3),
        _buildMessageMeta(
          time: time,
          isMe: isMe,
          isSeenByOther: isSeenByOther,
          textColor: textColor,
          edited: edited,
          failed: failed,
          onRetry: onRetry,
        ),
      ],
    );

    return Align(
      alignment: isMe ? Alignment.centerRight : Alignment.centerLeft,
      child: _buildStyledBubbleContainer(
        key: bubbleKey,
        isMe: isMe,
        borderRadius: bubbleRadius,
        constraints: BoxConstraints(
          minWidth: reply == null ? 0 : min(screenWidth * 0.42, 180),
          maxWidth: screenWidth * 0.72,
        ),
        padding: const EdgeInsets.fromLTRB(12, 8, 9, 5),
        highlighted: highlighted,
        child: bubbleChild,
      ),
    );
  }

  BorderRadius _messageBubbleRadius(bool isMe) {
    return BorderRadius.only(
      topLeft: const Radius.circular(15),
      topRight: const Radius.circular(15),
      bottomLeft: Radius.circular(isMe ? 15 : 4),
      bottomRight: Radius.circular(isMe ? 4 : 15),
    );
  }

  Widget _buildStyledBubbleContainer({
    required bool isMe,
    required BorderRadius borderRadius,
    required Widget child,
    Key? key,
    BoxConstraints? constraints,
    EdgeInsetsGeometry? padding,
    bool highlighted = false,
  }) {
    return ClipRRect(
      borderRadius: borderRadius,
      child: BackdropFilter(
        filter: isMe
            ? ImageFilter.blur(sigmaX: 14, sigmaY: 14)
            : ImageFilter.blur(sigmaX: 0, sigmaY: 0),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          key: key,
          margin: const EdgeInsets.only(bottom: 7),
          constraints: constraints,
          padding: padding,
          decoration: BoxDecoration(
            color: isMe ? null : _incomingBubbleColor,
            gradient: isMe
                ? LinearGradient(
                    colors: _isDarkMode
                        ? [
                            Colors.white.withValues(alpha: 0.18),
                            AppColors.blueDark.withValues(alpha: 0.20),
                            AppColors.magentaDark.withValues(alpha: 0.13),
                          ]
                        : [
                            Colors.white.withValues(alpha: 0.74),
                            AppColors.blue.withValues(alpha: 0.18),
                            AppColors.magenta.withValues(alpha: 0.10),
                          ],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  )
                : null,
            borderRadius: borderRadius,
            border: Border.all(
              color: highlighted
                  ? AppColors.blue.withValues(alpha: _isDarkMode ? 0.95 : 0.82)
                  : isMe
                  ? Colors.white.withValues(alpha: _isDarkMode ? 0.24 : 0.62)
                  : _dividerColor,
              width: highlighted ? 1.6 : 1,
            ),
            boxShadow: [
              if (highlighted)
                BoxShadow(
                  color: AppColors.blue.withValues(
                    alpha: _isDarkMode ? 0.30 : 0.20,
                  ),
                  blurRadius: 16,
                  spreadRadius: 1,
                ),
              BoxShadow(
                color: Colors.black.withValues(
                  alpha: isMe
                      ? (_isDarkMode ? 0.18 : 0.07)
                      : (_isDarkMode ? 0.12 : 0.035),
                ),
                blurRadius: isMe ? 12 : 7,
                offset: Offset(0, isMe ? 5 : 3),
              ),
            ],
          ),
          foregroundDecoration: highlighted
              ? BoxDecoration(
                  color: AppColors.blue.withValues(
                    alpha: _isDarkMode ? 0.09 : 0.06,
                  ),
                  borderRadius: borderRadius,
                )
              : null,
          child: child,
        ),
      ),
    );
  }

  bool _isEmojiOnlyMessage(String message) {
    final compact = message.replaceAll(RegExp(r'\s+'), '');
    if (compact.isEmpty) return false;

    for (final rune in compact.runes) {
      if (_isEmojiRune(rune) || _isEmojiModifierRune(rune)) continue;
      return false;
    }
    return true;
  }

  int _emojiMessageCount(String message) {
    final compact = message.replaceAll(RegExp(r'\s+'), '');
    var count = 0;
    for (final rune in compact.runes) {
      if (_isEmojiRune(rune)) count++;
    }
    return max(1, count);
  }

  bool _isEmojiRune(int rune) {
    return (rune >= 0x1F000 && rune <= 0x1FAFF) ||
        (rune >= 0x2600 && rune <= 0x27BF) ||
        (rune >= 0x2300 && rune <= 0x23FF) ||
        (rune >= 0x1F1E6 && rune <= 0x1F1FF);
  }

  bool _isEmojiModifierRune(int rune) {
    return rune == 0x200D ||
        rune == 0xFE0F ||
        rune == 0xFE0E ||
        (rune >= 0x1F3FB && rune <= 0x1F3FF) ||
        (rune >= 0xE0020 && rune <= 0xE007F);
  }

  _ParsedReplyMessage? _parseReplyMessage(String message) {
    final lines = message.split('\n');
    if (lines.length < 2) return null;

    final firstLine = lines.first.trim();
    final match = RegExp(r'^↩(?:️)?\s*(.*)$').firstMatch(firstLine);
    if (match == null) return null;

    final payload = (match.group(1) ?? '').trim();
    final separatorIndex = payload.indexOf(':');
    if (separatorIndex < 0 || separatorIndex == payload.length - 1) {
      return null;
    }

    final rawSender = payload.substring(0, separatorIndex).trim();
    final quote = payload.substring(separatorIndex + 1).trim();
    final body = lines.skip(1).join('\n').trim();
    if (quote.isEmpty || body.isEmpty) return null;
    final sender = rawSender.isEmpty ? 'Reply' : rawSender;
    return _ParsedReplyMessage(sender: sender, quote: quote, body: body);
  }

  Widget _buildInlineReplyQuote(
    _ParsedReplyMessage reply, {
    required bool isMe,
  }) {
    final quoteBackground = isMe
        ? Colors.black.withValues(alpha: _isDarkMode ? 0.18 : 0.08)
        : AppTheme.brandPrimary.withValues(alpha: _isDarkMode ? 0.16 : 0.08);
    final quoteTextColor = isMe ? _outgoingTextColor : _incomingTextColor;
    final accentColor = isMe
        ? Colors.white.withValues(alpha: _isDarkMode ? 0.9 : 0.7)
        : AppTheme.brandPrimary;

    return SizedBox(
      width: double.infinity,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: quoteBackground,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 7, 8, 7),
          child: IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(
                  width: 2.5,
                  decoration: BoxDecoration(
                    color: accentColor,
                    borderRadius: BorderRadius.circular(6),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        reply.sender,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: quoteTextColor,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w800,
                          height: 1.15,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        reply.quote,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: quoteTextColor.withValues(alpha: 0.78),
                          fontSize: 12.5,
                          fontWeight: FontWeight.w500,
                          height: 1.25,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildMessageMeta({
    required String time,
    required bool isMe,
    required bool isSeenByOther,
    required Color textColor,
    bool edited = false,
    bool failed = false,
    VoidCallback? onRetry,
  }) {
    // Gönderilemedi: saat/tik yerine kırmızı "!" + "Tap to retry" — dokununca
    // yeniden gönderilir. Balon silinmez.
    if (failed && isMe) {
      return GestureDetector(
        onTap: onRetry,
        behavior: HitTestBehavior.opaque,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: const [
            Text(
              'Tap to retry',
              style: TextStyle(
                color: Color(0xFFE85D55),
                fontSize: 10.5,
                fontWeight: FontWeight.w700,
              ),
            ),
            SizedBox(width: 4),
            Icon(
              Icons.error_outline_rounded,
              color: Color(0xFFE85D55),
              size: 15,
            ),
          ],
        ),
      );
    }
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (edited) ...[
          Text(
            'edited',
            style: TextStyle(
              color: textColor.withValues(alpha: 0.5),
              fontSize: 10,
              fontStyle: FontStyle.italic,
            ),
          ),
          const SizedBox(width: 4),
        ],
        Text(
          time,
          style: TextStyle(
            color: textColor.withValues(alpha: 0.58),
            fontSize: 10,
            fontWeight: FontWeight.w600,
          ),
        ),
        if (isMe) ...[
          const SizedBox(width: 4),
          _buildReadReceiptIcon(
            isSeenByOther: isSeenByOther,
            fallbackColor: textColor.withValues(alpha: 0.54),
          ),
        ],
      ],
    );
  }

  Widget _buildReadReceiptIcon({
    required bool isSeenByOther,
    required Color fallbackColor,
  }) {
    // WhatsApp tarzı: her zaman çift tik göster.
    // Okunmadıysa gri (fallbackColor), okununca mavi.
    return Icon(
      Icons.done_all_rounded,
      size: 16,
      color: isSeenByOther ? const Color(0xFF1A9FE8) : fallbackColor,
    );
  }

  /// Medyaya dokununca tam ekran (pinch-zoom destekli) görüntüleyici açar.
  /// Hem yüklenmiş (http) görselleri hem de henüz yüklenmekte olan optimistic
  /// lokal dosyaları destekler.
  Future<void> _openFullscreenImage(
    String imageUrl, {
    String? heroTag,
    MediaReference? mediaReference,
  }) async {
    var resolvedUrl = imageUrl;
    if (mediaReference != null &&
        mediaReference.canRefresh &&
        (resolvedUrl.isEmpty ||
            mediaReference.expiresAt?.isBefore(
                  DateTime.now().add(const Duration(seconds: 10)),
                ) ==
                true)) {
      final refreshed = await SignedMediaResolver.instance.refreshOnce(
        mediaReference,
      );
      if (refreshed != null && refreshed.url.isNotEmpty) {
        resolvedUrl = refreshed.url;
      }
    }
    if (!mounted || resolvedUrl.isEmpty) return;
    Navigator.of(context).push(
      PageRouteBuilder<void>(
        opaque: false,
        barrierColor: Colors.black,
        // Hero uçuşuyla çakışmaması için geçişi kısa tut.
        transitionDuration: const Duration(milliseconds: 220),
        reverseTransitionDuration: const Duration(milliseconds: 180),
        pageBuilder: (context, animation, secondaryAnimation) =>
            _FullscreenImageViewer(
              imageUrl: resolvedUrl,
              heroTag: heroTag,
              mediaReference: mediaReference,
            ),
        transitionsBuilder: (context, animation, secondaryAnimation, child) =>
            FadeTransition(opacity: animation, child: child),
      ),
    );
  }

  /// Verilen [tag] varsa [child]'ı Hero ile sarar; yoksa aynen döndürür.
  Widget _wrapHero(String? tag, Widget child) {
    if (tag == null) return child;
    return Hero(tag: tag, child: child);
  }

  Widget _buildImageBubble(
    String imageUrl,
    bool isMe,
    String time,
    bool isSeenByOther, {
    Key? bubbleKey,
    String? heroTag,
    int? imageWidth,
    int? imageHeight,
    MediaReference? imageMedia,
    String? localPreviewPath,
    bool highlighted = false,
  }) {
    final bubbleRadius = _messageBubbleRadius(isMe);
    final previewSize = _messageImagePreviewSize(
      imageWidth: imageWidth,
      imageHeight: imageHeight,
    );
    final boxW = previewSize.width;
    final boxH = previewSize.height;
    // http olmayan url (lokal önizleme/medya referansı yok) = henüz
    // yüklenmekte olan lokal dosya.
    final isUploading =
        localPreviewPath == null &&
        imageMedia == null &&
        !imageUrl.startsWith('http');

    Widget image(BoxFit fit) {
      Widget placeholder(BuildContext context) => const Center(
        child: SizedBox(
          width: 26,
          height: 26,
          child: CircularProgressIndicator(
            strokeWidth: 2.5,
            color: Colors.white70,
          ),
        ),
      );
      Widget error(BuildContext context) => const Center(
        child: Icon(
          Icons.broken_image_rounded,
          size: 44,
          color: Colors.white54,
        ),
      );
      Widget remote() => CachedImage(
        imageUrl,
        mediaReference: imageMedia,
        width: boxW,
        height: boxH,
        fit: fit,
        placeholder: placeholder,
        errorWidget: error,
      );

      if (localPreviewPath != null) {
        return Image.file(
          File(localPreviewPath),
          width: boxW,
          height: boxH,
          fit: fit,
          errorBuilder: (context, _, _) => remote(),
        );
      }
      if (imageMedia != null || imageUrl.startsWith('http')) return remote();
      return Image.file(
        File(imageUrl),
        width: boxW,
        height: boxH,
        fit: fit,
        errorBuilder: (context, _, _) => error(context),
      );
    }

    return Align(
      alignment: isMe ? Alignment.centerRight : Alignment.centerLeft,
      child: _buildStyledBubbleContainer(
        key: bubbleKey,
        isMe: isMe,
        borderRadius: bubbleRadius,
        constraints: BoxConstraints(
          maxWidth: MediaQuery.sizeOf(context).width * 0.68,
        ),
        padding: const EdgeInsets.all(3),
        highlighted: highlighted,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: Stack(
            children: [
              _wrapHero(
                heroTag,
                ChatImageFrame(
                  key: const ValueKey('chat-image-preview-frame'),
                  size: previewSize,
                  imageBuilder: image,
                ),
              ),
              if (isUploading)
                const Positioned.fill(
                  child: IgnorePointer(
                    child: Center(
                      child: SizedBox(
                        width: 34,
                        height: 34,
                        child: CircularProgressIndicator(
                          strokeWidth: 3,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
                ),
              // WhatsApp gibi: alt kenarda hafif karartma, üstünde saat/tik.
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: IgnorePointer(
                  child: Container(
                    height: 44,
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          Colors.transparent,
                          Colors.black.withValues(alpha: 0.42),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              Positioned(
                right: 8,
                bottom: 6,
                child: _buildMessageMeta(
                  time: time,
                  isMe: isMe,
                  isSeenByOther: isSeenByOther,
                  textColor: Colors.white,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Belge balonu (WhatsApp düzeni): PDF'te ilk sayfa önizlemesi + bilgi
  /// paneli; http olmayan url = yükleniyor (rozette spinner).
  Widget _buildFileBubble({
    required String fileUrl,
    required String fileName,
    required bool isMe,
    required String time,
    required bool isSeenByOther,
    MediaReference? fileMedia,
    String? localPreviewPath,
    Key? bubbleKey,
    bool highlighted = false,
  }) {
    final textColor = isMe ? _outgoingTextColor : _incomingTextColor;
    final isUploading =
        !fileUrl.startsWith('http') && fileMedia?.canRefresh != true;
    final screen = MediaQuery.sizeOf(context);
    return Align(
      alignment: isMe ? Alignment.centerRight : Alignment.centerLeft,
      child: _buildStyledBubbleContainer(
        key: bubbleKey,
        isMe: isMe,
        borderRadius: _messageBubbleRadius(isMe),
        constraints: BoxConstraints(maxWidth: screen.width * 0.68),
        padding: const EdgeInsets.all(3),
        highlighted: highlighted,
        child: ChatDocumentCard(
          fileName: fileName,
          source: fileUrl,
          media: fileMedia,
          localPreviewPath: localPreviewPath,
          service: _pdfPreviews,
          width: chatMediaWidth(screen),
          isDark: _isDarkMode,
          textColor: textColor,
          uploading: isUploading,
          meta: _buildMessageMeta(
            time: time,
            isMe: isMe,
            isSeenByOther: isSeenByOther,
            textColor: textColor,
          ),
        ),
      ),
    );
  }

  String _formatTime(DateTime date) {
    final local = date.toLocal();
    final hour = local.hour.toString().padLeft(2, '0');
    final minute = local.minute.toString().padLeft(2, '0');
    return '$hour:$minute';
  }

  String _formatDateSeparator(DateTime date) {
    final local = date.toLocal();
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(local.year, local.month, local.day);
    if (day == today) return 'Today';
    if (day == today.subtract(const Duration(days: 1))) return 'Yesterday';
    final dd = local.day.toString().padLeft(2, '0');
    final mm = local.month.toString().padLeft(2, '0');
    return '$dd.$mm.${local.year}';
  }

  Widget _buildInactiveBanner() {
    if (_newChatAccess &&
        _chat?.isBlocked != true &&
        _chat?.blockedByMe != true &&
        _chat?.blockedMe != true &&
        _chat?.otherUserUnavailable != true) {
      if (!_accessVerified &&
          !_accessRefreshFailed &&
          !_visitChatEnded &&
          _scopeCurrent) {
        return _buildMessageInput(checking: true);
      }
      return SafeArea(
        top: false,
        child: ChatAccessNotice(
          access: _chat!.access,
          expired: _visitChatEnded,
          refreshFailed: _accessRefreshFailed && !_visitChatEnded,
          onRefresh: () =>
              unawaited(_loadChat(silent: true, preserveScroll: true)),
          onProfile: _effectiveOtherUserId.isEmpty ? null : _openOtherProfile,
        ),
      );
    }
    if (_chat == null) return const SizedBox.shrink();
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
      decoration: BoxDecoration(
        color: _composerBackground,
        border: Border(top: BorderSide(color: _dividerColor)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: _isDarkMode ? 0.18 : 0.05),
            blurRadius: 8,
          ),
        ],
      ),
      child: SafeArea(
        child: Text(
          _chat?.isBlocked == true ||
                  _chat?.blockedByMe == true ||
                  _chat?.blockedMe == true
              ? 'Messaging is paused because one of you blocked the other. You can still view your chat history.'
              : _chat?.otherUserUnavailable == true
              ? 'This account can no longer receive new messages. You can still view your chat history.'
              : 'You’re no longer friends. Your chat history is still available. Connect again to send messages.',
          textAlign: TextAlign.center,
          style: TextStyle(color: _mutedTextColor, fontSize: 13),
        ),
      ),
    );
  }

  Widget _buildMessageInput({bool checking = false}) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    const composerBlue = Color(0xFF1A9FE8);
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 7, 10, 7),
      decoration: BoxDecoration(
        color: _composerBackground,
        border: Border(top: BorderSide(color: _dividerColor)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: _isDarkMode ? 0.16 : 0.05),
            blurRadius: 12,
            offset: const Offset(0, -4),
          ),
        ],
      ),
      child: SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (!checking && _replyingTo != null)
              _buildReplyPreview(_replyingTo!),
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                _buildComposerIconButton(
                  icon: Icons.add_rounded,
                  onPressed: checking ? null : _openAttachmentSheet,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 42),
                    decoration: BoxDecoration(
                      color: _isDarkMode
                          ? const Color(0xFF101927)
                          : const Color(0xFFF4F7FB),
                      borderRadius: BorderRadius.circular(21),
                      border: Border.all(
                        color: _isDarkMode
                            ? composerBlue.withValues(alpha: 0.18)
                            : const Color(0xFFDDE7F1),
                      ),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        const SizedBox(width: 14),
                        Expanded(
                          // No editable control or keyboard while permission is unresolved.
                          child: checking
                              ? Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 4,
                                    vertical: 10,
                                  ),
                                  child: Text(
                                    _messageController.text.isEmpty
                                        ? 'Message…'
                                        : _messageController.text,
                                    key: const ValueKey('chat-access-checking'),
                                    maxLines: 5,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: _mutedTextColor,
                                      fontSize: 15.5,
                                      height: 1.25,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                )
                              : TextField(
                                  controller: _messageController,
                                  onChanged: _onMessageTextChanged,
                                  keyboardType: TextInputType.multiline,
                                  textInputAction: TextInputAction.newline,
                                  minLines: 1,
                                  maxLines: 5,
                                  style: TextStyle(
                                    color: colors.onSurface,
                                    fontSize: 15.5,
                                    height: 1.25,
                                    fontWeight: FontWeight.w500,
                                  ),
                                  decoration: InputDecoration(
                                    hintText: '',
                                    hintStyle: TextStyle(
                                      color: _mutedTextColor,
                                    ),
                                    border: InputBorder.none,
                                    enabledBorder: InputBorder.none,
                                    focusedBorder: InputBorder.none,
                                    filled: false,
                                    isDense: true,
                                    contentPadding: const EdgeInsets.symmetric(
                                      horizontal: 4,
                                      vertical: 10,
                                    ),
                                  ),
                                ),
                        ),
                        const SizedBox(width: 10),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                SizedBox(
                  width: 44,
                  height: 44,
                  child: checking
                      ? const Center(
                          child: SizedBox.square(
                            dimension: 18,
                            child: CircularProgressIndicator(
                              key: ValueKey('chat-access-progress'),
                              semanticsLabel: 'Verifying chat access',
                              strokeWidth: 2,
                              color: composerBlue,
                            ),
                          ),
                        )
                      : DecoratedBox(
                          decoration: BoxDecoration(
                            color: composerBlue,
                            shape: BoxShape.circle,
                            boxShadow: [
                              BoxShadow(
                                color: composerBlue.withValues(alpha: 0.30),
                                blurRadius: 12,
                                offset: const Offset(0, 5),
                              ),
                            ],
                          ),
                          child: IconButton(
                            tooltip: 'Gonder',
                            icon: const Icon(
                              Icons.send_rounded,
                              color: Colors.white,
                              size: 20,
                            ),
                            onPressed: _sendMessage,
                          ),
                        ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// WhatsApp tarzı reply preview: composer'ın üstünde, kapatılabilir quote şeridi.
  Widget _buildReplyPreview(ChatMessage target) {
    final snippet = target.messageType == 'image'
        ? '📷 Photo'
        : target.messageType == 'file'
        ? '📄 ${target.fileName ?? 'Document'}'
        : target.messageType == 'venue'
        ? '📍 ${target.venue?.name ?? 'Venue'}'
        : _visibleMessageBody(target.text ?? '');
    final senderLabel = _isMessageSentByMe(target)
        ? 'You'
        : widget.otherName.split(' ').first;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: _isDarkMode ? const Color(0xFF131D29) : const Color(0xFFF0F4F8),
        borderRadius: BorderRadius.circular(14),
        border: Border(
          left: BorderSide(color: AppTheme.brandPrimary, width: 3),
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  senderLabel,
                  style: TextStyle(
                    color: AppTheme.brandPrimary,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  snippet,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: _mutedTextColor, fontSize: 13),
                ),
              ],
            ),
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            icon: Icon(Icons.close_rounded, color: _mutedTextColor, size: 20),
            onPressed: _cancelReply,
          ),
        ],
      ),
    );
  }

  Widget _buildComposerIconButton({
    required IconData icon,
    required VoidCallback? onPressed,
  }) {
    const composerBlue = Color(0xFF1A9FE8);
    return SizedBox(
      width: 42,
      height: 42,
      child: DecoratedBox(
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(color: composerBlue.withValues(alpha: 0.38)),
          color: _isDarkMode
              ? composerBlue.withValues(alpha: 0.10)
              : composerBlue.withValues(alpha: 0.08),
        ),
        child: IconButton(
          padding: EdgeInsets.zero,
          icon: Icon(
            icon,
            color: onPressed == null
                ? Theme.of(context).disabledColor
                : composerBlue,
            size: 25,
          ),
          onPressed: onPressed,
        ),
      ),
    );
  }

  /// WhatsApp tarzı ek menüsü: + butonuna basınca çıkan seçenekler.
  void _openAttachmentSheet() {
    if (!mounted || !_canWrite) return;
    FocusManager.instance.primaryFocus?.unfocus();
    final isDark = _isDarkMode;
    // Uygulamanın sheet/dialog paleti: sayfa zemininden bir ton ayrışır.
    final surface = isDark ? const Color(0xFF121A2B) : Colors.white;
    final titleColor = isDark ? Colors.white : AppColors.lightTextPrimary;
    final labelColor = isDark
        ? Colors.white.withValues(alpha: 0.78)
        : AppColors.lightTextSecondary;

    showModalBottomSheet<void>(
      context: context,
      backgroundColor: surface,
      barrierColor: Colors.black.withValues(alpha: isDark ? 0.55 : 0.35),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
      ),
      builder: (ctx) {
        Widget option({
          required IconData icon,
          required String label,
          required Color color,
          required VoidCallback onTap,
        }) {
          return Expanded(
            child: Semantics(
              button: true,
              label: label,
              child: InkWell(
                borderRadius: BorderRadius.circular(18),
                onTap: () {
                  HapticFeedback.selectionClick();
                  Navigator.of(ctx).pop();
                  onTap();
                },
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 60,
                        height: 60,
                        decoration: BoxDecoration(
                          color: color.withValues(alpha: isDark ? 0.18 : 0.12),
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(
                            color: color.withValues(
                              alpha: isDark ? 0.28 : 0.18,
                            ),
                          ),
                        ),
                        child: Icon(icon, color: color, size: 27),
                      ),
                      const SizedBox(height: 9),
                      Text(
                        label,
                        style: TextStyle(
                          color: labelColor,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        }

        return SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // Tutma çubuğu — uygulamadaki diğer sheet'lerle aynı.
                Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: (isDark ? Colors.white : Colors.black).withValues(
                      alpha: isDark ? 0.22 : 0.14,
                    ),
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  'Share',
                  style: TextStyle(
                    color: titleColor,
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.2,
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    option(
                      icon: Icons.photo_camera_rounded,
                      label: 'Camera',
                      color: AppColors.magenta,
                      onTap: () => _pickAndSendImage(ImageSource.camera),
                    ),
                    option(
                      icon: Icons.photo_library_rounded,
                      label: 'Photos',
                      color: AppColors.blue,
                      onTap: () => _pickAndSendImage(ImageSource.gallery),
                    ),
                    option(
                      icon: Icons.description_rounded,
                      label: 'Document',
                      color: AppColors.teal,
                      onTap: _pickAndSendFile,
                    ),
                    // Location ve Event şimdilik gizli — hazır olunca buraya
                    // eklenecek.
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  /// Belge seç → önizleme/onay → optimistic bubble → yükle → mesajı gönder.
  Future<void> _pickAndSendFile() async {
    if (!mounted || !_canWrite) return;
    final cid = _normalizeChatId(_chatId);
    if (cid == null) {
      unawaited(
        showPremiumErrorDialog(
          context,
          message:
              'This chat is not ready yet. Open the active conversation to send a message.',
        ),
      );
      return;
    }

    final FilePickerResult? result;
    try {
      result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: const [
          'pdf',
          'doc',
          'docx',
          'xls',
          'xlsx',
          'ppt',
          'pptx',
          'txt',
          'csv',
        ],
      );
    } catch (e) {
      debugPrint('❌ file pick error: $e');
      if (!mounted || !_scopeCurrent) return;
      await showPremiumErrorDialog(
        context,
        message: 'Could not access the file. Please try again.',
      );
      return;
    }
    final pickedPath = result?.files.single.path;
    if (pickedPath == null || !mounted || !_canWrite) return;
    final pickedName = result!.files.single.name;
    final pickedSize = result.files.single.size;
    if (pickedSize > ChatPdfPreviewService.maxDocumentBytes) {
      await showPremiumErrorDialog(
        context,
        message: 'Documents must be 25 MB or smaller.',
      );
      return;
    }
    final confirmed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => ChatDocumentPreviewPage(
          file: File(pickedPath),
          fileName: pickedName,
          fileSize: pickedSize,
        ),
      ),
    );
    if (!mounted || confirmed != true || !_canWrite) {
      return;
    }

    final clientMessageId = _nextClientMessageId();
    final optimisticTempId = 'temp-$clientMessageId';
    _mergeOrInsertMessage(
      ChatMessage(
        id: optimisticTempId,
        messageType: 'file',
        text: null,
        fileUrl: pickedPath,
        fileName: pickedName,
        createdAt: DateTime.now(),
        senderId: _currentUserId,
        isMe: true,
        clientMessageId: clientMessageId,
      ),
    );

    try {
      final uploaded = await _repo.uploadChatFile(File(pickedPath));
      if (!mounted || !_scopeCurrent) {
        return;
      }
      if (!_canWrite) {
        _removeMessageById(optimisticTempId);
        return;
      }
      final sentMessage = await _repo.sendMessage(
        cid,
        messageType: 'file',
        fileUrl: uploaded.url,
        fileObjectKey: uploaded.objectKey,
        fileName: uploaded.fileName.isNotEmpty ? uploaded.fileName : pickedName,
        clientMessageId: clientMessageId,
      );
      if (!mounted || !_scopeCurrent) {
        return;
      }
      _confirmedDocumentPreviews[sentMessage.id] = pickedPath;
      _removeMessageById(optimisticTempId);
      _mergeOrInsertMessage(sentMessage);
    } catch (e) {
      debugPrint('❌ sendFile error: $e');
      if (!mounted || !_scopeCurrent) {
        return;
      }
      _removeMessageById(optimisticTempId);
      if (_isBlockedOrInactiveError(e)) {
        final accountUnavailable = _isRecipientUnavailableError(e);
        _denyChatWrite(e);
        await showPremiumErrorDialog(
          context,
          title: accountUnavailable
              ? 'Account unavailable'
              : 'Messaging paused',
          message: accountUnavailable
              ? 'This account can no longer receive new messages. You can still view your chat history.'
              : 'This chat is unavailable for new messages. Your chat history is still available.',
        );
        return;
      }
      await showPremiumErrorDialog(
        context,
        message:
            'Document could not be sent: ${e.toString().replaceAll(RegExp(r'^Exception:?\s*'), '')}',
      );
    }
  }

  /// Belgeyi WhatsApp gibi UYGULAMA İÇİNDE açar: dosya güvenli şekilde
  /// indirilir (imzalı URL yenileme + boyut sınırı servis içinde), PDF'ler
  /// uygulama içi görüntüleyicide, diğer belgeler sistemin dosya
  /// önizlemesinde açılır. Depolama linki tarayıcıya hiç verilmez.
  Future<void> _openDocument(ChatMessage message) async {
    final source = _fileSource(message);
    final media = message.fileMedia;
    final localPath = _confirmedDocumentPreviews[message.id];
    if (localPath == null &&
        !source.startsWith('http') &&
        media?.canRefresh != true) {
      return; // henüz yükleniyor
    }
    if (_openingDocument) return;
    _openingDocument = true;
    final fileName = message.fileName ?? 'Document';
    final navigator = Navigator.of(context, rootNavigator: true);
    var loaderShown = false;
    // Hızlı (önbellekteki) açılışlarda yükleme göstergesi yanıp sönmesin.
    final loaderTimer = Timer(const Duration(milliseconds: 250), () {
      if (!mounted) return;
      loaderShown = true;
      unawaited(
        showDialog<void>(
          context: context,
          useRootNavigator: true,
          barrierDismissible: false,
          barrierColor: Colors.black.withValues(alpha: 0.35),
          builder: (_) => const PopScope(
            canPop: false,
            child: Center(
              child: CircularProgressIndicator(color: Colors.white),
            ),
          ),
        ),
      );
    });
    File? file;
    try {
      file = await _pdfPreviews.documentFile(
        source: source,
        fileName: fileName,
        media: media,
        localPath: localPath,
      );
    } catch (error) {
      debugPrint('[chat] document open failed: $error');
    } finally {
      loaderTimer.cancel();
      if (loaderShown) navigator.pop();
      _openingDocument = false;
    }
    if (!mounted) return;
    if (file == null) {
      _showDocumentOpenError();
      return;
    }
    if (isChatPdf(fileName)) {
      final size = await file.length();
      if (!mounted) return;
      await Navigator.of(context).push<bool>(
        MaterialPageRoute(
          fullscreenDialog: true,
          builder: (_) => ChatDocumentPreviewPage(
            file: file!,
            fileName: fileName,
            fileSize: size,
            viewOnly: true,
          ),
        ),
      );
      return;
    }
    final result = await OpenFilex.open(file.path);
    if (mounted && result.type != ResultType.done) _showDocumentOpenError();
  }

  void _showDocumentOpenError() {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Could not open the document.')),
    );
  }

  /// Galeriden seç ya da kameradan çek → optimistic lokal bubble → Spaces'e
  /// yükle → image mesajı olarak gönder. Hata olursa bubble geri alınır.
  Future<void> _pickAndSendImage(ImageSource source) async {
    if (!mounted || !_canWrite) return;
    final cid = _normalizeChatId(_chatId);
    if (cid == null) {
      unawaited(
        showPremiumErrorDialog(
          context,
          message:
              'This chat is not ready yet. Open the active conversation to send a message.',
        ),
      );
      return;
    }

    File? pickedFile;
    try {
      if (source == ImageSource.camera) {
        final result = await Navigator.push<File>(
          context,
          cameraRoute<File>(
            builder: (_) => const CameraScreen(
              useFrontCamera: false,
              optimizeForUpload: true,
              allowVideo: false,
              previewConfirmLabel: 'Send',
              previewConfirmIcon: Icons.send_rounded,
              // Sohbet fotoğrafı doğal oranında (4:3) gitsin — ekran oranına
              // (ince/uzun) kırpılmasın.
              cropToScreen: false,
            ),
          ),
        );
        pickedFile = result;
      } else {
        final picked = await ImagePicker().pickImage(
          source: source,
          maxWidth: 1600,
          maxHeight: 1600,
          imageQuality: 82,
        );
        if (picked != null && mounted && _canWrite) {
          pickedFile = await Navigator.push<File>(
            context,
            MaterialPageRoute(
              fullscreenDialog: true,
              builder: (_) => PreviewScreen(
                file: File(picked.path),
                cancelLabel: 'Back',
                confirmLabel: 'Send',
                confirmIcon: Icons.send_rounded,
                // Gallery photos have arbitrary aspect ratios — show the whole
                // image instead of a zoomed-in crop.
                imageFit: BoxFit.contain,
                // Sending a gallery photo: no caption tool and no re-download
                // (it's already in the user's gallery).
                allowText: false,
                allowDownload: false,
              ),
            ),
          );
        }
      }
    } catch (e) {
      debugPrint('❌ image pick error: $e');
      if (!mounted || !_scopeCurrent) return;
      await showPremiumErrorDialog(
        context,
        message: source == ImageSource.camera
            ? 'Could not access the camera. Check camera permission in Settings.'
            : 'Could not access the gallery. Check photo permission in Settings.',
      );
      return;
    }
    if (pickedFile == null || !_canWrite) return;

    final (sourceWidth, sourceHeight) = await _decodeImageSize(pickedFile);
    if (!mounted || !_canWrite) return;
    final uploadFile = await MediaCompressor.compressImage(
      pickedFile,
      maxDimension: 1280,
      quality: 78,
      sourceWidth: sourceWidth,
      sourceHeight: sourceHeight,
    );
    if (!mounted || !_canWrite) return;

    // Resmin gerçek boyutunu decode et → hem optimistic balon hem backend'e
    // gönderilir, böylece alıcıda resim indirilmeden önce doğru en-boy kutusu
    // ayrılır (layout kaymaz, scroll bozulmaz).
    final (imgW, imgH) = await _decodeImageSize(uploadFile);
    if (!mounted || !_canWrite) return;

    final clientMessageId = _nextClientMessageId();
    final optimisticTempId = 'temp-$clientMessageId';
    // Lokal dosya yolu image_url olarak konur; bubble http olmayanı Image.file
    // ile çizer ve yükleme spinner'ı gösterir.
    _mergeOrInsertMessage(
      ChatMessage(
        id: optimisticTempId,
        messageType: 'image',
        text: null,
        imageUrl: uploadFile.path,
        imageWidth: imgW,
        imageHeight: imgH,
        createdAt: DateTime.now(),
        senderId: _currentUserId,
        isMe: true,
        clientMessageId: clientMessageId,
      ),
    );

    try {
      final uploaded = await _repo.uploadChatImage(uploadFile);
      if (!mounted || !_scopeCurrent) return;
      if (!_canWrite) {
        _removeMessageById(optimisticTempId);
        return;
      }
      final sentMessage = await _repo.sendMessage(
        cid,
        messageType: 'image',
        imageUrl: uploaded.url,
        imageObjectKey: uploaded.objectKey,
        imageWidth: imgW,
        imageHeight: imgH,
        clientMessageId: clientMessageId,
        localUploadedImage: uploadFile,
      );
      if (!mounted || !_scopeCurrent) return;
      _confirmedImagePreviews[sentMessage.id] = uploadFile.path;
      _removeMessageById(optimisticTempId);
      _mergeOrInsertMessage(sentMessage);
    } catch (e) {
      debugPrint('❌ sendImage error: $e');
      if (!mounted || !_scopeCurrent) return;
      _removeMessageById(optimisticTempId);
      if (_isBlockedOrInactiveError(e)) {
        final accountUnavailable = _isRecipientUnavailableError(e);
        _denyChatWrite(e);
        await showPremiumErrorDialog(
          context,
          title: accountUnavailable
              ? 'Account unavailable'
              : 'Messaging paused',
          message: accountUnavailable
              ? 'This account can no longer receive new messages. You can still view your chat history.'
              : 'This chat is unavailable for new messages. Your chat history is still available.',
        );
        return;
      }
      await showPremiumErrorDialog(
        context,
        message:
            'Photo could not be sent: ${e.toString().replaceAll(RegExp(r'^Exception:?\s*'), '')}',
      );
    }
  }
}

class _ParsedReplyMessage {
  final String sender;
  final String quote;
  final String body;

  const _ParsedReplyMessage({
    required this.sender,
    required this.quote,
    required this.body,
  });
}

class _SwipeToReply extends StatefulWidget {
  final Widget child;
  final VoidCallback onReply;
  final bool enabled;

  const _SwipeToReply({
    required this.child,
    required this.onReply,
    required this.enabled,
  });

  @override
  State<_SwipeToReply> createState() => _SwipeToReplyState();
}

class _SwipeToReplyState extends State<_SwipeToReply> {
  static const double _triggerDistance = 54;
  static const double _maximumDistance = 72;
  double _offset = 0;
  bool _dragging = false;
  bool _thresholdReached = false;

  void _update(DragUpdateDetails details) {
    if (!widget.enabled) return;
    final next = (_offset + details.delta.dx)
        .clamp(0.0, _maximumDistance)
        .toDouble();
    final reached = next >= _triggerDistance;
    if (reached && !_thresholdReached) {
      HapticFeedback.selectionClick();
    }
    setState(() {
      _dragging = true;
      _offset = next;
      _thresholdReached = reached;
    });
  }

  void _finish(DragEndDetails _) {
    if (!widget.enabled) return;
    final shouldReply = _thresholdReached;
    setState(() {
      _dragging = false;
      _offset = 0;
      _thresholdReached = false;
    });
    if (shouldReply) widget.onReply();
  }

  void _cancel() {
    if (_offset == 0 && !_dragging) return;
    setState(() {
      _dragging = false;
      _offset = 0;
      _thresholdReached = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final progress = (_offset / _triggerDistance).clamp(0.0, 1.0).toDouble();
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onHorizontalDragUpdate: widget.enabled ? _update : null,
      onHorizontalDragEnd: widget.enabled ? _finish : null,
      onHorizontalDragCancel: widget.enabled ? _cancel : null,
      child: Stack(
        alignment: Alignment.centerLeft,
        children: [
          Positioned(
            left: 8,
            child: Opacity(
              opacity: progress,
              child: Transform.scale(
                scale: 0.72 + (0.28 * progress),
                child: Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: colors.primary.withValues(alpha: 0.14),
                    border: Border.all(
                      color: colors.primary.withValues(alpha: 0.32),
                    ),
                  ),
                  child: Icon(
                    Icons.reply_rounded,
                    size: 21,
                    color: colors.primary,
                  ),
                ),
              ),
            ),
          ),
          AnimatedContainer(
            duration: _dragging
                ? Duration.zero
                : const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            transform: Matrix4.translationValues(_offset, 0, 0),
            child: widget.child,
          ),
        ],
      ),
    );
  }
}

class _EmojiCategory {
  final String title;
  final IconData icon;
  final List<String> emojis;

  const _EmojiCategory({
    required this.title,
    required this.icon,
    required this.emojis,
  });
}

/// WhatsApp tarzı mesaj düzenleme overlay'i: arka plan blur'lanır, düzenlenen
/// mesaj preview olarak görünür, input klavyenin hemen üstünde inline durur.
class _EditMessageComposerOverlay extends StatefulWidget {
  final Animation<double> animation;
  final String initialText;
  final Widget bubblePreview;

  const _EditMessageComposerOverlay({
    required this.animation,
    required this.initialText,
    required this.bubblePreview,
  });

  @override
  State<_EditMessageComposerOverlay> createState() =>
      _EditMessageComposerOverlayState();
}

class _EditMessageComposerOverlayState
    extends State<_EditMessageComposerOverlay> {
  late final TextEditingController _controller;
  late final FocusNode _focusNode;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialText);
    _controller.selection = TextSelection.collapsed(
      offset: widget.initialText.length,
    );
    _focusNode = FocusNode();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focusNode.requestFocus();
    });
  }

  @override
  void dispose() {
    _focusNode.dispose();
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final next = _controller.text.trim();
    if (next.isEmpty) return;
    Navigator.of(context).pop(next);
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final colors = Theme.of(context).colorScheme;
    final fade = CurvedAnimation(
      parent: widget.animation,
      curve: Curves.easeOut,
    );
    final viewInsets = MediaQuery.of(context).viewInsets;
    final bottomPadding = viewInsets.bottom;
    final barColor = isDark
        ? const Color(0xFF141D18).withValues(alpha: 0.94)
        : Colors.white.withValues(alpha: 0.96);
    final inputColor = isDark
        ? Colors.white.withValues(alpha: 0.12)
        : const Color(0xFFF0F4F2);
    final borderColor = isDark
        ? Colors.white.withValues(alpha: 0.08)
        : const Color(0xFFE3EAF3);

    return Material(
      type: MaterialType.transparency,
      child: FadeTransition(
        opacity: fade,
        child: Stack(
          children: [
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => Navigator.of(context).maybePop(),
                child: BackdropFilter(
                  filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
                  child: Container(
                    color: Colors.black.withValues(alpha: isDark ? 0.44 : 0.28),
                  ),
                ),
              ),
            ),
            Positioned(
              left: 16,
              right: 16,
              bottom: bottomPadding + 72,
              child: Align(
                alignment: Alignment.centerRight,
                child: widget.bubblePreview,
              ),
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: bottomPadding,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: barColor,
                  border: Border(top: BorderSide(color: borderColor)),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: isDark ? 0.3 : 0.1),
                      blurRadius: 20,
                      offset: const Offset(0, -8),
                    ),
                  ],
                ),
                child: SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        SizedBox(
                          width: 40,
                          height: 40,
                          child: IconButton(
                            tooltip: 'Vazgec',
                            padding: EdgeInsets.zero,
                            icon: Icon(
                              Icons.close_rounded,
                              color: colors.onSurface,
                              size: 28,
                            ),
                            onPressed: () => Navigator.of(context).pop(),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Container(
                            constraints: const BoxConstraints(minHeight: 44),
                            decoration: BoxDecoration(
                              color: inputColor,
                              borderRadius: BorderRadius.circular(22),
                              border: Border.all(color: borderColor),
                            ),
                            child: TextField(
                              controller: _controller,
                              focusNode: _focusNode,
                              keyboardType: TextInputType.multiline,
                              textInputAction: TextInputAction.newline,
                              minLines: 1,
                              maxLines: 4,
                              style: TextStyle(
                                color: colors.onSurface,
                                fontSize: 16,
                                height: 1.25,
                                fontWeight: FontWeight.w500,
                              ),
                              decoration: InputDecoration(
                                border: InputBorder.none,
                                enabledBorder: InputBorder.none,
                                focusedBorder: InputBorder.none,
                                filled: false,
                                isDense: true,
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 16,
                                  vertical: 12,
                                ),
                                hintText: 'Edit message',
                                hintStyle: TextStyle(
                                  color: colors.onSurface.withValues(
                                    alpha: 0.45,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        SizedBox(
                          width: 48,
                          height: 48,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: const Color(0xFFE96A5B),
                              shape: BoxShape.circle,
                              boxShadow: [
                                BoxShadow(
                                  color: const Color(
                                    0xFFE96A5B,
                                  ).withValues(alpha: 0.32),
                                  blurRadius: 14,
                                  offset: const Offset(0, 6),
                                ),
                              ],
                            ),
                            child: IconButton(
                              tooltip: 'Save',
                              icon: const Icon(
                                Icons.check_rounded,
                                color: Colors.black,
                                size: 28,
                              ),
                              onPressed: _submit,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _OverlayMenuItemSpec {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final Color? color;

  const _OverlayMenuItemSpec(this.icon, this.label, this.onTap, this.color);
}

/// WhatsApp tarzı uzun-basma overlay içeriği: blur+karartılmış arka plan,
/// orijinal konumunda net kalan balon klonu, konuma göre yerleşen reaction
/// barı ve aksiyon menüsü. Route'un kendi `animation`'ı ile fade+scale yapılır
/// (ayrı bir AnimationController gerekmez), böylece açılış/kapanış otomatik
/// senkron kalır ve geri tuşu/dışına dokunma zaten route pop ile çalışır.
class _MessageActionOverlay extends StatelessWidget {
  final bool canInteract;
  final Animation<double> animation;
  final Offset bubbleOrigin;
  final Size bubbleSize;
  final bool isMe;
  final Widget bubbleChild;
  final List<String> reactionEmojis;
  final String? myReaction;
  final ValueChanged<String> onReaction;
  final VoidCallback onMoreReactions;
  final VoidCallback onReply;
  final VoidCallback onForward;
  final bool canCopy;
  final VoidCallback onCopy;
  final bool canEdit;
  final VoidCallback onEdit;
  final bool canDelete;
  final VoidCallback onDelete;
  final bool canReport;
  final VoidCallback onReport;

  const _MessageActionOverlay({
    required this.animation,
    required this.bubbleOrigin,
    required this.bubbleSize,
    required this.isMe,
    required this.bubbleChild,
    required this.reactionEmojis,
    required this.canInteract,
    required this.myReaction,
    required this.onReaction,
    required this.onMoreReactions,
    required this.onReply,
    required this.onForward,
    required this.canCopy,
    required this.onCopy,
    required this.canEdit,
    required this.onEdit,
    required this.canDelete,
    required this.onDelete,
    required this.canReport,
    required this.onReport,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final barBg = isDark ? const Color(0xFF0E1620) : Colors.white;
    final borderColor = isDark
        ? Colors.white.withValues(alpha: 0.08)
        : const Color(0xFFE3EAF3);
    final shadow = [
      BoxShadow(
        color: Colors.black.withValues(alpha: isDark ? 0.4 : 0.14),
        blurRadius: 20,
        offset: const Offset(0, 8),
      ),
    ];

    final mq = MediaQuery.of(context);
    final screenSize = mq.size;
    final topSafe = mq.padding.top;
    final bottomSafe = mq.padding.bottom;

    const gap = 10.0;
    const reactionBarHeight = 56.0;
    final reactionBarWidth = (reactionEmojis.length + 1) * 42.0 + 14;

    final items = <_OverlayMenuItemSpec>[
      if (canInteract)
        _OverlayMenuItemSpec(Icons.reply_rounded, 'Reply', onReply, null),
      _OverlayMenuItemSpec(Icons.forward_rounded, 'Forward', onForward, null),
      if (canCopy)
        _OverlayMenuItemSpec(Icons.copy_rounded, 'Copy', onCopy, null),
      if (canEdit)
        _OverlayMenuItemSpec(Icons.edit_outlined, 'Edit', onEdit, null),
      if (canDelete)
        _OverlayMenuItemSpec(
          Icons.delete_outline_rounded,
          'Delete',
          onDelete,
          const Color(0xFFEF4444),
        ),
      if (canReport)
        _OverlayMenuItemSpec(
          Icons.flag_outlined,
          'Report',
          onReport,
          const Color(0xFFEF4444),
        ),
    ];
    const menuItemHeight = 47.0;
    const menuWidth = 210.0;
    final menuHeight = items.length * menuItemHeight + 12;

    // Reaction barı her zaman balonun hemen üstünde durur (WhatsApp davranışı).
    double reactionBarTop = bubbleOrigin.dy - reactionBarHeight - gap;
    final minTop = topSafe + 8;
    if (reactionBarTop < minTop) reactionBarTop = minTop;

    // Menü varsayılan olarak balonun altına gider; sığmıyorsa (mesaj ekranın
    // altına yakınsa) reaction barının üstüne — yani mesajın üstüne — taşınır.
    final spaceBelowBubble =
        screenSize.height - bottomSafe - (bubbleOrigin.dy + bubbleSize.height);
    final fitsBelow = spaceBelowBubble >= (menuHeight + gap + 8);
    double menuTop;
    if (fitsBelow) {
      menuTop = bubbleOrigin.dy + bubbleSize.height + gap;
    } else {
      menuTop = reactionBarTop - menuHeight - gap;
      if (menuTop < minTop) menuTop = minTop;
    }

    double reactionBarLeft =
        bubbleOrigin.dx + bubbleSize.width / 2 - reactionBarWidth / 2;
    reactionBarLeft = reactionBarLeft.clamp(
      12.0,
      max(12.0, screenSize.width - reactionBarWidth - 12.0),
    );

    double menuLeft = isMe
        ? bubbleOrigin.dx + bubbleSize.width - menuWidth
        : bubbleOrigin.dx;
    menuLeft = menuLeft.clamp(
      12.0,
      max(12.0, screenSize.width - menuWidth - 12.0),
    );

    final fade = CurvedAnimation(parent: animation, curve: Curves.easeOut);
    final bubbleScale = Tween<double>(
      begin: 0.96,
      end: 1.0,
    ).animate(CurvedAnimation(parent: animation, curve: Curves.easeOutCubic));
    final barSlide = Tween<Offset>(
      begin: const Offset(0, 0.05),
      end: Offset.zero,
    ).animate(fade);

    return Material(
      type: MaterialType.transparency,
      child: Stack(
        children: [
          // 1) Blur + karartma — dışına dokunma kapatır (route zaten back'i handle eder).
          Positioned.fill(
            child: FadeTransition(
              opacity: fade,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => Navigator.of(context).maybePop(),
                child: BackdropFilter(
                  filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
                  child: Container(
                    color: Colors.black.withValues(alpha: isDark ? 0.55 : 0.38),
                  ),
                ),
              ),
            ),
          ),
          // 2) Balon: orijinal konum/boyut korunur, sadece hafif scale-in — blur'un
          // ÜSTÜNDE olduğu için net kalır, arka plandaki her şey blur'lu görünür.
          Positioned(
            left: bubbleOrigin.dx,
            top: bubbleOrigin.dy,
            width: bubbleSize.width,
            height: bubbleSize.height,
            child: GestureDetector(
              onTap: () => Navigator.of(context).maybePop(),
              child: ScaleTransition(
                scale: bubbleScale,
                alignment: isMe ? Alignment.centerRight : Alignment.centerLeft,
                child: Material(color: Colors.transparent, child: bubbleChild),
              ),
            ),
          ),
          // 3) Reaction barı
          if (canInteract)
            Positioned(
              left: reactionBarLeft,
              top: reactionBarTop,
              child: FadeTransition(
                opacity: fade,
                child: SlideTransition(
                  position: barSlide,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 7,
                    ),
                    decoration: BoxDecoration(
                      color: barBg,
                      borderRadius: BorderRadius.circular(30),
                      border: Border.all(color: borderColor),
                      boxShadow: shadow,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (final emoji in reactionEmojis)
                          InkWell(
                            borderRadius: BorderRadius.circular(24),
                            onTap: () => onReaction(emoji),
                            child: Container(
                              padding: const EdgeInsets.all(6),
                              decoration: myReaction == emoji
                                  ? BoxDecoration(
                                      color: AppTheme.brandPrimary.withValues(
                                        alpha: 0.16,
                                      ),
                                      shape: BoxShape.circle,
                                    )
                                  : null,
                              child: Text(
                                emoji,
                                style: const TextStyle(fontSize: 25),
                              ),
                            ),
                          ),
                        InkWell(
                          borderRadius: BorderRadius.circular(24),
                          onTap: onMoreReactions,
                          child: Padding(
                            padding: const EdgeInsets.all(6),
                            child: Icon(
                              Icons.add_reaction_outlined,
                              size: 22,
                              color: isDark ? Colors.white70 : Colors.black54,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          // 4) Aksiyon menüsü
          Positioned(
            left: menuLeft,
            top: menuTop,
            width: menuWidth,
            child: FadeTransition(
              opacity: fade,
              child: SlideTransition(
                position: barSlide,
                child: Container(
                  decoration: BoxDecoration(
                    color: barBg,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: borderColor),
                    boxShadow: shadow,
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (var i = 0; i < items.length; i++) ...[
                        InkWell(
                          onTap: items[i].onTap,
                          borderRadius: BorderRadius.vertical(
                            top: i == 0
                                ? const Radius.circular(16)
                                : Radius.zero,
                            bottom: i == items.length - 1
                                ? const Radius.circular(16)
                                : Radius.zero,
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 18,
                              vertical: 13,
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  items[i].icon,
                                  size: 20,
                                  color:
                                      items[i].color ??
                                      (isDark
                                          ? Colors.white.withValues(alpha: 0.85)
                                          : const Color(0xFF142033)),
                                ),
                                const SizedBox(width: 14),
                                Text(
                                  items[i].label,
                                  style: TextStyle(
                                    fontSize: 15.5,
                                    fontWeight: FontWeight.w600,
                                    color:
                                        items[i].color ??
                                        (isDark
                                            ? Colors.white.withValues(
                                                alpha: 0.9,
                                              )
                                            : const Color(0xFF142033)),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        if (i != items.length - 1)
                          Divider(
                            height: 1,
                            color: borderColor,
                            indent: 18,
                            endIndent: 18,
                          ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Sohbetteki bir görsele dokununca açılan tam ekran görüntüleyici.
/// Pinch-zoom + pan (InteractiveViewer) destekler. Hem yüklenmiş (http)
/// görselleri hem de optimistic lokal dosyaları gösterir.
///
/// Güvenli kapanma: boşluğa tek dokunuş yalnızca zoom seviyesi 1x iken kapatır —
/// kullanıcı yakınlaştırıp pan yaparken yanlışlıkla kapanmaz. Kapat butonu ve
/// çift dokunuşla zoom sıfırlama her zaman çalışır.
class _FullscreenImageViewer extends StatefulWidget {
  final String imageUrl;
  final String? heroTag;
  final MediaReference? mediaReference;

  const _FullscreenImageViewer({
    required this.imageUrl,
    this.heroTag,
    this.mediaReference,
  });

  @override
  State<_FullscreenImageViewer> createState() => _FullscreenImageViewerState();
}

class _FullscreenImageViewerState extends State<_FullscreenImageViewer> {
  final TransformationController _transform = TransformationController();
  TapDownDetails? _doubleTapDetails;

  @override
  void dispose() {
    _transform.dispose();
    super.dispose();
  }

  bool get _isZoomed => _transform.value.getMaxScaleOnAxis() > 1.05;

  void _handleTap() {
    // Yalnızca zoom yokken tek dokunuş kapatır.
    if (_isZoomed) return;
    Navigator.of(context).maybePop();
  }

  void _handleDoubleTap() {
    if (_isZoomed) {
      _transform.value = Matrix4.identity();
      return;
    }
    // Dokunulan noktaya 2.5x yakınlaş.
    final position = _doubleTapDetails?.localPosition;
    if (position == null) return;
    const scale = 2.5;
    final x = -position.dx * (scale - 1);
    final y = -position.dy * (scale - 1);
    _transform.value = Matrix4.identity()
      ..translateByDouble(x, y, 0, 1)
      ..scaleByDouble(scale, scale, scale, 1);
  }

  Widget _buildImage() {
    final url = widget.imageUrl;
    if (url.startsWith('http')) {
      return CachedImage(
        url,
        mediaReference: widget.mediaReference,
        fit: BoxFit.contain,
        placeholder: (context) =>
            const Center(child: CircularProgressIndicator(color: Colors.white)),
        errorWidget: (context) => _errorIcon(),
      );
    }
    // Optimistic lokal dosya (henüz yüklenmekte olan).
    return Image.file(
      File(url),
      fit: BoxFit.contain,
      errorBuilder: (context, error, stackTrace) => _errorIcon(),
    );
  }

  Widget _errorIcon() => const Center(
    child: Icon(Icons.broken_image, size: 64, color: Colors.white54),
  );

  @override
  Widget build(BuildContext context) {
    Widget image = _buildImage();
    if (widget.heroTag != null) {
      image = Hero(tag: widget.heroTag!, child: image);
    }
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        children: [
          Positioned.fill(
            child: GestureDetector(
              onTap: _handleTap,
              onDoubleTapDown: (d) => _doubleTapDetails = d,
              onDoubleTap: _handleDoubleTap,
              child: InteractiveViewer(
                transformationController: _transform,
                minScale: 1,
                maxScale: 5,
                child: Center(child: image),
              ),
            ),
          ),
          Positioned(
            top: MediaQuery.of(context).padding.top + 8,
            right: 12,
            child: Material(
              color: Colors.black38,
              shape: const CircleBorder(),
              child: IconButton(
                icon: const Icon(Icons.close, color: Colors.white),
                onPressed: () => Navigator.of(context).maybePop(),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
