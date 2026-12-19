import 'package:flutter/material.dart';
import 'package:kmstry_frontend/core/theme/app_colors.dart';
import 'package:kmstry_frontend/core/ui/app_confirmation_dialog.dart';
import '../data/connect_repository.dart';
import 'connect_profile_controller.dart';
import 'profile_relationship_state.dart';
import 'remove_connection_dialog.dart';

/// Inline profile header: leaves Moments / visit history in the normal scroll.
/// Shares one coordinator with the separate visit Interested panel.
class ConnectProfileActions extends StatefulWidget {
  const ConnectProfileActions({
    super.key,
    required this.controller,
    required this.onMessage,
    this.openingChat = false,
    this.personName = 'this person',
    this.onLegacyRemove,
    this.removing = false,
  });
  final ConnectProfileController controller;
  final VoidCallback onMessage;
  final bool openingChat;
  final String personName;
  final VoidCallback? onLegacyRemove;
  final bool removing;

  @override
  State<ConnectProfileActions> createState() => _ConnectProfileActionsState();
}

class _ConnectProfileActionsState extends State<ConnectProfileActions> {
  ConnectProfileController get controller => widget.controller;

  /// Son kesin durumda Message görünüyor muydu. Durum yeniden okunurken buton
  /// yerinde pasif kalır; böylece satır genişleyip daralmaz.
  bool _messageShown = false;

  Future<void> _cancel(BuildContext context) async {
    final version = controller.pairVersion;
    final requestId = controller.requestId;
    final legacyVersion = controller.legacyRequestVersion;
    // İstek sonra yeniden gönderilebildiği için yıkıcı değil: mavi standart popup.
    final request = await showAppConfirmationDialog(
      context,
      title: 'Cancel connection request?',
      message: controller.legacyMode
          ? 'Cancelling uses your existing Undo allowance. You can send another request later.'
          : 'You can send another request later.',
      confirmLabel: 'Cancel request',
      cancelLabel: 'Keep request',
      // Kapatma (X) ikonu kullanılmaz; tıklanabilir bir kapat butonu sanılır.
      icon: Icons.person_add_disabled_outlined,
    );
    if (request) {
      await controller.act(
        ConnectAction.cancel,
        expectedVersion: version,
        expectedRequestId: requestId,
        expectedLegacyVersion: legacyVersion,
      );
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      final c = controller;
      if (c.hidden) return const SizedBox.shrink();
      final state = c.state;
      final chatId = c.chatId;
      // Profil önce gelebilir. Oturum doğrulanana kadar Message yerini
      // korur, ancak sohbet yalnızca doğrulanmış chatId ile açılır.
      final awaitingViewer =
          !c.ready &&
          state.connectionControl == ConnectionControl.connected &&
          state.messageEnabled &&
          !c.noticeUnavailable &&
          c.message == null;
      // Okuma sürerken aksiyonlar yine kapalıdır; yalnız düzen ve görünüm korunur.
      final holding = c.refreshing && !c.busy;
      final showMessage =
          chatId != null ||
          awaitingViewer ||
          (holding &&
              (_messageShown ||
                  (state.connectionControl == ConnectionControl.connected &&
                      state.messageEnabled)));
      if (!holding) _messageShown = showMessage;
      // Ortak koordinatör bir komutu işlerken ya da durumu yeniden okurken
      // tüm butonlar geçici olarak kilitlenir. Bu kısa süre içinde görünüm
      // değişmez; aksi halde Connect, alttaki Interested'e basınca (ya da tersi)
      // soluklaşıp geri gelerek yanıp söner. Basma yine kapalıdır.
      final steady = c.busy || c.refreshing || awaitingViewer;
      final controls = <Widget>[];
      Widget action(
        String label,
        IconData icon,
        ConnectAction action, {
        bool primary = false,
        bool chevron = false,
      }) => _ConnectButton(
        label: label,
        icon: icon,
        primary: primary,
        chevron: chevron,
        keepLook: steady,
        busy: c.sending == action,
        onPressed: c.canAct
            ? () => action == ConnectAction.cancel
                  ? _cancel(context)
                  : c.act(action)
            : null,
      );
      switch (state.connectionControl) {
        case ConnectionControl.connect:
          controls.add(
            action(
              'Connect',
              Icons.person_add_alt_1,
              ConnectAction.send,
              primary: true,
            ),
          );
        case ConnectionControl.requested:
          controls.add(
            action(
              'Requested',
              Icons.check_rounded,
              ConnectAction.cancel,
              chevron: true,
            ),
          );
        case ConnectionControl.acceptDecline:
          controls.add(
            action('Decline', Icons.close_rounded, ConnectAction.decline),
          );
          controls.add(
            action(
              'Accept',
              Icons.person_add_alt_1,
              ConnectAction.accept,
              primary: true,
            ),
          );
        case ConnectionControl.connected:
          controls.add(
            _ConnectButton(
              label: 'Connected',
              icon: Icons.check_rounded,
              chevron: true,
              keepLook: steady,
              busy: c.sending == ConnectAction.remove || widget.removing,
              onPressed: c.canAct && !widget.removing
                  ? c.legacyMode
                        ? widget.onLegacyRemove
                        : () => showRemoveConnectionDialog(
                            context,
                            controller: c,
                            name: widget.personName,
                          )
                  : null,
            ),
          );
        case ConnectionControl.unresolved:
          controls.add(
            const _ConnectButton(
              label: 'Connection unavailable',
              icon: Icons.info_outline,
            ),
          );
        case ConnectionControl.hidden:
          return const SizedBox.shrink();
      }
      // Her durumda tek mavi buton: Connect ya da Accept varken Message sadedir.
      final messagePrimary = switch (state.connectionControl) {
        ConnectionControl.connect || ConnectionControl.acceptDecline => false,
        _ => true,
      };
      final message = !showMessage
          ? null
          : _ConnectButton(
              label: 'Message',
              icon: Icons.chat_bubble_outline_rounded,
              primary: messagePrimary,
              accentIcon: !messagePrimary,
              keepLook: steady,
              busy: widget.openingChat,
              onPressed:
                  chatId == null || widget.openingChat || c.busy || c.canRetry
                  ? null
                  : widget.onMessage,
            );
      if (controls.length == 1 && message != null) controls.add(message);
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (c.legacyMode &&
              c.state.connectionControl == ConnectionControl.acceptDecline &&
              !c.noticeUnavailable) ...[
            Text(
              'Accept to connect and keep chatting after checkout.',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 10),
          ],
          if (c.noticeMessage != null) ...[
            Text(
              c.noticeMessage!,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 10),
          ],
          Row(
            children: [
              for (var index = 0; index < controls.length; index++) ...[
                if (index > 0) const SizedBox(width: 10),
                Expanded(child: controls[index]),
              ],
            ],
          ),
          if (state.connectionControl == ConnectionControl.acceptDecline &&
              message != null) ...[
            const SizedBox(height: 10),
            SizedBox(width: double.infinity, child: message),
          ],
          if (c.message != null && !c.interestFeedback) ...[
            const SizedBox(height: 8),
            Text(
              c.message!,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall,
            ),
            TextButton.icon(
              onPressed: c.busy || c.refreshing
                  ? null
                  : c.canRetry
                  ? c.retry
                  : c.refresh,
              icon: const Icon(Icons.refresh, size: 18),
              label: Text(
                c.canRetry && !c.legacyMode ? 'Try again' : 'Refresh',
              ),
            ),
          ],
        ],
      );
    },
  );
}

/// Profil aksiyonlarının ortak butonu: ana aksiyon düz mavi, diğerleri Pass
/// ile aynı sade zemin ve ince kenarlık. Ölçüler Pass / Interested ile aynı.
class _ConnectButton extends StatelessWidget {
  const _ConnectButton({
    required this.label,
    required this.icon,
    this.primary = false,
    this.accentIcon = false,
    this.chevron = false,
    this.keepLook = false,
    this.busy = false,
    this.onPressed,
  });
  final String label;
  final IconData icon;
  final bool primary;

  /// Basınca seçenek açan durum butonları (Requested, Connected) için ok.
  final bool chevron;

  /// Pasifken bile normal görünür: popup'ın kontrolü sürerken arkadaki buton
  /// soluklaşmaz. Basma yine kapalıdır.
  final bool keepLook;

  /// Sade butonda ikonu mavi yapar (ör. Message), böylece kolay bulunur.
  final bool accentIcon;
  final bool busy;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final text = primary
        ? Colors.white
        : (isDark ? Colors.white : AppColors.lightTextPrimary);
    final leading = busy
        ? SizedBox.square(
            dimension: 18,
            child: CircularProgressIndicator(strokeWidth: 2, color: text),
          )
        : Icon(
            icon,
            size: 19,
            color: accentIcon && (onPressed != null || keepLook)
                ? (isDark ? AppColors.blueDark : AppColors.blue)
                : null,
          );
    final text0 = Text(
      label,
      textAlign: TextAlign.center,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
    final Widget labelText = chevron
        ? Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(child: text0),
              const SizedBox(width: 2),
              Icon(
                Icons.keyboard_arrow_down_rounded,
                size: 18,
                color: text.withValues(alpha: 0.6),
              ),
            ],
          )
        : text0;
    const minimumSize = Size(0, 48);
    const padding = EdgeInsets.symmetric(horizontal: 10, vertical: 12);
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(14),
    );
    // Yazı tipi temadan gelir; yalnız boyut ve kalınlık Pass ile eşitlenir.
    final textStyle =
        (Theme.of(context).textTheme.labelLarge ?? const TextStyle()).copyWith(
          fontSize: 15,
          fontWeight: FontWeight.w700,
        );
    // Tema düğmeleri siyah/beyaz olduğu için pasif renkler de açıkça verilir.
    if (primary) {
      return FilledButton.icon(
        onPressed: onPressed,
        style: FilledButton.styleFrom(
          backgroundColor: AppColors.blue,
          foregroundColor: Colors.white,
          disabledBackgroundColor: keepLook
              ? AppColors.blue
              : AppColors.blue.withValues(alpha: 0.45),
          disabledForegroundColor: keepLook
              ? Colors.white
              : Colors.white.withValues(alpha: 0.85),
          minimumSize: minimumSize,
          padding: padding,
          shape: shape,
          textStyle: textStyle,
          elevation: 0,
        ),
        icon: leading,
        label: labelText,
      );
    }
    final surface = isDark ? const Color(0xFF0D1525) : const Color(0xFFF4F7FB);
    return OutlinedButton.icon(
      onPressed: onPressed,
      style: OutlinedButton.styleFrom(
        backgroundColor: surface,
        disabledBackgroundColor: surface,
        foregroundColor: text,
        disabledForegroundColor: keepLook ? text : text.withValues(alpha: 0.45),
        side: BorderSide(
          color: isDark
              ? const Color(0xFF162040)
              : Colors.black.withValues(alpha: 0.08),
        ),
        minimumSize: minimumSize,
        padding: padding,
        shape: shape,
        textStyle: textStyle,
      ),
      icon: leading,
      label: labelText,
    );
  }
}
