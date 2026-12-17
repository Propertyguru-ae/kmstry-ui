import 'package:kmstry_frontend/features/notifications/data/social_notification.dart';
import 'connect_fixtures.dart';

SocialNoticeRef noticeRef(String kind) {
  final request = kind.startsWith('connect') ? 'connect-1' : 'interest-1';
  return SocialNoticeRef(
    id: 'notice-$kind',
    kind: kind,
    requestId: request,
    version: '$request:$kind',
    targetUserId: 'person-b',
  );
}

Map<String, dynamic> noticeData(String kind) {
  final ref = noticeRef(kind);
  return {
    'social_schema_version': 1,
    'contextType': 'PERSONAL',
    'route': 'social_notification',
    'actor_user_id': ref.targetUserId,
    'request_id': ref.requestId,
    'notice_version': ref.version,
    'notificationId': ref.id,
    'type': kind,
  };
}

Map<String, dynamic> noticeResponse(String kind, {String? fixture}) {
  final ref = noticeRef(kind);
  final relationship = connectPayload(
    fixture ??
        switch (kind) {
          'connect_requested' => '04-',
          'interest_requested' => '06-',
          'connect_accepted' => '16-',
          _ => '09-',
        },
  );
  return {
    'available': true,
    'id': ref.id,
    'kind': kind,
    'request_id': ref.requestId,
    'notice_version': ref.version,
    'target_user_id': ref.targetUserId,
    'chat_id': ref.isRequest ? null : 'chat-1',
    'destination': ref.isRequest ? 'profile' : 'chat',
    'focus': kind == 'connect_requested'
        ? 'connect'
        : kind == 'interest_requested'
        ? 'interested'
        : null,
    'social_relationship': relationship,
  };
}

SocialNoticeResolution noticeResolution(String kind, {String? fixture}) =>
    SocialNoticeResolution.parse(
      noticeResponse(kind, fixture: fixture),
      noticeRef(kind),
    )!;
