import 'dart:async';

import 'package:flutter/material.dart';
import 'package:kmstry_frontend/core/notifications/relationship_notification_copy.dart';
import 'package:kmstry_frontend/core/performance/performance_diagnostics.dart';
import 'package:kmstry_frontend/core/ui/app_back_button.dart';
import 'package:kmstry_frontend/core/ui/premium_feedback.dart';
import 'package:kmstry_frontend/features/auth/data/auth_repository.dart';
import 'package:kmstry_frontend/features/chat/data/chat_realtime_service.dart';
import 'package:kmstry_frontend/features/messageDetail/presentation/message_detail.dart';
import 'package:kmstry_frontend/features/notifications/data/notification_model.dart';
import 'package:kmstry_frontend/features/notifications/data/notification_realtime_service.dart';
import 'package:kmstry_frontend/features/notifications/data/notification_repository.dart';
import 'package:kmstry_frontend/features/notifications/presentation/notification_unread_scope.dart';
import 'package:kmstry_frontend/features/notifications/presentation/moderation_warning_page.dart';
import 'package:kmstry_frontend/features/data_export/presentation/data_export_page.dart';
import 'package:kmstry_frontend/features/people/data/match_item_model.dart';
import 'package:kmstry_frontend/features/people/data/match_repository.dart';
import 'package:kmstry_frontend/features/venue/presentation/profile_preview_page.dart';
import 'package:kmstry_frontend/features/venue/presentation/venue_member_status_page.dart';
import 'package:kmstry_frontend/features/venue/presentation/venue_team_page.dart';
import 'package:kmstry_frontend/features/venue/presentation/venue_claim_rejected_page.dart';
import 'package:kmstry_frontend/core/venue/venue_session.dart';
import 'package:kmstry_frontend/features/content_moderation/data/pending_public_media.dart';
import 'social_notice_page.dart';

const _kKmstryBlue = Color(0xFF1A9FE8);
const _kKmstryTeal = Color(0xFF1FD9A8);
const _kKmstryPink = Color(0xFFE020D8);

class NotificationPage extends StatefulWidget {
  const NotificationPage({
    super.key,
    this.repository,
    this.matchRepository,
    this.authRepository,
    this.realtimeService,
  });
  final NotificationRepository? repository;
  final MatchRepository? matchRepository;
  final AuthRepository? authRepository;
  final NotificationRealtimeService? realtimeService;

  @override
  State<NotificationPage> createState() => _NotificationPageState();
}

class _NotificationPageState extends State<NotificationPage>
    with WidgetsBindingObserver {
  late final _repo = widget.repository ?? NotificationRepository();
  late final _matchRepo = widget.matchRepository ?? MatchRepository();
  late final _authRepo = widget.authRepository ?? AuthRepository();
  late final _realtime =
      widget.realtimeService ?? NotificationRealtimeService();
  List<NotificationModel> _list = [];
  bool _loading = true;
  String? _openingNotice;
  String? _error;
  String _activeContextType = 'PERSONAL';
  String? _activeVenueId;
  static const _pageSize = 50;
  NotificationModel? _nextPage;
  final _viewport = GlobalKey();
  final _unreadRows = <String, GlobalKey>{};
  bool _receiptScheduled = false;
  bool _checkAfterReceipt = false;
  int? _snapshotGeneration;
  String? _snapshotVenue;

  StreamSubscription<NotificationRealtimeEnvelope>? _eventsSub;
  StreamSubscription<ChatRealtimeConnectionState>? _stateSub;
  Future<void>? _readFlight;
  Future<void>? _markReadFlight;
  bool _reloadAfterRead = false;
  final _eventsDuringRead = <String, NotificationModel>{};
  int _unreadEventRevision = 0;

  bool _currentRead(int generation, String? venueId) =>
      mounted &&
      PendingPublicMediaService.instance.isCurrentSession(generation) &&
      VenueSession.instance.venueId == venueId;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _bindRealtime();
    unawaited(_realtime.ensureConnected());
    _loadNotifications();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _eventsSub?.cancel();
    _stateSub?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      if (_readFlight != null) {
        _reloadAfterRead = true;
      } else {
        unawaited(_loadNotifications());
      }
    }
  }

  Future<void> _loadNotifications({NotificationModel? before}) {
    if (!mounted) return Future.value();
    final existing = _readFlight;
    if (existing != null) return existing;
    late final Future<void> read;
    read =
        PerformanceDiagnostics.pageLoad(
          PerformancePage.notifications,
          () => _loadNotificationsUnmeasured(before),
          isMounted: () => mounted,
        ).whenComplete(() {
          if (identical(_readFlight, read)) _readFlight = null;
          if (_reloadAfterRead && mounted) {
            _reloadAfterRead = false;
            unawaited(_loadNotifications());
          }
        });
    return _readFlight = read;
  }

  Future<void> _loadNotificationsUnmeasured(NotificationModel? before) async {
    final generation = PendingPublicMediaService.instance.sessionGeneration;
    final venueId = VenueSession.instance.venueId;
    _eventsDuringRead.clear();
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      // These reads do not depend on one another. Optional match enrichment
      // retains its fallback, but account/context validation must succeed.
      final results = await Future.wait<Object>([
        _authRepo.getMe(),
        _repo.getNotifications(limit: _pageSize, before: before),
        _optionalMatches(),
      ]);
      if (!_currentRead(generation, venueId) || _reloadAfterRead) return;
      final me = results[0] as Map<String, dynamic>;
      final lastContext = (me['lastActiveContext'] ?? me['last_active_context'])
          ?.toString()
          .toUpperCase();
      _activeContextType = lastContext == 'VENUE' ? 'VENUE' : 'PERSONAL';
      _activeVenueId = (me['activeVenueId'] ?? me['active_venue_id'])
          ?.toString()
          .trim();
      if (_activeVenueId?.isEmpty == true) _activeVenueId = null;
      final list = results[1] as List<NotificationModel>;
      final matches = results[2] as List<MatchItem>;

      final matchById = <String, MatchItem>{
        for (final m in matches)
          if (m.matchId.isNotEmpty) m.matchId: m,
      };
      final matchByUserId = <String, MatchItem>{
        for (final m in matches)
          if (m.userId.isNotEmpty) m.userId: m,
      };

      final now = DateTime.now();
      final visible = list
          .where(_isVisibleForCurrentContext)
          .where((n) => n.inInboxAt(now))
          .map(
            (n) => NotificationModel(
              id: n.id,
              type: n.type,
              title: n.title,
              body: n.body,
              data: _enrichedData(
                n,
                matchById: matchById,
                matchByUserId: matchByUserId,
              ),
              contextType: n.contextType,
              venueId: n.venueId,
              isRead: n.isRead,
              createdAt: n.createdAt,
              dedupeKey: n.dedupeKey,
            ),
          )
          .where((n) => !_isStaleInterestedAfterMatch(n))
          .toList();
      setState(() {
        // A realtime event received while the snapshot was in flight must not
        // disappear when that older snapshot finishes.
        final merged = {
          if (before != null &&
              _snapshotGeneration == generation &&
              _snapshotVenue == venueId)
            for (final n in _list) n.id: n,
          for (final n in visible) n.id: n,
        };
        _snapshotGeneration = generation;
        _snapshotVenue = venueId;
        _nextPage = list.length == _pageSize ? list.last : null;
        if (before == null) _unreadRows.clear();
        for (final n in _eventsDuringRead.values) {
          if (n.inInboxAt(now) &&
              _isVisibleForCurrentContext(n) &&
              !_isStaleInterestedAfterMatch(n)) {
            merged[n.id] = n;
          }
        }
        _list = merged.values.toList()
          ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
        _loading = false;
      });
      _scheduleReceipt();
    } catch (e) {
      if (!_currentRead(generation, venueId)) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  Future<List<MatchItem>> _optionalMatches() async {
    try {
      return await _matchRepo.getMatches();
    } catch (_) {
      return const [];
    }
  }

  // ListView builds rows beyond the viewport. Only acknowledge rows
  // actually painted on the current route, including after scrolling.
  void _scheduleReceipt() {
    if (_receiptScheduled) return;
    _receiptScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _receiptScheduled = false;
      final generation = _snapshotGeneration;
      final venueId = _snapshotVenue;
      if (generation == null ||
          !_currentRead(generation, venueId) ||
          _loading ||
          ModalRoute.of(context)?.isCurrent == false ||
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.paused) {
        return;
      }
      if (_markReadFlight != null) {
        _checkAfterReceipt = true;
        return;
      }
      final viewport = _viewport.currentContext?.findRenderObject();
      if (viewport is! RenderBox || !viewport.hasSize) return;
      final bounds = Offset.zero & viewport.size;
      final visible = <NotificationModel>[];
      for (final n in _list) {
        if (n.isRead) continue;
        final row = _unreadRows[n.id]?.currentContext?.findRenderObject();
        if (row is! RenderBox || !row.attached || !row.hasSize) continue;
        final origin = row.localToGlobal(Offset.zero, ancestor: viewport);
        if (bounds.overlaps(origin & row.size)) visible.add(n);
      }
      if (visible.isNotEmpty) {
        unawaited(_markVisibleRead(generation, venueId, visible));
      }
    });
  }

  Future<void> _markVisibleRead(
    int generation,
    String? venueId,
    List<NotificationModel> visible,
  ) {
    final versions = {for (final item in visible) item.id: item.createdAt};
    final unreadRevision = _unreadEventRevision;
    late final Future<void> read;
    read =
        (() async {
          try {
            final receipt = await _repo.markVisibleAsRead(visible);
            if (!mounted || !_currentRead(generation, venueId)) return;
            // A realtime count (including a newly arrived notification) is newer
            // than our local receipt assumption; never overwrite it with zero.
            if (unreadRevision == _unreadEventRevision) {
              NotificationUnreadScope.of(
                context,
              )?.updateUnreadCount(receipt.unreadCount);
            }
            setState(() {
              _list = _list
                  .map(
                    (n) =>
                        !receipt.updatedIds.contains(n.id) ||
                            versions[n.id] != n.createdAt
                        ? n
                        : NotificationModel(
                            id: n.id,
                            type: n.type,
                            title: n.title,
                            body: n.body,
                            data: n.data,
                            contextType: n.contextType,
                            venueId: n.venueId,
                            isRead: true,
                            createdAt: n.createdAt,
                            dedupeKey: n.dedupeKey,
                          ),
                  )
                  .toList();
            });
          } catch (_) {
            // Keep the server-provided read state and allow a later visit/refresh
            // to retry. A receipt failure must not hide the notification list.
          }
        })().whenComplete(() {
          if (identical(_markReadFlight, read)) _markReadFlight = null;
          if (_checkAfterReceipt && mounted) {
            _checkAfterReceipt = false;
            _scheduleReceipt();
            WidgetsBinding.instance.ensureVisualUpdate();
          }
        });
    return _markReadFlight = read;
  }

  bool _isVisibleForCurrentContext(NotificationModel n) {
    final itemContext = n.contextType?.toUpperCase();
    if (itemContext == null || itemContext.isEmpty) return true;
    if (itemContext != _activeContextType) return false;
    if (itemContext == 'VENUE') {
      final itemVenueId = n.venueId?.trim();
      if (_activeVenueId == null || _activeVenueId!.isEmpty) return true;
      if (itemVenueId == null || itemVenueId.isEmpty) return true;
      return itemVenueId == _activeVenueId;
    }
    return true;
  }

  void _bindRealtime() {
    _stateSub = _realtime.connectionState.listen((state) {
      if (!mounted) return;
      if (state == ChatRealtimeConnectionState.connected ||
          state == ChatRealtimeConnectionState.reconnecting) {
        unawaited(_loadNotifications());
      }
    });

    _eventsSub = _realtime.events.listen((envelope) {
      if (!mounted) return;
      final unread = _readUnreadCount(envelope.payload);
      if (unread != null && !envelope.requiresSourceRefresh) {
        _unreadEventRevision++;
        NotificationUnreadScope.of(context)?.updateUnreadCount(unread);
      }

      switch (envelope.event) {
        case 'notification.created':
        case 'notification.updated':
        case 'notification.read':
          if (!_applyNotificationEvent(envelope.payload)) {
            unawaited(_loadNotifications());
          }
          return;
        case 'friendship.changed':
        case 'social.relationship.changed':
        case 'notification.invalidated':
          final peer = envelope.payload['otherUserId'];
          if (envelope.payload['active'] == false &&
              peer is String &&
              peer.isNotEmpty) {
            setState(
              () => _list.removeWhere(
                (n) =>
                    n.type == 'match_created' &&
                    _firstNonEmptyString(_profileContextData(n), const [
                          'userId',
                          'user_id',
                        ]) ==
                        peer,
              ),
            );
          }
          if (_readFlight != null) {
            _reloadAfterRead = true;
          } else {
            unawaited(_loadNotifications());
          }
          return;
        case 'socket.reconnected':
          unawaited(_loadNotifications());
          return;
      }
    });
  }

  int? _readUnreadCount(Map<String, dynamic> payload) {
    final raw = payload['unreadCount'] ?? payload['unread_count'];
    if (raw is int) return raw;
    if (raw == null) return null;
    return int.tryParse(raw.toString());
  }

  bool _applyNotificationEvent(Map<String, dynamic> payload) {
    final rawNotification = payload['notification'];
    final notificationMap = rawNotification is Map
        ? Map<String, dynamic>.from(rawNotification)
        : Map<String, dynamic>.from(payload);
    // No id → meta-only event (e.g. bulk-read count update). Already handled
    // via unreadCount field above; nothing to insert into the list.
    if (notificationMap['id'] == null) return true;
    final model = NotificationModel.fromJson(notificationMap);
    if (model.type == 'match_created' ||
        model.type == 'liked_you' ||
        model.type == 'interested' ||
        model.isSocialNotice) {
      if (_readFlight != null) _reloadAfterRead = true;
      return false; // Refresh from the same visibility rule as the badge.
    }
    // 'system' type entries are internal signals, not displayable notifications.
    if (model.type == 'system') return true;
    if (!model.inInboxAt(DateTime.now())) return true;
    // Context validation may still be pending on first opening. Buffer the
    // event now, then filter it against the validated context before painting.
    if (_readFlight != null) _eventsDuringRead[model.id] = model;
    if (!_isVisibleForCurrentContext(model)) return true;
    if (_isStaleInterestedAfterMatch(model)) return true;

    if (!mounted) return true;
    setState(() {
      final existingIndex = _list.indexWhere((n) => n.id == model.id);
      if (existingIndex >= 0) {
        _list[existingIndex] = model;
      } else {
        _list.insert(0, model);
      }
      _list.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    });
    _scheduleReceipt();
    return true;
  }

  Future<void> _onNotificationTap(NotificationModel n) async {
    if (_openingNotice != null) return;
    final verifiesRelationship =
        n.type == 'match_created' ||
        n.type == 'liked_you' ||
        n.type == 'interested';
    if (!verifiesRelationship && !n.isSocialNotice) return _openNotification(n);
    setState(() => _openingNotice = n.id);
    try {
      await _openNotification(n);
    } finally {
      if (mounted) setState(() => _openingNotice = null);
    }
  }

  Future<void> _openNotification(NotificationModel n) async {
    final data = _profileContextData(n);

    if (n.isSocialNotice) {
      final reference = n.socialNotice;
      if (reference == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('This notification is no longer available.'),
          ),
        );
        return;
      }
      final scope = _repo.scope;
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => SocialNoticePage(
            notice: reference,
            repository: _repo,
            expectedScope: scope,
          ),
        ),
      );
      if (mounted && _repo.scope == scope) unawaited(_loadNotifications());
      return;
    }

    if (n.type == 'report_update') {
      final raw = data['contentRemoved'] ?? data['content_removed'];
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => ModerationWarningPage(
            contentRemoved:
                raw == true || raw?.toString().toLowerCase() == 'true',
          ),
        ),
      );
      return;
    }

    if (n.type == 'data_export_ready' || n.type == 'data_export_failed') {
      await Navigator.of(
        context,
      ).push(MaterialPageRoute(builder: (_) => const DataExportPage()));
      return;
    }

    if (n.type == 'venue_member_invite') {
      final memberId = _firstNonEmptyString(data, const [
        'memberId',
        'member_id',
      ]);
      final venueId = _firstNonEmptyString(data, const ['venueId', 'venue_id']);
      final role = _firstNonEmptyString(data, const ['role']);
      final venueName = _firstNonEmptyString(data, const [
        'venueName',
        'venue_name',
      ]);
      final inviterName = _firstNonEmptyString(data, const [
        'inviterName',
        'inviter_name',
      ]);
      if (memberId != null && venueId != null) {
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => VenueMemberStatusPage(
              venueId: venueId,
              memberId: memberId,
              venueName: (venueName != null && venueName.isNotEmpty)
                  ? venueName
                  : 'Venue',
              role: (role != null && role.isNotEmpty) ? role : null,
              inviterName: (inviterName != null && inviterName.isNotEmpty)
                  ? inviterName
                  : null,
            ),
          ),
        );
      }
      return;
    }

    if (n.type == 'venue_claim_rejected') {
      final venueId = _firstNonEmptyString(data, const ['venueId', 'venue_id']);
      final venueName =
          _firstNonEmptyString(data, const ['venueName', 'venue_name']) ??
          'Venue';
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => VenueClaimRejectedPage(
            venueId: venueId ?? '',
            venueName: venueName,
          ),
        ),
      );
      return;
    }

    if (n.type == 'venue_member_response') {
      final venueId = _firstNonEmptyString(data, const ['venueId', 'venue_id']);
      if (venueId != null && venueId.isNotEmpty) {
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => VenueTeamPage(
              venueId: venueId,
              callerRole: VenueSession.instance.role,
            ),
          ),
        );
      }
      return;
    }

    if (n.type == 'venue_member_role_changed') {
      final venueId = _firstNonEmptyString(data, const ['venueId', 'venue_id']);
      if (venueId != null && venueId.isNotEmpty) {
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => VenueTeamPage(
              venueId: venueId,
              callerRole: VenueSession.instance.role,
            ),
          ),
        );
      }
      return;
    }

    if (n.type == 'new_message' && n.data != null) {
      final chatId = _firstNonEmptyString(data, const ['chatId', 'chat_id']);
      final senderId = _firstNonEmptyString(data, const [
        'senderId',
        'sender_id',
        'userId',
        'user_id',
      ]);
      if (chatId != null && chatId.isNotEmpty) {
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (context) => MessageDetailPage(
              chatId: chatId,
              otherUserId: senderId ?? '',
              otherName: n.title,
              otherPhotoUrl: '',
            ),
          ),
        );
        return;
      }
    }

    if (n.type == 'match_created') {
      final generation = PendingPublicMediaService.instance.sessionGeneration;
      final venueId = VenueSession.instance.venueId;
      try {
        final target = await _repo.resolveConnectionNotice(
          n.id,
          version: data['connection_version'] as String?,
          seenAt: n.createdAt,
        );
        if (!mounted ||
            !_currentRead(generation, venueId) ||
            ModalRoute.of(context)?.isCurrent == false) {
          return;
        }
        if (target == null) {
          setState(() => _list.removeWhere((item) => item.id == n.id));
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('This connection is no longer active.'),
            ),
          );
          unawaited(_loadNotifications());
          return;
        }
        await Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => MessageDetailPage(
              chatId: target.chatId,
              otherUserId: target.otherUserId,
              otherName: target.otherName,
              otherPhotoUrl: '',
            ),
          ),
        );
      } catch (_) {
        if (mounted && _currentRead(generation, venueId)) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'Could not check this connection. Please try again.',
              ),
            ),
          );
        }
      }
      return;
    }

    // Interested / liked_you: open requester's profile (checkin context)
    if (n.type == 'interested' || n.type == 'liked_you') {
      final actionHint = _inferActionHintFromNotification(data, n.type);
      final checkinId = _firstNonEmptyString(data, const [
        'checkin_id',
        'checkinId',
      ]);
      final venueId = _firstNonEmptyString(data, const ['venue_id', 'venueId']);
      final userId = _firstNonEmptyString(data, const [
        'user_id',
        'sender_id',
        'requester_id',
        'actor_user_id',
        'target_user_id',
        'userId',
        'senderId',
        'requesterId',
        'actorUserId',
        'targetUserId',
      ]);
      final generation = PendingPublicMediaService.instance.sessionGeneration;
      final venue = VenueSession.instance.venueId;
      bool available;
      try {
        available =
            userId != null &&
            await _repo.isPendingInterest(
              userId,
              id: n.id,
              version: n.createdAt,
            );
      } catch (_) {
        if (mounted && _currentRead(generation, venue)) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Could not check this request. Please try again.'),
            ),
          );
        }
        return;
      }
      if (!mounted ||
          !_currentRead(generation, venue) ||
          ModalRoute.of(context)?.isCurrent == false) {
        return;
      }
      if (!available) {
        setState(() => _list.removeWhere((item) => item.id == n.id));
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('This request is no longer available.')),
        );
        unawaited(_loadNotifications());
        return;
      }
      final userName = _firstNonEmptyString(data, const [
        'fullName',
        'full_name',
        'sender_name',
        'name',
      ]);
      final username = _firstNonEmptyString(data, const [
        'username',
        'user_name',
        'sender_username',
        'senderUsername',
      ]);
      if (checkinId != null && checkinId.isNotEmpty) {
        await Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => ProfilePreviewPage(
              checkinId: checkinId,
              venueId: venueId,
              userId: userId,
              userName: userName,
              userUsername: username,
              interestNotice: (id: n.id, version: n.createdAt),
              actionStateHint:
                  actionHint ?? ProfileActionState.incomingInterested,
            ),
          ),
        );
        if (mounted) unawaited(_loadNotifications());
        return;
      }

      if (userId.isNotEmpty) {
        await Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => ProfilePreviewPage(
              userId: userId,
              userName: userName ?? n.title,
              userUsername: username,
              interestNotice: (id: n.id, version: n.createdAt),
              actionStateHint:
                  actionHint ?? ProfileActionState.incomingInterested,
            ),
          ),
        );
        if (mounted) unawaited(_loadNotifications());
        return;
      }

      await showPremiumErrorDialog(
        context,
        message: 'Profile data is not available for this notification.',
      );
    }
  }

  Map<String, dynamic> _normalizeNotificationData(Map<String, dynamic>? data) {
    final source = data == null
        ? <String, dynamic>{}
        : Map<String, dynamic>.from(data);
    final nested = source['data'];
    if (nested is Map) {
      source.addAll(Map<String, dynamic>.from(nested));
    }
    final payload = source['payload'];
    if (payload is Map) {
      source.addAll(Map<String, dynamic>.from(payload));
    }
    return source;
  }

  Map<String, dynamic> _profileContextData(NotificationModel n) {
    final source = _normalizeNotificationData(n.data);
    final relatedUser =
        _asMap(source['relatedUser']) ?? _asMap(source['related_user']);
    if (relatedUser != null) {
      source['userId'] = source['userId'] ?? relatedUser['id'];
      source['user_id'] = source['user_id'] ?? relatedUser['id'];
      source['username'] = source['username'] ?? relatedUser['username'];
      source['user_name'] = source['user_name'] ?? relatedUser['user_name'];
      source['fullName'] = source['fullName'] ?? relatedUser['fullName'];
      source['full_name'] = source['full_name'] ?? relatedUser['full_name'];
    }

    final activeCheckin =
        _asMap(source['activeCheckin']) ?? _asMap(source['active_checkin']);
    if (activeCheckin != null) {
      source['checkinId'] = source['checkinId'] ?? activeCheckin['id'];
      source['checkin_id'] = source['checkin_id'] ?? activeCheckin['id'];
      source['venueId'] = source['venueId'] ?? activeCheckin['venueId'];
      source['venue_id'] = source['venue_id'] ?? activeCheckin['venue_id'];
    }
    return source;
  }

  String? _firstNonEmptyString(Map<String, dynamic> data, List<String> keys) {
    for (final key in keys) {
      final value = data[key];
      if (value == null) continue;
      final str = value.toString().trim();
      if (str.isNotEmpty && str.toLowerCase() != 'null') return str;
    }
    return null;
  }

  ProfileActionState? _inferActionHintFromNotification(
    Map<String, dynamic> data,
    String type,
  ) {
    final rel = _asMap(data['relationship']);
    final myActionObj = _asMap(rel?['myAction']);
    final theirActionObj = _asMap(rel?['theirAction']);
    final matchObj = _asMap(rel?['match']);

    final status = _firstNonEmptyString(rel ?? data, const [
      'status',
      'relationshipStatus',
      'relationship_status',
    ])?.toLowerCase();
    final myAction = _firstNonEmptyString(myActionObj ?? rel ?? data, const [
      'action',
      'myAction',
      'my_action',
      'feedAction',
      'feed_action',
    ])?.toLowerCase();
    final theirAction = _firstNonEmptyString(
      theirActionObj ?? rel ?? data,
      const [
        'action',
        'theirAction',
        'their_action',
        'incomingAction',
        'incoming_action',
      ],
    )?.toLowerCase();
    final chatId = _firstNonEmptyString(matchObj ?? rel ?? data, const [
      'chatId',
      'chat_id',
    ]);

    bool hasAny(String? value, List<String> candidates) =>
        value != null && value.isNotEmpty && candidates.contains(value);

    if (hasAny(status, const ['matched']) ||
        (chatId != null && chatId.isNotEmpty)) {
      return ProfileActionState.matched;
    }
    if (hasAny(status, const [
      'incoming_interested',
      'liked_you',
      'incoming',
      'received_interest',
    ])) {
      return ProfileActionState.incomingInterested;
    }
    if (hasAny(status, const [
      'outgoing_interested',
      'waiting_response',
      'pending',
      'requested',
    ])) {
      return ProfileActionState.waitingResponse;
    }
    if (hasAny(status, const ['outgoing_pass'])) {
      return ProfileActionState.proactivePass;
    }
    if (hasAny(status, const ['incoming_pass'])) {
      return ProfileActionState.showActions;
    }
    if (hasAny(theirAction, const ['interested'])) {
      if (hasAny(myAction, const ['interested'])) {
        return ProfileActionState.matched;
      }
      return ProfileActionState.incomingInterested;
    }
    if (hasAny(myAction, const ['interested'])) {
      return ProfileActionState.waitingResponse;
    }
    if (hasAny(myAction, const ['pass'])) {
      return ProfileActionState.proactivePass;
    }
    if (type == 'interested' || type == 'liked_you') {
      return ProfileActionState.incomingInterested;
    }
    return null;
  }

  bool _isStaleInterestedAfterMatch(NotificationModel n) {
    if (n.type != 'interested' && n.type != 'liked_you') return false;
    final data = _profileContextData(n);
    final hint = _inferActionHintFromNotification(data, n.type);
    return hint == ProfileActionState.matched;
  }

  Map<String, dynamic>? _asMap(dynamic value) {
    if (value is Map) return Map<String, dynamic>.from(value);
    return null;
  }

  String _formatTime(DateTime date) {
    final now = DateTime.now();
    final diff = now.difference(date);
    if (diff.inMinutes < 1) return 'Just now';
    if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
    if (diff.inHours < 24) return '${diff.inHours}h ago';
    if (diff.inDays < 2) return 'Yesterday';
    return '${diff.inDays} days ago';
  }

  Map<String, dynamic>? _enrichedData(
    NotificationModel n, {
    required Map<String, MatchItem> matchById,
    required Map<String, MatchItem> matchByUserId,
  }) {
    if (n.type != 'match_created') return n.data;
    final source = n.data == null
        ? <String, dynamic>{}
        : Map<String, dynamic>.from(n.data!);

    final matchId =
        source['match_id'] as String? ?? source['matchId'] as String?;
    final userId =
        source['user_id'] as String? ??
        source['target_user_id'] as String? ??
        source['sender_id'] as String? ??
        source['userId'] as String?;
    final matched = (matchId != null && matchId.isNotEmpty)
        ? matchById[matchId]
        : (userId != null && userId.isNotEmpty ? matchByUserId[userId] : null);

    if (matched == null) return source;
    source['userId'] = source['userId'] ?? matched.userId;
    source['chatId'] = source['chatId'] ?? matched.chatId;
    source['fullName'] = source['fullName'] ?? matched.fullName;
    return source;
  }

  /// In-app copy uses the sender returned by the authenticated inbox read.
  /// Stored/push copy stays generic, and realtime social events trigger a read.
  String? _socialRequestSenderName(NotificationModel n) {
    if (n.type != 'connect_requested' && n.type != 'interest_requested') {
      return null;
    }
    final sender = _asMap(n.data?['relatedUser']);
    final target = n.socialNotice?.targetUserId;
    if (sender == null || target == null || sender['id'] != target) return null;
    return _firstNonEmptyString(sender, const ['fullName', 'username']);
  }

  String _displayTitle(NotificationModel n) => n.type == 'match_created'
      ? 'Connection made'
      : _socialRequestSenderName(n) ?? n.title;

  String _displayBody(NotificationModel n) {
    if (_socialRequestSenderName(n) != null) {
      return n.type == 'interest_requested'
          ? 'Is interested in you at this venue.'
          : 'Sent you a connection request.';
    }
    if (n.type != 'match_created') {
      return relationshipNotificationBody(n.type, n.body);
    }
    final data = _profileContextData(n);
    final related = _asMap(data['relatedUser']);
    final name =
        _firstNonEmptyString(related ?? {}, const ['fullName', 'username']) ??
        _firstNonEmptyString(data, const [
          'fullName',
          'full_name',
          'sender_name',
          'name',
        ]);
    return name == null
        ? "You're now connected. Say hi when you're ready."
        : "You and $name are now connected. Say hi when you're ready.";
  }

  IconData _iconForType(String type) {
    switch (type) {
      case 'match_created':
      case 'connect_accepted':
        return Icons.auto_awesome_rounded;
      case 'connect_requested':
      case 'liked_you':
      case 'interested':
        return Icons.person_add_alt_1_rounded;
      case 'temporary_chat_started':
        return Icons.mark_chat_read_outlined;
      case 'new_message':
        return Icons.chat_bubble_outline;
      case 'interest_requested':
        return Icons.favorite_rounded;
      case 'venue_claim_approved':
        return Icons.store_rounded;
      case 'venue_claim_rejected':
        return Icons.store_outlined;
      case 'data_export_ready':
        return Icons.download_done_rounded;
      case 'data_export_failed':
        return Icons.error_outline_rounded;
      case 'report_update':
        return Icons.gpp_maybe_rounded;
      default:
        return Icons.notifications_none;
    }
  }

  @override
  Widget build(BuildContext context) {
    return PerformancePageProbe(
      page: PerformancePage.notifications,
      child: _buildPage(context),
    );
  }

  Widget _buildPage(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final colors = theme.colorScheme;
    final bg = theme.scaffoldBackgroundColor;
    final borderColor = isDark
        ? _kKmstryBlue.withValues(alpha: 0.10)
        : Colors.grey[200];
    return Scaffold(
      backgroundColor: bg,
      appBar: AppBar(
        backgroundColor: bg,
        elevation: 0,
        surfaceTintColor: Colors.transparent,
        leadingWidth: 60,
        leading: const Padding(
          padding: EdgeInsets.only(left: 14),
          child: AppBackButton(),
        ),
        title: Text(
          'Notifications',
          style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w700,
            color: colors.onSurface,
          ),
        ),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(1),
          child: Container(color: borderColor, height: 1),
        ),
      ),
      body: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: isDark ? [bg, bg] : [const Color(0xFFF7FAFD), bg],
          ),
        ),
        child: _buildBody(),
      ),
    );
  }

  Widget _buildBody() {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final now = DateTime.now();
    final recentList = _list.where((n) => n.inInboxAt(now)).toList();
    if (_loading && _list.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null && _list.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                'Could not load notifications',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colors.onSurface.withValues(alpha: 0.75),
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 12),
              TextButton(
                onPressed: _loadNotifications,
                child: const Text('Retry'),
              ),
            ],
          ),
        ),
      );
    }
    if (recentList.isEmpty && _nextPage == null) {
      return _NotificationsEmptyState(
        isDark: theme.brightness == Brightness.dark,
      );
    }
    return RefreshIndicator(
      onRefresh: _loadNotifications,
      child: NotificationListener<ScrollNotification>(
        onNotification: (notification) {
          if (notification is ScrollEndNotification) _scheduleReceipt();
          return false;
        },
        child: SizedBox.expand(
          key: _viewport,
          child: ListView.builder(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            itemCount: recentList.length + (_nextPage == null ? 0 : 1),
            itemBuilder: (context, index) {
              if (index == recentList.length) {
                return TextButton(
                  onPressed: _loading
                      ? null
                      : () => _loadNotifications(before: _nextPage),
                  child: Text(_error == null ? 'Load more' : 'Retry'),
                );
              }
              final n = recentList[index];
              final child = _buildNotificationItem(n);
              if (n.isRead) return child;
              return SizedBox(
                key: _unreadRows.putIfAbsent(n.id, () => GlobalKey()),
                child: child,
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildNotificationItem(NotificationModel n) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final time = _formatTime(n.createdAt);
    final icon = _iconForType(n.type);
    final title = _displayTitle(n);
    final body = _displayBody(n);
    final isDark = theme.brightness == Brightness.dark;
    return InkWell(
      onTap: () => _onNotificationTap(n),
      borderRadius: BorderRadius.circular(20),
      child: Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: isDark ? const Color(0xFF101A2A) : colors.surface,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: isDark
                ? _kKmstryBlue.withValues(alpha: 0.14)
                : colors.primary.withValues(alpha: 0.12),
          ),
          boxShadow: [
            BoxShadow(
              blurRadius: 18,
              offset: const Offset(0, 10),
              color: isDark
                  ? _kKmstryBlue.withValues(alpha: 0.06)
                  : Colors.black.withValues(alpha: 0.04),
            ),
          ],
        ),
        child: Row(
          children: [
            Container(
              width: 50,
              height: 50,
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [
                    _kKmstryBlue.withValues(alpha: isDark ? 0.24 : 0.15),
                    _kKmstryTeal.withValues(alpha: isDark ? 0.18 : 0.12),
                  ],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: _kKmstryBlue.withValues(alpha: 0.22)),
              ),
              child: _openingNotice == n.id
                  ? const Center(
                      child: SizedBox.square(
                        dimension: 20,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          semanticsLabel: 'Opening notification',
                        ),
                      ),
                    )
                  : Icon(icon, size: 26, color: _kKmstryBlue),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      color: colors.onSurface,
                      fontSize: 14,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    body,
                    style: TextStyle(
                      color: colors.onSurface.withValues(alpha: 0.75),
                      fontSize: 13,
                      height: 1.32,
                    ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    time,
                    style: TextStyle(
                      color: colors.onSurface.withValues(alpha: 0.55),
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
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
}

class _NotificationsEmptyState extends StatelessWidget {
  const _NotificationsEmptyState({required this.isDark});

  final bool isDark;

  @override
  Widget build(BuildContext context) {
    final textColor = isDark ? Colors.white : Colors.black87;
    return Align(
      alignment: const Alignment(0, -0.10),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Container(
          width: double.infinity,
          constraints: const BoxConstraints(maxWidth: 360),
          padding: const EdgeInsets.fromLTRB(24, 26, 24, 24),
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF101A2A) : Colors.white,
            borderRadius: BorderRadius.circular(28),
            border: Border.all(
              color: _kKmstryBlue.withValues(alpha: isDark ? 0.18 : 0.12),
            ),
            boxShadow: [
              BoxShadow(
                blurRadius: 30,
                offset: const Offset(0, 16),
                color: isDark
                    ? _kKmstryBlue.withValues(alpha: 0.08)
                    : Colors.black.withValues(alpha: 0.05),
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 76,
                height: 76,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: LinearGradient(
                    colors: [
                      _kKmstryBlue.withValues(alpha: 0.24),
                      _kKmstryTeal.withValues(alpha: 0.18),
                      _kKmstryPink.withValues(alpha: 0.10),
                    ],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  border: Border.all(
                    color: _kKmstryBlue.withValues(alpha: 0.24),
                  ),
                ),
                child: const Icon(
                  Icons.notifications_active_outlined,
                  color: _kKmstryBlue,
                  size: 34,
                ),
              ),
              const SizedBox(height: 18),
              Text(
                "You're all caught up",
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: textColor,
                  fontSize: 19,
                  fontWeight: FontWeight.w900,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'New messages, interests, venue updates and account alerts will appear here.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: textColor.withValues(alpha: isDark ? 0.64 : 0.56),
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                  height: 1.38,
                ),
              ),
              const SizedBox(height: 16),
            ],
          ),
        ),
      ),
    );
  }
}
