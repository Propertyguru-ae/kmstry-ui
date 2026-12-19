import 'dart:math';

import '../../../core/network/api_client.dart';
import '../../../core/network/request_session.dart';
import '../../../core/storage/secure_storage.dart';
import '../../../core/user/daily_undo_quota.dart';
import '../../../core/user/user_session.dart';
import '../../auth/data/auth_repository.dart';
import 'social_relationship.dart';
import 'interest_command.dart';

enum ConnectAction { send, cancel, accept, decline, remove }

typedef LegacyInterestNotice = ({String id, DateTime version});

/// A legacy receipt is never replaced during a retry or routed to Connect.
class LegacyConnectionCommand {
  const LegacyConnectionCommand({
    required this.action,
    this.requestId,
    this.requestVersion,
    this.notice,
  });
  final ConnectAction action;
  final String? requestId;
  final String? requestVersion;
  final LegacyInterestNotice? notice;
}

class ConnectViewer {
  const ConnectViewer(this.id, {required this.personal});
  final String id;
  final bool personal;
}

/// Kept intact after an ambiguous network failure, including the operation ID.
class ConnectCommand {
  const ConnectCommand({
    required this.action,
    required this.operationId,
    required this.pairVersion,
    this.requestId,
    this.friendshipId,
  });
  final ConnectAction action;
  final String operationId;
  final int pairVersion;
  final String? requestId;
  final String? friendshipId;

  static String newOperationId() {
    final random = Random.secure();
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
        '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
  }
}

/// Used only after a profile explicitly advertises the new Connect contract.
/// No probing, capability header or fallback mutation enables the backend.
class ConnectRepository {
  ConnectRepository({ApiClient? api, Future<String?> Function()? tokenProvider})
    : // Allow the server's 15s transaction and 5s pool wait before reporting a lost response.
      _api = api ?? ApiClient(postTimeout: const Duration(seconds: 22)),
      _token = tokenProvider ?? SecureStorage.getAccessToken;
  final ApiClient _api;
  final Future<String?> Function() _token;

  Object get scope =>
      (SecureStorage.sessionRevision, AuthRepository.contextRevision);

  Future<ConnectViewer> readViewer() async {
    final me = await AuthRepository().getMe();
    return ConnectViewer(
      me['id']?.toString() ?? '',
      personal:
          (me['lastActiveContext'] ?? me['last_active_context']) == 'PERSONAL',
    );
  }

  Future<Map<String, String>> _headers(Object startedScope) async {
    final token = await _token();
    if (scope != startedScope) throw RequestSessionChanged();
    if (token == null) throw StateError('Not authenticated');
    return {'Authorization': 'Bearer $token'};
  }

  String _path(String target) =>
      '/social/relationships/${Uri.encodeComponent(target)}';

  SocialRelationshipRead _parse(Object? data, String target) =>
      SocialRelationshipRead.fromPayload(
        data,
        surface: RelationshipSurface.request,
        targetUserId: target,
      );

  Future<SocialRelationshipRead> read(String target) async {
    final startedScope = scope;
    final data = await _api.get(
      _path(target),
      timeout: const Duration(seconds: 22),
      headers: await _headers(startedScope),
    );
    if (scope != startedScope) throw RequestSessionChanged();
    return _parse(data, target);
  }

  Future<SocialRelationshipRead> execute(
    String target,
    ConnectCommand command,
  ) async {
    if (command.action == ConnectAction.remove &&
        (command.friendshipId == null || command.friendshipId!.isEmpty)) {
      throw StateError('A specific connection is required');
    }
    if (command.action != ConnectAction.send &&
        command.action != ConnectAction.remove &&
        command.requestId == null) {
      throw StateError('A specific Connect request is required');
    }
    final suffix =
        command.action == ConnectAction.send ||
            command.action == ConnectAction.remove
        ? ''
        : '/${Uri.encodeComponent(command.requestId!)}/${command.action.name}';
    final startedScope = scope;
    final data = await _api.post(
      command.action == ConnectAction.remove
          ? '${_path(target)}/connections/${Uri.encodeComponent(command.friendshipId!)}/remove'
          : '${_path(target)}/connect$suffix',
      headers: await _headers(startedScope),
      body: {
        'client_operation_id': command.operationId,
        'expected_pair_version': command.pairVersion,
      },
    );
    if (scope != startedScope) throw RequestSessionChanged();
    return _parse(data, target);
  }

  Future<SocialRelationshipRead> executeInterest(
    String target,
    InterestCommand command,
  ) async {
    if (command.viewerCheckinId.isEmpty ||
        command.targetCheckinId.isEmpty ||
        command.viewerCheckinId == command.targetCheckinId ||
        (command.action == InterestAction.accept &&
            command.requestId == null)) {
      throw StateError('A confirmed shared visit and request are required');
    }
    final suffix = command.action == InterestAction.send
        ? ''
        : '/${command.action.name}';
    final startedScope = scope;
    final data = await _api.post(
      '${_path(target)}/interest$suffix',
      headers: await _headers(startedScope),
      body: {
        'client_operation_id': command.operationId,
        'expected_pair_version': command.pairVersion,
        'expected_viewer_checkin_id': command.viewerCheckinId,
        'expected_target_checkin_id': command.targetCheckinId,
        if (command.requestId != null) 'request_id': command.requestId,
      },
    );
    if (scope != startedScope) throw RequestSessionChanged();
    return _parse(data, target);
  }

  Future<void> executeLegacy(
    String target,
    LegacyConnectionCommand command,
  ) async {
    if (command.action == ConnectAction.remove) {
      throw StateError('Use the version-bound legacy friendship removal flow');
    }
    final pending = command.action != ConnectAction.send;
    if ((pending &&
            (command.requestId == null ||
                !RegExp(
                  r'^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$',
                  caseSensitive: false,
                ).hasMatch(command.requestId!) ||
                command.requestVersion == null ||
                !RegExp(
                  r'^[a-f0-9]{64}$',
                ).hasMatch(command.requestVersion!))) ||
        (!pending &&
            (command.requestId != null ||
                command.requestVersion != null ||
                command.notice != null))) {
      throw StateError('An exact legacy request receipt is required');
    }
    final scopeAtStart = scope;
    final headers = await _headers(scopeAtStart);
    final receipt = <String, String>{
      if (pending) 'legacy_request_id': command.requestId!,
      if (pending) 'legacy_request_version': command.requestVersion!,
    };
    if (command.action == ConnectAction.cancel) {
      final query = Uri(queryParameters: receipt).query;
      final result = await _api.delete(
        '/feed/actions/${Uri.encodeComponent(target)}?$query',
        headers: headers,
      );
      if (scope != scopeAtStart) throw RequestSessionChanged();
      UserSession.instance.recordUndoQuota(DailyUndoQuota.fromResponse(result));
    } else {
      await _api.post(
        '/feed/actions',
        headers: headers,
        body: {
          'target_user_id': target,
          'action': command.action == ConnectAction.decline
              ? 'pass'
              : 'interested',
          ...receipt,
          if (command.notice != null) ...{
            'interest_notification_id': command.notice!.id,
            'interest_notification_version': command.notice!.version
                .toUtc()
                .toIso8601String(),
          },
        },
      );
      if (scope != scopeAtStart) throw RequestSessionChanged();
    }
  }
}
