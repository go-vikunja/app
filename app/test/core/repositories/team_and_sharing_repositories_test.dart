import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vikunja_api/vikunja_api.dart';
import 'package:vikunja_domain/vikunja_domain.dart';
import 'package:vikunja_logic/vikunja_logic.dart';
import 'package:vikunja_mobile/core/attachments/attachment_downloads.dart';
import 'package:vikunja_mobile/core/auth/auth_providers.dart';
import 'package:vikunja_mobile/core/auth/session_manager.dart';
import 'package:vikunja_mobile/core/db/app_database.dart';
import 'package:vikunja_mobile/core/notifications/local_notification_gateway_provider.dart';
import 'package:vikunja_mobile/core/repositories/online/online_project_sharing_repository.dart';
import 'package:vikunja_mobile/core/repositories/online/online_team_repository.dart';
import 'package:vikunja_mobile/core/repositories/repository_providers.dart';
import 'package:vikunja_mobile/core/repositories/team_repository.dart';
import 'package:vikunja_mobile/core/repositories/team_repository_providers.dart';
import 'package:vikunja_mobile/core/widgets/widget_providers.dart';
import 'package:vikunja_mobile/features/session/application/sign_out_providers.dart';

import '../../helpers/auth_fakes.dart';
import '../../helpers/notification_fakes.dart';
import '../../helpers/recording_sync_engine.dart';
import '../../helpers/server_connections.dart';
import '../../helpers/sync_fakes.dart';
import '../../helpers/widget_fakes.dart';

const _me = User(id: 1, username: 'Me');
const _ben = User(id: 2, username: 'ben');
const _cleo = User(id: 3, username: 'cleo');

Team _team({List<TeamMember> members = const [], bool external = false}) =>
    Team(id: 5, name: 'Crew', isExternal: external, members: members);

/// Answers [read] with [team] and records every call; [failure] fails the
/// next one.
final class _TeamsPort implements TeamsPort {
  Team team = _team();
  final List<String> calls = [];
  Exception? failure;

  Future<void> _call(String call) async {
    calls.add(call);
    if (failure case final failure?) {
      this.failure = null;
      throw failure;
    }
  }

  @override
  Future<List<Team>> list({String? query, bool includePublic = false}) async {
    await _call('list $query $includePublic');
    return [team];
  }

  @override
  Future<Team> read(int id) async {
    await _call('read $id');
    return team;
  }

  @override
  Future<Team> create(NewTeam team) async {
    await _call('create');
    return this.team;
  }

  @override
  Future<Team> update(int id, TeamChanges changes) async {
    await _call('update $id $changes');
    return team;
  }

  @override
  Future<void> delete(
    int id, {
    AccessLossCleanup accessLoss = const AccessLossCleanup(),
  }) => _call('delete $id${_choice(accessLoss)}');

  @override
  Future<void> addMember(int teamId, String username, {bool admin = false}) =>
      _call('addMember $teamId $username $admin');

  @override
  Future<void> removeMember(
    int teamId,
    String username, {
    AccessLossCleanup accessLoss = const AccessLossCleanup(),
  }) => _call('removeMember $teamId $username${_choice(accessLoss)}');

  @override
  Future<bool> toggleAdmin(int teamId, String username) async {
    await _call('toggleAdmin $teamId $username');
    return true;
  }
}

Team _made(
  int id, {
  String name = 'Crew',
  bool isPublic = false,
  User by = _me,
}) => Team(
  id: id,
  name: name,
  isPublic: isPublic,
  createdBy: by,
  members: [TeamMember(user: by, admin: true)],
);

/// The teams the server holds in [teams], found by a part of their name in
/// any case. A create stores a team of [_me] and answers it, or, with
/// [createFailure] set, throws that failure, having stored the team only
/// while [lands]; [onCreate] runs once the team is stored. Lists fail with
/// [listFailure] while it is set.
final class _ServerTeams implements TeamsPort {
  new(List<Team> teams) : teams = [...teams];

  List<Team> teams;
  final List<String> calls = [];
  int nextId = 100;
  VikunjaFailure? createFailure;
  bool lands = true;
  void Function()? onCreate;
  VikunjaFailure? listFailure;

  @override
  Future<List<Team>> list({String? query, bool includePublic = false}) async {
    calls.add('list $query');
    if (listFailure case final failure?) throw failure;
    final needle = query!.trim().toLowerCase();
    return [
      for (final team in teams)
        if (team.name.toLowerCase().contains(needle)) team,
    ];
  }

  @override
  Future<Team> create(NewTeam team) async {
    calls.add('create');
    final failure = createFailure;
    Team? made;
    if (failure == null || lands) {
      made = _made(nextId++, name: team.name, isPublic: team.isPublic ?? false);
      teams = [...teams, made];
      onCreate?.call();
    }
    if (failure != null) throw failure;
    return made!;
  }

  @override
  Future<Team> read(int id) => throw UnimplementedError();

  @override
  Future<Team> update(int id, TeamChanges changes) =>
      throw UnimplementedError();

  @override
  Future<void> delete(
    int id, {
    AccessLossCleanup accessLoss = const AccessLossCleanup(),
  }) => throw UnimplementedError();

  @override
  Future<void> addMember(int teamId, String username, {bool admin = false}) =>
      throw UnimplementedError();

  @override
  Future<void> removeMember(
    int teamId,
    String username, {
    AccessLossCleanup accessLoss = const AccessLossCleanup(),
  }) => throw UnimplementedError();

  @override
  Future<bool> toggleAdmin(int teamId, String username) =>
      throw UnimplementedError();
}

final class _SharingPort implements ProjectSharingPort {
  final List<String> calls = [];
  Exception? failure;

  Future<void> _call(String call) async {
    calls.add(call);
    if (failure case final failure?) throw failure;
  }

  @override
  Future<List<ProjectUserShare>> listUsers(int projectId) async {
    await _call('listUsers $projectId');
    return const [ProjectUserShare(user: _ben, permission: Permission.write)];
  }

  @override
  Future<void> addUser(int projectId, String username, Permission permission) =>
      _call('addUser $projectId $username ${permission.name}');

  @override
  Future<void> setUserPermission(
    int projectId,
    String username,
    Permission permission,
  ) => _call('setUserPermission $projectId $username ${permission.name}');

  @override
  Future<void> removeUser(
    int projectId,
    String username, {
    AccessLossCleanup accessLoss = const AccessLossCleanup(),
  }) => _call('removeUser $projectId $username${_choice(accessLoss)}');

  @override
  Future<List<ProjectTeamShare>> listTeams(int projectId) async {
    await _call('listTeams $projectId');
    return const [ProjectTeamShare(teamId: 9, permission: Permission.read)];
  }

  @override
  Future<void> addTeam(int projectId, int teamId, Permission permission) =>
      _call('addTeam $projectId $teamId ${permission.name}');

  @override
  Future<void> setTeamPermission(
    int projectId,
    int teamId,
    Permission permission,
  ) => _call('setTeamPermission $projectId $teamId ${permission.name}');

  @override
  Future<void> removeTeam(
    int projectId,
    int teamId, {
    AccessLossCleanup accessLoss = const AccessLossCleanup(),
  }) => _call('removeTeam $projectId $teamId${_choice(accessLoss)}');

  @override
  Future<List<LinkShare>> listLinkShares(int projectId) async {
    await _call('listLinkShares $projectId');
    return const [];
  }

  @override
  Future<LinkShare> createLinkShare(int projectId, NewLinkShare share) async {
    await _call('createLinkShare $projectId $share');
    return LinkShare(id: 4, hash: 'x' * 40, permission: share.permission);
  }

  @override
  Future<void> deleteLinkShare(int projectId, int shareId) =>
      _call('deleteLinkShare $projectId $shareId');
}

const _keepAndRevoke = AccessLossCleanup(
  deleteWebhooks: false,
  revokeLinkShares: true,
);

String _choice(AccessLossCleanup accessLoss) =>
    accessLoss == const AccessLossCleanup() ? '' : ' $accessLoss';

void main() {
  group('OnlineTeamRepository', () {
    late _TeamsPort port;
    late RecordingSyncEngine sync;
    late OnlineTeamRepository repository;
    var signedIn = true;

    setUp(() {
      port = _TeamsPort();
      sync = RecordingSyncEngine();
      signedIn = true;
      repository = OnlineTeamRepository(
        port: port,
        sync: sync,
        currentUser: () =>
            signedIn ? (id: _me.id, username: _me.username) : null,
      );
    });

    test('reads go to the server', () async {
      expect(await repository.list(query: 'cr', includePublic: true), [
        port.team,
      ]);
      expect(await repository.read(5), port.team);
      expect(port.calls, ['list cr true', 'read 5']);
      expect(sync.refreshAfterWriteCalls, 0);
    });

    test('a blank or too long name is refused before any request', () async {
      for (final name in ['', '  ', 'x' * 251]) {
        await expectLater(
          repository.create(NewTeam(name: name)),
          throwsArgumentError,
        );
        await expectLater(
          repository.update(5, TeamChanges(name: name)),
          throwsArgumentError,
        );
      }
      await repository.create(NewTeam(name: 'ü' * 250));
      await repository.update(5, const TeamChanges(isPublic: true));

      expect(port.calls, [
        'list ${'ü' * 250} false',
        'create',
        'update 5 TeamChanges(isPublic: true)',
      ]);
    });

    test('member changes go to the server, never on the own row', () async {
      port.team = _team(
        members: const [
          TeamMember(user: _me, admin: true),
          TeamMember(user: _ben),
        ],
      );
      await repository.addMember(5, 'ben', admin: true);
      expect(await repository.setAdmin(5, 'Ben', admin: true), isTrue);
      await repository.removeMember(5, 'ben');
      await expectLater(repository.removeMember(5, 'me'), throwsArgumentError);
      await expectLater(
        repository.setAdmin(5, 'ME', admin: false),
        throwsArgumentError,
      );

      expect(port.calls, [
        'addMember 5 ben true',
        'read 5',
        'toggleAdmin 5 Ben',
        'removeMember 5 ben',
      ]);
      expect(sync.refreshAfterWriteCalls, 0);
    });

    test('a role change reads the team first and leaves a member another '
        'admin changed meanwhile as they are', () async {
      port.team = _team(
        members: const [
          TeamMember(user: _me, admin: true),
          TeamMember(user: _ben, admin: true),
          TeamMember(user: _cleo),
        ],
      );

      expect(await repository.setAdmin(5, 'ben', admin: true), isTrue);
      expect(await repository.setAdmin(5, 'cleo', admin: false), isFalse);
      await expectLater(
        repository.setAdmin(5, 'dora', admin: true),
        throwsA(isA<TeamMemberMissing>()),
      );

      expect(port.calls, ['read 5', 'read 5', 'read 5']);
    });

    test('a delete syncs quietly after it', () async {
      await repository.delete(5);

      expect(port.calls, ['delete 5']);
      expect(sync.refreshAfterWriteCalls, 1);
    });

    test('the choice about webhooks and share links goes along with a '
        'delete, a removal and a leave', () async {
      port.team = _team(
        members: const [
          TeamMember(user: _me, admin: true),
          TeamMember(user: _ben, admin: true),
        ],
      );

      await repository.removeMember(5, 'ben', accessLoss: _keepAndRevoke);
      await repository.leave(5, accessLoss: _keepAndRevoke);
      await repository.delete(5, accessLoss: _keepAndRevoke);

      expect(port.calls, [
        'removeMember 5 ben $_keepAndRevoke',
        'read 5',
        'removeMember 5 Me $_keepAndRevoke',
        'delete 5 $_keepAndRevoke',
      ]);
    });

    test('a failed delete does not sync', () async {
      port.failure = const Forbidden();

      await expectLater(repository.delete(5), throwsA(isA<Forbidden>()));

      expect(sync.refreshAfterWriteCalls, 0);
    });

    test('leaving reads the team, removes the user and syncs '
        'quietly', () async {
      port.team = _team(
        members: const [
          TeamMember(user: _me, admin: true),
          TeamMember(user: _ben, admin: true),
        ],
      );

      await repository.leave(5);

      expect(port.calls, ['read 5', 'removeMember 5 Me']);
      expect(sync.refreshAfterWriteCalls, 1);
    });

    test('a quiet sync that fails stays quiet', () async {
      port.team = _team(
        members: const [
          TeamMember(user: _me),
          TeamMember(user: _ben, admin: true),
        ],
      );
      sync.error = const NetworkFailure(NetworkProblem.unreachable);

      await repository.leave(5);
      await pumpEventQueue();

      expect(sync.refreshAfterWriteCalls, 1);
    });

    for (final (name, members, external, rule, member) in [
      (
        'the only admin with others in the team',
        const [TeamMember(user: _me, admin: true), TeamMember(user: _ben)],
        false,
        TeamLeaveRule.makeSomeoneAdminFirst,
        true,
      ),
      (
        'the last member',
        const [TeamMember(user: _me, admin: true)],
        false,
        TeamLeaveRule.deleteInstead,
        true,
      ),
      (
        'the last member, not an admin,',
        const [TeamMember(user: _me)],
        false,
        TeamLeaveRule.unavailable,
        true,
      ),
      (
        'a member of an external team',
        const [TeamMember(user: _me), TeamMember(user: _cleo, admin: true)],
        true,
        TeamLeaveRule.unavailable,
        true,
      ),
      (
        'not a member',
        const [TeamMember(user: _ben, admin: true)],
        false,
        TeamLeaveRule.unavailable,
        false,
      ),
    ]) {
      test('$name cannot leave', () async {
        port.team = _team(members: members, external: external);

        await expectLater(
          repository.leave(5),
          throwsA(
            isA<TeamLeaveRefused>()
                .having((e) => e.rule, 'rule', rule)
                .having((e) => e.member, 'member', member),
          ),
        );

        expect(port.calls, ['read 5']);
        expect(sync.refreshAfterWriteCalls, 0);
      });
    }

    test('signed out, leaving is a session failure', () async {
      signedIn = false;

      await expectLater(repository.leave(5), throwsA(isA<SessionEnded>()));
      expect(port.calls, isEmpty);
    });
  });

  group('a team create whose answer may have been lost', () {
    const crew = NewTeam(name: 'Crew');
    const lost = NetworkFailure(NetworkProblem.timeout);
    late _ServerTeams server;
    late UnconfirmedTeamCreates unconfirmed;

    OnlineTeamRepository repositoryOver() => OnlineTeamRepository(
      port: server,
      sync: RecordingSyncEngine(),
      currentUser: () => (id: _me.id, username: _me.username),
      unconfirmed: unconfirmed,
    );

    setUp(() {
      unconfirmed = UnconfirmedTeamCreates();
      // The user's earlier team of that name, another's, and a longer name.
      server = _ServerTeams([
        _made(1),
        _made(2, by: _ben),
        _made(3, name: 'Crew 2'),
      ]);
    });

    test(
      'takes the one team of that name the user made since the list '
      'before it, never an earlier one or one made by someone else',
      () async {
        server
          ..createFailure = lost
          ..onCreate = () =>
              server.teams = [...server.teams, _made(50, by: _ben)];

        final team = await repositoryOver().create(crew);

        expect(team.id, 100);
        expect(server.calls, ['list Crew', 'create', 'list Crew']);
      },
    );

    for (final (name, failure) in const <(String, VikunjaFailure)>[
      ('a timeout', lost),
      ('a broken connection', NetworkFailure(NetworkProblem.unreachable)),
      ('a 500', ServerFailure(500)),
      ("a proxy's 502", ServerFailure(502)),
      ('an unreadable answer', UnexpectedResponse(200)),
      ('an answer without a status', UnexpectedResponse(null)),
    ]) {
      test('with nothing found after $name the failure shows', () async {
        server
          ..createFailure = failure
          ..lands = false;

        await expectLater(
          repositoryOver().create(crew),
          throwsA(same(failure)),
        );

        expect(server.calls, ['list Crew', 'create', 'list Crew']);
        expect(server.teams.map((team) => team.id), [1, 2, 3]);
      });
    }

    for (final (name, failure) in const <(String, VikunjaFailure)>[
      (
        'a connect timeout',
        NetworkFailure(NetworkProblem.timeout, cause: ConnectTimedOut()),
      ),
      (
        'a closed client',
        NetworkFailure(NetworkProblem.unreachable, cause: ClientClosed()),
      ),
      (
        'no token',
        NetworkFailure(NetworkProblem.timeout, cause: RefreshDeferred.race),
      ),
      ("a captive portal's page", NotJsonResponse(200)),
      ('a 400 without a code', UnexpectedResponse(400)),
      ('a refused name', ValidationFailed()),
      ('a refusal', Forbidden()),
      ('a rate limit', RateLimited()),
    ]) {
      test('$name, which the server did not act on, looks for nothing and '
          'is not remembered', () async {
        server
          ..createFailure = failure
          ..lands = false;

        await expectLater(
          repositoryOver().create(crew),
          throwsA(same(failure)),
        );
        await expectLater(
          repositoryOver().create(crew),
          throwsA(same(failure)),
        );

        expect(server.calls, ['list Crew', 'create', 'list Crew', 'create']);
      });
    }

    test('a list before it that fails sends nothing', () async {
      const offline = NetworkFailure(NetworkProblem.unreachable);
      server.listFailure = offline;

      await expectLater(repositoryOver().create(crew), throwsA(same(offline)));

      expect(server.calls, ['list Crew']);
    });

    test('several found, or a lookup that fails, show the failure', () async {
      server
        ..createFailure = lost
        ..onCreate = () => server.teams = [...server.teams, _made(50)];
      await expectLater(repositoryOver().create(crew), throwsA(same(lost)));

      server
        ..teams = server.teams.where((team) => team.id != 50).toList()
        ..onCreate = () => server.listFailure = const NetworkFailure(
          NetworkProblem.unreachable,
        );
      await expectLater(
        repositoryOver().create(const NewTeam(name: 'Crew', isPublic: true)),
        throwsA(same(lost)),
      );

      expect(server.calls, [
        'list Crew',
        'create',
        'list Crew',
        'list Crew',
        'create',
        'list Crew',
      ]);
    });

    test('a later create of the same team, also by a rebuilt repository, '
        'takes the team the lost one made after all without sending it '
        'again', () async {
      server
        ..createFailure = lost
        ..lands = false;
      await expectLater(repositoryOver().create(crew), throwsA(same(lost)));
      // The server stored it only after the lookup.
      server
        ..teams = [...server.teams, _made(60)]
        ..createFailure = null
        ..calls.clear();

      final public = await repositoryOver().create(
        const NewTeam(name: 'Crew', isPublic: true),
      );
      final taken = await repositoryOver().create(crew);
      final another = await repositoryOver().create(crew);

      expect(public.id, 100, reason: 'another team asked for');
      expect(taken.id, 60);
      expect(another.id, 101, reason: 'taken, it is no longer looked for');
      expect(server.calls, [
        'list Crew',
        'create',
        'list Crew',
        'list Crew',
        'create',
      ]);
    });

    test(
      'a later create with the public flag changed is another team: it '
      'sends, so a lost create that reached the server is made twice',
      () async {
        server
          ..createFailure = lost
          ..onCreate = () => server.listFailure = const NetworkFailure(
            NetworkProblem.unreachable,
          );
        final repository = repositoryOver();
        await expectLater(repository.create(crew), throwsA(same(lost)));
        server
          ..createFailure = null
          ..listFailure = null
          ..calls.clear();

        final public = await repository.create(
          const NewTeam(name: 'Crew', isPublic: true),
        );

        expect(public.id, 101);
        expect(server.calls, ['list Crew', 'create']);
        expect(
          [
            for (final team in server.teams)
              if (team.name == 'Crew' && team.createdBy == _me) team.id,
          ],
          [1, 100, 101],
        );
      },
    );

    test('a later create that finds nothing sends again and takes what it '
        'made after a lost answer of its own', () async {
      server
        ..createFailure = lost
        ..lands = false;
      final repository = repositoryOver();
      await expectLater(repository.create(crew), throwsA(same(lost)));
      server
        ..lands = true
        ..calls.clear();

      final taken = await repository.create(crew);

      expect(taken.id, 100);
      expect(server.calls, ['list Crew', 'create', 'list Crew']);
    });

    test('a later create that cannot look sends nothing and looks again on '
        'the next; several found, it sends nothing and shows the first '
        'failure', () async {
      server
        ..createFailure = lost
        ..lands = false;
      final repository = repositoryOver();
      await expectLater(repository.create(crew), throwsA(same(lost)));
      server
        ..createFailure = null
        ..listFailure = const NetworkFailure(NetworkProblem.unreachable)
        ..calls.clear();

      await expectLater(
        repository.create(crew),
        throwsA(
          isA<NetworkFailure>().having(
            (f) => f.problem,
            'problem',
            NetworkProblem.unreachable,
          ),
        ),
      );
      server
        ..listFailure = null
        ..teams = [...server.teams, _made(60), _made(61)];
      await expectLater(repository.create(crew), throwsA(same(lost)));
      server.teams = server.teams.where((team) => team.id != 61).toList();
      final taken = await repository.create(crew);

      expect(taken.id, 60);
      expect(server.calls, ['list Crew', 'list Crew', 'list Crew']);
    });

    test("the account's repository keeps them over a rebuild", () async {
      final auth = AuthFakes();
      final container = ProviderContainer(
        overrides: [
          ...auth.overrides,
          teamsPortProvider.overrideWith((ref, _) => server),
          syncEngineProvider.overrideWith((ref, _) => RecordingSyncEngine()),
        ],
      );
      addTearDown(container.dispose);
      final account = await auth.seedAccount(
        fullServer270(),
        tokens: issueTokens(
          issuedAt: DateTime.utc(2026, 10, 10),
          userId: _me.id,
          username: _me.username,
        ),
      );
      await container.read(accountsProvider.future);
      final provider = teamRepositoryForProvider(account.id);
      final first = container.read(provider);
      server
        ..createFailure = lost
        ..lands = false;
      await expectLater(first.create(crew), throwsA(same(lost)));
      server
        ..teams = [...server.teams, _made(60)]
        ..createFailure = null
        ..calls.clear();

      container.invalidate(provider);
      final rebuilt = container.read(provider);

      expect(rebuilt, isNot(same(first)));
      expect((await rebuilt.create(crew)).id, 60);
      expect(server.calls, ['list Crew']);
    });

    test('a sign-out forgets them: a later create of the same team sends '
        'again', () async {
      final auth = AuthFakes();
      final files = FakeAccountDatabaseFiles();
      final cache = Directory.systemTemp.createTempSync('team_creates');
      addTearDown(() => cache.deleteSync(recursive: true));
      final container = ProviderContainer(
        overrides: [
          ...auth.overrides,
          teamsPortProvider.overrideWith((ref, _) => server),
          syncEngineProvider.overrideWith((ref, _) => RecordingSyncEngine()),
          accountDatabaseFilesProvider.overrideWithValue(files),
          openDatabasesProvider.overrideWithValue(
            OpenDatabases(
              files,
              open: (_, _) => AppDatabase(NativeDatabase.memory()),
            ),
          ),
          attachmentDownloadsProvider.overrideWithValue(
            AttachmentDownloads(() async => cache),
          ),
          notificationGatewayProvider.overrideWithValue(
            FakeNotificationGateway(),
          ),
          widgetHostProvider.overrideWithValue(FakeWidgetHost()),
        ],
      );
      addTearDown(container.dispose);
      final account = await auth.seedAccount(
        fullServer270(),
        tokens: issueTokens(
          issuedAt: DateTime.utc(2026, 10, 10),
          userId: _me.id,
          username: _me.username,
        ),
      );
      await container.read(accountsProvider.future);
      final provider = teamRepositoryForProvider(account.id);
      server
        ..createFailure = lost
        ..lands = false;
      await expectLater(
        container.read(provider).create(crew),
        throwsA(same(lost)),
      );
      server
        ..teams = [...server.teams, _made(60)]
        ..createFailure = null
        ..calls.clear();

      await container.read(accountDataWiperProvider)(account.id);
      final made = await container.read(provider).create(crew);

      expect(made.id, 100);
      expect(server.calls, ['list Crew', 'create']);
    });
  });

  group('OnlineProjectSharingRepository', () {
    late _SharingPort port;
    late RecordingSyncEngine sync;
    late OnlineProjectSharingRepository repository;

    setUp(() {
      port = _SharingPort();
      sync = RecordingSyncEngine();
      repository = OnlineProjectSharingRepository(
        port: port,
        sync: sync,
        currentUsername: () => 'Me',
      );
    });

    test('lists and adds go to the server without a sync', () async {
      expect(await repository.userShares(7), hasLength(1));
      expect(await repository.teamShares(7), hasLength(1));
      expect(await repository.linkShares(7), isEmpty);
      await repository.shareWithUser(7, 'ben', Permission.read);
      await repository.shareWithTeam(7, 9, Permission.write);
      final link = await repository.createLinkShare(
        7,
        const NewLinkShare(permission: Permission.read, password: 'secret'),
      );
      await repository.deleteLinkShare(7, link.id);

      expect(port.calls, [
        'listUsers 7',
        'listTeams 7',
        'listLinkShares 7',
        'addUser 7 ben read',
        'addTeam 7 9 write',
        'createLinkShare 7 NewLinkShare(read, password: true)',
        'deleteLinkShare 7 4',
      ]);
      expect(sync.refreshAfterWriteCalls, 0);
    });

    test("another user's share changes nothing here", () async {
      await repository.setUserPermission(7, 'ben', Permission.admin);
      await repository.removeUserShare(7, 'ben');

      expect(sync.refreshAfterWriteCalls, 0);
    });

    test('the choice about webhooks and share links goes along with a '
        'removal', () async {
      await repository.removeUserShare(7, 'ben', accessLoss: _keepAndRevoke);
      await repository.removeTeamShare(7, 9, accessLoss: _keepAndRevoke);

      expect(port.calls, [
        'removeUser 7 ben $_keepAndRevoke',
        'removeTeam 7 9 $_keepAndRevoke',
      ]);
    });

    test('a change to the own share syncs quietly after it', () async {
      await repository.setUserPermission(7, 'me', Permission.read);
      await repository.removeUserShare(7, 'Me');

      expect(sync.refreshAfterWriteCalls, 2);
    });

    test('a team share change or removal syncs quietly after it', () async {
      await repository.setTeamPermission(7, 9, Permission.read);
      await repository.removeTeamShare(7, 9);

      expect(port.calls, ['setTeamPermission 7 9 read', 'removeTeam 7 9']);
      expect(sync.refreshAfterWriteCalls, 2);
    });

    test('a failed change does not sync', () async {
      port.failure = const Forbidden(code: 7003);

      await expectLater(
        repository.removeUserShare(7, 'me'),
        throwsA(isA<Forbidden>()),
      );
      await expectLater(
        repository.removeTeamShare(7, 9),
        throwsA(isA<Forbidden>()),
      );

      expect(sync.refreshAfterWriteCalls, 0);
    });

    test('a link share gone already counts as deleted', () async {
      port.failure = const NotFound(code: 3006);

      await repository.deleteLinkShare(7, 4);
    });

    test('link sharing turned off on the server still fails', () async {
      port.failure = const NotFound();

      await expectLater(
        repository.deleteLinkShare(7, 4),
        throwsA(isA<NotFound>().having((f) => f.routeAbsent, 'absent', true)),
      );
    });
  });
}
