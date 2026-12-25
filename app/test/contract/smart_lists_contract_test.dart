@Tags(['contract'])
@Timeout(Duration(minutes: 6))
library;

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vikunja_api/vikunja_api.dart';
import 'package:vikunja_domain/vikunja_domain.dart';
import 'package:vikunja_mobile/core/db/app_database.dart';
import 'package:vikunja_mobile/core/outbox/outbox_sender.dart';
import 'package:vikunja_mobile/core/repositories/local/local_project_repository.dart';
import 'package:vikunja_mobile/core/repositories/local/local_task_repository.dart';
import 'package:vikunja_mobile/core/repositories/task_lists.dart';
import 'package:vikunja_mobile/core/settings/user_settings_json.dart';
import 'package:vikunja_mobile/core/sync/list_downloads.dart';
import 'package:vikunja_mobile/core/sync/saved_filters.dart';
import 'package:vikunja_mobile/core/sync/sync_checkpoint.dart';
import 'package:vikunja_mobile/core/sync/sync_engine_impl.dart';

import '../helpers/test_database.dart';
import 'helpers.dart';

const _zone = 'Europe/Berlin';

List<int> _ids(Iterable<Task> tasks) => [for (final task in tasks) task.id];

void main() {
  group('smart lists against the local Docker server', skip: contractSkip, () {
    late Dio dio;
    late ServerConnection connection;
    late TestUser user;
    late Seeder seeder;
    late int soonPseudoId;
    late int mineAllPseudoId;
    late int mineByWordsPseudoId;
    late int myOpenTasksPseudoId;
    late List<int> mineOpen;
    // The most recently done first, the one without a done_at last.
    late List<int> mineDone;
    late int notMine;
    late int archivedFavorite;

    Future<List<Map<String, Object?>>> v2Items(
      String path,
      Map<String, Object> query,
    ) async {
      return await rawItems(dio, connection, user, path, query);
    }

    Future<List<int>> serverOpenTasks(int projectId) async => [
      for (final item in await v2Items('/projects/$projectId/tasks', {
        'filter': 'done = false',
        'filter_timezone': _zone,
        'sort_by': ['due_date', 'priority', 'id'],
        'order_by': ['asc', 'desc', 'desc'],
        'per_page': '50',
      }))
        item['id']! as int,
    ];

    Future<List<int>> serverTasks(int projectId) async => [
      for (final item in await v2Items('/projects/$projectId/tasks', {
        'filter_timezone': _zone,
        'per_page': '50',
      }))
        item['id']! as int,
    ];

    Future<T> paced<T>(Future<T> Function() write) async {
      await Future<void>.delayed(const Duration(milliseconds: 500));
      return await write();
    }

    Future<int> task(
      int projectId,
      String title, [
      Map<String, Object?>? more,
    ]) => paced(
      () => seeder.create('/projects/$projectId/tasks', {
        'title': title,
        ...?more,
      }),
    );

    Future<void> assignMe(int taskId) => paced(
      () => seeder.post('/tasks/$taskId/assignees', {'user_id': user.id}),
    );

    setUpAll(() async {
      dio = contractDio();
      connection = await DioServerConnector(dio)
          .connect('http://localhost:$contractServerPort');
      user = await registerAndLogin(dio, connection);
      seeder = Seeder(dio, connection, user);
      await ensureMyOpenTasks(seeder, user);
      final now = DateTime.now().toUtc();
      String due(Duration offset) => now.add(offset).toIso8601String();

      final smartId = await paced(
        () => seeder.create('/projects', {'title': 'Smart'}),
      );
      final archiveId = await paced(
        () => seeder.create('/projects', {'title': 'Archive'}),
      );
      final soon = await task(smartId, 'Mine soon', {
        'due_date': due(const Duration(hours: 2)),
      });
      final later = await task(smartId, 'Mine in 3 days', {
        'due_date': due(const Duration(days: 3)),
      });
      final important = await task(smartId, 'Mine undated', {'priority': 4});
      final undated = await task(smartId, 'Mine undated');
      final done = await task(smartId, 'Mine done', {'done': true});
      final doneFirst = await task(smartId, 'Mine done first');
      final doneLast = await task(smartId, 'Mine done last');
      await task(smartId, 'In 10 days', {
        'due_date': due(const Duration(days: 10)),
      });
      notMine = await task(smartId, 'Not mine', {
        'due_date': due(const Duration(hours: 1)),
      });
      for (final id in [
        soon,
        later,
        important,
        undated,
        done,
        doneFirst,
        doneLast,
      ]) {
        await assignMe(id);
      }
      // Marked done by an update, a second apart, so they have a done_at
      // (one created done has none).
      await paced(() => seeder.patch('/tasks/$doneFirst', {'done': true}));
      await Future<void>.delayed(const Duration(milliseconds: 1500));
      await paced(() => seeder.patch('/tasks/$doneLast', {'done': true}));
      mineOpen = [soon, later, important, undated];
      mineDone = [doneLast, doneFirst, done];
      archivedFavorite = await task(archiveId, 'Archived favourite', {
        'is_favorite': true,
      });
      await paced(
        () => seeder.patch('/projects/$archiveId', {'is_archived': true}),
      );

      final filterId = await paced(
        () => seeder.create('/filters', {
          'title': 'Due this week or so',
          'filters': {
            'filter': 'done = false && due_date < now/d+7d',
            'filter_include_nulls': false,
          },
          'is_favorite': true,
        }),
      );
      soonPseudoId = -filterId - 1;
      final mineAllId = await paced(
        () => seeder.create('/filters', {
          'title': 'Mine, done ones too',
          'filters': {
            'filter': 'assignees in ${user.username}',
            'filter_include_nulls': false,
          },
        }),
      );
      mineAllPseudoId = -mineAllId - 1;
      // The web stores plain words in the search, as `s`.
      final mineByWordsId = await paced(
        () => seeder.create('/filters', {
          'title': 'Mine, by words',
          'filters': {
            'filter': 'assignees in ${user.username}',
            'filter_include_nulls': false,
            's': 'undated',
          },
        }),
      );
      mineByWordsPseudoId = -mineByWordsId - 1;
      final projects = await v2Items('/projects', {'per_page': '50'});
      myOpenTasksPseudoId = projects
          .where((project) => project['title'] == 'My Open Tasks')
          .map((project) => project['id']! as int)
          .single;

      // The web's way since 2.x: a merge patch of the changed keys only.
      await paced(
        () => seeder.patch('/user/settings/general', {
          'timezone': _zone,
          'frontend_settings': {
            'date_display': 'yyyy/mm/dd',
            'time_format': '12h',
            'color_schema': 'light',
            'default_view': 'list',
          },
        }),
      );
    });

    tearDownAll(() => dio.close(force: true));

    for (final apiVersion in contractApiVersions) {
      group('synced over ${apiVersion.pathSegment}', () {
        late AppDatabase db;
        late VikunjaReadClient reads;
        late DefaultSyncEngine engine;
        late OutboxSender sender;
        late LocalTaskRepository tasks;
        late LocalProjectRepository projects;

        setUpAll(() async {
          final only = onlyApiVersion(connection, apiVersion);
          final authenticated = createAuthenticatedDio(
            base: dio,
            connection: only,
            tokens: StaticJwt(user.jwt),
          );
          reads = createReadClient(dio: authenticated, connection: only);
          final writes = createWriteClient(
            dio: authenticated,
            connection: only,
          );
          db = testDatabase();
          engine = DefaultSyncEngine(
            db: db,
            client: reads,
            perPage: only.info.maxItemsPerPage,
            currentUser: AccountApi(
              authenticated,
              only,
            ).currentUserWithSettings,
          );
          addTearDown(engine.dispose);
          sender = OutboxSender(
            db: db,
            writeClient: writes,
            readClient: reads,
            sync: engine,
          );
          addTearDown(sender.dispose);
          tasks = LocalTaskRepository(
            db,
            engine,
            sender,
            writes,
            read: reads,
            perPage: only.info.maxItemsPerPage,
            serverVersion: only.info.version,
          );
          addTearDown(tasks.dispose);
          projects = LocalProjectRepository(
            db,
            engine,
            writes,
            readProject: reads.projects.read,
            readTask: reads.tasks.read,
            sendQueue: () async => null,
          );
          addTearDown(projects.dispose);
          await engine.ensureInitialSync();
        });

        test('the display settings the web saved are stored', () async {
          final settings = decodeUserSettings(
            (await db.syncStateDao.readAll())[SyncStateKeys.userSettings],
          );

          expect(settings.dateDisplay, DateDisplay.yearMonthDaySlashed);
          expect(settings.timeFormat, TimeFormat.twelveHour);
          expect(settings.colorSchema, ColorSchema.light);
          expect(settings.defaultViewKind, ProjectViewKind.list);
          expect(settings.timezone, _zone);
        });

        test('the saved filters come by title with their favourite '
            'flag', () async {
          final filters = await projects.watchSavedFilters().first;

          expect(
            [for (final filter in filters) filter.projectId],
            [
              soonPseudoId,
              mineByWordsPseudoId,
              mineAllPseudoId,
              myOpenTasksPseudoId,
            ],
          );
          expect(
            [for (final filter in filters) filter.isFavorite],
            [true, false, false, false],
          );
        });

        test("a saved filter's tasks match the server's, relative dates "
            'included', () async {
          for (final (pseudoId, expected) in [
            (myOpenTasksPseudoId, mineOpen),
            (soonPseudoId, [notMine, mineOpen[0], mineOpen[1]]),
          ]) {
            await tasks.refreshSavedFilter(pseudoId);
            final list = await tasks.watchSavedFilterTasks(pseudoId).first;

            // The sync read the definitions, so the device evaluates them.
            expect(list.evaluation, FilterEvaluation.local);
            expect(_ids(list.tasks), await serverOpenTasks(pseudoId));
            expect(_ids(list.tasks), expected);
          }
        });

        test('a saved filter without done = false lists the done tasks it '
            "matches, as the server's list of it does", () async {
          await tasks.refreshSavedFilter(mineAllPseudoId);
          final list = await tasks.watchSavedFilterTasks(mineAllPseudoId).first;

          expect(list.evaluation, FilterEvaluation.local);
          expect(list.includesDone, isTrue);
          expect(list.omitsDoneTasks, isFalse);
          final server = await serverTasks(mineAllPseudoId);
          expect(server, containsAll(mineDone));
          expect(_ids(list.tasks), unorderedEquals(server));
          expect(_ids(list.tasks), [...mineOpen, ...mineDone]);
        });

        test("a saved filter's stored search narrows its tasks down from "
            "2.9, as the server's list of it does", () async {
          await tasks.refreshSavedFilter(mineByWordsPseudoId);
          final list = await tasks
              .watchSavedFilterTasks(mineByWordsPseudoId)
              .first;

          expect(list.evaluation, FilterEvaluation.local);
          expect(
            _ids(list.tasks),
            unorderedEquals(await serverTasks(mineByWordsPseudoId)),
          );
          expect(
            _ids(list.tasks),
            connection.info.version!.isAtLeast(2, 9)
                ? [mineOpen[2], mineOpen[3]]
                : [...mineOpen, ...mineDone],
          );
        });

        test("a saved filter's download, as the app asks for it, comes open "
            'tasks first, then the most recently done, across pages; the '
            'list built from it orders them like the evaluation', () async {
          await downloadSavedFilter(
            db: db,
            client: reads,
            perPage: 2,
            pseudoProjectId: mineAllPseudoId,
            now: DateTime.now,
          );
          final key = savedFilterSnapshotKey(mineAllPseudoId);
          final downloaded = (await db.listSnapshotsDao.load(key))
              .positions
              .keys
              .toList();

          expect(downloaded.take(mineOpen.length), unorderedEquals(mineOpen));
          expect(downloaded.skip(mineOpen.length), mineDone);
          final listed = await db.tasksDao.loadTasksInList(
            key,
            doneLimit: SavedFilterTasks.doneLimit,
          );
          expect(_ids(listed.tasks), [...mineOpen, ...mineDone]);
          expect(listed.omitsDoneTasks, isFalse);
        });

        test('a task marked as favourite here is a favourite on the server '
            'too; archived projects stay out here', () async {
          await tasks.setFavorite(notMine, favorite: true);
          expect(await tasks.sendPendingChanges(), isNull);
          await engine.refresh();

          final favorites = await tasks.watchFavoriteTasks().first;
          final server = await serverOpenTasks(Project.favoritesId);

          expect(_ids(favorites), [notMine]);
          // The server's Favorites keep archived projects' tasks; the app
          // leaves them out like its Overview.
          expect(server, [notMine, archivedFavorite]);
          expect(
            (await db.syncStateDao.readAll())[SyncStateKeys.savedFilters],
            isNot(contains('"project_id":-1,')),
          );
        });
      });
    }
  });
}
