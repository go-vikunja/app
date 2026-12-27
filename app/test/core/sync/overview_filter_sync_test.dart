import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:vikunja_domain/vikunja_domain.dart';
import 'package:vikunja_mobile/core/db/app_database.dart';
import 'package:vikunja_mobile/core/filters/filter_zone.dart';
import 'package:vikunja_mobile/core/repositories/list_preferences.dart';
import 'package:vikunja_mobile/core/repositories/local/local_list_preferences.dart';
import 'package:vikunja_mobile/core/repositories/task_lists.dart';
import 'package:vikunja_mobile/core/sync/list_downloads.dart';
import 'package:vikunja_mobile/core/sync/saved_filters.dart';
import 'package:vikunja_mobile/core/sync/sync_checkpoint.dart';
import 'package:vikunja_mobile/core/sync/sync_engine_impl.dart';
import 'package:vikunja_mobile/core/sync/sync_status.dart';

import '../../helpers/fake_sync_client.dart';
import '../../helpers/sample_data.dart';
import '../../helpers/test_database.dart';

void main() {
  late AppDatabase db;
  late FakeSyncClient client;
  late DateTime now;
  const me = User(id: 7, username: 'alice', name: 'Alice');
  var settings = const UserSettings();
  final base = DateTime.utc(2026, 10, 10, 9);
  final monday = DateTime.utc(2026, 10, 12, 9);
  final friday = DateTime.utc(2026, 10, 16, 9);
  const favorites = Project(id: Project.favoritesId, title: 'Favorites');
  const myOpenTasks = Project(id: -14, title: 'My Open Tasks');
  const urgentOnes = Project(id: -3, title: 'Urgent');
  const overviewRequest =
      'project -14 tasks done = false sort=priority desc,id desc '
      'per_page=50 page=1';

  Task task(int id, {DateTime? due, bool done = false}) => sampleTask(
    id: id,
    title: 'Task $id',
    due: due,
    done: done,
    updated: base,
  );

  DefaultSyncEngine engine({
    bool headless = false,
    WidgetFiltersSource? widgetFilters,
  }) {
    final engine = DefaultSyncEngine(
      db: db,
      client: client,
      perPage: 50,
      currentUser: () async => (user: me, settings: settings),
      now: () => now,
      headless: headless,
      widgetFilters: widgetFilters,
    );
    addTearDown(engine.dispose);
    return engine;
  }

  Future<List<SavedFilterRef>> storedFilters() async => decodeSavedFilters(
    (await db.syncStateDao.readAll())[SyncStateKeys.savedFilters],
  );

  Future<ListSnapshot> overviewSnapshot([int id = -14]) =>
      db.listSnapshotsDao.load(shownFilterSnapshotKey(id));

  setUp(() {
    db = testDatabase();
    now = DateTime.utc(2026, 10, 10, 12);
    settings = const UserSettings();
    client = FakeSyncClient()
      ..allProjects = [
        sampleProject(
          id: 1,
          title: 'Work',
          views: [sampleListView(id: 70, projectId: 1)],
        ),
      ]
      ..pseudoProjects = [favorites, myOpenTasks]
      ..allTasks = [
        task(1),
        task(2, due: friday),
        task(3, due: monday),
        task(4, done: true),
        task(5),
      ]
      ..savedFilterTasks[-14] = {1, 2, 3, 4};
  });

  group('saved filters', () {
    test('a full run records them from the project list, without '
        'Favorites', () async {
      client.pseudoProjects = [favorites, myOpenTasks, urgentOnes];

      await engine().ensureInitialSync();

      expect(await storedFilters(), const [
        SavedFilterRef(projectId: -14, title: 'My Open Tasks'),
        SavedFilterRef(projectId: -3, title: 'Urgent'),
      ]);
      expect((await db.projectsDao.loadAll()).map((project) => project.id), [
        1,
      ]);
    });

    test('a refresh follows a rename and a removal', () async {
      final sync = engine();
      await sync.ensureInitialSync();
      now = now.add(const Duration(hours: 1));

      client.pseudoProjects = [
        favorites,
        const Project(id: -14, title: 'Mine'),
      ];
      await sync.refresh();

      expect(await storedFilters(), const [
        SavedFilterRef(projectId: -14, title: 'Mine'),
      ]);

      client.pseudoProjects = [favorites];
      await sync.refresh();

      expect(await storedFilters(), isEmpty);
      expect(
        (await db.syncStateDao.readAll()).containsKey(
          SyncStateKeys.savedFilters,
        ),
        isFalse,
      );
    });

    test('are written only when they change', () async {
      const filters = [
        SavedFilterRef(projectId: -14, title: 'Mine', isFavorite: true),
      ];
      await storeSavedFilters(db, filters);
      var writes = 0;
      final subscription = db.tableUpdates().listen((_) => writes++);
      addTearDown(subscription.cancel);

      await storeSavedFilters(db, filters);
      await pumpEventQueue();

      expect(writes, 0);
      expect(await storedFilters(), filters);
    });

    test('every run records which are favourites', () async {
      client.pseudoProjects = [
        favorites,
        myOpenTasks,
        const Project(id: -3, title: 'Urgent', isFavorite: true),
      ];
      final sync = engine();

      await sync.ensureInitialSync();

      expect(await storedFilters(), const [
        SavedFilterRef(projectId: -14, title: 'My Open Tasks'),
        SavedFilterRef(projectId: -3, title: 'Urgent', isFavorite: true),
      ]);

      client.pseudoProjects = [
        favorites,
        const Project(id: -14, title: 'My Open Tasks', isFavorite: true),
        urgentOnes,
      ];
      now = now.add(const Duration(hours: 1));
      await sync.refresh();

      expect(await storedFilters(), const [
        SavedFilterRef(
          projectId: -14,
          title: 'My Open Tasks',
          isFavorite: true,
        ),
        SavedFilterRef(projectId: -3, title: 'Urgent'),
      ]);
    });

    test('filters stored before the favourite flag read as no favourite '
        'and are rewritten by the next run', () async {
      final sync = engine();
      await sync.ensureInitialSync();
      await db.syncStateDao.write({
        SyncStateKeys.savedFilters:
            '[{"project_id": -14, "title": "My Open Tasks"}, '
            '{"project_id": -3, "title": "Urgent", "is_favorite": "yes"}]',
      });

      expect(await storedFilters(), const [
        SavedFilterRef(projectId: -14, title: 'My Open Tasks'),
        SavedFilterRef(projectId: -3, title: 'Urgent'),
      ]);

      now = now.add(const Duration(hours: 1));
      await sync.refresh();

      expect(
        (await db.syncStateDao.readAll())[SyncStateKeys.savedFilters],
        '[{"project_id":-14,"title":"My Open Tasks","is_favorite":false}]',
      );
    });

    test('the downloads of filters the list no longer names go, in full and '
        'incremental runs; the others and the Overview stay', () async {
      client.pseudoProjects = [favorites, myOpenTasks, urgentOnes];
      settings = const UserSettings(filterIdUsedOnOverview: -14);
      final sync = engine();
      await sync.ensureInitialSync();
      for (final id in [-14, -3, -99]) {
        await db.listSnapshotsDao.replace(savedFilterSnapshotKey(id), {
          1: 0,
        }, loadedAt: now);
      }
      await db.listSnapshotsDao.replace('view:70', {1: 0}, loadedAt: now);
      Future<DateTime?> loaded(int id) async =>
          (await db.listSnapshotsDao.load(savedFilterSnapshotKey(id))).loadedAt;

      now = now.add(const Duration(hours: 1));
      await sync.refresh();

      // -99 was never listed: a download that finished after its filter
      // went goes with the next run although the list did not change.
      expect(await loaded(-99), isNull);
      expect(await loaded(-14), isNotNull);
      expect(await loaded(-3), isNotNull);
      expect((await overviewSnapshot()).loadedAt, isNotNull);

      client.pseudoProjects = [favorites, myOpenTasks];
      await sync.refresh();

      expect(await loaded(-3), isNull);
      expect(await loaded(-14), isNotNull);
      expect((await overviewSnapshot()).loadedAt, isNotNull);

      client.pseudoProjects = [favorites];
      await sync.fullResync();

      expect(await loaded(-14), isNull);
      expect((await db.listSnapshotsDao.load('view:70')).loadedAt, isNotNull);
    });

    test('a list that pages repeats them on every page', () async {
      client
        ..allProjects = [
          for (var id = 1; id <= 5; id++) sampleProject(id: id, title: '$id'),
        ]
        ..pseudoProjects = [favorites, myOpenTasks];
      final sync = DefaultSyncEngine(
        db: db,
        client: client,
        perPage: 2,
        currentUser: () async => (user: me, settings: settings),
        now: () => now,
      );
      addTearDown(sync.dispose);

      await sync.ensureInitialSync();

      expect(await storedFilters(), const [
        SavedFilterRef(projectId: -14, title: 'My Open Tasks'),
      ]);
    });
  });

  group('Overview filter', () {
    test('nothing is downloaded while the user picked none', () async {
      await engine().ensureInitialSync();

      expect(client.requests.where((r) => r.startsWith('project -')), isEmpty);
      expect((await overviewSnapshot()).loadedAt, isNull);
    });

    test("a full run downloads the picked filter's open tasks after the "
        'tasks, by due date and priority', () async {
      settings = const UserSettings(filterIdUsedOnOverview: -14);

      await engine().ensureInitialSync();

      expect(client.requests.where((r) => r.startsWith('project -')), [
        overviewRequest,
      ]);
      final query = client.tasks.queries.last;
      expect(query.filter, 'done = false');
      expect(query.sort.map((sort) => (sort.field, sort.descending)), [
        (TaskSortField.dueDate, false),
        (TaskSortField.priority, true),
        (TaskSortField.id, true),
      ]);
      final snapshot = await overviewSnapshot();
      expect(snapshot.taskIds, [3, 2, 1]);
      expect(snapshot.loadedAt, now);
      final lastTaskPage = client.requests.lastIndexWhere(
        (r) => r.startsWith('tasks '),
      );
      expect(
        client.requests.indexOf(overviewRequest),
        greaterThan(lastTaskPage),
      );
    });

    test("its relative dates are rounded in the zone the device's filters "
        "use: the user's time zone setting, else the device's", () async {
      settings = const UserSettings(filterIdUsedOnOverview: -14);
      await engine().ensureInitialSync();
      expect(client.requests.last, overviewRequest);
      expect(client.tasks.queries.last.filterTimezone, deviceLocation().name);

      settings = const UserSettings(
        filterIdUsedOnOverview: -14,
        timezone: 'Europe/Berlin',
      );
      now = now.add(const Duration(hours: 1));
      await engine().refresh();
      expect(client.requests.last, overviewRequest);
      expect(client.tasks.queries.last.filterTimezone, 'Europe/Berlin');
    });

    test('a refresh downloads it again, and a background run too', () async {
      settings = const UserSettings(filterIdUsedOnOverview: -14);
      await engine().ensureInitialSync();
      client.savedFilterTasks[-14] = {1, 5};
      now = now.add(const Duration(hours: 1));
      client.requests.clear();

      await engine().refresh();

      expect(client.requests.last, overviewRequest);
      expect((await overviewSnapshot()).taskIds, [5, 1]);
      expect((await overviewSnapshot()).loadedAt, now);

      client.savedFilterTasks[-14] = {5};
      now = now.add(const Duration(hours: 1));
      client.requests.clear();
      await engine(headless: true).refresh();

      expect(client.requests.last, overviewRequest);
      expect((await overviewSnapshot()).taskIds, [5]);
    });

    test('its request counts in the refresh, which logs them', () async {
      settings = const UserSettings(filterIdUsedOnOverview: -14);
      await engine().ensureInitialSync();
      now = now.add(const Duration(hours: 1));
      final records = <LogRecord>[];
      Logger.root.level = Level.ALL;
      addTearDown(() => Logger.root.level = Level.INFO);
      final subscription = Logger.root.onRecord.listen(records.add);
      addTearDown(subscription.cancel);

      await engine().refresh();

      // The read of the filter's definition, which the fake does not know,
      // counts too.
      expect(records.map((r) => r.message), contains(endsWith(': 6 requests')));
      expect(
        records.where((r) => r.level >= Level.INFO).map((r) => r.message),
        everyElement(isNot(contains('My Open Tasks'))),
      );
    });

    test('an unchanged result is not written again', () async {
      settings = const UserSettings(filterIdUsedOnOverview: -14);
      await engine().ensureInitialSync();
      final first = now;
      now = now.add(const Duration(hours: 1));

      await engine().refresh();

      expect((await overviewSnapshot()).loadedAt, first);
    });

    test('a failed download is logged and the run completes with the '
        'previous one', () async {
      settings = const UserSettings(filterIdUsedOnOverview: -14);
      await engine().ensureInitialSync();
      now = now.add(const Duration(hours: 1));
      client.beforeRequest = (request) async {
        if (request.startsWith('project -14')) {
          throw const ServerFailure(500);
        }
      };
      final sync = engine();

      await sync.refresh();
      await sync.fullResync();

      expect(sync.currentStatus, SyncIdle(lastSyncedAt: now));
      expect((await overviewSnapshot()).taskIds, [3, 2, 1]);
    });

    test('a filter the project list no longer names is not downloaded, and '
        'unpicking one drops its download', () async {
      settings = const UserSettings(filterIdUsedOnOverview: -14);
      await engine().ensureInitialSync();
      now = now.add(const Duration(hours: 1));

      client.pseudoProjects = [favorites];
      client.requests.clear();
      await engine().refresh();

      expect(client.requests.where((r) => r.startsWith('project -')), isEmpty);
      expect((await overviewSnapshot()).loadedAt, isNull);
    });

    test('picking another filter replaces the download', () async {
      client
        ..pseudoProjects = [favorites, myOpenTasks, urgentOnes]
        ..savedFilterTasks[-3] = {5};
      settings = const UserSettings(filterIdUsedOnOverview: -14);
      await engine().ensureInitialSync();

      settings = const UserSettings(filterIdUsedOnOverview: -3);
      now = now.add(const Duration(hours: 1));
      await engine().refresh();

      expect((await overviewSnapshot(-3)).taskIds, [5]);
      expect((await overviewSnapshot()).loadedAt, isNull);
    });
  });

  group('the saved filters on home-screen widgets', () {
    const doing = Project(id: -9, title: 'Doing');
    const inDoing = 'bucket_id in 8,14';
    late Set<int> onWidgets;
    late DefaultSyncEngine sync;

    Iterable<String> filterRequests() =>
        client.requests.where((r) => r.startsWith('project -'));

    Future<void> syncAgain() async {
      now = now.add(const Duration(hours: 1));
      client.requests.clear();
      await sync.refresh();
    }

    void define(int pseudoId, String filter) {
      final id = SavedFilter.idOfPseudoProject(pseudoId)!;
      client.savedFilterDefinitions[id] = SavedFilter(
        id: id,
        title: 'Filter $id',
        filter: ViewFilter(filter: filter),
      );
    }

    setUp(() {
      onWidgets = {-9};
      sync = engine(headless: true, widgetFilters: () async => onWidgets);
      client
        ..pseudoProjects = [favorites, myOpenTasks, doing]
        ..savedFilterTasks[-9] = {2, 4};
      define(-9, inDoing);
      define(-14, 'done = false');
    });

    test('that only the server can evaluate are downloaded in full and '
        'incremental runs, their open tasks alone', () async {
      await sync.ensureInitialSync();

      expect(filterRequests(), [startsWith('project -9 tasks done = false ')]);
      expect((await overviewSnapshot(-9)).taskIds, [2]);

      client.savedFilterTasks[-9] = {1, 3};
      await syncAgain();

      expect(filterRequests(), hasLength(1));
      expect((await overviewSnapshot(-9)).taskIds, [3, 1]);
    });

    test('are downloaded once when the Overview shows them too', () async {
      settings = const UserSettings(filterIdUsedOnOverview: -9);

      await sync.ensureInitialSync();

      expect(filterRequests(), hasLength(1));
      expect((await overviewSnapshot(-9)).taskIds, [2]);
    });

    test('are not downloaded when the device evaluates them or the server '
        'no longer names them', () async {
      onWidgets = {-14, -99};

      await sync.ensureInitialSync();

      expect(filterRequests(), isEmpty);
    });

    test('lose their download once no widget shows them', () async {
      await sync.ensureInitialSync();
      expect((await overviewSnapshot(-9)).loadedAt, isNotNull);

      onWidgets = {};
      await syncAgain();

      expect(filterRequests(), isEmpty);
      expect((await overviewSnapshot(-9)).loadedAt, isNull);
    });

    test('keep their download when the placed widgets cannot be read, while '
        "the Overview's comes", () async {
      define(-14, inDoing);
      await sync.ensureInitialSync();
      settings = const UserSettings(filterIdUsedOnOverview: -14);
      sync = engine(
        headless: true,
        widgetFilters: () async => throw StateError('no host'),
      );

      await syncAgain();

      expect((await overviewSnapshot(-9)).taskIds, [2]);
      expect((await overviewSnapshot()).taskIds, [3, 2, 1]);
      expect(sync.currentStatus, SyncIdle(lastSyncedAt: now));
    });

    test("come after the Overview's, whose download none can keep "
        'away', () async {
      define(-14, inDoing);
      onWidgets = {-14};
      settings = const UserSettings(filterIdUsedOnOverview: -9);
      client.beforeRequest = (request) async {
        if (request.startsWith('project -14')) {
          throw const NetworkFailure(NetworkProblem.timeout);
        }
      };

      await sync.ensureInitialSync();

      expect((await overviewSnapshot(-9)).taskIds, [2]);
      expect((await overviewSnapshot()).loadedAt, isNull);
    });

    test('are tried one after the other when the server refuses one, but '
        'not without a connection or when it asks to wait', () async {
      client
        ..pseudoProjects = [favorites, doing, urgentOnes]
        ..savedFilterTasks[-3] = {5};
      define(-3, inDoing);
      onWidgets = {-9, -3};
      await sync.ensureInitialSync();
      client.savedFilterTasks
        ..[-9] = {1}
        ..[-3] = {1};
      VikunjaFailure failure = const ServerFailure(500);
      client.beforeRequest = (request) async {
        if (request.startsWith('project -9')) throw failure;
      };

      await syncAgain();

      expect((await overviewSnapshot(-9)).taskIds, [2]);
      expect((await overviewSnapshot(-3)).taskIds, [1]);

      for (failure in const <VikunjaFailure>[
        NetworkFailure(NetworkProblem.unreachable),
        RateLimited(retryAfter: Duration(minutes: 5)),
      ]) {
        await syncAgain();
        expect(filterRequests(), hasLength(1));
      }
      expect((await overviewSnapshot(-9)).taskIds, [2]);
      expect(sync.currentStatus, SyncIdle(lastSyncedAt: now));
    });
  });

  test('a full resync keeps the list preferences and the view '
      'downloads', () async {
    final sync = engine();
    await sync.ensureInitialSync();
    final preferences = LocalListPreferences(db);
    const shown = ViewPreferences(showDone: true);
    await preferences.saveView('view:70', shown);
    await db.listSnapshotsDao.replace('view:70', {1: 1}, loadedAt: now);
    now = now.add(const Duration(hours: 1));

    await sync.fullResync();

    expect(await preferences.watchView('view:70').first, shown);
    expect((await db.listSnapshotsDao.load('view:70')).positions, {1: 1});
  });
}
