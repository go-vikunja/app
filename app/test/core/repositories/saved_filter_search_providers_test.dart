import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vikunja_domain/vikunja_domain.dart';
import 'package:vikunja_mobile/core/auth/account_registry.dart';
import 'package:vikunja_mobile/core/auth/auth_providers.dart';
import 'package:vikunja_mobile/core/db/app_database.dart';
import 'package:vikunja_mobile/core/outbox/outbox_sender.dart';
import 'package:vikunja_mobile/core/repositories/repository_providers.dart';
import 'package:vikunja_mobile/core/repositories/task_lists.dart';
import 'package:vikunja_mobile/core/repositories/task_search_providers.dart';
import 'package:vikunja_mobile/core/sync/saved_filters.dart';
import 'package:vikunja_mobile/core/widgets/widget_snapshot_builder.dart';

import '../../helpers/auth_fakes.dart';
import '../../helpers/fake_sync_client.dart';
import '../../helpers/fake_write_client.dart';
import '../../helpers/recording_sync_engine.dart';
import '../../helpers/sample_data.dart';
import '../../helpers/server_connections.dart';
import '../../helpers/test_database.dart';
import '../../helpers/trash_fakes.dart';

// The providers hand the account's server version on, so a server before
// 2.9 keeps ignoring a saved filter's stored search (decision log: Servers).
void main() {
  final now = DateTime.utc(2026, 10, 20, 8);
  const search = ViewFilter(filter: 'priority >= 3', search: 'report');
  late AuthFakes auth;
  late AppDatabase db;
  late RegisteredAccount account;
  late ProviderContainer container;

  setUp(() async {
    auth = AuthFakes();
    db = testDatabase();
    addTearDown(db.close);
    account = await auth.seedAccount(
      fullServer280(),
      tokens: issueTokens(issuedAt: now),
    );
    final sync = RecordingSyncEngine();
    final write = FakeWriteClient(clock: () => now);
    final read = FakeSyncClient();
    container = ProviderContainer(
      overrides: [
        ...auth.overrides,
        appDatabaseProvider.overrideWith((ref, _) => db),
        syncEngineProvider.overrideWith((ref, _) => sync),
        writeClientProvider.overrideWith((ref, _) => write),
        readClientProvider.overrideWith((ref, _) => read),
        trashPortProvider.overrideWith((ref, _) => FakeTrashPort()),
        outboxSenderProvider.overrideWith(
          (ref, _) => OutboxSender(
            db: db,
            writeClient: write,
            readClient: read,
            sync: sync,
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    await container.read(accountsProvider.future);
    await db.projectsDao.upsertAll([sampleProject(id: 7, title: 'Work')]);
    await db.tasksDao.upsertAll([
      sampleTask(
        id: 1,
        title: 'Report',
        projectId: 7,
        priority: TaskPriority.urgent,
      ),
      sampleTask(
        id: 2,
        title: 'Plan',
        projectId: 7,
        priority: TaskPriority.high,
      ),
    ], syncRunId: 'run');
    await storeSavedFilters(db, [
      const SavedFilterRef(
        projectId: -14,
        title: 'Reports',
        definition: SavedFilterDefinition(filter: search),
      ),
    ]);
  });

  test("a saved filter's list on 2.8 ignores its stored search", () async {
    final list = await container
        .read(accountTaskRepositoryProvider(account.id))
        .watchSavedFilterTasks(-14)
        .first;

    expect([for (final task in list.tasks) task.id], unorderedEquals([1, 2]));
  });

  test("the filter form's count on 2.8 ignores it too", () async {
    expect(
      await container
          .read(accountTaskSearchProvider(account.id))
          .countMatches(search),
      2,
    );
  });

  test("the widgets' account carries the server version", () {
    expect(
      WidgetAccount.of(account, showsAccount: false).serverVersion,
      const ServerVersion(2, 8, 0),
    );
  });
}
