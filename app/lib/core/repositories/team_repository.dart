import 'package:vikunja_domain/vikunja_domain.dart';
import 'package:vikunja_logic/vikunja_logic.dart';

/// The account's teams on the server. Online only and never stored: every
/// call goes to the server and throws its `VikunjaFailure` (offline a
/// `NetworkFailure`). Checks the server lacks are `ArgumentError`s before
/// any request. [delete], [removeMember] and [leave] take an
/// [AccessLossCleanup] as `ProjectSharingRepository` does.
abstract interface class TeamRepository {
  /// The teams the user is in, every page, matching [query] by name when
  /// given; [includePublic] adds the public teams while the server has them
  /// turned on (it ignores the flag otherwise).
  Future<List<Team>> list({String? query, bool includePublic = false});

  /// With [Team.maxPermission]. A team the user is not in (or that does not
  /// exist) is a `Forbidden`.
  Future<Team> read(int id);

  /// The new team with its members: the user, as its admin. A blank name or
  /// one past `Team.maxNameLength` code points is an `ArgumentError`. The
  /// server has no idempotency key and allows teams of the same name, so
  /// the teams of that name are listed first. After a failure that may
  /// have reached the server, the user's one team of that name and public
  /// flag that list did not hold is taken for the new one, else the failure
  /// is thrown and a later create of the same team, while the app runs and
  /// the account stays signed in, looks for it before it sends; finding
  /// several, it throws that failure again (decision log: Projects).
  Future<Team> create(NewTeam team);

  /// Team admins only (`Forbidden`). A blank or too long name is an
  /// `ArgumentError`. Returns the team as stored.
  Future<Team> update(int id, TeamChanges changes);

  /// Team admins only. The user loses what the team gave them, so a quiet
  /// sync follows.
  Future<void> delete(
    int id, {
    AccessLossCleanup accessLoss = const AccessLossCleanup(),
  });

  /// Team admins only. An unknown username is a `NotFound` code 1005, a
  /// member already in the team a `DomainError` code 6005.
  Future<void> addMember(int teamId, String username, {bool admin = false});

  /// Team admins only; never the user's own membership, which is [leave]
  /// (an `ArgumentError`). An external team's members cannot be removed
  /// (`DomainError` code 6010).
  Future<void> removeMember(
    int teamId,
    String username, {
    AccessLossCleanup accessLoss = const AccessLossCleanup(),
  });

  /// Makes a member admin ([admin]) or a plain member, and returns whether
  /// they are admin now. The team is read again first, because the server
  /// only toggles: a member another admin changed meanwhile is left as they
  /// are. Never the user's own (an `ArgumentError`): the server would let
  /// the only admin demote themselves. One who is not in the team is a
  /// [TeamMemberMissing].
  Future<bool> setAdmin(int teamId, String username, {required bool admin});

  /// Takes the user out of the team, read again first: refused with a
  /// [TeamLeaveRefused] unless `TeamGuards.leave` allows it, so that the
  /// only admin never leaves others behind with a team nobody can change.
  /// The user loses what the team gave them, so a quiet sync follows.
  Future<void> leave(
    int teamId, {
    AccessLossCleanup accessLoss = const AccessLossCleanup(),
  });
}

/// A leave the team, read again just before, no longer allows: [rule] says
/// why, as `TeamGuards.leave` found it, and [member] whether the user is
/// still in the team, which `TeamLeaveRule.unavailable` leaves open.
final class TeamLeaveRefused implements Exception {
  const new(this.rule, {required this.member});

  final TeamLeaveRule rule;
  final bool member;

  @override
  String toString() => 'TeamLeaveRefused(${rule.name}, member: $member)';
}
