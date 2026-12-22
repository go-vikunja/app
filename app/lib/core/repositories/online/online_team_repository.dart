import 'dart:async';

import 'package:logging/logging.dart';
import 'package:vikunja_api/vikunja_api.dart';
import 'package:vikunja_domain/vikunja_domain.dart';
import 'package:vikunja_logic/vikunja_logic.dart';
import 'package:vikunja_mobile/core/outbox/failure_retry.dart';
import 'package:vikunja_mobile/core/repositories/repository_helpers.dart';
import 'package:vikunja_mobile/core/repositories/team_repository.dart';
import 'package:vikunja_mobile/core/sync/sync_engine.dart';

final _log = Logger('AccountData');

typedef CurrentTeamUser = ({int id, String username});

typedef _Unconfirmed = ({Set<int> known, VikunjaFailure failure});

/// An account's team creates that may have reached the server without an
/// answer and whose team was not found, by the team asked for, with the
/// ids of the teams of that name listed before the first attempt.
final class UnconfirmedTeamCreates {
  final _creates = <NewTeam, _Unconfirmed>{};
}

final class OnlineTeamRepository implements TeamRepository {
  new({
    required this._port,
    required this._sync,
    required this._currentUser,
    UnconfirmedTeamCreates? unconfirmed,
  }) : _unconfirmed = (unconfirmed ?? UnconfirmedTeamCreates())._creates;

  final TeamsPort _port;
  final SyncEngine _sync;

  /// Null once signed out.
  final CurrentTeamUser? Function() _currentUser;

  final Map<NewTeam, _Unconfirmed> _unconfirmed;

  @override
  Future<List<Team>> list({String? query, bool includePublic = false}) =>
      _port.list(query: query, includePublic: includePublic);

  @override
  Future<Team> read(int id) => _port.read(id);

  @override
  Future<Team> create(NewTeam team) async {
    if (teamNameProblem(team.name) != null) {
      throw ArgumentError.value(team, 'team', 'has no valid name');
    }
    final Set<int> known;
    if (_unconfirmed[team] case (known: final before, :final failure)?) {
      switch (await _madeSince(team, before)) {
        case [final made]:
          _unconfirmed.remove(team);
          _log.info('An earlier create had made team ${made.id}; taken');
          return made;
        case [_, _, ...]:
          // Another attempt could only add one more.
          throw failure;
      }
      known = before;
    } else {
      known = {
        for (final listed in await _port.list(query: team.name))
          if (listed.name == team.name) listed.id,
      };
    }
    try {
      final created = await _port.create(team);
      _unconfirmed.remove(team);
      return created;
    } on VikunjaFailure catch (failure) {
      if (!mayHaveReachedServer(failure)) rethrow;
      var found = const <Team>[];
      try {
        found = await _madeSince(team, known);
      } on VikunjaFailure catch (lookup) {
        _log.info('Could not look for the new team: ${lookup.runtimeType}');
      }
      if (found case [final made]) {
        _unconfirmed.remove(team);
        _log.info('The create had made team ${made.id}; taken');
        return made;
      }
      _unconfirmed[team] = (known: known, failure: failure);
      rethrow;
    }
  }

  Future<List<Team>> _madeSince(NewTeam team, Set<int> known) async {
    final me = _me();
    return [
      for (final listed in await _port.list(query: team.name))
        if (listed.name == team.name &&
            listed.isPublic == (team.isPublic ?? false) &&
            listed.createdBy?.id == me.id &&
            !known.contains(listed.id))
          listed,
    ];
  }

  @override
  Future<Team> update(int id, TeamChanges changes) async {
    if (changes.name case final name? when teamNameProblem(name) != null) {
      throw ArgumentError.value(changes, 'changes', 'has no valid name');
    }
    return await _port.update(id, changes);
  }

  @override
  Future<void> delete(
    int id, {
    AccessLossCleanup accessLoss = const AccessLossCleanup(),
  }) async {
    await _port.delete(id, accessLoss: accessLoss);
    _settle('Deleted team $id');
  }

  @override
  Future<void> addMember(int teamId, String username, {bool admin = false}) =>
      _port.addMember(teamId, username, admin: admin);

  @override
  Future<void> removeMember(
    int teamId,
    String username, {
    AccessLossCleanup accessLoss = const AccessLossCleanup(),
  }) async {
    _refuseOwn(username);
    await _port.removeMember(teamId, username, accessLoss: accessLoss);
  }

  @override
  Future<bool> setAdmin(
    int teamId,
    String username, {
    required bool admin,
  }) async {
    _refuseOwn(username);
    final wanted = username.toLowerCase();
    final member = (await _port.read(teamId)).members
        .where((member) => member.user.username.toLowerCase() == wanted)
        .firstOrNull;
    if (member == null) throw const TeamMemberMissing();
    if (member.admin == admin) return admin;
    return await _port.toggleAdmin(teamId, username);
  }

  @override
  Future<void> leave(
    int teamId, {
    AccessLossCleanup accessLoss = const AccessLossCleanup(),
  }) async {
    final me = _me();
    final team = await _port.read(teamId);
    final guards = TeamGuards.of(team, currentUserId: me.id);
    final rule = guards.leave;
    if (rule != TeamLeaveRule.allowed) {
      throw TeamLeaveRefused(rule, member: guards.isMember);
    }
    await _port.removeMember(teamId, me.username, accessLoss: accessLoss);
    _settle('Left team $teamId');
  }

  CurrentTeamUser _me() =>
      _currentUser() ??
      (throw const SessionEnded(SessionEndReason.invalidRefreshToken));

  void _refuseOwn(String username) {
    if (username.toLowerCase() == _me().username.toLowerCase()) {
      throw ArgumentError('is the current user', 'username');
    }
  }

  /// The projects the team gave access to go with the next run.
  void _settle(String done) {
    _log.fine(done);
    unawaited(refreshQuietly(_sync.refreshAfterWrite, _log, 'a team change'));
  }
}
