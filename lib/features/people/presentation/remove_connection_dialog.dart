import 'package:flutter/material.dart';
import '../data/connect_repository.dart';
import 'connect_profile_controller.dart';
import 'profile_relationship_state.dart';

/// B07 removal is bound to the generation reviewed in this dialog. A retry
/// keeps its original operation ID; it never silently removes a newer Connect.
Future<bool> showRemoveConnectionDialog(
  BuildContext context, {
  required ConnectProfileController controller,
  required String name,
}) async =>
    await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) =>
          _RemoveConnectionDialog(controller: controller, name: name),
    ) ??
    false;

class _RemoveConnectionDialog extends StatefulWidget {
  const _RemoveConnectionDialog({required this.controller, required this.name});
  final ConnectProfileController controller;
  final String name;
  @override
  State<_RemoveConnectionDialog> createState() =>
      _RemoveConnectionDialogState();
}

class _RemoveConnectionDialogState extends State<_RemoveConnectionDialog> {
  ConnectProfileController get c => widget.controller;
  int? _version;
  String? _friendship;
  bool _preparing = true;
  bool _changed = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _prepare();
    });
  }

  Future<void> _prepare() async {
    setState(() => _preparing = true);
    final ready = await c.invalidate();
    if (!mounted) return;
    setState(() {
      _preparing = false;
      if (ready &&
          c.canAct &&
          c.state.connectionControl == ConnectionControl.connected) {
        _version = c.pairVersion;
        _friendship = c.friendshipId;
      }
    });
  }

  Future<void> _remove() async {
    if (c.canRetry) {
      await c.retry();
    } else {
      await c.act(
        ConnectAction.remove,
        expectedVersion: _version,
        expectedFriendshipId: _friendship,
      );
    }
    if (!mounted) return;
    if (c.hidden) {
      Navigator.pop(context, false);
      return;
    }
    if (c.hasUncertainResult || c.message != null) return;
    if (c.state.connectionControl != ConnectionControl.connected) {
      Navigator.pop(context, true);
    } else {
      setState(() => _changed = true);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: c,
    builder: (context, _) {
      final theme = Theme.of(context);
      final colors = theme.colorScheme;
      final isDark = theme.brightness == Brightness.dark;
      // Açılıştaki kontrol okuması ve kaldırma sırasında buton yazısı sabit
      // kalır; yalnız içinde çark döner. "Refresh" sadece kontrol başarısızsa.
      final checking = _preparing || c.busy;
      final ready = _friendship != null && c.canAct;
      final confirmLabel = c.canRetry
          ? 'Try again'
          : checking || ready
          ? 'Remove connection'
          : 'Refresh';
      final status = _changed
          ? 'This connection has changed. Close and review its latest status.'
          : c.message ??
                (!_preparing && _friendship == null
                    ? 'This connection is no longer available.'
                    : null);
      final muted = colors.onSurface.withValues(alpha: 0.68);
      return PopScope(
        canPop: !c.busy,
        child: Dialog(
          backgroundColor: Colors.transparent,
          insetPadding: const EdgeInsets.symmetric(horizontal: 24),
          child: Container(
            width: double.infinity,
            constraints: const BoxConstraints(maxWidth: 420),
            padding: const EdgeInsets.fromLTRB(22, 22, 22, 18),
            decoration: BoxDecoration(
              color: isDark ? const Color(0xFF111425) : Colors.white,
              borderRadius: BorderRadius.circular(24),
              border: Border.all(
                color: colors.error.withValues(alpha: isDark ? 0.28 : 0.18),
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: isDark ? 0.45 : 0.14),
                  blurRadius: 32,
                  offset: const Offset(0, 16),
                ),
              ],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Flexible(
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          width: 48,
                          height: 48,
                          decoration: BoxDecoration(
                            color: colors.error.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(15),
                          ),
                          child: Icon(
                            Icons.person_remove_outlined,
                            color: colors.error,
                            size: 25,
                          ),
                        ),
                        const SizedBox(height: 18),
                        Text(
                          'Remove connection?',
                          style: theme.textTheme.titleLarge?.copyWith(
                            color: colors.onSurface,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.3,
                          ),
                        ),
                        const SizedBox(height: 10),
                        Text(
                          'Remove your connection with ${widget.name}? Your chat history stays available. Connect again to keep chatting, or use mutual Interested during a shared visit.',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: muted,
                            height: 1.5,
                          ),
                        ),
                        if (status != null) ...[
                          const SizedBox(height: 12),
                          Text(
                            status,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: colors.onSurface,
                              fontWeight: FontWeight.w600,
                              height: 1.4,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 22),
                if (!_changed && !c.hidden) ...[
                  FilledButton(
                    onPressed: checking
                        ? null
                        : c.canRetry || ready
                        ? _remove
                        : _prepare,
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(50),
                      backgroundColor: colors.error,
                      foregroundColor: colors.onError,
                      disabledBackgroundColor: colors.error.withValues(
                        alpha: 0.55,
                      ),
                      disabledForegroundColor: colors.onError,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(15),
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (checking) ...[
                          SizedBox.square(
                            dimension: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: colors.onError,
                            ),
                          ),
                          const SizedBox(width: 10),
                        ],
                        Flexible(
                          child: Text(
                            confirmLabel,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.w800),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                ],
                TextButton(
                  onPressed: c.busy
                      ? null
                      : () => Navigator.pop(context, false),
                  style: TextButton.styleFrom(
                    minimumSize: const Size.fromHeight(46),
                    foregroundColor: colors.onSurface.withValues(alpha: 0.72),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(15),
                    ),
                  ),
                  // Diğer popup'larla aynı: işlem yapılabiliyorsa "Cancel";
                  // yalnız bilgi kaldıysa "Close".
                  child: Text(_changed || c.hidden ? 'Close' : 'Cancel'),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}
