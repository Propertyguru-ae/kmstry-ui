import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../storage/secure_storage.dart';
import 'push_audience.dart';
import '../../features/notifications/data/notification_repository.dart';
import '../../features/notifications/data/social_notification.dart';
import '../../features/notifications/presentation/social_notice_page.dart';

import '../../features/auth/data/auth_repository.dart';
import '../../features/messageDetail/presentation/message_detail.dart';
import '../../features/auth/presentation/auth_routes.dart';
import '../../features/checkin/services/active_checkin_service.dart';
import '../../features/venue/data/venue_repository.dart';
import '../../features/venue/presentation/venue_detail_page.dart';
import '../../features/venue/presentation/venue_member_status_page.dart';
import '../../features/venue/presentation/venue_people_page.dart';
import '../../features/venue/presentation/venue_team_page.dart';
import '../../features/venue/presentation/venue_claim_rejected_page.dart';
import '../../core/venue/venue_session.dart';
import '../../features/data_export/presentation/data_export_page.dart';
import '../../features/notifications/presentation/moderation_warning_page.dart';

/// FCM bildirimlerine dokunulduğunda (arka plan / kapalı uygulama)
/// ilgili ekrana yönlendiren handler.
///
/// Desteklenen bildirim türleri:
/// - `new_message` → MessageDetailPage (chatId gerekli)
/// - `match_created` → People sayfası
/// - `liked_you` → Notifications sayfası
/// - `report_update` → Moderation warning details sayfası
class PushDeepLinkHandler {
  PushDeepLinkHandler._() : _notifications = NotificationRepository() {
    SecureStorage.sessionEnded.listen((_) {
      _sessionGeneration++;
      _pendingColdStart = null;
      _appShellReady = false;
      _socialNoticeFlights.clear();
    });
  }
  static final PushDeepLinkHandler instance = PushDeepLinkHandler._();

  @visibleForTesting
  PushDeepLinkHandler.forTest(this._notifications);
  final NotificationRepository _notifications;

  final VenueRepository _venueRepo = VenueRepository();

  GlobalKey<NavigatorState>? _navigatorKey;

  /// Uygulama tamamen kapalıyken bildirime basılıp açıldığında (`getInitialMessage`)
  /// gelen data. Bu anda navigasyon ağacı henüz kurulmadığı ve AuthGate akışı
  /// `pushAndRemoveUntil(... => false)` ile tüm route'ları sildiği için burada
  /// hemen `push` etmek işe yaramaz — açtığımız sohbet sayfası anında silinir.
  /// Bunun yerine data'yı saklarız; AppShell mount olduktan sonra
  /// [consumePendingColdStart] ile güvenle route ederiz.
  Map<String, dynamic>? _pendingColdStart;
  bool _appShellReady = false;
  int _sessionGeneration = 0;
  final _socialNoticeFlights = <({Object scope, String id, String version})>{};

  /// [main] içinde çağırılır. NavigatorKey ile ekran kontrolünü paylaşır.
  void init(GlobalKey<NavigatorState> navigatorKey) {
    _navigatorKey = navigatorKey;

    // 1) Uygulama arka plandayken bildirime dokunuldu — navigasyon ağacı
    //    zaten kurulu (AppShell ayakta), doğrudan route edebiliriz.
    FirebaseMessaging.onMessageOpenedApp.listen((message) {
      _route(navigatorKey, message.data);
    });

    // 2) Uygulama tamamen kapalıyken bildirime dokunuldu — hemen route etme,
    //    AuthGate akışı bitip AppShell ayağa kalkınca tüket.
    final session = _sessionGeneration;
    FirebaseMessaging.instance.getInitialMessage().then((message) {
      if (message != null && session == _sessionGeneration) {
        _queueColdStart(message.data);
      }
    });
  }

  /// AppShell mount olduktan sonra çağrılır. Cold-start'ta bekleyen bir bildirim
  /// varsa artık güvenle route eder (AuthGate zinciri tamamlandığı için silinmez).
  void consumePendingColdStart() {
    _appShellReady = true;
    final data = _pendingColdStart;
    final navigatorKey = _navigatorKey;
    if (data == null || navigatorKey == null) return;
    _pendingColdStart = null;
    final session = _sessionGeneration;
    // AppShell'in ilk frame'i çizildikten sonra push et.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (session != _sessionGeneration) return;
      _route(navigatorKey, data);
    });
    // getInitialMessage can finish after the shell's first frame has settled.
    // Post-frame callbacks alone do not request another frame.
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _queueColdStart(Map<String, dynamic> data) {
    _pendingColdStart = Map<String, dynamic>.from(data);
    if (_appShellReady) consumePendingColdStart();
  }

  @visibleForTesting
  void queueColdStartForTest(
    GlobalKey<NavigatorState> key,
    Map<String, dynamic> data,
  ) {
    _navigatorKey = key;
    _queueColdStart(data);
  }

  /// Public entry-point used by flutter_local_notifications tap callback.
  Future<void> routeFromData(
    GlobalKey<NavigatorState> navigatorKey,
    Map<String, dynamic> data,
  ) => _route(navigatorKey, data);

  Future<void> _route(
    GlobalKey<NavigatorState> navigatorKey,
    Map<String, dynamic> data,
  ) async {
    final scope = _notifications.scope;
    if (!await PushAudience.isCurrent(data)) return;
    if (scope != _notifications.scope) return;
    final type = data['type'] as String?;
    if (type == null) return;

    final nav = navigatorKey.currentState;
    if (nav == null || !nav.mounted) return;

    if (socialNotificationKinds.contains(type)) {
      final id = _readString(data, const ['notification_id', 'notificationId']);
      final reference = SocialNoticeRef.parse(id, type, data);
      if (reference == null) {
        ScaffoldMessenger.maybeOf(nav.context)?.showSnackBar(
          const SnackBar(
            content: Text('This notification is no longer available.'),
          ),
        );
        return;
      }
      final flight = (
        scope: scope,
        id: reference.id,
        version: reference.version,
      );
      if (!_socialNoticeFlights.add(flight)) return;
      // Do not await the route lifetime in a native tap callback. Keep the
      // guard until it closes so duplicate taps cannot stack the same flow.
      nav
          .push(
            MaterialPageRoute<void>(
              builder: (_) => SocialNoticePage(
                notice: reference,
                repository: _notifications,
                expectedScope: scope,
              ),
            ),
          )
          .whenComplete(() {
            _socialNoticeFlights.remove(flight);
          });
      return;
    }

    switch (type) {
      case 'new_message':
        final chatId = (data['chatId'] ?? data['chat_id']) as String?;
        if (chatId == null || chatId.isEmpty) return;
        final otherUserId = _readString(data, const [
          'senderId',
          'sender_id',
          'otherUserId',
          'other_user_id',
        ]);
        final otherName = _readString(data, const [
          'senderName',
          'sender_name',
          'otherName',
          'other_name',
        ]);
        _openChat(nav, chatId, otherUserId: otherUserId, otherName: otherName);

      case 'match_created':
        final session = _sessionGeneration;
        final id = _readString(data, const [
          'notification_id',
          'notificationId',
        ]);
        try {
          final target = id.isEmpty
              ? null
              : await _notifications.resolveConnectionNotice(
                  id,
                  version: data['connection_version'] as String?,
                );
          if (!nav.mounted || session != _sessionGeneration) return;
          if (target == null) {
            ScaffoldMessenger.maybeOf(nav.context)?.showSnackBar(
              const SnackBar(
                content: Text('This connection is no longer active.'),
              ),
            );
          } else {
            nav.pushNamed(AuthRoutes.people);
          }
        } catch (_) {
          if (nav.mounted && session == _sessionGeneration) {
            ScaffoldMessenger.maybeOf(nav.context)?.showSnackBar(
              const SnackBar(
                content: Text(
                  'Could not check this connection. Please try again.',
                ),
              ),
            );
          }
        }

      case 'liked_you':
        final session = _sessionGeneration;
        final actor = _readString(data, const ['actor_user_id', 'actorUserId']);
        final id = _readString(data, const [
          'notification_id',
          'notificationId',
        ]);
        final version = DateTime.tryParse(
          _readString(data, const ['interest_version']),
        );
        try {
          final available =
              actor.isNotEmpty &&
              (id.isEmpty || version != null) &&
              await _notifications.isPendingInterest(
                actor,
                id: id.isEmpty ? null : id,
                version: version,
              );
          if (!nav.mounted || session != _sessionGeneration) return;
          if (available) {
            nav.pushNamed(AuthRoutes.notifications);
          } else {
            ScaffoldMessenger.maybeOf(nav.context)?.showSnackBar(
              const SnackBar(
                content: Text('This request is no longer available.'),
              ),
            );
          }
        } catch (_) {
          if (nav.mounted && session == _sessionGeneration) {
            ScaffoldMessenger.maybeOf(nav.context)?.showSnackBar(
              const SnackBar(
                content: Text(
                  'Could not check this request. Please try again.',
                ),
              ),
            );
          }
        }

      case 'report_update':
        nav.push(
          MaterialPageRoute(
            builder: (_) => ModerationWarningPage(
              contentRemoved: _readBool(data, const [
                'contentRemoved',
                'content_removed',
              ]),
            ),
          ),
        );

      case 'data_export_ready':
      case 'data_export_failed':
        nav.push(MaterialPageRoute(builder: (_) => const DataExportPage()));

      case 'venue_claim_approved':
        // Venue context changed on the server — invalidate cache so authGate
        // re-fetches /me and routes the user to their new VENUE_HOME.
        AuthRepository.invalidateMeCache();
        nav.pushNamedAndRemoveUntil(AuthRoutes.authGate, (route) => false);

      case 'venue_claim_rejected':
        final rejectedVenueId = _readString(data, ['venueId', 'venue_id']);
        final rejectedVenueName = _readString(data, [
          'venueName',
          'venue_name',
        ]);
        nav.push(
          MaterialPageRoute(
            builder: (_) => VenueClaimRejectedPage(
              venueId: rejectedVenueId,
              venueName: rejectedVenueName.isNotEmpty
                  ? rejectedVenueName
                  : 'Venue',
            ),
          ),
        );

      case 'venue_member_invite':
        final inviteMemberId = _readString(data, const [
          'memberId',
          'member_id',
        ]);
        final inviteVenueId = _readString(data, const ['venueId', 'venue_id']);
        final inviteRole = _readString(data, const ['role']);
        final inviteVenueName = _readString(data, const [
          'venueName',
          'venue_name',
        ]);
        final inviteInviterName = _readString(data, const [
          'inviterName',
          'inviter_name',
        ]);
        if (inviteMemberId.isNotEmpty && inviteVenueId.isNotEmpty) {
          nav.push(
            MaterialPageRoute(
              builder: (_) => VenueMemberStatusPage(
                venueId: inviteVenueId,
                memberId: inviteMemberId,
                venueName: inviteVenueName.isNotEmpty
                    ? inviteVenueName
                    : 'Venue',
                role: inviteRole.isNotEmpty ? inviteRole : null,
                inviterName: inviteInviterName.isNotEmpty
                    ? inviteInviterName
                    : null,
              ),
            ),
          );
        }

      case 'venue_member_response':
        final responsVenueId = _readString(data, ['venueId', 'venue_id']);
        if (responsVenueId.isNotEmpty) {
          nav.push(
            MaterialPageRoute(
              builder: (_) => VenueTeamPage(
                venueId: responsVenueId,
                callerRole: VenueSession.instance.role,
              ),
            ),
          );
        } else {
          nav.pushNamed(AuthRoutes.notifications);
        }

      case 'venue_member_role_changed':
        final roleChangeVenueId = _readString(data, ['venueId', 'venue_id']);
        if (roleChangeVenueId.isNotEmpty) {
          nav.push(
            MaterialPageRoute(
              builder: (_) => VenueTeamPage(
                venueId: roleChangeVenueId,
                callerRole: VenueSession.instance.role,
              ),
            ),
          );
        } else {
          nav.pushNamed(AuthRoutes.notifications);
        }

      case 'test_venue_nearby':
        final venueId = (data['venueId'] ?? data['venue_id']) as String?;
        if (venueId == null || venueId.isEmpty) return;
        await _openTestVenue(nav, venueId);

      default:
        if (kDebugMode) {
          debugPrint('PushDeepLinkHandler: unknown type=$type');
        }
    }
  }

  String _readString(Map<String, dynamic> data, List<String> keys) {
    for (final key in keys) {
      final v = data[key]?.toString().trim();
      if (v != null && v.isNotEmpty) return v;
    }
    return '';
  }

  bool _readBool(Map<String, dynamic> data, List<String> keys) {
    for (final key in keys) {
      final value = data[key];
      if (value is bool) return value;
      if (value?.toString().toLowerCase() == 'true') return true;
    }
    return false;
  }

  /// venueId ile venue'yu fetch eder.
  /// Kullanıcının o venue'da aktif check-in'i varsa → VenuePeoplePage
  /// (who's here listesi). Yoksa → VenueDetailPage.
  Future<void> _openTestVenue(NavigatorState nav, String venueId) async {
    final session = _sessionGeneration;
    try {
      final venue = await _venueRepo.getVenueById(venueId);
      if (!nav.mounted || session != _sessionGeneration) return;
      final isCheckedInHere = ActiveCheckinService().isCheckedInAt(venueId);

      if (isCheckedInHere) {
        nav.push(
          MaterialPageRoute(
            builder: (_) => VenuePeoplePage(venue: venue, listVenueId: venueId),
          ),
        );
      } else {
        nav.push(
          MaterialPageRoute(builder: (_) => VenueDetailPage(venue: venue)),
        );
      }
    } catch (e) {
      if (!nav.mounted || session != _sessionGeneration) return;
      if (kDebugMode) {
        debugPrint('PushDeepLinkHandler: could not open venue $venueId — $e');
      }
      nav.pushNamed(AuthRoutes.home);
    }
  }

  /// chatId ile MessageDetailPage'i hemen açar; ek bir API çağrısı yapmaz.
  /// Sayfa kendi _loadChat() içinde detayı çeker.
  void _openChat(
    NavigatorState nav,
    String chatId, {
    String otherUserId = '',
    String otherName = '',
  }) {
    nav.push(
      MaterialPageRoute(
        builder: (_) => MessageDetailPage(
          chatId: chatId,
          otherUserId: otherUserId,
          otherName: otherName,
          otherPhotoUrl: '',
        ),
      ),
    );
  }
}
