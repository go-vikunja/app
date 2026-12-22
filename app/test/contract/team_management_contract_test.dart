@Tags(['contract'])
@Timeout(Duration(minutes: 10))
library;

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vikunja_api/vikunja_api.dart';
import 'package:vikunja_domain/vikunja_domain.dart';
import 'package:vikunja_logic/vikunja_logic.dart';
import 'package:vikunja_mobile/core/repositories/local/local_user_repository.dart';
import 'package:vikunja_mobile/core/repositories/online/online_team_repository.dart';
import 'package:vikunja_mobile/core/repositories/team_repository.dart';

import '../helpers/recording_sync_engine.dart';
import '../helpers/test_database.dart';
import 'helpers.dart';

Future<void> _pace() => Future<void>.delayed(const Duration(milliseconds: 500));

/// Sends through [_real]. With [loseNextAnswer] the next create reaches the
/// server, [meanwhile] runs, and its answer is lost; with [dropNext] the
/// next create's answer is lost before the server stored anything.
final class _LosingTeams implements TeamsPort {
  new(this._real);

  final TeamsPort _real;
  bool loseNextAnswer = false;
  bool dropNext = false;
  Future<void> Function()? meanwhile;
  int creates = 0;

  @override
  Future<Team> create(NewTeam team) async {
    creates++;
    if (dropNext) {
      dropNext = false;
      throw const NetworkFailure(NetworkProblem.timeout);
    }
    final created = await _real.create(team);
    if (!loseNextAnswer) return created;
    loseNextAnswer = false;
    await meanwhile?.call();
    throw const NetworkFailure(NetworkProblem.timeout);
  }

  @override
  Future<List<Team>> list({String? query, bool includePublic = false}) =>
      _real.list(query: query, includePublic: includePublic);

  @override
  Future<Team> read(int id) => _real.read(id);

  @override
  Future<Team> update(int id, TeamChanges changes) => _real.update(id, changes);

  @override
  Future<void> delete(
    int id, {
    AccessLossCleanup accessLoss = const AccessLossCleanup(),
  }) => _real.delete(id, accessLoss: accessLoss);

  @override
  Future<void> addMember(int teamId, String username, {bool admin = false}) =>
      _real.addMember(teamId, username, admin: admin);

  @override
  Future<void> removeMember(
    int teamId,
    String username, {
    AccessLossCleanup accessLoss = const AccessLossCleanup(),
  }) => _real.removeMember(teamId, username, accessLoss: accessLoss);

  @override
  Future<bool> toggleAdmin(int teamId, String username) =>
      _real.toggleAdmin(teamId, username);
}

// Two users: the team's creator and a colleague found by the user search.
void main() {
  group(
    'team management against the local Docker server',
    skip: contractSkip,
    () {
      late Dio dio;
      late ServerConnection connection;
      late TestUser alice;
      late TestUser ben;

      setUpAll(() async {
        dio = contractDio();
        connection = await DioServerConnector(dio)
            .connect('http://localhost:$contractServerPort');
        alice = await registerAndLogin(dio, connection);
        ben = await registerAndLogin(dio, connection);
      });

      tearDownAll(() => dio.close(force: true));

      for (final apiVersion in contractApiVersions) {
        test('a team made, changed, staffed, left and deleted over '
            '${apiVersion.pathSegment}', () async {
          final name = apiVersion.pathSegment;
          final only = onlyApiVersion(connection, apiVersion);
          Dio authenticatedAs(TestUser user) => createAuthenticatedDio(
            base: dio,
            connection: only,
            tokens: StaticJwt(user.jwt),
          );
          final aliceSync = RecordingSyncEngine();
          final aliceDio = authenticatedAs(alice);
          final alicePort = createTeamsPort(dio: aliceDio, connection: only);
          final teams = OnlineTeamRepository(
            port: alicePort,
            sync: aliceSync,
            currentUser: () => (id: alice.id, username: alice.username),
          );
          final benSync = RecordingSyncEngine();
          final benTeams = OnlineTeamRepository(
            port: createTeamsPort(dio: authenticatedAs(ben), connection: only),
            sync: benSync,
            currentUser: () => (id: ben.id, username: ben.username),
          );
          final db = testDatabase();
          addTearDown(db.close);
          final users = LocalUserRepository(
            db,
            createReadClient(dio: aliceDio, connection: only),
          );

          final created = await teams.create(NewTeam(name: 'Crew $name'));
          await _pace();
          expect(created.name, 'Crew $name');
          expect(created.members.single.user.id, alice.id);
          expect(created.members.single.admin, isTrue);
          final id = created.id;
          expect((await teams.read(id)).maxPermission, Permission.admin);
          expect((await teams.list()).map((team) => team.id), contains(id));

          final renamed = await teams.update(
            id,
            TeamChanges(
              name: 'Crew $name renamed',
              description: '<p>We build things</p>',
              isPublic: true,
            ),
          );
          await _pace();
          expect(renamed.name, 'Crew $name renamed');
          expect(renamed.description, '<p>We build things</p>');
          expect(renamed.isPublic, isTrue);
          final described = await teams.update(
            id,
            const TeamChanges(name: 'Crew again'),
          );
          await _pace();
          expect(described.isPublic, isTrue, reason: 'v1 must send it back');
          expect(described.description, '<p>We build things</p>');
          final cleared = await teams.update(
            id,
            const TeamChanges(description: ''),
          );
          await _pace();
          expect(
            cleared.description,
            '<p></p>',
            reason: 'the server keeps the old text for an empty one',
          );

          final found = await users.search(ben.username.toUpperCase());
          expect(found.map((user) => user.username), [ben.username]);
          expect(
            await users.search(ben.username.substring(0, 6)),
            isEmpty,
            reason: 'a part of a username finds nobody',
          );

          await teams.addMember(id, found.single.username);
          await _pace();
          var team = await teams.read(id);
          // In no fixed order: 2.3.0 lists them either way round.
          expect(
            team.members.map((member) => (member.user.id, member.admin)),
            unorderedEquals([(alice.id, true), (ben.id, false)]),
          );
          await expectLater(
            teams.addMember(id, ben.username),
            throwsA(isA<DomainError>().having((f) => f.code, 'code', 6005)),
          );
          await expectLater(
            teams.addMember(id, 'nobody-${alice.username}'),
            throwsA(isA<NotFound>().having((f) => f.code, 'code', 1005)),
          );
          await expectLater(
            benTeams.update(id, const TeamChanges(name: 'Mine')),
            throwsA(isA<Forbidden>()),
          );
          expect(
            TeamGuards.of(team, currentUserId: alice.id).leave,
            TeamLeaveRule.makeSomeoneAdminFirst,
          );
          await expectLater(
            teams.leave(id),
            throwsA(
              isA<TeamLeaveRefused>().having(
                (e) => e.rule,
                'rule',
                TeamLeaveRule.makeSomeoneAdminFirst,
              ),
            ),
          );

          expect(await teams.setAdmin(id, ben.username, admin: true), isTrue);
          await _pace();
          expect((await teams.read(id)).members.map((member) => member.admin), [
            true,
            true,
          ]);
          // Asked again, as from a page that had not seen the change.
          expect(await teams.setAdmin(id, ben.username, admin: true), isTrue);
          await _pace();
          expect((await teams.read(id)).members.map((member) => member.admin), [
            true,
            true,
          ]);
          expect(await teams.setAdmin(id, ben.username, admin: false), isFalse);
          await _pace();
          await teams.removeMember(id, ben.username);
          await _pace();
          team = await teams.read(id);
          expect(team.members.map((member) => member.user.id), [alice.id]);
          await expectLater(
            teams.setAdmin(id, ben.username, admin: true),
            throwsA(isA<TeamMemberMissing>()),
          );
          await expectLater(
            teams.leave(id),
            throwsA(
              isA<TeamLeaveRefused>().having(
                (e) => e.rule,
                'rule',
                TeamLeaveRule.deleteInstead,
              ),
            ),
          );
          await expectLater(
            alicePort.removeMember(id, alice.username),
            throwsA(isA<DomainError>().having((f) => f.code, 'code', 6006)),
          );
          await _pace();

          await teams.addMember(id, ben.username, admin: true);
          await _pace();
          await teams.leave(id);
          await _pace();
          expect(aliceSync.refreshAfterWriteCalls, 1);
          await expectLater(teams.read(id), throwsA(isA<Forbidden>()));
          final benSees = await benTeams.read(id);
          expect(benSees.members.map((member) => member.user.id), [ben.id]);
          expect(benSees.maxPermission, Permission.admin);

          await benTeams.delete(id);
          await _pace();
          expect(benSync.refreshAfterWriteCalls, 1);
          await expectLater(benTeams.read(id), throwsA(isA<Forbidden>()));
        });

        test('a create whose answer was lost over ${apiVersion.pathSegment} '
            'takes the team it made, never an earlier one of that name or '
            'one someone else made meanwhile; one the server stored late is '
            'taken by the next create of it', () async {
          final name = 'Lost ${apiVersion.pathSegment}';
          final only = onlyApiVersion(connection, apiVersion);
          TeamsPort portOf(TestUser user) => createTeamsPort(
            dio: createAuthenticatedDio(
              base: dio,
              connection: only,
              tokens: StaticJwt(user.jwt),
            ),
            connection: only,
          );
          final alicePort = portOf(alice);
          final benPort = portOf(ben);
          final losing = _LosingTeams(alicePort);
          final teams = OnlineTeamRepository(
            port: losing,
            sync: RecordingSyncEngine(),
            currentUser: () => (id: alice.id, username: alice.username),
          );
          Future<List<int>> named(String name) async => [
            for (final team in await alicePort.list(query: name))
              if (team.name == name) team.id,
          ];
          final earlier = await alicePort.create(NewTeam(name: name));
          await _pace();
          late Team others;
          losing
            ..loseNextAnswer = true
            ..meanwhile = () async {
              others = await benPort.create(NewTeam(name: name));
              await _pace();
              await benPort.addMember(others.id, alice.username);
              await _pace();
            };

          final taken = await teams.create(NewTeam(name: name));
          await _pace();

          expect(losing.creates, 1);
          expect(taken.id, isNot(anyOf(earlier.id, others.id)));
          expect(taken.createdBy?.id, alice.id);
          expect(
            await named(name),
            unorderedEquals([earlier.id, others.id, taken.id]),
          );

          final storedLate = '$name, stored late';
          losing.dropNext = true;
          await expectLater(
            teams.create(NewTeam(name: storedLate)),
            throwsA(isA<NetworkFailure>()),
          );
          expect(await named(storedLate), isEmpty);
          final stored = await alicePort.create(NewTeam(name: storedLate));
          await _pace();

          final again = await teams.create(NewTeam(name: storedLate));

          expect(again.id, stored.id);
          expect(losing.creates, 2, reason: 'not sent again');
          expect(await named(storedLate), [stored.id]);
        });
      }
    },
  );
}
