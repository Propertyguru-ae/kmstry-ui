import '../data/social_relationship.dart';

enum ConnectionControl {
  hidden,
  unresolved,
  connect,
  requested,
  acceptDecline,
  connected,
}

enum InterestPanel {
  hidden,
  choices,
  outgoing,
  incoming,
  passed,
  temporaryChat,
  expired,
}

/// Pure mapping for subsequent screen tasks. Does not send requests, schedule
/// refreshes, change counters or switch on the new experience in existing UI.
class ProfileRelationshipState {
  final ConnectionControl connectionControl;
  final InterestPanel interestPanel;
  final bool messageEnabled;
  final bool homeStoriesEligible;
  final bool usesLegacyFlow;

  const ProfileRelationshipState._(
    this.connectionControl,
    this.interestPanel,
    this.messageEnabled,
    this.homeStoriesEligible,
    this.usesLegacyFlow,
  );

  factory ProfileRelationshipState.fromRead(
    SocialRelationshipRead read, {
    required DateTime serverTime,
    bool personalContext = true,
    bool isSelf = false,
  }) {
    if (!personalContext ||
        isSelf ||
        read.encoding == RelationshipEncoding.unavailable) {
      return const ProfileRelationshipState._(
        ConnectionControl.hidden,
        InterestPanel.hidden,
        false,
        false,
        false,
      );
    }
    final value = read.value;
    if (value == null) {
      return const ProfileRelationshipState._(
        ConnectionControl.unresolved,
        InterestPanel.hidden,
        false,
        false,
        false,
      );
    }
    final control = switch (value.connection) {
      ConnectionState.none => ConnectionControl.connect,
      ConnectionState.outgoingPending => ConnectionControl.requested,
      ConnectionState.incomingPending => ConnectionControl.acceptDecline,
      ConnectionState.connected => ConnectionControl.connected,
      ConnectionState.unknown => ConnectionControl.unresolved,
    };
    final panel = value.legacyMode
        ? InterestPanel.hidden
        : value.visitEndedAt(serverTime)
        ? InterestPanel.expired
        : switch (value.interest) {
            InterestState.unavailable => InterestPanel.hidden,
            InterestState.none => InterestPanel.choices,
            InterestState.outgoingPending => InterestPanel.outgoing,
            InterestState.incomingPending => InterestPanel.incoming,
            InterestState.passed => InterestPanel.passed,
            InterestState.active => InterestPanel.temporaryChat,
            InterestState.expired => InterestPanel.expired,
          };
    return ProfileRelationshipState._(
      control,
      panel,
      value.canSendAt(serverTime),
      value.homeStoriesEligible,
      value.legacyMode,
    );
  }
}
