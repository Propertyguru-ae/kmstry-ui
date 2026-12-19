import '../../people/data/social_relationship.dart';

enum ChatAccessKind { legacy, connection, temporary, readOnly, unavailable }

/// Display state only. Every mutation is still authorized by the server.
/// An explicit unknown/new payload must never fall back to legacy permission.
class ChatAccessSnapshot {
  final ChatAccessKind kind;
  final DateTime? expiresAt;
  const ChatAccessSnapshot.legacy()
    : kind = ChatAccessKind.legacy,
      expiresAt = null;
  const ChatAccessSnapshot.unavailable()
    : kind = ChatAccessKind.unavailable,
      expiresAt = null;
  const ChatAccessSnapshot(this.kind, {this.expiresAt});

  bool get isNew => kind != ChatAccessKind.legacy;
  bool permitsSendingAt(DateTime now) => switch (kind) {
    ChatAccessKind.legacy || ChatAccessKind.connection => true,
    ChatAccessKind.temporary => expiresAt?.isAfter(now) == true,
    _ => false,
  };

  factory ChatAccessSnapshot.fromPayload(
    Map<String, dynamic> json,
    SocialRelationshipRead relationship,
  ) {
    final value = relationship.value;
    if (relationship.encoding == RelationshipEncoding.invalid ||
        relationship.encoding == RelationshipEncoding.unsupported) {
      return const ChatAccessSnapshot.unavailable();
    }
    final explicit =
        json.containsKey('chat_access') || json.containsKey('chat_expires_at');
    if (!explicit) {
      if (value == null || value.legacyMode) {
        return const ChatAccessSnapshot.legacy();
      }
      return ChatAccessSnapshot(switch (value.chatAccess) {
        ChatAccess.connection => ChatAccessKind.connection,
        ChatAccess.temporary => ChatAccessKind.temporary,
        ChatAccess.readOnly => ChatAccessKind.readOnly,
        ChatAccess.none => ChatAccessKind.unavailable,
      }, expiresAt: value.chatExpiresAt);
    }
    final kind = switch (json['chat_access']) {
      'connection' => ChatAccessKind.connection,
      'temporary' => ChatAccessKind.temporary,
      'read_only' => ChatAccessKind.readOnly,
      _ => ChatAccessKind.unavailable,
    };
    final rawExpiry = json['chat_expires_at'];
    // Require a timezone: a server UTC timestamp cannot be device-local time.
    final expiry =
        rawExpiry is String &&
            RegExp(r'(Z|[+-]\d{2}:\d{2})$').hasMatch(rawExpiry)
        ? DateTime.tryParse(rawExpiry)?.toUtc()
        : null;
    final send = json['can_send_messages'];
    if (send is! bool ||
        (kind == ChatAccessKind.temporary && (expiry == null || !send)) ||
        (kind == ChatAccessKind.connection && (!send || rawExpiry != null)) ||
        (kind == ChatAccessKind.readOnly && (send || rawExpiry != null))) {
      return const ChatAccessSnapshot.unavailable();
    }
    final result = ChatAccessSnapshot(kind, expiresAt: expiry);
    if (value != null && !value.legacyMode) {
      final expected = switch (value.chatAccess) {
        ChatAccess.connection => ChatAccessKind.connection,
        ChatAccess.temporary => ChatAccessKind.temporary,
        ChatAccess.readOnly => ChatAccessKind.readOnly,
        ChatAccess.none => ChatAccessKind.unavailable,
      };
      if (kind != expected ||
          expiry != value.chatExpiresAt ||
          send != value.canSend) {
        return const ChatAccessSnapshot.unavailable();
      }
    }
    return result;
  }
}
