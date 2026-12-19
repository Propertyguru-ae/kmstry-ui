enum InterestAction { send, accept, pass, undo }

/// An immutable command for one confirmed visit pair. Keep the same object
/// when retrying an ambiguous result; never substitute a new visit/request.
class InterestCommand {
  const InterestCommand({
    required this.action,
    required this.operationId,
    required this.pairVersion,
    required this.viewerCheckinId,
    required this.targetCheckinId,
    this.requestId,
  });
  final InterestAction action;
  final String operationId;
  final int pairVersion;
  final String viewerCheckinId;
  final String targetCheckinId;
  final String? requestId;
}
