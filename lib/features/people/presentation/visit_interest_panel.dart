import 'package:flutter/material.dart';
import '../../../core/theme/app_colors.dart';
import '../data/interest_command.dart';
import 'connect_profile_controller.dart';
import 'profile_relationship_state.dart';

/// Persistent, collapsible panel. Its parent reserves layout space so it never
/// covers Moments or visit history. It uses only the shared confirmed state.
class VisitInterestPanel extends StatefulWidget {
  const VisitInterestPanel({
    super.key,
    required this.controller,
    this.initiallyExpanded = false,
  });
  final ConnectProfileController controller;
  final bool initiallyExpanded;

  @override
  State<VisitInterestPanel> createState() => _VisitInterestPanelState();
}

class _VisitInterestPanelState extends State<VisitInterestPanel> {
  late bool _expanded = widget.initiallyExpanded;
  String? _presentedRequest;
  bool _sawVisit = false;
  bool _dismissedEnd = false;
  bool _limitDialogOpen = false;

  Future<void> _run(Future<void> Function() action) async {
    final c = widget.controller;
    await action();
    if (!mounted || c.hidden || !c.undoLimitReached || _limitDialogOpen) return;
    _limitDialogOpen = true;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Daily Undo limit'),
        content: const Text(
          "You've used all 3 daily undos included with your account. Try again tomorrow",
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('OK'),
          ),
        ],
      ),
    );
    _limitDialogOpen = false;
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.controller,
    builder: (context, _) {
      final c = widget.controller;
      final panel = c.interestPanel;
      if (!c.ready || c.noticeUnavailable || panel == InterestPanel.hidden) {
        return const SizedBox.shrink();
      }
      // Open once per confirmed request, including arrivals after navigation.
      // A refresh of the same request must respect a manual collapse.
      final incoming = c.incomingInterestId;
      if (incoming != null && incoming != _presentedRequest) {
        _presentedRequest = incoming;
        _expanded = true;
      }
      final ended = panel == InterestPanel.expired;
      if (!ended) {
        _sawVisit = true;
        _dismissedEnd = false;
      }
      final feedback = c.interestFeedback && c.message != null;
      if (ended && (!_sawVisit || _dismissedEnd) && !feedback) {
        return const SizedBox.shrink();
      }
      final theme = Theme.of(context);
      final colors = theme.colorScheme;
      final dark = theme.brightness == Brightness.dark;
      final outline = dark ? const Color(0xFF252D3D) : const Color(0xFFDCE4EF);
      final title = switch (panel) {
        InterestPanel.incoming => 'Interested in you',
        InterestPanel.outgoing => 'Interest sent',
        InterestPanel.passed => 'Passed',
        InterestPanel.temporaryChat => 'Visit chat is open',
        InterestPanel.expired => 'This visit has ended',
        _ => "You're at the same venue",
      };
      Widget button(
        String label,
        InterestAction action, {
        bool primary = false,
      }) {
        final busy = c.interestSending == action;
        // Üstteki Connect bir komut işlerken (ya da durum yeniden okunurken)
        // bu butonlar da kilitlenir ama soluklaşmaz; yanıp sönme olmaz.
        final steady = c.busy || c.refreshing;
        bool dims(Set<WidgetState> states) =>
            states.contains(WidgetState.disabled) && !steady;
        final child = Row(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (busy) ...[
              SizedBox.square(
                dimension: 16,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: primary ? Colors.white : colors.onSurface,
                ),
              ),
              const SizedBox(width: 8),
            ],
            Flexible(child: Text(label, textAlign: TextAlign.center)),
          ],
        );
        final style = ButtonStyle(
          backgroundColor: WidgetStateProperty.resolveWith(
            (states) => dims(states)
                ? colors.onSurface.withValues(alpha: .07)
                : primary
                ? AppColors.blue
                : dark
                ? const Color(0xFF0D1525)
                : const Color(0xFFF4F7FB),
          ),
          foregroundColor: WidgetStateProperty.resolveWith(
            (states) => dims(states)
                ? colors.onSurface.withValues(alpha: .45)
                : primary
                ? Colors.white
                : colors.onSurface,
          ),
          side: WidgetStatePropertyAll(
            BorderSide(color: primary ? Colors.transparent : outline),
          ),
          textStyle: WidgetStatePropertyAll(
            theme.textTheme.labelLarge?.copyWith(
              fontWeight: FontWeight.w700,
              fontSize: 15,
            ),
          ),
          minimumSize: const WidgetStatePropertyAll(Size(0, 48)),
          padding: const WidgetStatePropertyAll(
            EdgeInsets.symmetric(horizontal: 12, vertical: 12),
          ),
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          ),
        );
        final onPressed = c.canActOnInterest
            ? () => _run(() => c.actOnInterest(action))
            : null;
        return primary
            ? FilledButton(onPressed: onPressed, style: style, child: child)
            : OutlinedButton(onPressed: onPressed, style: style, child: child);
      }

      return Material(
        key: const ValueKey('visit-interest-panel'),
        color: colors.surface,
        elevation: 8,
        shadowColor: colors.shadow.withValues(alpha: .12),
        shape: RoundedRectangleBorder(
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          side: BorderSide(color: outline),
        ),
        clipBehavior: Clip.antiAlias,
        child: AnimatedSize(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
          alignment: Alignment.bottomCenter,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(context).height * .48,
            ),
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 14),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  GestureDetector(
                    onVerticalDragEnd: ended
                        ? null
                        : (details) {
                            if ((details.primaryVelocity ?? 0).abs() > 80) {
                              setState(
                                () => _expanded = details.primaryVelocity! < 0,
                              );
                            }
                          },
                    child: InkWell(
                      onTap: ended
                          ? null
                          : () => setState(() => _expanded = !_expanded),
                      child: Semantics(
                        button: !ended,
                        label: ended
                            ? title
                            : '${_expanded ? 'Collapse' : 'Expand'} visit chat information',
                        child: Padding(
                          padding: const EdgeInsets.only(top: 9, bottom: 10),
                          child: Column(
                            children: [
                              if (!ended) ...[
                                Container(
                                  width: 32,
                                  height: 4,
                                  decoration: BoxDecoration(
                                    color: colors.onSurface.withValues(
                                      alpha: .2,
                                    ),
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                ),
                                const SizedBox(height: 10),
                              ],
                              Row(
                                children: [
                                  Icon(
                                    ended
                                        ? Icons.timer_off_outlined
                                        : Icons.place_outlined,
                                    size: 20,
                                    color: colors.primary,
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      title,
                                      style: theme.textTheme.titleSmall
                                          ?.copyWith(
                                            fontWeight: FontWeight.w700,
                                          ),
                                    ),
                                  ),
                                  if (ended && !feedback)
                                    IconButton(
                                      tooltip: 'Dismiss visit notice',
                                      onPressed: () =>
                                          setState(() => _dismissedEnd = true),
                                      icon: const Icon(Icons.close, size: 20),
                                    )
                                  else if (!ended)
                                    Icon(
                                      _expanded
                                          ? Icons.keyboard_arrow_down
                                          : Icons.keyboard_arrow_up,
                                    ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (panel == InterestPanel.incoming ||
                      panel == InterestPanel.outgoing) ...[
                    Text(
                      panel == InterestPanel.incoming
                          ? "You're at the same venue."
                          : 'Waiting for their response.',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 10),
                  ],
                  if (_expanded && !ended) ...[
                    Text(
                      "Mutual interest lets you chat until either of you checks out. Once a Connect request is accepted, you can keep chatting after your visit.",
                      key: const ValueKey('visit-interest-explanation'),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],
                  if (panel == InterestPanel.choices ||
                      panel == InterestPanel.incoming)
                    Row(
                      children: [
                        Expanded(child: button('Pass', InterestAction.pass)),
                        const SizedBox(width: 10),
                        Expanded(
                          child: button(
                            'Interested',
                            panel == InterestPanel.incoming
                                ? InterestAction.accept
                                : InterestAction.send,
                            primary: true,
                          ),
                        ),
                      ],
                    )
                  else if (panel == InterestPanel.outgoing ||
                      panel == InterestPanel.passed)
                    button('Undo', InterestAction.undo)
                  else if (panel == InterestPanel.temporaryChat)
                    Text(
                      'You can message until either of you checks out.',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  if (feedback) ...[
                    const SizedBox(height: 8),
                    Text(
                      c.message!,
                      style: theme.textTheme.bodySmall,
                      textAlign: TextAlign.center,
                    ),
                    TextButton.icon(
                      onPressed: c.busy || c.refreshing
                          ? null
                          : c.canRetry
                          ? () => _run(c.retry)
                          : c.refresh,
                      icon: const Icon(Icons.refresh, size: 18),
                      label: Text(c.canRetry ? 'Try again' : 'Refresh'),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      );
    },
  );
}
