import 'dart:async';

import 'package:flutter/foundation.dart';
import '../../../core/network/api_exception.dart';
import '../data/connect_repository.dart';
import '../data/interest_command.dart';
import '../data/friendship_changes.dart';
import '../data/social_relationship.dart';
import 'profile_relationship_state.dart';
import '../../notifications/data/social_notification.dart';

/// Profile-local confirmed state. No persistent cache, optimistic friendship,
/// action name or notification hint can create Connect/chat permission.
class ConnectProfileController extends ChangeNotifier {
  ConnectProfileController({
    required this.target,
    required this.repository,
    required SocialRelationshipRead initial,
    SocialNoticeRef? notice,
    LegacyInterestNotice? legacyNotice,
  }) : _scope = repository.scope,
       _notice = notice,
       _legacyNotice = legacyNotice {
    observe(initial);
  }

  final String target;
  final ConnectRepository repository;
  final Object _scope;
  SocialNoticeRef? _notice;
  LegacyInterestNotice? _legacyNotice;
  bool _legacyNoticeInvalid = false;
  bool _legacyUncertain = false;
  bool get legacyMode => _read.value?.legacyMode == true;
  String? get legacyRequestVersion => _read.value?.legacyRequestVersion;
  bool get _legacyRequestExpired =>
      legacyMode &&
      _read.value?.connectionRequestExpiresAt != null &&
      !serverTime.isBefore(_read.value!.connectionRequestExpiresAt!);
  bool get _legacyReceiptMissing =>
      legacyMode && requestId != null && legacyRequestVersion == null;
  bool get noticeUnavailable =>
      (_notice != null && !_notice!.matchesRequest(_read.value, serverTime)) ||
      _legacyNoticeInvalid ||
      (_legacyNotice != null &&
          (!legacyMode ||
              _read.value?.connection != ConnectionState.incomingPending ||
              _legacyRequestExpired));
  String? get noticeMessage => noticeUnavailable
      ? (_notice?.unavailableMessage ?? 'This request is no longer available.')
      : null;
  SocialRelationshipRead _read = const SocialRelationshipRead.missing();
  final _clock = Stopwatch();
  Timer? _deadline;
  DateTime? _timeFloor;
  ConnectViewer? _viewer;
  bool _disposed = false;
  bool _unavailable = false;
  bool _needsRefresh = false;
  bool refreshing = false;
  ConnectAction? sending;
  ConnectCommand? _uncertain;
  InterestAction? interestSending;
  InterestCommand? _uncertainInterest;
  bool interestFeedback = false;
  bool _interestEnded = false;
  bool _refreshAfterCommand = false;
  int? _queuedRevision;
  bool _suspended = false;
  bool undoLimitReached = false;
  String? message;
  int _generation = 0;

  bool get scopeValid => !_disposed && _scope == repository.scope;
  bool get hidden =>
      !scopeValid ||
      _unavailable ||
      (_viewer != null && (!_viewer!.personal || _viewer!.id == target));
  bool get ready =>
      !hidden &&
      _viewer != null &&
      _viewer!.id.isNotEmpty &&
      _read.value != null;
  bool get canAct =>
      ready &&
      !busy &&
      !_suspended &&
      !_needsRefresh &&
      !hasUncertainResult &&
      !_legacyRequestExpired &&
      !_legacyReceiptMissing &&
      !noticeUnavailable;
  bool get busy => sending != null || interestSending != null;
  bool get hasUncertainResult =>
      _uncertain != null || _uncertainInterest != null || _legacyUncertain;
  bool get canRetry => hasUncertainResult && !busy && !hidden && !_suspended;
  InterestPanel get interestPanel =>
      _interestEnded ? InterestPanel.expired : state.interestPanel;
  bool get canActOnInterest => canAct && !_interestEnded;
  DateTime get serverTime {
    return (_timeFloor ??
            _read.value?.evaluatedAt ??
            DateTime.fromMillisecondsSinceEpoch(0, isUtc: true))
        .add(_clock.elapsed);
  }

  int? get pairVersion => _read.value?.pairVersion;
  int? get targetFriendCount => ready ? _read.value?.targetFriendCount : null;
  String? get requestId => _read.value?.connectionRequestId;
  String? get incomingInterestId => interestPanel == InterestPanel.incoming
      ? _read.value?.interestRequestId
      : null;
  String? get friendshipId => _read.value?.friendshipId;
  ProfileRelationshipState get state => ProfileRelationshipState.fromRead(
    hidden ? const SocialRelationshipRead.unavailable() : _read,
    serverTime: serverTime,
  );
  String? get chatId =>
      ready &&
          !noticeUnavailable &&
          !_suspended &&
          !_needsRefresh &&
          !(_interestEnded &&
              _read.value?.chatAccess == ChatAccess.temporary) &&
          state.messageEnabled
      ? _read.value?.chatId
      : null;

  bool _current(int generation) => scopeValid && generation == _generation;
  void _notify() {
    if (!_disposed) notifyListeners();
  }

  bool observe(SocialRelationshipRead next) {
    if (!scopeValid) return false;
    if (next.encoding == RelationshipEncoding.unavailable) {
      _unavailable = true;
      _deadline?.cancel();
      _notify();
      return false;
    }
    final value = next.value;
    if (next.encoding != RelationshipEncoding.v1 ||
        value == null ||
        (_read.value?.legacyMode == false && value.legacyMode) ||
        value.targetUserId != target) {
      _needsRefresh = true;
      message = 'Could not confirm this connection. Refresh to try again.';
      _notify();
      return false;
    }
    final previous = _read.value;
    if (previous != null && !value.isNewerThan(previous)) return true;
    final previousTime = previous == null ? null : serverTime;
    _read = next;
    // A profile fetch or command response may predate a queued checkout/block.
    // Keep controls gated until the canonical revalidation finishes.
    _needsRefresh = refreshing || _refreshAfterCommand;
    _unavailable = false;
    _clock.reset();
    _clock.start();
    _timeFloor =
        previousTime != null && previousTime.isAfter(value.evaluatedAt!)
        ? previousTime
        : value.evaluatedAt;
    _interestEnded = value.visitEndedAt(serverTime);
    _deadline?.cancel();
    if (_legacyReceiptMissing) {
      message = 'Refresh this profile before responding to this request.';
    }
    final expiry =
        value.connectionRequestExpiresAt ??
        value.visit?.validUntil ??
        value.chatExpiresAt;
    if (expiry != null && expiry.isAfter(serverTime)) {
      _deadline = Timer(expiry.difference(serverTime), () {
        _timeFloor = expiry;
        _clock.reset();
        if (legacyMode) {
          _needsRefresh = true;
        } else {
          _interestEnded = true;
        }
        _notify();
        unawaited(refresh());
      });
    }
    _notify();
    return true;
  }

  Future<void> initialize() async {
    final generation = ++_generation;
    try {
      final viewer = await repository.readViewer();
      if (!_current(generation)) return;
      _viewer = viewer;
      if (viewer.id.isEmpty) throw StateError('Unknown viewer');
    } catch (_) {
      if (!_current(generation)) return;
      _needsRefresh = true;
      message = 'Could not confirm this connection. Refresh to try again.';
    } finally {
      _notify();
    }
  }

  Future<bool> refresh() => _refresh();

  Future<bool> _refresh({bool sameSessionEvent = false}) async {
    if (!scopeValid || _suspended) return false;
    if (busy) {
      _refreshAfterCommand = true;
      return false;
    }
    final generation = ++_generation;
    refreshing = true;
    _notify();
    try {
      // The viewer is scoped to the current account and personal context.
      // The relationship endpoint reauthorizes both users on every read.
      final viewer = sameSessionEvent && ready
          ? _viewer!
          : await repository.readViewer();
      if (!_current(generation)) return false;
      _viewer = viewer;
      if (hidden || viewer.id.isEmpty) return false;
      final next = await repository.read(target);
      if (!_current(generation)) return false;
      if (!observe(next)) return false;
      // A lost accept response can be followed by the committed version.
      // Resolve from authenticated state only, never from a socket hint.
      final pending = _uncertain;
      if (pending != null &&
          pending.action == ConnectAction.accept &&
          (pairVersion ?? -1) > pending.pairVersion &&
          _read.value?.connection == ConnectionState.connected) {
        _uncertain = null;
        _notice = null;
      }
      // Legacy requests have no operation receipts. A retry is a READ only;
      // never replay a write against a newly observed request.
      if (_legacyUncertain) {
        _legacyUncertain = false;
        if (_read.value?.connection == ConnectionState.connected) {
          _legacyNotice = null;
        }
        // Do not synchronously trigger another refresh while this read owns
        // the generation; consumers are invalidated at the uncertain write.
      }
      _needsRefresh = false;
      message = hasUncertainResult
          ? 'The result is not confirmed. Try again to check it safely.'
          : _legacyReceiptMissing
          ? 'Refresh this profile before responding to this request.'
          : _legacyRequestExpired
          ? 'This request has expired. Refresh to see the latest status.'
          : null;
      return true;
    } catch (error) {
      if (_current(generation)) _handleError(error, mutation: false);
      return false;
    } finally {
      if (_current(generation)) {
        refreshing = false;
        _notify();
      }
    }
  }

  // Both the command response and the socket describe the same commit.
  // Keep a newer event received mid-command, but avoid re-reading our own echo.
  Future<bool> invalidateVersion(int? version) {
    if (version == null || legacyMode) return invalidate();
    if (version <= (pairVersion ?? -1) && !hasUncertainResult) {
      return Future.value(false);
    }
    if (!busy) {
      _needsRefresh = true;
      return _refresh(sameSessionEvent: true);
    }
    if (version > (_queuedRevision ?? -1)) _queuedRevision = version;
    return Future.value(false);
  }

  Future<bool> invalidate() {
    _needsRefresh = true;
    return refresh();
  }

  bool _allows(ConnectAction action) => switch (state.connectionControl) {
    ConnectionControl.connect => action == ConnectAction.send,
    ConnectionControl.requested => action == ConnectAction.cancel,
    ConnectionControl.acceptDecline =>
      action == ConnectAction.accept || action == ConnectAction.decline,
    ConnectionControl.connected => action == ConnectAction.remove,
    _ => false,
  };

  Future<void> act(
    ConnectAction action, {
    int? expectedVersion,
    String? expectedRequestId,
    String? expectedFriendshipId,
    String? expectedLegacyVersion,
  }) async {
    if (!canAct || !_allows(action)) return;
    if (expectedVersion != null &&
        (expectedVersion != pairVersion ||
            (action == ConnectAction.remove
                ? expectedFriendshipId != friendshipId
                : expectedRequestId != requestId) ||
            (legacyMode && expectedLegacyVersion != legacyRequestVersion))) {
      message = 'This connection changed. The latest status is shown.';
      _notify();
      return;
    }
    final value = _read.value!;
    if (legacyMode) {
      if (action == ConnectAction.remove) return;
      await _executeLegacy(
        LegacyConnectionCommand(
          action: action,
          requestId: value.connectionRequestId,
          requestVersion: value.legacyRequestVersion,
          notice: _legacyNotice,
        ),
      );
      return;
    }
    // Never send a legacy request ID to a new Connect mutation route.
    if (action != ConnectAction.send &&
        action != ConnectAction.remove &&
        value.connectionSource != 'connect') {
      _needsRefresh = true;
      message = 'This request needs to be refreshed before you can respond.';
      _notify();
      return;
    }
    await _execute(
      ConnectCommand(
        action: action,
        operationId: ConnectCommand.newOperationId(),
        pairVersion: value.pairVersion!,
        requestId: value.connectionRequestId,
        friendshipId: value.friendshipId,
      ),
    );
  }

  Future<void> retry() async {
    if (!canRetry) return;
    if (_legacyUncertain) {
      await refresh();
      return;
    }
    if (_uncertainInterest != null) {
      await _executeInterest(_uncertainInterest!);
    } else {
      await _execute(_uncertain!);
    }
  }

  /// Background UI cannot use an old visit snapshot when it becomes visible.
  void suspend() {
    _suspended = true;
    _notify();
  }

  Future<bool> resume() {
    _suspended = false;
    _needsRefresh = true;
    return refresh();
  }

  Future<void> actOnInterest(InterestAction action) async {
    if (!canActOnInterest) return;
    final allowed = switch (interestPanel) {
      InterestPanel.choices =>
        action == InterestAction.send || action == InterestAction.pass,
      InterestPanel.incoming =>
        action == InterestAction.accept || action == InterestAction.pass,
      InterestPanel.outgoing ||
      InterestPanel.passed => action == InterestAction.undo,
      _ => false,
    };
    final value = _read.value!;
    final visit = value.visit;
    if (!allowed || visit == null || value.legacyMode) return;
    await _executeInterest(
      InterestCommand(
        action: action,
        operationId: ConnectCommand.newOperationId(),
        pairVersion: value.pairVersion!,
        viewerCheckinId: visit.viewerCheckinId,
        targetCheckinId: visit.targetCheckinId,
        requestId: value.interestRequestId,
      ),
    );
  }

  Future<void> _executeInterest(InterestCommand command) async {
    if (!scopeValid || busy || _suspended) return;
    final generation = ++_generation;
    refreshing = false;
    interestSending = command.action;
    _uncertainInterest = command;
    interestFeedback = true;
    undoLimitReached = false;
    message = null;
    _notify();
    try {
      final next = await repository.executeInterest(target, command);
      if (!_current(generation)) return;
      if (observe(next)) {
        _notice =
            null; // This explicit, versioned command has consumed the entry context.
        _uncertainInterest = null;
        _needsRefresh = _refreshAfterCommand;
        message = null;
      } else {
        message = 'The result is not confirmed. Try again to check it safely.';
      }
    } catch (error) {
      if (!_current(generation)) return;
      if (error is ApiException &&
          error.statusCode == 403 &&
          (error.data['errorCode'] ?? error.data['error']) ==
              'REWIND_LIMIT_REACHED') {
        _uncertainInterest = null;
        undoLimitReached = true;
        // Keep the confirmed sent/passed state; never flash action buttons.
      } else {
        if (error is ApiException && error.data['errorCode'] == 'VISIT_ENDED') {
          _interestEnded = true;
        }
        _handleError(error, mutation: true);
      }
    } finally {
      if (_current(generation)) {
        interestSending = null;
        _refreshIfQueued();
        _notify();
      }
    }
  }

  void _refreshIfQueued() {
    final revision = _queuedRevision;
    _queuedRevision = null;
    if (_refreshAfterCommand ||
        (revision != null &&
            (hasUncertainResult || revision > (pairVersion ?? -1)))) {
      _refreshAfterCommand = false;
      _needsRefresh = true;
      unawaited(refresh());
    }
  }

  Future<void> _executeLegacy(LegacyConnectionCommand command) async {
    if (!scopeValid || busy || _suspended) return;
    final generation = ++_generation;
    refreshing = false;
    sending = command.action;
    _legacyUncertain = true;
    interestFeedback = false;
    undoLimitReached = false;
    message = null;
    _notify();
    var committed = false;
    try {
      await repository.executeLegacy(target, command);
      committed = true;
      if (!_current(generation)) return;
      // Only an authoritative snapshot, never the legacy action name, grants
      // Message/home-story access. The pair may now have switched to Connect.
      final next = await repository.read(target);
      if (!_current(generation)) return;
      if (observe(next)) {
        _legacyUncertain = false;
        _legacyNotice = null;
        _notice = null;
        message = null;
        FriendshipChanges.invalidated(target);
      } else {
        message =
            'The result is not confirmed. Refresh to see the latest status.';
      }
    } catch (error) {
      if (!_current(generation)) return;
      if (!committed &&
          error is ApiException &&
          error.statusCode == 403 &&
          (error.data['errorCode'] ?? error.data['error']) ==
              'REWIND_LIMIT_REACHED') {
        _legacyUncertain = false;
        undoLimitReached = true;
        message =
            "You've used all 3 daily undos included with your account. Try again tomorrow.";
      } else if (error is ApiException &&
          (error.statusCode == 401 ||
              error.data['errorCode'] == 'PROFILE_UNAVAILABLE' ||
              error.data['errorCode'] == 'PERSONAL_CONTEXT_REQUIRED')) {
        _handleError(error, mutation: true);
      } else if (!committed &&
          error is ApiException &&
          error.statusCode >= 400 &&
          error.statusCode < 500 &&
          error.statusCode != 408) {
        _legacyUncertain = false;
        if (error.data['errorCode'] == 'INTEREST_UNAVAILABLE' &&
            _legacyNotice != null) {
          _legacyNoticeInvalid = true;
        }
        _handleError(error, mutation: true);
        // The old endpoint does not return a new snapshot. Keep the old labels
        // disabled until a read; never assume a conflict means "Connect".
        if (!_unavailable) {
          _needsRefresh = true;
          message =
              'This request changed or is no longer available. Refresh to see its latest status.';
        }
      } else {
        // A successful write followed by a failed read is still uncertain.
        // Repeating a legacy send/undo is unsafe; retry() only reads.
        _needsRefresh = true;
        message =
            'The result is not confirmed. Refresh to see the latest status.';
        FriendshipChanges.invalidated(target);
      }
    } finally {
      if (_current(generation)) {
        sending = null;
        _refreshIfQueued();
        _notify();
      }
    }
  }

  Future<void> _execute(ConnectCommand command) async {
    if (!scopeValid || busy || _suspended) return;
    final generation = ++_generation;
    refreshing = false;
    sending = command.action;
    _uncertain = command;
    interestFeedback = false;
    undoLimitReached = false;
    message = null;
    _notify();
    try {
      final next = await repository.execute(target, command);
      if (!_current(generation)) return;
      if (observe(next)) {
        _notice = null;
        _uncertain = null;
        _needsRefresh = _refreshAfterCommand;
        message = null;
        // Invalidate consumers, never fabricate friendship from a command name.
        // A replay may already describe a newer reconnected generation.
        if (command.action == ConnectAction.accept ||
            command.action == ConnectAction.send ||
            command.action == ConnectAction.remove) {
          FriendshipChanges.invalidated(target, pairVersion: pairVersion);
        }
      } else {
        message = 'The result is not confirmed. Try again to check it safely.';
      }
    } catch (error) {
      if (_current(generation)) _handleError(error, mutation: true);
    } finally {
      if (_current(generation)) {
        sending = null;
        _refreshIfQueued();
        _notify();
      }
    }
  }

  void _handleError(Object error, {required bool mutation}) {
    if (error is ApiException) {
      final code = error.data['errorCode'];
      if (error.statusCode == 401 ||
          code == 'PROFILE_UNAVAILABLE' ||
          code == 'PERSONAL_CONTEXT_REQUIRED') {
        _unavailable = true;
        _uncertain = null;
        _uncertainInterest = null;
        _legacyUncertain = false;
        _deadline?.cancel();
        return;
      }
      if (error.statusCode >= 400 &&
          error.statusCode < 500 &&
          error.statusCode != 408) {
        _uncertain = null;
        _uncertainInterest = null;
        final latest = SocialRelationshipRead.fromPayload(
          error.data,
          surface: RelationshipSurface.request,
          targetUserId: target,
        );
        final updated =
            (code == 'RELATIONSHIP_CHANGED' ||
                code == 'INTEREST_UNAVAILABLE') &&
            observe(latest);
        _needsRefresh = !updated;
        message = updated
            ? 'This connection changed. The latest status is shown.'
            : code == 'VISIT_ENDED'
            ? 'This shared visit has ended. Connect to stay in touch.'
            : code == 'REQUEST_UNAVAILABLE'
            ? 'This request is no longer available. Refresh to see the latest status.'
            : interestFeedback
            ? 'Visit actions are unavailable right now. Refresh to try again.'
            : 'Connections are unavailable right now. Refresh to try again.';
        return;
      }
    }
    // A timeout/5xx can happen after commit. Retry the SAME operation, never
    // turn the confirmed controls into Connect or create a fresh request.
    message = mutation
        ? 'The result is not confirmed. Try again to check it safely.'
        : 'Could not refresh this connection. Please try again.';
    if (!mutation) _needsRefresh = true;
  }

  @override
  void dispose() {
    _disposed = true;
    _generation++;
    _deadline?.cancel();
    _clock.stop();
    super.dispose();
  }
}
