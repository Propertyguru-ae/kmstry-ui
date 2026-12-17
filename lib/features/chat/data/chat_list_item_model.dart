import '../../../core/media/media_reference.dart';
import '../../people/data/social_relationship.dart';
import 'chat_access_snapshot.dart';

/// Model for GET /chats list item.
/// Backend returns user1 + user2 (Prisma include); "other" is the one that isn't current user.
class ChatListItem {
  final SocialRelationshipRead socialRelationship;
  final ChatAccessSnapshot access;
  final String id;
  final DateTime? lastMessageAt;
  final int unreadCount;
  final String? lastMessagePreview;
  final ChatListItemUser? otherUser;
  final ChatListItemUser? user1;
  final ChatListItemUser? user2;

  /// Taraflardan biri diğerini engellemişse true. Bloklu sohbetlere mesaj
  /// gönderilemez → forward hedef listesinde gizlenir.
  final bool isBlocked;
  final bool canSendMessages;

  ChatListItem({
    this.socialRelationship = const SocialRelationshipRead.missing(),
    this.access = const ChatAccessSnapshot.legacy(),
    required this.id,
    this.lastMessageAt,
    this.unreadCount = 0,
    this.lastMessagePreview,
    this.otherUser,
    this.user1,
    this.user2,
    this.isBlocked = false,
    this.canSendMessages = true,
  });

  bool permitsSendingAt(DateTime now) =>
      !isBlocked && canSendMessages && access.permitsSendingAt(now);

  /// The other participant (for display). Prefer [otherUser]; else derive from user1/user2 by [currentUserId].
  ChatListItemUser? getDisplayUser(String? currentUserId) {
    if (otherUser != null) return otherUser;
    if (currentUserId == null) return user1 ?? user2;
    if (user1?.id == currentUserId) return user2;
    return user1;
  }

  factory ChatListItem.fromJson(Map<String, dynamic> json) {
    DateTime? parseLastMessageAt(dynamic v) {
      if (v == null) return null;
      if (v is String) {
        try {
          return DateTime.parse(v);
        } catch (_) {
          return null;
        }
      }
      return null;
    }

    ChatListItemUser? parseUser(dynamic v) {
      if (v == null || v is! Map<String, dynamic>) return null;
      return ChatListItemUser.fromJson(v);
    }

    final lastMessageAtRaw = json['last_message_at'] ?? json['lastMessageAt'];
    final unreadCountRaw = json['unread_count'] ?? json['unreadCount'] ?? 0;
    final lastPreview =
        json['last_message_preview'] as String? ??
        json['lastMessagePreview'] as String?;

    final u1 = parseUser(json['user1']);
    final u2 = parseUser(json['user2']);
    final otherUserRaw = json['other_user'] ?? json['otherUser'];
    final other = parseUser(otherUserRaw);
    final socialRelationship = SocialRelationshipRead.fromPayload(
      json,
      surface: RelationshipSurface.chat,
      targetUserId: other?.id,
    );
    final isBlocked =
        json['is_blocked'] as bool? ?? json['isBlocked'] as bool? ?? false;

    final canSend =
        !isBlocked &&
        json['blocked_by_me'] != true &&
        json['blocked_me'] != true &&
        json['other_user_unavailable'] != true &&
        ((json['can_send_messages'] is bool
                ? json['can_send_messages'] as bool
                : null) ??
            json['is_active'] as bool? ??
            true);

    if (otherUserRaw == null && json['participants'] != null) {
      final participants = json['participants'] as List?;
      if (participants != null && participants.isNotEmpty) {
        final first = participants.first;
        if (first is Map<String, dynamic>) {
          return ChatListItem(
            access: ChatAccessSnapshot.fromPayload(json, socialRelationship),
            socialRelationship: socialRelationship,
            id: json['id'] as String,
            lastMessageAt: parseLastMessageAt(lastMessageAtRaw),
            unreadCount: (unreadCountRaw is int)
                ? unreadCountRaw
                : int.tryParse(unreadCountRaw.toString()) ?? 0,
            lastMessagePreview: lastPreview,
            otherUser: ChatListItemUser.fromJson(first),
            user1: u1,
            user2: u2,
            isBlocked: isBlocked,
            canSendMessages: canSend,
          );
        }
      }
    }

    return ChatListItem(
      access: ChatAccessSnapshot.fromPayload(json, socialRelationship),
      socialRelationship: socialRelationship,
      id: json['id'] as String,
      lastMessageAt: parseLastMessageAt(lastMessageAtRaw),
      unreadCount: (unreadCountRaw is int)
          ? unreadCountRaw
          : int.tryParse(unreadCountRaw.toString()) ?? 0,
      lastMessagePreview: lastPreview,
      otherUser: other,
      user1: u1,
      user2: u2,
      isBlocked: isBlocked,
      canSendMessages: canSend,
    );
  }
}

class ChatListItemUser {
  final String id;
  final String? fullName;
  final String? photo;
  final MediaReference? photoReference;
  final bool isOnline;

  ChatListItemUser({
    required this.id,
    this.fullName,
    this.photo,
    this.photoReference,
    this.isOnline = false,
  });

  factory ChatListItemUser.fromJson(Map<String, dynamic> json) {
    final id = json['id']?.toString() ?? '';
    final reference = MediaReference.profilePhoto(json, userId: id);
    return ChatListItemUser(
      id: id,
      fullName: json['full_name'] as String? ?? json['fullName'] as String?,
      photo: reference.url.isEmpty ? null : reference.url,
      photoReference: reference.url.isEmpty ? null : reference,
      isOnline:
          json['is_online'] as bool? ?? json['isOnline'] as bool? ?? false,
    );
  }
}
