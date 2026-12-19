import 'social_relationship.dart';

/// Explicit adapters for observed legacy API shapes. Notification hints must
/// never be passed here as an authoritative profile/request/chat response.
SocialRelationshipRead readLegacyRelationship(
  Map<String, dynamic> json, {
  required RelationshipSurface surface,
  String? targetUserId,
}) {
  String? text(Object? value) =>
      value is String && value.trim().isNotEmpty ? value.trim() : null;
  bool? flag(Object? value) => switch (value) {
    true || 'true' => true,
    false || 'false' => false,
    _ => null,
  };
  final rel = relationshipMap(json['relationship']) ?? json;
  final match = relationshipMap(rel['match']);
  final friendship = relationshipMap(json['friendship']);
  final responseTarget = switch (surface) {
    RelationshipSurface.profile ||
    RelationshipSurface.search => text(json['id']),
    RelationshipSurface.checkin => text(relationshipMap(json['user'])?['id']),
    RelationshipSurface.friendship => text(
      friendship?['user_id'] ?? json['user_id'],
    ),
    RelationshipSurface.request => text(
      json['target_user_id'] ?? friendship?['user_id'],
    ),
    RelationshipSurface.chat => text(
      relationshipMap(json['other_user'] ?? json['otherUser'])?['id'],
    ),
  };
  if (targetUserId != null &&
      responseTarget != null &&
      responseTarget != targetUserId) {
    return const SocialRelationshipRead.invalid();
  }
  final rawStatus = text(
    rel['status'] ?? rel['state'] ?? rel['relationship_state'],
  );
  var status = rawStatus;
  var matchId = text(friendship?['match_id'] ?? match?['id']);
  var chatId = text(
    friendship?['chat_id'] ??
        match?['chatId'] ??
        match?['chat_id'] ??
        rel['chatId'] ??
        rel['chat_id'] ??
        json['chatId'] ??
        json['chat_id'],
  );
  String? requestId;
  var canSend = false;
  var access = ChatAccess.none;
  if (surface == RelationshipSurface.friendship && matchId == null) {
    matchId = text(json['match_id'] ?? json['matchId']);
  }
  if (surface == RelationshipSurface.chat) {
    chatId = text(json['id']);
    // No permissive default for old responses lacking access information.
    final active = flag(json['is_active']);
    final send = flag(json['can_send_messages']);
    if (chatId == null || (active == null && send == null)) {
      return const SocialRelationshipRead.missing();
    }
    canSend = active != false && (send ?? active ?? false);
    access = canSend ? ChatAccess.connection : ChatAccess.readOnly;
    // can_send=false may mean removal, restriction or moderation, not "none".
    status = canSend ? 'matched' : null;
  } else if (matchId != null ||
      flag(
            rel['isMatched'] ??
                rel['is_matched'] ??
                json['isMatched'] ??
                json['is_matched'],
          ) ==
          true) {
    status = 'matched';
  } else if (status == null) {
    final my = relationshipMap(rel['myAction']);
    final theirs = relationshipMap(rel['theirAction']);
    final myAction = text(
      my?['action'] ??
          rel['myActionAtThisVenue'] ??
          rel['my_action_at_this_venue'] ??
          rel['my_action'] ??
          rel['feedAction'] ??
          rel['feed_action'],
    );
    final theirAction = text(
      theirs?['action'] ??
          rel['theirActionAtThisVenue'] ??
          rel['their_action_at_this_venue'] ??
          rel['their_action'],
    );
    if (surface == RelationshipSurface.request &&
        text(json['action']) != null) {
      // This is an authenticated action response, not somebody's notification.
      status = switch (json['action']) {
        'interested' => 'outgoing_interested',
        'pass' => 'outgoing_pass',
        _ => null,
      };
      requestId = text(json['id']);
    } else if (myAction == 'interested') {
      status = 'outgoing_interested';
      requestId = text(my?['id']);
    } else if (theirAction == 'interested') {
      if (myAction == 'pass') {
        final mineAt = DateTime.tryParse(
          text(
                my?['createdAt'] ??
                    my?['created_at'] ??
                    rel['myActionCreatedAt'] ??
                    rel['my_action_created_at'],
              ) ??
              '',
        );
        final theirsAt = DateTime.tryParse(
          text(
                theirs?['createdAt'] ??
                    theirs?['created_at'] ??
                    rel['theirActionCreatedAt'] ??
                    rel['their_action_created_at'],
              ) ??
              '',
        );
        if (mineAt == null || theirsAt == null) {
          return const SocialRelationshipRead.missing();
        }
        status = theirsAt.isAfter(mineAt)
            ? 'incoming_interested'
            : 'outgoing_pass';
      } else {
        status = 'incoming_interested';
      }
      if (status == 'incoming_interested') requestId = text(theirs?['id']);
    } else if (myAction == 'pass') {
      status = 'outgoing_pass';
    } else if (theirAction == 'pass') {
      status = 'incoming_pass';
    } else if (rel.containsKey('myActionAtThisVenue') &&
        rel.containsKey('theirActionAtThisVenue') &&
        rel['myActionAtThisVenue'] == null &&
        rel['theirActionAtThisVenue'] == null &&
        flag(rel['isMatched'] ?? json['isMatched']) == false) {
      status = 'none';
    }
  }
  if (status != null &&
      ![
        'matched',
        'none',
        'outgoing_interested',
        'incoming_interested',
        'outgoing_pass',
        'incoming_pass',
      ].contains(status)) {
    return const SocialRelationshipRead.invalid();
  }
  if (status == null && surface != RelationshipSurface.chat) {
    // friendship:null tells us there is no match, not whether a request exists.
    return const SocialRelationshipRead.missing();
  }
  final connection = switch (status) {
    'matched' => ConnectionState.connected,
    'outgoing_interested' => ConnectionState.outgoingPending,
    'incoming_interested' => ConnectionState.incomingPending,
    'none' || 'outgoing_pass' || 'incoming_pass' => ConnectionState.none,
    _ => ConnectionState.unknown,
  };
  if (surface != RelationshipSurface.chat &&
      connection == ConnectionState.connected &&
      chatId != null) {
    canSend = true;
    access = ChatAccess.connection;
  }
  return SocialRelationshipRead.legacy(
    SocialRelationship(
      targetUserId: targetUserId,
      legacyMode: true,
      connection: connection,
      connectionSource:
          connection == ConnectionState.none ||
              connection == ConnectionState.unknown
          ? null
          : 'legacy_interest',
      connectionRequestId: requestId,
      friendshipId: matchId,
      interestReason: 'legacy_mode',
      chatId: chatId,
      chatAccess: access,
      canSend: canSend,
      homeStoriesEligible: connection == ConnectionState.connected,
      legacyStatus: status,
    ),
  );
}
