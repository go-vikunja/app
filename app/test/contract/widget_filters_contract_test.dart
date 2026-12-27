@Tags(['contract'])
@Timeout(Duration(minutes: 4))
library;

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vikunja_api/vikunja_api.dart';
import 'package:vikunja_domain/vikunja_domain.dart';
import 'package:vikunja_mobile/core/sync/saved_filters.dart';
import 'package:vikunja_mobile/core/sync/sync_engine_impl.dart';

import '../helpers/test_database.dart';
import 'helpers.dart';

void main() {
  group(
    'saved filters on widgets against the local Docker server',
    skip: contractSkip,
    () {
      late Dio dio;
      late ServerConnection connection;
      late TestUser user;
      late Seeder seeder;
      late int pseudoId;
      late int first;
      late int second;

      Future<T> paced<T>(Future<T> Function() write) async {
        await Future<void>.delayed(const Duration(milliseconds: 500));
        return await write();
      }

      setUpAll(() async {
        dio = contractDio();
        connection = await DioServerConnector(dio)
            .connect('http://localhost:$contractServerPort');
        user = await registerAndLogin(dio, connection);
        seeder = Seeder(dio, connection, user);

        final projectId = await paced(
          () => seeder.create('/projects', {'title': 'Columns'}),
        );
        final kanban =
            ((await seeder.get('/projects/$projectId'))['views']!
                    as List<Object?>)
                .cast<Map<String, Object?>>()
                .firstWhere((view) => view['view_kind'] == 'kanban');
        final kanbanId = kanban['id']! as int;
        final doingId =
            ((await seeder.get(
                      '/projects/$projectId/views/$kanbanId/buckets',
                    ))['items']!
                    as List<Object?>)
                .cast<Map<String, Object?>>()
                .map((bucket) => bucket['id']! as int)
                .firstWhere(
                  (id) =>
                      id != kanban['default_bucket_id'] &&
                      id != kanban['done_bucket_id'],
                );

        Future<int> task(String title, {String? due}) => paced(
          () => seeder.create('/projects/$projectId/tasks', {
            'title': title,
            'due_date': ?due,
          }),
        );
        await task('To do');
        first = await task('Doing, undated');
        second = await task('Doing, due', due: '2027-03-01T10:00:00Z');
        for (final id in [first, second]) {
          await paced(
            () => seeder.put(
              '/projects/$projectId/views/$kanbanId/buckets/$doingId/tasks',
              {'task_id': id},
            ),
          );
        }
        final filterId = await paced(
          () => seeder.create('/filters', {
            'title': 'Doing',
            'filters': {
              'filter': 'bucket_id = $doingId',
              'filter_include_nulls': false,
            },
          }),
        );
        pseudoId = -filterId - 1;
      });

      tearDownAll(() => dio.close(force: true));

      for (final apiVersion in contractApiVersions) {
        test('over ${apiVersion.pathSegment} the sync downloads the open tasks '
            'of one by column, which the device cannot evaluate', () async {
          final only = onlyApiVersion(connection, apiVersion);
          final authenticated = createAuthenticatedDio(
            base: dio,
            connection: only,
            tokens: StaticJwt(user.jwt),
          );
          final db = testDatabase();
          final engine = DefaultSyncEngine(
            db: db,
            client: createReadClient(dio: authenticated, connection: only),
            perPage: only.info.maxItemsPerPage,
            currentUser: AccountApi(
              authenticated,
              only,
            ).currentUserWithSettings,
            widgetFilters: () async => {pseudoId},
          );
          addTearDown(engine.dispose);

          await engine.ensureInitialSync();

          final list = await db.tasksDao.loadOpenTasksInList(
            shownFilterSnapshotKey(pseudoId),
          );
          expect([for (final task in list.tasks) task.id], [second, first]);
        });
      }
    },
  );
}
