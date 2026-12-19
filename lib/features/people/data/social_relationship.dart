import 'social_relationship_legacy.dart';

enum RelationshipEncoding {
  v1,
  legacy,
  missing,
  invalid,
  unsupported,
  unavailable,
}

enum RelationshipSurface { profile, search, checkin, chat, friendship, request }

enum ConnectionState {
  unknown,
  none,
  outgoingPending,
  incomingPending,
  connected,
}

enum InterestState {
  unavailable,
  none,
  outgoingPending,
  incomingPending,
  passed,
  active,
  expired,
}

enum ChatAccess { none, temporary, connection, readOnly }

/// An API result, not a grant of permission. Unknown data never means "none".
/// F01 only prepares readers; existing widgets/mutation routes remain unchanged.
class SocialRelationshipRead {
  final RelationshipEncoding encoding;
  final SocialRelationship? value;

  const SocialRelationshipRead.missing()
    : encoding = RelationshipEncoding.missing,
      value = null;
  const SocialRelationshipRead.unavailable()
    : encoding = RelationshipEncoding.unavailable,
      value = null;
  const SocialRelationshipRead.invalid()
    : encoding = RelationshipEncoding.invalid,
      value = null;
  const SocialRelationshipRead._(this.encoding, [this.value]);

  factory SocialRelationshipRead.legacy(SocialRelationship value) =>
      SocialRelationshipRead._(RelationshipEncoding.legacy, value);

  factory SocialRelationshipRead.fromPayload(
    Object? payload, {
    required RelationshipSurface surface,
    String? targetUserId,
  }) {
    final json = relationshipMap(payload);
    if (json == null) return const SocialRelationshipRead.invalid();
    if ([
      'is_blocked',
      'isBlocked',
      'blocked_by_me',
      'blocked_me',
      'other_user_unavailable',
    ].any((key) => json[key] == true)) {
      return const SocialRelationshipRead.unavailable();
    }
    // Presence, including null/malformed data, is authoritative: never fall
    // back to stale legacy hints when an unsupported new response is present.
    if (json.containsKey('social_relationship') ||
        json.containsKey('schema_version')) {
      final raw = relationshipMap(
        json.containsKey('social_relationship')
            ? json['social_relationship']
            : json,
      );
      if (raw == null) return const SocialRelationshipRead.invalid();
      if (raw['schema_version'] is! int) {
        return const SocialRelationshipRead.invalid();
      }
      if (raw['schema_version'] != 1) {
        return const SocialRelationshipRead._(RelationshipEncoding.unsupported);
      }
      try {
        final value = SocialRelationship._v1(raw);
        if (targetUserId != null && value.targetUserId != targetUserId) {
          return const SocialRelationshipRead.invalid();
        }
        if (surface == RelationshipSurface.chat &&
            json.containsKey('id') &&
            value.chatId != json['id']) {
          return const SocialRelationshipRead.invalid();
        }
        return SocialRelationshipRead._(RelationshipEncoding.v1, value);
      } on FormatException {
        return const SocialRelationshipRead.invalid();
      }
    }
    return readLegacyRelationship(
      json,
      surface: surface,
      targetUserId: targetUserId,
    );
  }
}

class SharedRelationshipVisit {
  final String venueId;
  final String viewerCheckinId;
  final String targetCheckinId;
  final DateTime validUntil;

  const SharedRelationshipVisit({
    required this.venueId,
    required this.viewerCheckinId,
    required this.targetCheckinId,
    required this.validUntil,
  });
}

class SocialRelationship {
  final String? targetUserId;
  final bool legacyMode;
  final int? pairVersion;
  final int? targetFriendCount;
  final DateTime? evaluatedAt;
  final ConnectionState connection;
  final String? connectionSource;
  final String? connectionRequestId;
  final String? legacyRequestVersion;
  final DateTime? connectionRequestExpiresAt;
  final String? friendshipId;
  final InterestState interest;
  final String? interestRequestId;
  final String? interestReason;
  final SharedRelationshipVisit? visit;
  final String? chatId;
  final ChatAccess chatAccess;
  final bool canSend;
  final DateTime? chatExpiresAt;
  final bool homeStoriesEligible;
  // Legacy pass/incoming-pass must remain distinguishable for the old flow.
  final String? legacyStatus;

  const SocialRelationship({
    this.targetUserId,
    required this.legacyMode,
    this.pairVersion,
    this.targetFriendCount,
    this.evaluatedAt,
    required this.connection,
    this.connectionSource,
    this.connectionRequestId,
    this.legacyRequestVersion,
    this.connectionRequestExpiresAt,
    this.friendshipId,
    this.interest = InterestState.unavailable,
    this.interestRequestId,
    this.interestReason,
    this.visit,
    this.chatId,
    this.chatAccess = ChatAccess.none,
    this.canSend = false,
    this.chatExpiresAt,
    this.homeStoriesEligible = false,
    this.legacyStatus,
  });

  factory SocialRelationship._v1(Map<String, dynamic> json) {
    final c = _requiredMap(json['connection']);
    final i = _requiredMap(json['interest']);
    final chat = _requiredMap(json['chat']);
    final mode = json['mode'];
    _require(mode == 'connect' || mode == 'legacy');
    final revision = json['pair_version'];
    _require(revision is int && revision >= 0);
    final evaluatedAt = _utc(json['evaluated_at']);
    final connection = switch (c['state']) {
      'none' => ConnectionState.none,
      'outgoing_pending' => ConnectionState.outgoingPending,
      'incoming_pending' => ConnectionState.incomingPending,
      'connected' => ConnectionState.connected,
      _ => throw const FormatException('Unknown connection state'),
    };
    final interest = switch (i['state']) {
      'unavailable' => InterestState.unavailable,
      'none' => InterestState.none,
      'outgoing_pending' => InterestState.outgoingPending,
      'incoming_pending' => InterestState.incomingPending,
      'passed' => InterestState.passed,
      'active' => InterestState.active,
      'expired' => InterestState.expired,
      _ => throw const FormatException('Unknown interest state'),
    };
    final access = switch (chat['access']) {
      'none' => ChatAccess.none,
      'temporary' => ChatAccess.temporary,
      'connection' => ChatAccess.connection,
      'read_only' => ChatAccess.readOnly,
      _ => throw const FormatException('Unknown chat access'),
    };
    final source = _nullableString(c, 'source');
    final request = _nullableString(c, 'request_id');
    final friendship = _nullableString(c, 'friendship_id');
    final pending =
        connection == ConnectionState.incomingPending ||
        connection == ConnectionState.outgoingPending;
    final durable = connection == ConnectionState.connected;
    _require((request != null) == pending && (friendship != null) == durable);
    _require(
      connection == ConnectionState.none
          ? source == null
          : source == 'connect' || source == 'legacy_interest',
    );
    if (mode == 'legacy') _require(source != 'connect');
    final legacyVersion = c.containsKey('legacy_request_version')
        ? _nullableString(c, 'legacy_request_version')
        : null;
    final requestExpiry = c.containsKey('request_expires_at')
        ? _nullableString(c, 'request_expires_at')
        : null;
    final requestExpiresAt = requestExpiry == null ? null : _utc(requestExpiry);
    if (legacyVersion != null) {
      _require(
        mode == 'legacy' &&
            pending &&
            RegExp(r'^[a-f0-9]{64}$').hasMatch(legacyVersion),
      );
    }
    if (requestExpiresAt != null) {
      _require(
        mode == 'legacy' && pending && requestExpiresAt.isAfter(evaluatedAt),
      );
    }

    final interestRequest = _nullableString(i, 'request_id');
    final reason = _nullableString(i, 'reason');
    _require(
      (interestRequest != null) ==
          [
            InterestState.incomingPending,
            InterestState.outgoingPending,
            InterestState.active,
          ].contains(interest),
    );
    _require(i.containsKey('visit'));
    SharedRelationshipVisit? visit;
    if (interest == InterestState.unavailable ||
        interest == InterestState.expired) {
      _require(i['visit'] == null);
      _require(
        interest == InterestState.expired
            ? ['visit_ended', 'eligibility_ended'].contains(reason)
            : [
                'no_shared_visit',
                'already_connected',
                'legacy_mode',
              ].contains(reason),
      );
    } else {
      _require(reason == null && !durable && mode == 'connect');
      final v = _requiredMap(i['visit']);
      visit = SharedRelationshipVisit(
        venueId: _string(v['venue_id']),
        viewerCheckinId: _string(v['viewer_checkin_id']),
        targetCheckinId: _string(v['target_checkin_id']),
        validUntil: _utc(v['valid_until']),
      );
      _require(
        visit.viewerCheckinId != visit.targetCheckinId &&
            visit.validUntil.isAfter(evaluatedAt),
      );
    }
    if (mode == 'legacy') _require(reason == 'legacy_mode');
    if (mode == 'connect') {
      _require(reason != 'legacy_mode');
      _require(durable == (reason == 'already_connected'));
    }

    final chatId = _nullableString(chat, 'id');
    final expires = _nullableString(chat, 'expires_at');
    final expiresAt = expires == null ? null : _utc(expires);
    _require(chat['can_send'] is bool && json['home_stories_eligible'] is bool);
    final canSend = chat['can_send'] == true;
    _require((chatId != null) == (access != ChatAccess.none));
    _require(
      canSend ==
          (access == ChatAccess.connection || access == ChatAccess.temporary),
    );
    _require((expiresAt != null) == (access == ChatAccess.temporary));
    _require((access == ChatAccess.connection) == durable);
    _require(
      (access == ChatAccess.temporary) == (interest == InterestState.active),
    );
    if (expiresAt != null) _require(expiresAt == visit?.validUntil);
    _require(json['home_stories_eligible'] == durable);
    final count = json['target_friend_count'];
    return SocialRelationship(
      targetUserId: _string(json['target_user_id']),
      legacyMode: mode == 'legacy',
      pairVersion: revision as int,
      targetFriendCount: count is int && count >= 0 ? count : null,
      evaluatedAt: evaluatedAt,
      connection: connection,
      connectionSource: source,
      connectionRequestId: request,
      legacyRequestVersion: legacyVersion,
      connectionRequestExpiresAt: requestExpiresAt,
      friendshipId: friendship,
      interest: interest,
      interestRequestId: interestRequest,
      interestReason: reason,
      visit: visit,
      chatId: chatId,
      chatAccess: access,
      canSend: canSend,
      chatExpiresAt: expiresAt,
      homeStoriesEligible: durable,
    );
  }

  /// Call with estimated SERVER time, not an uncorrected phone wall clock.
  /// Live checkout still requires authoritative refresh/event handling later.
  bool canSendAt(DateTime serverTime) =>
      canSend && (chatExpiresAt == null || serverTime.isBefore(chatExpiresAt!));

  bool visitEndedAt(DateTime serverTime) =>
      interest == InterestState.expired ||
      (visit != null && !serverTime.isBefore(visit!.validUntil));

  /// For the later refresh coordinator. Never compare revisions across users
  /// or use legacy/unknown data to overwrite a confirmed versioned snapshot.
  bool isNewerThan(SocialRelationship other) {
    if (targetUserId == null ||
        targetUserId != other.targetUserId ||
        pairVersion == null ||
        other.pairVersion == null) {
      return false;
    }
    return pairVersion! > other.pairVersion! ||
        (pairVersion == other.pairVersion &&
            evaluatedAt != null &&
            other.evaluatedAt != null &&
            evaluatedAt!.isAfter(other.evaluatedAt!));
  }
}

enum RelationshipFailure {
  changed,
  requestUnavailable,
  visitEnded,
  unavailable,
  unknown,
}

class RelationshipFailureRead {
  final RelationshipFailure failure;
  final SocialRelationshipRead latest;
  const RelationshipFailureRead(this.failure, this.latest);

  factory RelationshipFailureRead.fromResponse(
    int status,
    Object? body, {
    String? targetUserId,
  }) {
    if (status == 403 || status == 404) {
      return const RelationshipFailureRead(
        RelationshipFailure.unavailable,
        SocialRelationshipRead.unavailable(),
      );
    }
    final json = relationshipMap(body);
    final failure = status == 409
        ? switch (json?['errorCode']) {
            'RELATIONSHIP_CHANGED' => RelationshipFailure.changed,
            'REQUEST_UNAVAILABLE' ||
            'INTEREST_UNAVAILABLE' => RelationshipFailure.requestUnavailable,
            'VISIT_ENDED' => RelationshipFailure.visitEnded,
            _ => RelationshipFailure.unknown,
          }
        : RelationshipFailure.unknown;
    return RelationshipFailureRead(
      failure,
      json?.containsKey('social_relationship') == true &&
              failure != RelationshipFailure.unknown
          ? SocialRelationshipRead.fromPayload(
              json,
              surface: RelationshipSurface.request,
              targetUserId: targetUserId,
            )
          : const SocialRelationshipRead.missing(),
    );
  }
}

Map<String, dynamic>? relationshipMap(Object? value) {
  if (value is! Map || value.keys.any((key) => key is! String)) return null;
  return Map<String, dynamic>.from(value);
}

Map<String, dynamic> _requiredMap(Object? value) =>
    relationshipMap(value) ?? (throw const FormatException('Expected object'));

void _require(bool condition) {
  if (!condition) throw const FormatException('Invalid relationship snapshot');
}

String _string(Object? value) {
  if (value is! String || value.trim().isEmpty || value != value.trim()) {
    throw const FormatException('Expected nonempty string');
  }
  return value;
}

String? _nullableString(Map<String, dynamic> json, String key) {
  _require(json.containsKey(key));
  return json[key] == null ? null : _string(json[key]);
}

DateTime _utc(Object? value) {
  final text = _string(value);
  final date = DateTime.tryParse(text);
  _require(
    date != null &&
        date.isUtc &&
        text.endsWith('Z') &&
        date.toIso8601String() == text,
  );
  return date!;
}
