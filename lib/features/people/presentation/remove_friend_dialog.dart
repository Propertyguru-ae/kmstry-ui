import 'package:flutter/material.dart';
import 'package:kmstry_frontend/core/ui/branded_notice.dart';
import 'package:kmstry_frontend/core/ui/destructive_confirmation_dialog.dart';

Future<bool> confirmRemoveFriend(
  BuildContext context,
  String name, {
  bool connectionLabels = false,
}) => showDestructiveConfirmationDialog(
  context,
  title: connectionLabels ? 'Remove connection?' : 'Remove friend?',
  message: connectionLabels
      ? 'Remove your connection with $name? Your chat history stays available. Connect again to keep chatting. They won’t be notified.'
      : 'Remove $name from your friends? Your chat history will stay available, but you won’t be able to message each other until you both choose Interested again. They won’t be notified.',
  confirmLabel: connectionLabels ? 'Remove connection' : 'Remove friend',
  icon: Icons.person_remove_outlined,
);

void showFriendRemovedNotice(BuildContext context) => showBrandedNotice(
  context,
  title: 'Friend removed',
  message: 'You can connect again if you both choose Interested.',
  tone: BrandedNoticeTone.success,
  icon: Icons.person_remove_outlined,
  duration: const Duration(seconds: 4),
);

void showRemoveFriendFailedNotice(BuildContext context) => showBrandedNotice(
  context,
  title: 'Could not remove friend',
  message: 'Refresh and try again.',
  tone: BrandedNoticeTone.error,
);
