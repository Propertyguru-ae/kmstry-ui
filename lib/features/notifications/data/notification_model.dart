import 'social_notification.dart';

/// Model for GET /notifications list item.
/// Backend returns snake_case (is_read, created_at, dedupe_key).
class NotificationModel {
  final String id;
  final String type;
  final String title;
  final String body;
  final Map<String, dynamic>? data;
  final String? contextType;
  final String? venueId;
  final bool isRead;
  final DateTime createdAt;
  final String? dedupeKey;

  // The server validates pending requests against the current relationship.
  // Only permanent requests stay in the inbox beyond the history window.
  bool inInboxAt(DateTime now) =>
      type != 'new_message' &&
      (type == 'liked_you' ||
          type == 'interested' ||
          type == 'connect_requested' ||
          !createdAt.isBefore(now.subtract(const Duration(days: 30))));

  bool get isSocialNotice => socialNotificationKinds.contains(type);
  SocialNoticeRef? get socialNotice => SocialNoticeRef.parse(id, type, data);

  NotificationModel({
    required this.id,
    required this.type,
    required this.title,
    required this.body,
    this.data,
    this.contextType,
    this.venueId,
    this.isRead = false,
    required this.createdAt,
    this.dedupeKey,
  });

  factory NotificationModel.fromJson(Map<String, dynamic> json) {
    DateTime parseCreatedAt(dynamic v) {
      if (v == null) return DateTime.now();
      if (v is DateTime) return v;
      if (v is String) {
        try {
          return DateTime.parse(v);
        } catch (_) {
          return DateTime.now();
        }
      }
      return DateTime.now();
    }

    final isReadRaw = json['is_read'] ?? json['isRead'] ?? false;
    final createdAtRaw = json['created_at'] ?? json['createdAt'];
    final dataRaw = json['data'];
    Map<String, dynamic>? dataMap;
    if (dataRaw is Map) {
      dataMap = Map<String, dynamic>.from(dataRaw);
    }
    if (json['social_notice'] is Map) {
      dataMap ??= <String, dynamic>{};
      dataMap['social_notice'] = Map<String, dynamic>.from(
        json['social_notice'] as Map,
      );
    }
    // New backend payload may provide relationship context at root level.
    if (json['relationship'] is Map ||
        json['activeCheckin'] is Map ||
        json['active_checkin'] is Map ||
        json['relatedUser'] is Map ||
        json['related_user'] is Map) {
      dataMap ??= <String, dynamic>{};
      if (json['relationship'] is Map) {
        dataMap['relationship'] = Map<String, dynamic>.from(
          json['relationship'] as Map,
        );
      }
      if (json['activeCheckin'] is Map) {
        dataMap['activeCheckin'] = Map<String, dynamic>.from(
          json['activeCheckin'] as Map,
        );
      } else if (json['active_checkin'] is Map) {
        dataMap['activeCheckin'] = Map<String, dynamic>.from(
          json['active_checkin'] as Map,
        );
      }
      if (json['relatedUser'] is Map) {
        dataMap['relatedUser'] = Map<String, dynamic>.from(
          json['relatedUser'] as Map,
        );
      } else if (json['related_user'] is Map) {
        dataMap['relatedUser'] = Map<String, dynamic>.from(
          json['related_user'] as Map,
        );
      }
    }

    final contextTypeRaw = json['contextType'] ?? json['context_type'];
    final venueIdRaw = json['venueId'] ?? json['venue_id'];

    return NotificationModel(
      id: json['id'] as String,
      type: (json['type'] as String?) ?? 'unknown',
      title: (json['title'] as String?) ?? '',
      body: (json['body'] as String?) ?? '',
      data: dataMap,
      contextType: contextTypeRaw?.toString(),
      venueId: venueIdRaw?.toString(),
      isRead: isReadRaw == true,
      createdAt: parseCreatedAt(createdAtRaw),
      dedupeKey: json['dedupe_key'] as String? ?? json['dedupeKey'] as String?,
    );
  }
}
