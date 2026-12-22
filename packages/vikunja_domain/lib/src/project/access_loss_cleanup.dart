import 'package:meta/meta.dart';

/// What a move to another parent, or removing a share, a team member or a
/// team, does with the webhooks and share links of the people who lose
/// access through it. The defaults are the server's and the web's: their
/// webhooks go, their share links stay.
@immutable
final class AccessLossCleanup {
  const new({this.deleteWebhooks = true, this.revokeLinkShares = false});

  /// Kept webhooks pass to the user who makes the change; where that user
  /// cannot write after it, the server turns them off. Their own go anyway
  /// where they lose access.
  final bool deleteWebhooks;
  final bool revokeLinkShares;

  @override
  bool operator ==(Object other) =>
      other is AccessLossCleanup &&
      other.deleteWebhooks == deleteWebhooks &&
      other.revokeLinkShares == revokeLinkShares;

  @override
  int get hashCode => Object.hash(deleteWebhooks, revokeLinkShares);

  @override
  String toString() =>
      'AccessLossCleanup(deleteWebhooks: $deleteWebhooks, '
      'revokeLinkShares: $revokeLinkShares)';
}
