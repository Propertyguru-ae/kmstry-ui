import 'package:flutter/material.dart';
import '../data/chat_access_snapshot.dart';

/// Sits beside the message list/composer, never over conversation history.
class ChatAccessNotice extends StatelessWidget {
  const ChatAccessNotice({
    super.key,
    required this.access,
    this.checking = false,
    this.refreshFailed = false,
    this.expired = false,
    this.onProfile,
    this.onRefresh,
  });
  final ChatAccessSnapshot access;
  final bool checking;
  final bool refreshFailed;
  final bool expired;
  final VoidCallback? onProfile;
  final VoidCallback? onRefresh;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final temporary = access.kind == ChatAccessKind.temporary && !expired;
    final uncertain =
        checking || refreshFailed || access.kind == ChatAccessKind.unavailable;
    final expiry = access.expiresAt?.toLocal();
    final time = expiry == null
        ? null
        : MaterialLocalizations.of(context).formatTimeOfDay(
            TimeOfDay.fromDateTime(expiry),
            alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
          );
    final title = uncertain
        ? (refreshFailed
              ? 'Could not confirm messaging access'
              : 'Checking messaging access')
        : temporary
        ? 'Visit chat${time == null ? '' : ' · Ends by $time'}'
        : expired
        ? 'Visit chat ended'
        : 'Read-only conversation';
    final body = uncertain
        ? 'Your chat history is still available. Refresh before sending a message.'
        : temporary
        ? 'Chat until either of you checks out. An accepted Connect request lets you keep chatting.'
        : 'Your chat history is still available. Open the profile to check your connection.';
    return Material(
      color: colors.surface,
      child: Container(
        key: ValueKey(
          uncertain
              ? 'chat-access-checking'
              : temporary
              ? 'chat-access-temporary'
              : 'chat-access-read-only',
        ),
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(
              color: colors.outlineVariant.withValues(alpha: .5),
            ),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Icon(
                  temporary && !uncertain
                      ? Icons.timer_outlined
                      : Icons.lock_outline,
                  size: 18,
                  color: colors.primary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    title,
                    style: TextStyle(
                      color: colors.onSurface,
                      fontWeight: FontWeight.w600,
                      fontSize: 13,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              body,
              style: TextStyle(color: colors.onSurfaceVariant, fontSize: 12),
            ),
            if (uncertain && onRefresh != null)
              TextButton(onPressed: onRefresh, child: const Text('Refresh'))
            else if (!temporary && onProfile != null)
              TextButton(
                onPressed: onProfile,
                child: const Text('View profile'),
              ),
          ],
        ),
      ),
    );
  }
}
