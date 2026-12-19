import '../../people/data/social_relationship.dart';

const socialNotificationKinds = {
  'connect_requested',
  'connect_accepted',
  'interest_requested',
  'temporary_chat_started',
};

/// A navigation reference only. Neither a push nor an inbox row grants access.
class SocialNoticeRef {
  const SocialNoticeRef({
    required this.id,
    required this.kind,
    required this.requestId,
    required this.version,
    required this.targetUserId,
  });
  final String id, kind, requestId, version, targetUserId;
  bool get isRequest => kind.endsWith('_requested');
  String get unavailableMessage => switch (kind) {
    'temporary_chat_started' => 'This visit chat is no longer active.',
    'connect_accepted' => 'This connection is no longer active.',
    _ => 'This request is no longer available.',
  };

  static SocialNoticeRef? parse(
    String id,
    String kind,
    Map<String, dynamic>? data,
  ) {
    if (!socialNotificationKinds.contains(kind) ||
        id.trim().isEmpty ||
        data == null) {
      return null;
    }
    final metadata = relationshipMap(data['social_notice']);
    final request = metadata?['request_id'] ?? data['request_id'];
    final version = metadata?['notice_version'] ?? data['notice_version'];
    final target = metadata?['target_user_id'] ?? data['actor_user_id'];
    if ((metadata != null && metadata['kind'] != kind) ||
        (data['social_schema_version'] != 1 &&
            data['social_schema_version'] != '1') ||
        request is! String ||
        request.isEmpty ||
        target is! String ||
        target.isEmpty ||
        version is! String ||
        version.length > 180 ||
        version != '$request:$kind') {
      return null;
    }
    // If both inbox metadata and push data exist they must describe one source.
    for (final entry in {
      'request_id': request,
      'notice_version': version,
      'actor_user_id': target,
    }.entries) {
      if (data.containsKey(entry.key) && data[entry.key] != entry.value) {
        return null;
      }
    }
    return SocialNoticeRef(
      id: id,
      kind: kind,
      requestId: request,
      version: version,
      targetUserId: target,
    );
  }

  bool matchesRequest(SocialRelationship? state, DateTime now) {
    if (state == null ||
        state.legacyMode ||
        state.targetUserId != targetUserId) {
      return false;
    }
    return switch (kind) {
      'connect_requested' =>
        state.connection == ConnectionState.incomingPending &&
            state.connectionRequestId == requestId &&
            state.connectionSource == 'connect',
      'interest_requested' =>
        state.interest == InterestState.incomingPending &&
            state.interestRequestId == requestId &&
            !state.visitEndedAt(now),
      _ => false,
    };
  }
}

/// Only a strictly validated B06 response can choose a destination.
class SocialNoticeResolution {
  const SocialNoticeResolution._(this.notice, this.relationship, this.chatId);
  final SocialNoticeRef notice;
  final SocialRelationshipRead relationship;
  final String? chatId;

  static SocialNoticeResolution? parse(
    Object? payload,
    SocialNoticeRef reference,
  ) {
    final json = relationshipMap(payload);
    if (json == null || json['available'] is! bool) {
      throw const FormatException('Invalid notification response');
    }
    if (json['available'] == false) return null;
    final read = SocialRelationshipRead.fromPayload(
      json,
      surface: RelationshipSurface.request,
      targetUserId: reference.targetUserId,
    );
    final state = read.value;
    final expectedFocus = reference.kind == 'connect_requested'
        ? 'connect'
        : reference.kind == 'interest_requested'
        ? 'interested'
        : null;
    if (json['id'] != reference.id ||
        json['kind'] != reference.kind ||
        json['request_id'] != reference.requestId ||
        json['notice_version'] != reference.version ||
        json['target_user_id'] != reference.targetUserId ||
        json['focus'] != expectedFocus ||
        json['destination'] != (reference.isRequest ? 'profile' : 'chat') ||
        read.encoding != RelationshipEncoding.v1 ||
        state == null ||
        state.legacyMode) {
      throw const FormatException('Notification source does not match');
    }
    if (reference.isRequest) {
      if (!reference.matchesRequest(state, state.evaluatedAt!)) {
        throw const FormatException('Request is not actionable');
      }
    } else {
      if (json['chat_id'] is! String ||
          json['chat_id'] != state.chatId ||
          !state.canSendAt(state.evaluatedAt!) ||
          (reference.kind == 'connect_accepted' &&
              state.chatAccess != ChatAccess.connection) ||
          (reference.kind == 'temporary_chat_started' &&
              (state.chatAccess != ChatAccess.temporary ||
                  state.interestRequestId != reference.requestId))) {
        throw const FormatException('Chat access is not confirmed');
      }
    }
    return SocialNoticeResolution._(
      reference,
      read,
      reference.isRequest ? null : state.chatId,
    );
  }
}
