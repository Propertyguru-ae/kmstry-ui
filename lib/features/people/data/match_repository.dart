import 'friendship_changes.dart';
import 'social_relationship.dart';
import 'package:kmstry_frontend/features/content_moderation/data/pending_public_media.dart';
import 'package:kmstry_frontend/core/network/api_client.dart';
import 'package:kmstry_frontend/core/network/api_exception.dart';
import 'package:kmstry_frontend/features/people/data/nearby_venue_user_item_model.dart';
import 'package:kmstry_frontend/features/people/data/suggested_person_item_model.dart';
import 'package:kmstry_frontend/core/storage/secure_storage.dart';
import 'package:kmstry_frontend/features/people/data/blocked_user_model.dart';
import 'package:kmstry_frontend/features/people/data/match_item_model.dart';
import 'package:kmstry_frontend/features/people/data/username_search_item_model.dart';
import 'package:kmstry_frontend/features/stories/data/story_visibility.dart';

class MatchListResult {
  final List<MatchItem> items;
  final String? nextCursor;
  final bool hasMore;

  const MatchListResult({
    required this.items,
    required this.nextCursor,
    required this.hasMore,
  });
}

class MatchRepository {
  MatchRepository({ApiClient? api, Future<String?> Function()? tokenProvider})
    : _api = api ?? ApiClient(),
      _token = tokenProvider ?? SecureStorage.getAccessToken;
  final ApiClient _api;
  final Future<String?> Function() _token;

  /// GET /matches — list people the current user has matched with.
  Future<List<MatchItem>> getMatches() async {
    final token = await _token();
    if (token == null) throw Exception('Not authenticated');
    final data = await _api.get(
      '/matches',
      headers: {'Authorization': 'Bearer $token'},
    );
    return _parseMatchListResult(data).items;
  }

  /// GET /matches with optional query + keyset pagination.
  Future<MatchListResult> getMatchesPage({
    String? query,
    int limit = 20,
    String? cursor,
  }) async {
    final token = await _token();
    if (token == null) throw Exception('Not authenticated');

    final params = <String>[];
    final trimmedQuery = query?.trim() ?? '';
    if (trimmedQuery.isNotEmpty) {
      params.add('query=${Uri.encodeQueryComponent(trimmedQuery)}');
    }
    if (limit > 0) {
      params.add('limit=$limit');
    }
    if (cursor != null && cursor.trim().isNotEmpty) {
      params.add('cursor=${Uri.encodeQueryComponent(cursor.trim())}');
    }

    final path = params.isEmpty ? '/matches' : '/matches?${params.join('&')}';
    final data = await _api.get(
      path,
      headers: {'Authorization': 'Bearer $token'},
    );

    return _parseMatchListResult(data);
  }

  MatchListResult _parseMatchListResult(dynamic data) {
    if (data is List) {
      final items = data
          .whereType<Map>()
          .map((e) => MatchItem.fromJson(Map<String, dynamic>.from(e)))
          .where((e) => e.isDurableFriend)
          .toList();
      return MatchListResult(items: items, nextCursor: null, hasMore: false);
    }

    if (data is Map<String, dynamic>) {
      final payload = (data['data'] is Map<String, dynamic>)
          ? Map<String, dynamic>.from(data['data'] as Map)
          : data;
      final rawItems = payload['items'];
      final items = rawItems is List
          ? rawItems
                .whereType<Map>()
                .map((e) => MatchItem.fromJson(Map<String, dynamic>.from(e)))
                .where((e) => e.isDurableFriend)
                .toList()
          : const <MatchItem>[];
      final rawCursor = payload['nextCursor'] ?? payload['next_cursor'];
      final nextCursor = rawCursor?.toString();
      final rawHasMore = payload['hasMore'] ?? payload['has_more'];
      final hasMore = rawHasMore is bool ? rawHasMore : nextCursor != null;
      return MatchListResult(
        items: items,
        nextCursor: nextCursor,
        hasMore: hasMore,
      );
    }

    return const MatchListResult(items: [], nextCursor: null, hasMore: false);
  }

  Future<List<BlockedUser>> getBlockedUsers() async {
    final token = await _token();
    if (token == null) throw Exception('Not authenticated');

    dynamic data;
    try {
      data = await _api.get(
        '/blocks/me',
        headers: {'Authorization': 'Bearer $token'},
      );
    } on ApiException catch (e) {
      // Some environments may not expose blocks endpoint.
      // Blocking list should not prevent loading matches.
      if (e.statusCode == 404 || e.statusCode == 400) {
        return const [];
      }
      rethrow;
    }
    final list = _extractList(data);
    return list
        .whereType<Map>()
        .map((e) => BlockedUser.fromJson(Map<String, dynamic>.from(e)))
        .where((u) => u.userId.isNotEmpty)
        .toList();
  }

  List<dynamic> _extractList(dynamic data) {
    if (data is List) return data;
    if (data is Map<String, dynamic>) {
      final nested =
          data['items'] ??
          data['data'] ??
          data['blocks'] ??
          data['blocked'] ??
          data['results'];
      if (nested is List) return nested;
    }
    return const [];
  }

  Future<List<UsernameSearchItem>> findByUsername(String query) async {
    final token = await _token();
    if (token == null) throw Exception('Not authenticated');
    final trimmed = query.trim();
    if (trimmed.isEmpty) return const [];
    final encoded = Uri.encodeQueryComponent(trimmed);
    final data = await _api.get(
      '/users/find-by-username?username=$encoded',
      headers: {'Authorization': 'Bearer $token'},
    );

    List<dynamic> items = const [];
    if (data is Map<String, dynamic>) {
      final nested = data['items'];
      if (nested is List) {
        items = nested;
      } else if (data['data'] is Map<String, dynamic>) {
        final nestedData = (data['data'] as Map<String, dynamic>)['items'];
        if (nestedData is List) {
          items = nestedData;
        }
      }
    }

    return items
        .whereType<Map>()
        .map((e) => UsernameSearchItem.fromJson(Map<String, dynamic>.from(e)))
        .where((e) => e.id.isNotEmpty && e.username.isNotEmpty)
        .toList();
  }

  Future<List<SuggestedPersonItem>> getSuggestedForYou({int limit = 10}) async {
    final token = await _token();
    if (token == null) throw Exception('Not authenticated');
    final safeLimit = limit.clamp(1, 20).toInt();

    final data = await _api.get(
      '/users/suggested-for-you?limit=$safeLimit',
      headers: {'Authorization': 'Bearer $token'},
    );

    List<dynamic> items = const [];
    if (data is List) {
      items = data;
    } else if (data is Map<String, dynamic>) {
      final nested = data['items'];
      if (nested is List) {
        items = nested;
      } else if (data['data'] is Map<String, dynamic>) {
        final nestedData = (data['data'] as Map<String, dynamic>)['items'];
        if (nestedData is List) items = nestedData;
      }
    }

    return items
        .whereType<Map>()
        .map((e) => SuggestedPersonItem.fromJson(Map<String, dynamic>.from(e)))
        .where((e) => e.id.isNotEmpty && e.username.isNotEmpty)
        .toList();
  }

  /// Username müsait mi? (`GET /users/me/username-available`) — backend'in
  /// updateMe ile aynı tekillik kontrolünü yapar. `({available, reason})` döner.
  Future<({bool available, String? reason})> checkUsernameAvailability(
    String username,
  ) async {
    final token = await _token();
    if (token == null) throw Exception('Not authenticated');
    final encoded = Uri.encodeQueryComponent(username.trim());
    final data = await _api.get(
      '/users/me/username-available?username=$encoded',
      headers: {'Authorization': 'Bearer $token'},
    );
    if (data is Map) {
      return (
        available: data['available'] == true,
        reason: data['reason']?.toString(),
      );
    }
    return (available: false, reason: null);
  }

  Future<List<NearbyVenueUserItem>> listNearbyVenueUsers({
    int? radiusMeters,
  }) async {
    final token = await _token();
    if (token == null) throw Exception('Not authenticated');

    final params = <String>[];
    if (radiusMeters != null && radiusMeters > 0) {
      params.add('radiusMeters=$radiusMeters');
    }
    final path = params.isEmpty
        ? '/checkins/nearby-venues/users'
        : '/checkins/nearby-venues/users?${params.join('&')}';

    dynamic data;
    try {
      data = await _api.get(path, headers: {'Authorization': 'Bearer $token'});
    } on ApiException catch (e) {
      final message = e.data['message']?.toString().toLowerCase() ?? '';
      final activeCheckinMissing = message.contains(
        'active check-in is required',
      );
      if (e.statusCode == 400 && activeCheckinMissing) {
        return const [];
      }
      rethrow;
    }

    List<dynamic> items = const [];
    if (data is Map<String, dynamic>) {
      final nestedItems = data['items'];
      if (nestedItems is List) {
        items = nestedItems;
      } else if (data['data'] is Map<String, dynamic>) {
        final nestedData = (data['data'] as Map<String, dynamic>)['items'];
        if (nestedData is List) {
          items = nestedData;
        }
      }
    }

    return items
        .whereType<Map>()
        .map((e) => NearbyVenueUserItem.fromJson(Map<String, dynamic>.from(e)))
        .where((e) => e.userId.isNotEmpty && e.checkinId.isNotEmpty)
        .toList();
  }

  Future<String?> getChatIdForUser(String userId) async {
    final matches = await getMatches();
    for (final m in matches) {
      if (m.userId == userId && m.chatId != null && m.chatId!.isNotEmpty) {
        return m.chatId;
      }
    }
    return null;
  }

  Future<void> unblockUser(String userId) async {
    final token = await _token();
    if (token == null) throw Exception('Not authenticated');

    await _api.delete(
      '/blocks/$userId',
      headers: {'Authorization': 'Bearer $token'},
    );
    StoryVisibility.changed(userId, blocked: false);
  }

  Future<MatchItem?> getFriendship(String userId) async {
    final token = await _token();
    if (token == null) throw Exception('Not authenticated');
    final data = await _api.get(
      '/matches/user/${Uri.encodeComponent(userId)}',
      headers: {'Authorization': 'Bearer $token'},
    );
    if (data is! Map || !data.containsKey('friendship')) {
      throw const FormatException('Missing friendship response');
    }
    final raw = data['friendship'];
    if (raw == null) return null;
    if (raw is! Map || raw['match_id'] is! String || raw['match_id'] == '') {
      throw const FormatException('Invalid friendship response');
    }
    return MatchItem.fromJson({
      ...Map<String, dynamic>.from(raw),
      'user_id': userId,
    });
  }

  Future<void> removeFriend(MatchItem match) async {
    if (match.usesConnect ||
        !match.isDurableFriend ||
        ![
          RelationshipEncoding.missing,
          RelationshipEncoding.legacy,
          RelationshipEncoding.v1,
        ].contains(match.socialRelationship.encoding)) {
      throw StateError('Use the current connection removal flow.');
    }
    final sessions = PendingPublicMediaService.instance;
    final session = sessions.sessionGeneration;
    final token = await _token();
    if (token == null || !sessions.isCurrentSession(session)) {
      throw Exception('Not authenticated');
    }
    final version = match.connectionVersion;
    if (match.matchId.isEmpty || version == null || version.isEmpty) {
      throw StateError('Refresh your friends list and try again.');
    }
    final data = await _api.delete(
      '/matches/${Uri.encodeComponent(match.matchId)}?connectionVersion=${Uri.encodeQueryComponent(version)}',
      headers: {'Authorization': 'Bearer $token'},
    );
    if (data is! Map || data['success'] != true) {
      throw StateError('Removal was not confirmed.');
    }
    if (sessions.isCurrentSession(session)) {
      await SecureStorage.removePendingInterestedUserId(match.userId);
      if (sessions.isCurrentSession(session)) {
        FriendshipChanges.changed(match.userId, active: false);
      }
    }
  }
}
