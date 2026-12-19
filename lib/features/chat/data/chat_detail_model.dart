import 'chat_message_model.dart';
import 'chat_list_item_model.dart';
import '../../people/data/social_relationship.dart';
import 'chat_access_snapshot.dart';

/// Response of GET /chats/:id — chat + messages (created_at DESC from backend).
class ChatDetail {
  final SocialRelationshipRead socialRelationship;
  final ChatAccessSnapshot access;
  final String id;
  final List<ChatMessage> messages;
  final ChatListItemUser? otherUser;
  final List<ChatListItemUser>? participants;
  final bool isActive;
  final bool isBlocked;
  final bool blockedByMe;
  final bool blockedMe;
  final bool otherUserUnavailable;
  final bool canSendMessages;

  ChatDetail({
    this.socialRelationship = const SocialRelationshipRead.missing(),
    this.access = const ChatAccessSnapshot.legacy(),
    required this.id,
    required this.messages,
    this.otherUser,
    this.participants,
    this.isActive = true,
    this.isBlocked = false,
    this.blockedByMe = false,
    this.blockedMe = false,
    this.otherUserUnavailable = false,
    bool? canSendMessages,
  }) : canSendMessages =
           (canSendMessages ?? isActive) &&
           !isBlocked &&
           !blockedByMe &&
           !blockedMe &&
           !otherUserUnavailable;

  bool permitsSendingAt(DateTime now) =>
      canSendMessages && access.permitsSendingAt(now);

  /// Merge only the access fields. Messages may have changed during the read.
  ChatDetail withAccessFrom(ChatDetail state) {
    if (id != state.id) throw StateError('Conversation response mismatch');
    return copyWith(
      socialRelationship: state.socialRelationship,
      access: state.access,
      isActive: state.isActive,
      isBlocked: state.isBlocked,
      blockedByMe: state.blockedByMe,
      blockedMe: state.blockedMe,
      otherUserUnavailable: state.otherUserUnavailable,
      canSendMessages: state.canSendMessages,
    );
  }

  ChatDetail copyWith({
    SocialRelationshipRead? socialRelationship,
    ChatAccessSnapshot? access,
    String? id,
    List<ChatMessage>? messages,
    ChatListItemUser? otherUser,
    List<ChatListItemUser>? participants,
    bool? isActive,
    bool? isBlocked,
    bool? blockedByMe,
    bool? blockedMe,
    bool? otherUserUnavailable,
    bool? canSendMessages,
  }) {
    final safetyRevoked =
        isBlocked == true ||
        blockedByMe == true ||
        blockedMe == true ||
        otherUserUnavailable == true;
    final accessRevoked = isActive == false || canSendMessages == false;
    return ChatDetail(
      access: access ?? this.access,
      socialRelationship: safetyRevoked
          ? const SocialRelationshipRead.unavailable()
          : accessRevoked && socialRelationship == null
          ? const SocialRelationshipRead.missing()
          : socialRelationship ?? this.socialRelationship,
      id: id ?? this.id,
      messages: messages ?? this.messages,
      otherUser: otherUser ?? this.otherUser,
      participants: participants ?? this.participants,
      isActive: isActive ?? this.isActive,
      isBlocked: isBlocked ?? this.isBlocked,
      blockedByMe: blockedByMe ?? this.blockedByMe,
      blockedMe: blockedMe ?? this.blockedMe,
      otherUserUnavailable: otherUserUnavailable ?? this.otherUserUnavailable,
      canSendMessages: canSendMessages ?? this.canSendMessages,
    );
  }

  factory ChatDetail.fromJson(Map<String, dynamic> json) {
    final messagesRaw = json['messages'] as List? ?? [];
    final list = messagesRaw
        .map((e) => ChatMessage.fromJson(e as Map<String, dynamic>))
        .toList();

    ChatListItemUser? parseUser(dynamic v) {
      if (v == null || v is! Map<String, dynamic>) return null;
      return ChatListItemUser.fromJson(v);
    }

    final otherUserRaw = json['other_user'] ?? json['otherUser'];
    final participantsRaw = json['participants'] as List?;
    List<ChatListItemUser>? participantsList;
    if (participantsRaw != null) {
      participantsList = participantsRaw
          .map((e) => ChatListItemUser.fromJson(e as Map<String, dynamic>))
          .toList();
    }

    final relationship = SocialRelationshipRead.fromPayload(
      json,
      surface: RelationshipSurface.chat,
      targetUserId: relationshipMap(otherUserRaw)?['id']?.toString(),
    );
    return ChatDetail(
      socialRelationship: relationship,
      access: ChatAccessSnapshot.fromPayload(json, relationship),
      id: json['id'] as String,
      messages: list,
      otherUser: parseUser(otherUserRaw),
      participants: participantsList,
      isActive: json['is_active'] as bool? ?? true,
      isBlocked: json['is_blocked'] as bool? ?? false,
      blockedByMe: json['blocked_by_me'] as bool? ?? false,
      blockedMe: json['blocked_me'] as bool? ?? false,
      otherUserUnavailable: json['other_user_unavailable'] as bool? ?? false,
      canSendMessages: json['can_send_messages'] is bool
          ? json['can_send_messages'] as bool
          : null,
    );
  }

  /// Other participant for display (other_user or first of participants excluding current).
  ChatListItemUser? get displayOtherUser {
    if (otherUser != null) return otherUser;
    if (participants != null && participants!.isNotEmpty) {
      return participants!.first;
    }
    return null;
  }
}
