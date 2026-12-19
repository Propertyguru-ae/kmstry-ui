import 'package:flutter/foundation.dart';
import 'match_item_model.dart';
import 'package:kmstry_frontend/features/chat/data/chat_memory_cache.dart';
import 'package:kmstry_frontend/features/stories/data/story_visibility.dart';

class FriendshipChange {
  const FriendshipChange(this.userId, this.active, [this.friendship])
    : pairVersion = null,
      invalidatedPeer = null,
      eventId = null;

  // Keep the legacy empty userId signal: revalidate, never assume removal.
  const FriendshipChange.invalidate(
    this.invalidatedPeer,
    this.eventId,
    this.pairVersion,
  ) : userId = '',
      active = false,
      friendship = null;
  final int? pairVersion;
  final String? invalidatedPeer;
  final String? eventId;
  final MatchItem? friendship;
  final String userId;
  final bool active;
}

/// Silent session-local invalidation, never a user notification.
class FriendshipChanges {
  static final changes = ValueNotifier<FriendshipChange?>(null);
  static int revision = 0;

  /// A server event is a reason to reread, not a grant/revocation by itself.
  static void invalidated(String userId, {String? eventId, int? pairVersion}) {
    if (userId.isEmpty) return;
    revision++;
    ChatMemoryCache.shared.invalidateFriendship(userId);
    StoryVisibility.changed(userId, blocked: true, homeOnly: true);
    // Every invalidation must notify, including consecutive events for a pair.
    // A const instance would be identical and ValueNotifier would suppress it.
    changes.value = FriendshipChange.invalidate(userId, eventId, pairVersion);
  }

  static void refresh() {
    revision++;
    StoryVisibility.changed('', blocked: false);
    changes.value = FriendshipChange('', false);
  }

  static void changed(
    String userId, {
    required bool active,
    MatchItem? friendship,
  }) {
    if (userId.isEmpty) return;
    revision++;
    ChatMemoryCache.shared.invalidateFriendship(userId);
    // Relationship removal affects Home eligibility; actual block/report
    // repositories also emit their independent, all-surface safety event.
    StoryVisibility.changed(userId, blocked: !active, homeOnly: true);
    changes.value = FriendshipChange(userId, active, friendship);
  }
}
