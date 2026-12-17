import 'dart:async';
import 'package:flutter/material.dart';
import '../../../core/network/api_exception.dart';
import '../../../core/ui/app_back_button.dart';
import '../../messageDetail/presentation/message_detail.dart';
import '../../venue/presentation/profile_preview_page.dart';
import '../data/notification_repository.dart';
import '../data/social_notification.dart';

/// Shared entry for inbox, foreground banners, background and cold-start taps.
/// Keeps a readable retry/error screen; never guesses another source or route.
class SocialNoticePage extends StatefulWidget {
  const SocialNoticePage({
    super.key,
    required this.notice,
    required this.repository,
    required this.expectedScope,
    this.destinationBuilder,
  });
  final SocialNoticeRef notice;
  final NotificationRepository repository;
  final Object expectedScope;
  @visibleForTesting
  final Widget Function(SocialNoticeResolution)? destinationBuilder;
  @override
  State<SocialNoticePage> createState() => _SocialNoticePageState();
}

class _SocialNoticePageState extends State<SocialNoticePage>
    with WidgetsBindingObserver {
  int _read = 0;
  bool _loading = true, _retry = false, _foreground = true;
  String? _message;
  Widget? _destination;
  bool get _sameAccount => widget.repository.scope == widget.expectedScope;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_resolve());
  }

  @override
  void dispose() {
    _read++;
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Once opened, profile/chat owns lifecycle revalidation and draft retention.
    if (_destination != null) return;
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      _foreground = false;
      _read++;
    } else if (state == AppLifecycleState.resumed) {
      _foreground = true;
      unawaited(_resolve());
    }
  }

  Future<void> _resolve() async {
    final read = ++_read;
    setState(() {
      _loading = true;
      _retry = false;
      _message = null;
    });
    try {
      if (!_sameAccount) return;
      final result = await widget.repository.resolveSocialNotice(widget.notice);
      if (!mounted || read != _read || !_foreground || !_sameAccount) return;
      if (result == null) {
        _message = widget.notice.unavailableMessage;
      } else {
        final state = result.relationship.value!;
        _destination =
            widget.destinationBuilder?.call(result) ??
            (result.notice.isRequest
                ? ProfilePreviewPage(
                    userId: result.notice.targetUserId,
                    checkinId: state.visit?.targetCheckinId,
                    venueId: state.visit?.venueId,
                    initialSocialRelationship: result.relationship,
                    socialNotice: result.notice,
                  )
                : MessageDetailPage(
                    chatId: result.chatId!,
                    requireSocialAccess: true,
                    otherUserId: result.notice.targetUserId,
                    otherName: '',
                    otherPhotoUrl: '',
                  ));
      }
    } catch (error) {
      if (!mounted || read != _read || !_foreground) return;
      if (error is ApiException &&
          error.data['errorCode'] == 'PERSONAL_CONTEXT_REQUIRED') {
        _message = 'Switch to your personal account to open this notification.';
      } else if (error is ApiException && error.statusCode == 401) {
        _message = 'Sign in again to open this notification.';
      } else if (error is ApiException &&
          (error.statusCode == 404 ||
              error.statusCode == 403 ||
              error.statusCode == 409)) {
        _message = widget.notice.unavailableMessage;
      } else {
        _message = 'Could not check this notification. Please try again.';
        _retry = true;
      }
    } finally {
      if (mounted && read == _read && _foreground) {
        setState(() {
          _loading = false;
          if (!_sameAccount) {
            _destination = null;
            _retry = false;
            _message = 'Your account changed. Open the notification again.';
          }
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_destination != null && _sameAccount) return _destination!;
    return Scaffold(
      appBar: AppBar(
        leading: const AppBackButton(),
        title: const Text('Notification'),
      ),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_loading) ...[
                  const CircularProgressIndicator(),
                  const SizedBox(height: 20),
                ],
                Text(
                  _loading
                      ? 'Checking notification…'
                      : _message ?? widget.notice.unavailableMessage,
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodyLarge,
                ),
                if (_retry) ...[
                  const SizedBox(height: 16),
                  FilledButton.icon(
                    onPressed: _resolve,
                    icon: const Icon(Icons.refresh),
                    label: const Text('Try again'),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
