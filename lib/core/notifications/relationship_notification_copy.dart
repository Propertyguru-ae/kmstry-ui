/// Legacy interests become durable connections when accepted. Keep their
/// original receipt/type for navigation; only the new app's wording changes.
bool isLegacyConnectionRequest(Object? type) =>
    type == 'liked_you' || type == 'interested';

String relationshipNotificationBody(Object? type, String originalBody) =>
    isLegacyConnectionRequest(type)
    ? 'Sent you a connection request.'
    : originalBody;
