import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:vikunja_domain/vikunja_domain.dart';
import 'package:vikunja_mobile/core/db/app_database.dart';
import 'package:vikunja_mobile/core/filters/filter_zone.dart';
import 'package:vikunja_mobile/core/outbox/outbox_sender.dart';
import 'package:vikunja_mobile/core/repositories/local/local_task_repository.dart';
import 'package:vikunja_mobile/core/repositories/task_lists.dart';
import 'package:vikunja_mobile/core/settings/user_settings_json.dart';
import 'package:vikunja_mobile/core/sync/saved_filters.dart';
import 'package:vikunja_mobile/core/sync/sync_checkpoint.dart';

import '../../helpers/fake_sync_client.dart';
import '../../helpers/fake_timers.dart';
import '../../helpers/fake_write_client.dart';
import '../../helpers/recording_sync_engine.dart';
import '../../helpers/sample_data.dart';
import '../../helpers/test_database.dart';
import '../../helpers/zero_random.dart';

void main() {
  late AppDatabase db;
  late RecordingSyncEngine sync;
  late FakeWriteClient write;
  late FakeSyncClient read;
  late OutboxSender sender;
  late LocalTaskRepository repository;
  final now = DateTime.utc(2026, 10, 13, 12);
  final monday = DateTime.utc(2026, 10, 12, 9);
  final friday = DateTime.utc(2026, 10, 16, 9);
  const myOpenTasks = SavedFilterRef(projectId: -14, title: 'My Open Tasks');
  final listView = sampleListView(id: 70, projectId: 7);
  final tasks = [
    sampleTask(id: 1, title: 'Undated', projectId: 7),
    sampleTask(id: 2, title: 'Friday', projectId: 7, due: friday),
    sampleTask(id: 3, title: 'Done', projectId: 7, done: true),
    sampleTask(id: 4, title: 'Archived', projectId: 8, due: monday),
    sampleTask(id: 5, title: 'Monday', projectId: 9, due: monday),
  ];

  setUp(() async {
    db = testDatabase();
    sync = RecordingSyncEngine();
    write = FakeWriteClient(clock: () => now);
    read = FakeSyncClient();
    sender = OutboxSender(
      db: db,
      writeClient: write,
      readClient: read,
      sync: sync,
      now: () => now,
      createTimer: FakeTimers().create,
      random: ZeroRandom(),
    );
    addTearDown(sender.dispose);
    repository = LocalTaskRepository(
      db,
      sync,
      sender,
      write,
      read: read,
      perPage: 2,
      now: () => now,
    );
    addTearDown(repository.dispose);
    final projects = [
      sampleProject(id: 7, title: 'Work', views: [listView]),
      sampleProject(id: 8, title: 'Old', archived: true),
      sampleProject(id: 9, title: 'Home'),
    ];
    await db.projectsDao.upsertAll(projects);
    await db.tasksDao.upsertAll(tasks, syncRunId: 'run');
    read
      ..allProjects = projects
      ..allTasks = tasks;
  });

  Future<void> pickForOverview(int? pseudoId, {bool known = true}) =>
      db.syncStateDao.write({
        SyncStateKeys.userSettings: encodeUserSettings(
          UserSettings(filterIdUsedOnOverview: pseudoId),
        ),
        SyncStateKeys.savedFilters: known
            ? encodeSavedFilters([myOpenTasks])
            : null,
      });

  List<int> ids(Iterable<Task> tasks) => [for (final task in tasks) task.id];

  test('the active open tasks leave out archived projects', () async {
    expect(ids(await repository.watchActiveOpenTasks().first), [5, 2, 1]);
  });

  group('Overview', () {
    test('without a saved filter shows the active open tasks', () async {
      final overview = await repository.watchOverviewTasks().first;

      expect(ids(overview.tasks), [5, 2, 1]);
      expect(overview.filter, isNull);
      expect(overview.filterLoadedAt, isNull);
    });

    test("with the user's saved filter shows its download, open tasks by "
        'due date', () async {
      await pickForOverview(-14);
      await db.listSnapshotsDao.replace(shownFilterSnapshotKey(-14), {
        4: 0,
        2: 1,
        1: 2,
        3: 3,
      }, loadedAt: now);

      final overview = await repository.watchOverviewTasks().first;

      expect(overview.filter, myOpenTasks);
      expect(overview.filterLoadedAt, now);
      expect(ids(overview.tasks), [4, 2, 1]);
    });

    test('a filter never downloaded shows nothing yet', () async {
      await pickForOverview(-14);

      final overview = await repository.watchOverviewTasks().first;

      expect(overview.filter, myOpenTasks);
      expect(overview.filterLoadedAt, isNull);
      expect(overview.tasks, isEmpty);
    });

    test('a filter the project list no longer names falls back to the '
        'active open tasks', () async {
      await pickForOverview(-14, known: false);
      await db.listSnapshotsDao.replace(shownFilterSnapshotKey(-14), {
        4: 0,
      }, loadedAt: now);

      final overview = await repository.watchOverviewTasks().first;

      expect(overview.filter, isNull);
      expect(ids(overview.tasks), [5, 2, 1]);
    });

    test('follows the setting, and local done and deletes at once', () async {
      final seen = <OverviewTasks>[];
      final subscription = repository.watchOverviewTasks().listen(seen.add);
      addTearDown(subscription.cancel);
      await pumpEventQueue();
      await db.listSnapshotsDao.replace(shownFilterSnapshotKey(-14), {
        2: 0,
        1: 1,
        5: 2,
      }, loadedAt: now);
      await pumpEventQueue();

      await pickForOverview(-14);
      await pumpEventQueue();
      expect(seen.last.filter, myOpenTasks);
      expect(ids(seen.last.tasks), [5, 2, 1]);

      await repository.setDone(2, done: true);
      await repository.deleteTask(5);
      await repository.createTask(
        const NewTask(projectId: 7, title: 'Created here'),
      );
      await pumpEventQueue();
      expect(ids(seen.last.tasks), [1]);

      await pickForOverview(null);
      await pumpEventQueue();
      expect(seen.last.filter, isNull);
      expect(
        [for (final task in seen.last.tasks) task.title],
        ['Created here', 'Undated'],
      );
    });
  });

  group('project list', () {
    test("holds the project's tasks and the view's download", () async {
      await db.listSnapshotsDao.replace('view:70', {2: 1, 1: 2}, loadedAt: now);

      final source = await repository.watchProjectList(7, viewId: 70).first;

      expect(ids(source.projectTasks), [3, 2, 1]);
      expect(source.tasksById.keys.toSet(), {1, 2, 3});
      expect(source.snapshot.positions, {2: 1, 1: 2});
      expect(source.snapshot.loadedAt, now);
    });

    test('leaves the done tasks out when asked to', () async {
      final source = await repository
          .watchProjectList(7, viewId: 70, includeDone: false)
          .first;

      expect(ids(source.projectTasks), [2, 1]);
      expect(source.omitsDoneTasks, isTrue);
    });

    test('a project without a list view has no download', () async {
      final source = await repository.watchProjectList(7, viewId: 0).first;

      expect(ids(source.projectTasks), [3, 2, 1]);
      expect(source.snapshot.loadedAt, isNull);
    });

    test('a refresh syncs, then stores the view with its positions from '
        'every page', () async {
      read.viewPositions[70] = {1: 10, 2: 20, 3: 5};

      await repository.refreshProjectList(7, viewId: 70);

      expect(sync.refreshCalls, 1);
      final snapshot = await db.listSnapshotsDao.load('view:70');
      // The view filters done tasks out, as the server's List view does.
      expect(snapshot.positions, {1: 10, 2: 20});
      expect(snapshot.loadedAt, now);
      expect(read.requests, [
        'project 7 view 70 tasks (all) per_page=2 page=1',
      ]);
      expect(
        read.tasks.queries.single.sort.single.field,
        TaskSortField.position,
      );
    });

    test('a download that read the view before a move was sent cannot '
        'overwrite the one asked for after it', () async {
      final open = [
        for (var id = 1; id <= 3; id++)
          sampleTask(id: id, title: 'Task $id', projectId: 7),
      ];
      read
        ..allTasks = open
        ..viewPositions[70] = {1: 10, 2: 20, 3: 30};
      final held = Completer<void>();
      var holding = true;
      read.beforeRequest = (request) async {
        if (holding && request.endsWith(' page=2')) {
          holding = false;
          await held.future;
        }
      };

      final pull = repository.refreshProjectList(7, viewId: 70);
      await pumpEventQueue();
      read.viewPositions[70] = {1: 10, 2: 5, 3: 30};
      final followUp = repository.refreshProjectList(7, viewId: 70);
      await pumpEventQueue();
      held.complete();
      await pull;
      await followUp;

      expect((await db.listSnapshotsDao.load('view:70')).positions, {
        2: 5,
        1: 10,
        3: 30,
      });
    });

    test('a download that read the view before a move was sent keeps the '
        'position the sent move gave', () async {
      final open = [
        for (var id = 1; id <= 3; id++)
          sampleTask(id: id, title: 'Task $id', projectId: 7),
      ];
      read
        ..allTasks = open
        ..viewPositions[70] = {1: 10, 2: 20, 3: 30};
      await repository.refreshProjectList(7, viewId: 70);
      final held = Completer<void>();
      var holding = true;
      read.beforeRequest = (request) async {
        if (holding && request.endsWith(' page=2')) {
          holding = false;
          await held.future;
        }
      };

      final pull = repository.refreshProjectList(7, viewId: 70);
      await pumpEventQueue();
      read.viewPositions[70] = {1: 10, 2: 5, 3: 30};
      await db.listSnapshotsDao.applySentPositions(2, {70: 5});
      held.complete();
      await pull;

      expect((await db.listSnapshotsDao.load('view:70')).positions, {
        2: 5,
        1: 10,
        3: 30,
      });
    });

    test('a download that read the view before a task changed its project '
        'does not bring its old position back', () async {
      read
        ..allTasks = [
          for (var id = 1; id <= 3; id++)
            sampleTask(id: id, title: 'Task $id', projectId: 7),
        ]
        ..viewPositions[70] = {1: 10, 2: 20, 3: 30};
      await repository.refreshProjectList(7, viewId: 70);
      final held = Completer<void>();
      var holding = true;
      read.beforeRequest = (request) async {
        if (holding && request.endsWith(' page=2')) {
          holding = false;
          await held.future;
        }
      };

      final pull = repository.refreshProjectList(7, viewId: 70);
      await pumpEventQueue();
      await db.listSnapshotsDao.forgetPositionsOf(2);
      held.complete();
      await pull;

      expect((await db.listSnapshotsDao.load('view:70')).positions, {
        1: 10,
        3: 30,
      });
    });

    test("neither does a view's first download, which has no place to drop "
        'yet, but one of a view that shows only its download keeps the '
        'task', () async {
      await db.projectsDao.putView(sampleListView(id: 71, projectId: 7));
      await db.projectsDao.putView(
        sampleListView(id: 72, projectId: 7, filter: 'bucket_id = 3'),
      );
      read
        ..allProjects = [
          sampleProject(
            id: 7,
            title: 'Work',
            views: [
              sampleListView(id: 71, projectId: 7),
              sampleListView(id: 72, projectId: 7),
            ],
          ),
        ]
        ..allTasks = [
          for (var id = 1; id <= 3; id++)
            sampleTask(id: id, title: 'Task $id', projectId: 7),
        ]
        ..viewPositions[71] = {1: 10, 2: 20, 3: 30}
        ..viewPositions[72] = {1: 10, 2: 20, 3: 30};
      final held = Completer<void>();
      read.beforeRequest = (request) async {
        if (request.endsWith(' page=2')) await held.future;
      };

      final downloads = [
        repository.refreshProjectList(7, viewId: 71),
        repository.refreshProjectList(7, viewId: 72),
      ];
      await pumpEventQueue();
      await db.listSnapshotsDao.forgetPositionsOf(2);
      held.complete();
      await downloads.wait;

      expect((await db.listSnapshotsDao.load('view:71')).taskIds, [1, 3]);
      expect((await db.listSnapshotsDao.load('view:72')).taskIds, [1, 2, 3]);
    });

    test('a view download that ends after the view became a board stores '
        'nothing', () async {
      read.viewPositions[70] = {1: 10, 2: 20};
      final held = Completer<void>();
      read.beforeRequest = (request) async {
        if (request.startsWith('project 7 view 70')) await held.future;
      };

      final download = repository.refreshProjectList(7, viewId: 70);
      await pumpEventQueue();
      await db.projectsDao.putView(
        sampleKanbanView(id: 70, projectId: 7, title: 'List'),
      );
      held.complete();
      await download;

      expect((await db.listSnapshotsDao.load('view:70')).loadedAt, isNull);
      expect((await db.kanbanDao.load(70)).loadedAt, isNull);
    });

    test(
      "a view's relative dates are rounded in the zone the device's "
      "filters use: the user's time zone setting, else the device's",
      () async {
        read.viewPositions[70] = {1: 10};
        await repository.refreshProjectList(7, viewId: 70);
        expect(read.tasks.queries.last.filterTimezone, deviceLocation().name);

        await db.syncStateDao.write({
          SyncStateKeys.userSettings: encodeUserSettings(
            const UserSettings(timezone: 'Europe/Berlin'),
          ),
        });
        await repository.refreshProjectList(7, viewId: 70);
        expect(read.tasks.queries.last.filterTimezone, 'Europe/Berlin');
      },
    );

    test('a long view takes several pages', () async {
      final many = [
        for (var id = 10; id < 15; id++)
          sampleTask(id: id, title: 'Task $id', projectId: 7),
      ];
      read.allTasks = many;
      read.viewPositions[70] = {
        for (final task in many) task.id: 100.0 - task.id,
      };

      await repository.refreshProjectList(7, viewId: 70);

      expect((await db.listSnapshotsDao.load('view:70')).positions, {
        for (final task in many) task.id: 100.0 - task.id,
      });
      expect(read.requests, hasLength(3));
    });

    test('a reorder is queued for the view and shows at once; once sent, '
        'the download holds it', () async {
      await db.listSnapshotsDao.replace('view:70', {2: 1, 1: 2}, loadedAt: now);
      write.serverTasks.addAll({1: tasks[0], 2: tasks[1]});
      sender.pause();

      await repository.positionTask(1, viewId: 70, position: 0.5);

      var source = await repository.watchProjectList(7, viewId: 70).first;
      expect(source.queuedPositions, {1: 0.5});
      expect(source.snapshot.positions, {2: 1, 1: 2});
      expect(write.requests, isEmpty);

      await sender.resume();

      expect(write.requests, ['update 1', 'position 1 view 70 0.5']);
      source = await repository.watchProjectList(7, viewId: 70).first;
      expect(source.queuedPositions, isEmpty);
      expect(source.snapshot.taskIds, [1, 2]);
    });

    group('of a view that includes subprojects', () {
      const including = ViewFilter(
        filter: 'done = false',
        includeSubprojects: true,
      );
      const subprojectsView = ProjectView(
        id: 71,
        projectId: 7,
        title: 'All',
        kind: ProjectViewKind.list,
        filter: including,
      );
      const board = ProjectView(
        id: 72,
        projectId: 7,
        title: 'Board',
        kind: ProjectViewKind.kanban,
        filter: including,
      );
      final below = [
        sampleTask(id: 20, title: 'Child', projectId: 10),
        sampleTask(id: 21, title: 'Grandchild', projectId: 11),
        sampleTask(id: 22, title: 'Archived child', projectId: 12),
        sampleTask(id: 23, title: 'Below archived', projectId: 13),
        sampleTask(id: 24, title: 'Child done', projectId: 10, done: true),
      ];

      setUp(() async {
        await db.projectsDao.upsertAll([
          sampleProject(
            id: 7,
            title: 'Work',
            views: [listView, subprojectsView, board],
          ),
          sampleProject(id: 10, title: 'Child', parent: 7),
          sampleProject(id: 11, title: 'Grandchild', parent: 10),
          sampleProject(id: 12, title: 'Archived', parent: 7, archived: true),
          sampleProject(id: 13, title: 'Below archived', parent: 12),
        ]);
        await db.tasksDao.upsertAll(below, syncRunId: 'run');
      });

      test('holds the tasks of the projects below that are not archived '
          'themselves, matched by its filter, with their queued '
          'positions', () async {
        sender.pause();
        await repository.positionTask(21, viewId: 71, position: 0.5);

        final source = await repository
            .watchProjectList(7, viewId: 71, includeDone: false)
            .first;

        expect(source.projectIds, {7, 10, 11, 13});
        expect(ids(source.projectTasks), [23, 21, 20, 2, 1]);
        expect(source.matchingIds, {1, 2, 20, 21, 23});
        expect(source.omitsDoneTasks, isTrue);
        expect(source.queuedPositions, {21: 0.5});
      });

      test("a board and a view without the flag hold the project's own "
          'tasks only', () async {
        for (final viewId in [70, 72]) {
          final source = await repository
              .watchProjectList(7, viewId: viewId)
              .first;

          expect(source.projectIds, {7}, reason: 'view $viewId');
          expect(ids(source.projectTasks), [3, 2, 1], reason: 'view $viewId');
        }
      });

      test('a subproject added, archived or moved away changes the list at '
          'once', () async {
        final seen = <List<int>>[];
        final subscription = repository
            .watchProjectList(7, viewId: 71, includeDone: false)
            .listen((source) => seen.add(ids(source.projectTasks)));
        addTearDown(subscription.cancel);
        await pumpEventQueue();
        expect(seen.last, [23, 21, 20, 2, 1]);

        await db.projectsDao.upsertAll([
          sampleProject(id: 14, title: 'New', parent: 7),
        ]);
        await db.tasksDao.upsertAll([
          sampleTask(id: 25, title: 'New child', projectId: 14),
        ], syncRunId: 'run');
        await pumpEventQueue();
        expect(seen.last, [25, 23, 21, 20, 2, 1]);

        await db.projectsDao.upsertAll([
          sampleProject(id: 10, title: 'Child', parent: 7, archived: true),
        ]);
        await pumpEventQueue();
        expect(seen.last, [25, 23, 21, 2, 1]);

        await db.projectsDao.upsertAll([
          sampleProject(id: 11, title: 'Grandchild', parent: 9),
        ]);
        await pumpEventQueue();
        expect(seen.last, [25, 23, 2, 1]);
      });
    });

    test('a refresh without a list view only syncs', () async {
      await repository.refreshProjectList(7, viewId: 0);

      expect(sync.refreshCalls, 1);
      expect(read.requests, isEmpty);
    });

    test('a failed sync or download passes through and keeps the previous '
        'download', () async {
      await db.listSnapshotsDao.replace('view:70', {1: 1}, loadedAt: monday);

      sync.error = const ServerFailure(502);
      await expectLater(
        repository.refreshProjectList(7, viewId: 70),
        throwsA(isA<ServerFailure>()),
      );
      expect(read.requests, isEmpty);

      sync.error = null;
      read.beforeRequest = (_) async =>
          throw const NetworkFailure(NetworkProblem.unreachable);
      await expectLater(
        repository.refreshProjectList(7, viewId: 70),
        throwsA(isA<NetworkFailure>()),
      );
      final snapshot = await db.listSnapshotsDao.load('view:70');
      expect(snapshot.positions, {1: 1});
      expect(snapshot.loadedAt, monday);
    });
  });

  group('Favorites', () {
    setUp(() async {
      final child = sampleProject(id: 10, title: 'Old child', parent: 8);
      await db.projectsDao.upsertAll([child]);
      await db.tasksDao.upsertAll([
        sampleTask(id: 11, title: 'Undated', projectId: 7, favorite: true),
        sampleTask(
          id: 12,
          title: 'Friday',
          projectId: 9,
          due: friday,
          favorite: true,
        ),
        sampleTask(
          id: 13,
          title: 'Done',
          projectId: 7,
          done: true,
          favorite: true,
        ),
        sampleTask(
          id: 14,
          title: 'Archived',
          projectId: 8,
          due: monday,
          favorite: true,
        ),
        sampleTask(
          id: 15,
          title: 'Archived child',
          projectId: 10,
          favorite: true,
        ),
        sampleTask(
          id: 16,
          title: 'Monday',
          projectId: 7,
          due: monday,
          favorite: true,
        ),
      ], syncRunId: 'run');
    });

    test('are the open favourite tasks outside archived projects and their '
        'subprojects, by due date, then newest', () async {
      expect(ids(await repository.watchFavoriteTasks().first), [16, 12, 11]);
    });

    test('follow the favourites, done and deletes made here at once, and '
        'an archived project coming back', () async {
      final seen = <List<int>>[];
      final subscription = repository.watchFavoriteTasks().listen(
        (tasks) => seen.add(ids(tasks)),
      );
      addTearDown(subscription.cancel);
      await pumpEventQueue();

      await repository.setFavorite(5, favorite: true);
      await repository.setFavorite(11, favorite: false);
      await repository.setDone(16, done: true);
      await repository.deleteTask(12);
      await pumpEventQueue();

      expect(seen.last, [5]);

      await db.projectsDao.upsertAll([sampleProject(id: 8, title: 'Old')]);
      await pumpEventQueue();

      expect(seen.last, [14, 5, 15]);
    });

    test('none at all is an empty list', () async {
      await repository.setFavorite(11, favorite: false);
      await repository.setFavorite(12, favorite: false);
      await repository.setFavorite(16, favorite: false);

      expect(await repository.watchFavoriteTasks().first, isEmpty);
    });
  });

  group('saved filter', () {
    const urgent = Project(id: -3, title: 'Urgent');
    const mine = Project(id: -14, title: 'My Open Tasks');
    const firstPage =
        'project -14 tasks (all) sort=done_at desc,id desc per_page=2 page=1';

    setUp(() {
      read
        ..pseudoProjects = [mine, urgent]
        ..savedFilterTasks[-14] = {1, 2, 3, 4, 5}
        ..savedFilterTasks[-3] = {2};
    });

    test('never downloaded has no tasks and no time', () async {
      final list = await repository.watchSavedFilterTasks(-14).first;

      expect(list.tasks, isEmpty);
      expect(list.loadedAt, isNull);
    });

    test("shows its download's open tasks by due date, then newest, then "
        'its done ones; a delete made here leaves at once, a task done here '
        'joins the done ones', () async {
      await db.listSnapshotsDao.replace(savedFilterSnapshotKey(-14), {
        1: 0,
        2: 1,
        3: 2,
        4: 3,
      }, loadedAt: monday);
      final seen = <SavedFilterTasks>[];
      final subscription = repository
          .watchSavedFilterTasks(-14)
          .listen(seen.add);
      addTearDown(subscription.cancel);
      await pumpEventQueue();

      expect(ids(seen.last.tasks), [4, 2, 1, 3]);
      expect(seen.last.loadedAt, monday);
      expect(seen.last.includesDone, isTrue);

      await repository.setDone(4, done: true);
      await repository.deleteTask(1);
      await pumpEventQueue();

      expect(ids(seen.last.tasks), [2, 4, 3]);
    });

    test('with a definition that says done = false, which only the server '
        "can evaluate, shows its download's open tasks; one done here leaves "
        'at once', () async {
      await storeSavedFilters(db, [
        const SavedFilterRef(
          projectId: -14,
          title: 'Mine',
          definition: SavedFilterDefinition(
            filter: ViewFilter(filter: 'done = false && bucket_id = 1'),
          ),
        ),
      ]);
      await db.listSnapshotsDao.replace(savedFilterSnapshotKey(-14), {
        1: 0,
        2: 1,
        3: 2,
        4: 3,
      }, loadedAt: monday);
      final seen = <SavedFilterTasks>[];
      final subscription = repository
          .watchSavedFilterTasks(-14)
          .listen(seen.add);
      addTearDown(subscription.cancel);
      await pumpEventQueue();

      expect(seen.last.evaluation, FilterEvaluation.snapshot);
      expect(seen.last.includesDone, isFalse);
      expect(ids(seen.last.tasks), [4, 2, 1]);

      await repository.setDone(4, done: true);
      await pumpEventQueue();

      expect(ids(seen.last.tasks), [2, 1]);
    });

    test('a refresh syncs, then downloads what the filter matches, done '
        'tasks included, from every page into its own snapshot', () async {
      await db.listSnapshotsDao.replace(shownFilterSnapshotKey(-14), {
        1: 0,
      }, loadedAt: monday);

      await repository.refreshSavedFilter(-14);

      expect(sync.refreshCalls, 1);
      expect(read.requests, [
        firstPage,
        firstPage.replaceFirst('page=1', 'page=2'),
        firstPage.replaceFirst('page=1', 'page=3'),
      ]);
      final snapshot = await db.listSnapshotsDao.load(
        savedFilterSnapshotKey(-14),
      );
      expect(snapshot.taskIds, [5, 4, 2, 1, 3]);
      expect(snapshot.loadedAt, now);
      // What the server matched shows, archived projects included.
      expect(ids((await repository.watchSavedFilterTasks(-14).first).tasks), [
        5,
        4,
        2,
        1,
        3,
      ]);
      expect(
        (await db.listSnapshotsDao.load(shownFilterSnapshotKey(-14))).taskIds,
        [1],
      );
    });

    test('each filter has its own download, rewritten with its time on '
        'every refresh', () async {
      await repository.refreshSavedFilter(-3);
      final later = now.add(const Duration(minutes: 10));
      final repository2 = LocalTaskRepository(
        db,
        sync,
        sender,
        write,
        read: read,
        now: () => later,
      );
      await repository2.refreshSavedFilter(-3);
      await repository.refreshSavedFilter(-14);

      final urgentList = await db.listSnapshotsDao.load(
        savedFilterSnapshotKey(-3),
      );
      expect(urgentList.taskIds, [2]);
      expect(urgentList.loadedAt, later);
      expect(
        (await db.listSnapshotsDao.load(savedFilterSnapshotKey(-14))).taskIds,
        [5, 4, 2, 1, 3],
      );
    });

    test("relative dates are rounded in the zone the device's filters use: "
        "the user's time zone setting, else the device's", () async {
      await repository.refreshSavedFilter(-3);
      expect(read.tasks.queries.last.filterTimezone, deviceLocation().name);

      await db.syncStateDao.write({
        SyncStateKeys.userSettings: encodeUserSettings(
          const UserSettings(timezone: 'Europe/Berlin'),
        ),
      });
      await repository.refreshSavedFilter(-3);
      final query = read.tasks.queries.last;
      expect(query.filterTimezone, 'Europe/Berlin');
      expect(query.filter, isNull);
    });

    test('a download takes the open tasks from every page, but the done ones '
        'only until more than the list shows are in', () async {
      const doneLimit = SavedFilterTasks.doneLimit;
      final done = [
        for (var id = 101; id <= 300; id++)
          sampleTask(
            id: id,
            title: 'Done $id',
            projectId: 7,
            done: true,
            doneAt: monday.subtract(Duration(minutes: id)),
          ),
      ];
      await db.tasksDao.upsertAll(done, syncRunId: 'run');
      read
        ..allTasks = [...tasks, ...done]
        ..savedFilterTasks[-14] = {1, 2, 3, 4, 5, for (final t in done) t.id};
      // 50 tasks a page.
      final pages = LocalTaskRepository(
        db,
        sync,
        sender,
        write,
        read: read,
        now: () => now,
      );
      addTearDown(pages.dispose);

      await pages.refreshSavedFilter(-14);

      // 4 open and 46 done, then 50 done twice: 146 > doneLimit.
      expect(read.requests, hasLength(3));
      final snapshot = await db.listSnapshotsDao.load(
        savedFilterSnapshotKey(-14),
      );
      expect(snapshot.taskIds, [
        5,
        4,
        2,
        1,
        for (var id = 101; id <= 246; id++) id,
      ]);
      final list = await pages.watchSavedFilterTasks(-14).first;
      expect(list.includesDone, isTrue);
      expect(list.omitsDoneTasks, isTrue);
      expect(ids(list.tasks), [
        5,
        4,
        2,
        1,
        for (var id = 101; id < 101 + doneLimit; id++) id,
      ]);
    });

    test('a failed sync or download passes through and keeps the previous '
        'download', () async {
      await db.listSnapshotsDao.replace(savedFilterSnapshotKey(-14), {
        1: 0,
      }, loadedAt: monday);

      sync.error = const ServerFailure(502);
      await expectLater(
        repository.refreshSavedFilter(-14),
        throwsA(isA<ServerFailure>()),
      );
      expect(read.requests, isEmpty);

      sync.error = null;
      read.beforeRequest = (request) async {
        if (request.endsWith('page=2')) {
          throw const NetworkFailure(NetworkProblem.unreachable);
        }
      };
      await expectLater(
        repository.refreshSavedFilter(-14),
        throwsA(isA<NetworkFailure>()),
      );
      read
        ..beforeRequest = null
        ..pseudoProjects = [urgent];
      await expectLater(
        repository.refreshSavedFilter(-14),
        throwsA(isA<NotFound>()),
      );
      final snapshot = await db.listSnapshotsDao.load(
        savedFilterSnapshotKey(-14),
      );
      expect(snapshot.taskIds, [1]);
      expect(snapshot.loadedAt, monday);
    });
  });
}
