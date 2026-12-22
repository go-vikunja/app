import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vikunja_domain/vikunja_domain.dart';
import 'package:vikunja_mobile/core/auth/account_registry.dart';
import 'package:vikunja_mobile/core/auth/auth_providers.dart';
import 'package:vikunja_mobile/core/db/app_database.dart';
import 'package:vikunja_mobile/core/repositories/repository_providers.dart';
import 'package:vikunja_mobile/core/sync/sync_checkpoint.dart';

import '../../helpers/auth_fakes.dart';
import '../../helpers/fake_sync_client.dart';
import '../../helpers/fake_write_client.dart';
import '../../helpers/recording_sync_engine.dart';
import '../../helpers/sample_data.dart';
import '../../helpers/server_connections.dart';
import '../../helpers/test_database.dart';
import '../../helpers/trash_fakes.dart';

// The providers hand the account's server version on, so only from 2.9 a
// project moved to another parent is pulled whole (decision log: Servers).
void main() {
  final now = DateTime.now().toUtc();
  final projects = [
    sampleProject(id: 7, title: 'Work'),
    sampleProject(id: 8, title: 'Home'),
    sampleProject(id: 9, title: 'Garden', parent: 7),
  ];
  late AuthFakes auth;
  late AppDatabase db;
  late FakeSyncClient read;
  late RegisteredAccount account;

  Future<ProviderContainer> containerOn(
    ServerConnection connection, {
    bool recordsSyncs = false,
  }) async {
    auth = AuthFakes();
    db = testDatabase();
    read = FakeSyncClient()..allProjects = projects;
    account = await auth.seedAccount(
      connection,
      tokens: issueTokens(issuedAt: now),
    );
    auth.accountGateway.onCurrentUser = (_) async => User(
      id: account.account.userId,
      username: account.account.username,
      name: account.account.displayName,
    );
    final write = FakeWriteClient(clock: () => now)
      ..serverProjects.addAll({for (final p in projects) p.id: p});
    final container = ProviderContainer(
      overrides: [
        ...auth.overrides,
        appDatabaseProvider.overrideWith((ref, _) => db),
        writeClientProvider.overrideWith((ref, _) => write),
        readClientProvider.overrideWith((ref, _) => read),
        trashPortProvider.overrideWith((ref, _) => FakeTrashPort()),
        if (recordsSyncs)
          syncEngineProvider.overrideWith((ref, _) => RecordingSyncEngine()),
      ],
    );
    addTearDown(container.dispose);
    await container.read(accountsProvider.future);
    return container;
  }

  for (final (connection, pullsWhole) in [
    (fullServer280(), false),
    (fullServer291(), true),
  ]) {
    final version = connection.info.version!.display;
    final does = pullsWhole ? 'pulls it whole' : 'does not pull it whole';

    test('a move here on $version: the next run $does', () async {
      final container = await containerOn(connection, recordsSyncs: true);
      await db.projectsDao.upsertAll(projects);

      await container
          .read(accountProjectRepositoryProvider(account.id))
          .moveProject(9, position: 150, parentProjectId: 8);

      expect((await db.projectsDao.loadProject(9))!.parentProjectId, 8);
      expect(
        (await db.syncStateDao.readAll())[SyncStateKeys.pendingWholePull],
        pullsWhole ? '9' : isNull,
      );
    });

    test('a move elsewhere on $version: the next run $does', () async {
      final container = await containerOn(connection);
      final engine = container.read(syncEngineProvider(account.id));
      await engine.ensureInitialSync();
      read
        ..allProjects = [
          for (final project in projects)
            if (project.id == 9)
              copyProject(project, parentProjectId: 8)
            else
              project,
        ]
        ..requests.clear();

      await engine.refresh();

      expect((await db.projectsDao.loadProject(9))!.parentProjectId, 8);
      expect(
        read.requests.where((request) => request.startsWith('project 9 tasks')),
        hasLength(pullsWhole ? 1 : 0),
      );
    });
  }
}
