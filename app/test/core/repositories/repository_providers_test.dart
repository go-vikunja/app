import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vikunja_domain/vikunja_domain.dart';
import 'package:vikunja_mobile/core/auth/auth_providers.dart';
import 'package:vikunja_mobile/core/repositories/bucket_repository_providers.dart';
import 'package:vikunja_mobile/core/repositories/project_sharing_repository_providers.dart';
import 'package:vikunja_mobile/core/repositories/repository_providers.dart';
import 'package:vikunja_mobile/core/repositories/subscription_repository_providers.dart';
import 'package:vikunja_mobile/core/repositories/team_repository_providers.dart';
import 'package:vikunja_mobile/core/repositories/trash_repository_providers.dart';
import 'package:vikunja_mobile/core/sync/sync_checkpoint.dart';
import 'package:vikunja_mobile/core/sync/sync_engine.dart';
import 'package:vikunja_mobile/core/sync/sync_engine_impl.dart';
import 'package:vikunja_mobile/core/sync/sync_providers.dart';
import 'package:vikunja_mobile/core/sync/sync_status.dart';
import 'package:vikunja_mobile/features/overview/application/open_tasks_provider.dart';
import 'package:vikunja_mobile/features/projects/application/projects_provider.dart';
import 'package:vikunja_mobile/features/session/application/sign_in_hosts.dart';
import 'package:vikunja_mobile/features/session/application/sign_out_providers.dart';

import '../../helpers/auth_fakes.dart';
import '../../helpers/fake_sync_client.dart';
import '../../helpers/sample_data.dart';
import '../../helpers/server_connections.dart';
import '../../helpers/sync_fakes.dart';
import '../../helpers/test_database.dart';

void main() {
  final now = DateTime.utc(2026, 10, 10, 12);
  late AuthFakes auth;
  late SyncFakes sync;
  late ProviderContainer container;

  setUp(() {
    auth = AuthFakes();
    sync = SyncFakes(now: now);
    container = ProviderContainer(
      overrides: [...auth.overrides, ...sync.overrides],
    );
    addTearDown(container.dispose);
  });

  AccountDataFakes dataFor(String accountId) =>
      sync.accounts.putIfAbsent(accountId, () => AccountDataFakes(now: now));

  test('without an account there are no repositories and no status', () async {
    await container.read(accountsProvider.future);

    expect(container.read(activeAccountIdProvider), isNull);
    expect(container.read(projectRepositoryProvider), isNull);
    expect(container.read(taskRepositoryProvider), isNull);
    expect(container.read(labelRepositoryProvider), isNull);
    expect(container.read(userRepositoryProvider), isNull);
    expect(container.read(subscriptionRepositoryProvider), isNull);
    expect(container.read(bucketRepositoryProvider), isNull);
    expect(container.read(teamRepositoryProvider), isNull);
    expect(container.read(projectSharingRepositoryProvider), isNull);
    expect(container.read(trashRepositoryProvider), isNull);
    expect(container.read(activeServerHasTrashProvider), isFalse);
    final projects = container.listen(projectsProvider, (_, _) {});
    expect(projects.read(), const AsyncLoading<List<Project>>());
    final status = container.listen(syncStatusProvider, (_, _) {});
    await pumpEventQueue();
    expect(status.read().isLoading, isTrue);
  });

  test(
    'switching the account replaces the repositories and clears the data',
    () async {
      final alice = await auth.seedAccount(
        fullServer270(),
        tokens: issueTokens(issuedAt: now),
      );
      final bob = await auth.seedAccount(
        oauthServer230(),
        tokens: issueTokens(issuedAt: now, userId: 8, username: 'bob'),
        activate: false,
      );
      await container.read(accountsProvider.future);
      dataFor(alice.id).projects.all = [
        sampleProject(id: 1, title: 'Alice project'),
      ];
      dataFor(bob.id).projects.all = [
        sampleProject(id: 2, title: 'Bob project'),
      ];
      final projectStates = <AsyncValue<List<Project>>>[];
      container
        ..listen(projectsProvider, (_, next) => projectStates.add(next))
        ..listen(openTasksProvider, (_, _) {});
      await pumpEventQueue();
      expect(
        container.read(projectRepositoryProvider),
        same(dataFor(alice.id).projects),
      );
      expect(
        container.read(taskRepositoryProvider),
        same(dataFor(alice.id).tasks),
      );
      expect(projectStates.last.value?.single.title, 'Alice project');

      await container.read(accountRegistryProvider).setActive(bob.id);
      await pumpEventQueue();

      expect(container.read(activeAccountIdProvider), bob.id);
      expect(
        container.read(projectRepositoryProvider),
        same(dataFor(bob.id).projects),
      );
      expect(
        container.read(taskRepositoryProvider),
        same(dataFor(bob.id).tasks),
      );
      expect(
        container.read(subscriptionRepositoryProvider),
        same(dataFor(bob.id).subscriptions),
      );
      expect(
        container.read(bucketRepositoryProvider),
        same(dataFor(bob.id).buckets),
      );
      expect(
        container.read(teamRepositoryProvider),
        same(dataFor(bob.id).teams),
      );
      expect(
        container.read(projectSharingRepositoryProvider),
        same(dataFor(bob.id).sharing),
      );
      expect(
        container.read(labelRepositoryProvider),
        same(dataFor(bob.id).labels),
      );
      // The old account's data must not linger while the new one loads.
      expect(
        projectStates.map(
          (s) => s.isLoading ? 'loading' : s.value?.singleOrNull?.title,
        ),
        ['Alice project', 'loading', 'Bob project'],
      );
    },
  );

  test(
    "the trash is the active account's, and there only from 2.8 on",
    () async {
      final alice = await auth.seedAccount(
        fullServer280(),
        tokens: issueTokens(issuedAt: now),
      );
      final bob = await auth.seedAccount(
        fullServer270(root: 'https://other.example.org'),
        tokens: issueTokens(issuedAt: now, userId: 8, username: 'bob'),
        activate: false,
      );
      final aliceTrash = dataFor(alice.id).trash;
      final bobTrash = dataFor(bob.id).trash;
      await container.read(accountsProvider.future);
      container
        ..listen(trashRepositoryProvider, (_, _) {})
        ..listen(activeServerHasTrashProvider, (_, _) {});

      expect(container.read(trashRepositoryProvider), same(aliceTrash));
      expect(container.read(activeServerHasTrashProvider), isTrue);

      await container.read(accountRegistryProvider).setActive(bob.id);
      await pumpEventQueue();

      expect(container.read(trashRepositoryProvider), same(bobTrash));
      expect(container.read(activeServerHasTrashProvider), isFalse);
    },
  );

  test('the sync status follows the active account', () async {
    final alice = await auth.seedAccount(
      fullServer270(),
      tokens: issueTokens(issuedAt: now),
    );
    final bob = await auth.seedAccount(
      oauthServer230(),
      tokens: issueTokens(issuedAt: now, userId: 8, username: 'bob'),
      activate: false,
    );
    await container.read(accountsProvider.future);
    sync.accounts[bob.id] = AccountDataFakes(
      now: now,
      status: const SyncNeverRun(),
    );
    final statuses = <AsyncValue<SyncStatus>>[];
    container.listen(syncStatusProvider, (_, next) => statuses.add(next));
    await pumpEventQueue();
    expect(statuses.last.value, isA<SyncIdle>());

    await container.read(accountRegistryProvider).setActive(bob.id);
    await pumpEventQueue();

    expect(statuses.last, isA<AsyncData<SyncStatus>>());
    expect(statuses.last.value, isA<SyncNeverRun>());
    expect(statuses.any((s) => s.isLoading), isTrue);
    expect(dataFor(alice.id).engine.disposed, isFalse);
  });

  test(
    'flagging an account for re-authentication keeps its repositories',
    () async {
      final alice = await auth.seedAccount(
        fullServer270(),
        tokens: issueTokens(issuedAt: now),
      );
      await container.read(accountsProvider.future);
      container.listen(projectsProvider, (_, _) {});
      await pumpEventQueue();
      final before = container.read(projectRepositoryProvider);

      await container.read(accountRegistryProvider).markNeedsReauth(alice.id);
      await pumpEventQueue();

      expect(container.read(projectRepositoryProvider), same(before));
    },
  );

  test('signing out stops the engine and deletes the database files, '
      'without errors on the screens', () async {
    final alice = await auth.seedAccount(
      fullServer270(),
      tokens: issueTokens(issuedAt: now),
    );
    await container.read(accountsProvider.future);
    final errors = <Object>[];
    container
      ..listen(projectsProvider, (_, next) {
        if (next case AsyncError(:final error)) errors.add(error);
      }, onError: (error, _) => errors.add(error))
      ..listen(openTasksProvider, (_, _) {})
      ..listen(syncStatusProvider, (_, _) {});
    await pumpEventQueue();
    expect(container.read(syncStatusProvider).value, isA<SyncIdle>());

    await container.read(signOutProvider).call(alice.id);
    await pumpEventQueue();

    expect(container.read(activeAccountIdProvider), isNull);
    expect(container.read(projectRepositoryProvider), isNull);
    expect(container.read(taskRepositoryProvider), isNull);
    expect(sync.engine.disposed, isTrue);
    expect(sync.files.deleted, [alice.id]);
    expect(errors, isEmpty);
  });

  test('signing out forgets the sign-in host the account confirmed, and '
      'only its own', () async {
    final alice = await auth.seedAccount(
      fullServer270(),
      tokens: issueTokens(issuedAt: now),
    );
    final bob = await auth.seedAccount(
      oauthServer230(),
      tokens: issueTokens(issuedAt: now, userId: 8, username: 'bob'),
      activate: false,
    );
    await container.read(accountsProvider.future);
    final hosts = ConfirmedSignInHosts(auth.preferences);
    final page = otherSignInHost(
      accountPagesServer270(
        frontendUrl: Uri.parse('https://auth.example.org/'),
      ),
    )!;
    await hosts.signedIn(alice.id, page);
    await hosts.signedIn(bob.id, page);

    await container.read(signOutProvider).call(alice.id);

    expect(await hosts.isConfirmed(alice.id, page), isFalse);
    expect(await hosts.isConfirmed(bob.id, page), isTrue);
  });

  test('signing out an account whose engine was never built only deletes '
      'the files', () async {
    final alice = await auth.seedAccount(
      fullServer270(),
      tokens: issueTokens(issuedAt: now),
    );
    await container.read(accountsProvider.future);

    await container.read(signOutProvider).call(alice.id);

    expect(sync.engine.disposed, isFalse);
    expect(sync.files.deleted, [alice.id]);
  });

  test("releaseSyncLeases lets go of a run's lease while the database is "
      'open, and builds no engine', () async {
    final alice = await auth.seedAccount(
      fullServer270(),
      tokens: issueTokens(issuedAt: now),
    );
    await auth.seedAccount(
      oauthServer230(),
      tokens: issueTokens(issuedAt: now, userId: 8, username: 'bob'),
      activate: false,
    );
    final db = testDatabase();
    addTearDown(db.close);
    final gate = RequestGate()..pattern = 'projects';
    final client = FakeSyncClient()..beforeRequest = gate.call;
    final built = <String>[];
    final headless = ProviderContainer(
      overrides: [
        ...auth.overrides,
        syncEngineProvider.overrideWith((ref, accountId) {
          built.add(accountId);
          return DefaultSyncEngine(
            db: db,
            client: client,
            perPage: 50,
            now: () => now,
            headless: true,
          );
        }),
      ],
    );
    addTearDown(headless.dispose);
    await headless.read(accountsProvider.future);
    final run = headless.read(syncEngineProvider(alice.id)).refresh();
    while (!gate.isHolding) {
      await pumpEventQueue();
    }
    expect(await db.syncStateDao.readAll(), contains(SyncStateKeys.syncLease));

    await releaseSyncLeases(headless);

    expect(
      await db.syncStateDao.readAll(),
      isNot(contains(SyncStateKeys.syncLease)),
    );
    expect(built, [alice.id]);
    gate.release();
    expect(await run, SyncOutcome.skipped);
  });
}
