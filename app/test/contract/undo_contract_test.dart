// HTML fixtures are concatenated without whitespace on purpose.
// ignore_for_file: missing_whitespace_between_adjacent_strings

@Tags(['contract'])
@Timeout(Duration(minutes: 8))
library;

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vikunja_api/vikunja_api.dart';
import 'package:vikunja_domain/vikunja_domain.dart';
import 'package:vikunja_logic/vikunja_logic.dart';
import 'package:vikunja_mobile/core/db/app_database.dart';
import 'package:vikunja_mobile/core/outbox/outbox_sender.dart';
import 'package:vikunja_mobile/core/repositories/local/local_task_repository.dart';
import 'package:vikunja_mobile/core/repositories/task_lists.dart';
import 'package:vikunja_mobile/core/sync/sync_engine_impl.dart';

import '../helpers/test_database.dart';
import 'helpers.dart';

const _day = Duration(days: 1);

/// The writes are paced, so the SQLite server keeps up with the files
/// running in parallel.
Future<void> _pace() => Future<void>.delayed(const Duration(milliseconds: 500));

void main() {
  group(
    'Done and its Undo against the local Docker server',
    skip: contractSkip,
    () {
      late Dio dio;
      late ServerConnection connection;
      late TestUser user;
      late Seeder seeder;
      late int projectId;
      late int otherProjectId;
      late int listId;
      late int boardId;
      late int todoId;
      late int doingId;
      late int doneId;
      final today = DateTime.now().toUtc();
      final due = DateTime.utc(today.year, today.month, today.day + 2, 9);

      setUpAll(() async {
        dio = contractDio();
        connection = await DioServerConnector(dio)
            .connect('http://localhost:$contractServerPort');
        user = await registerAndLogin(dio, connection);
        seeder = Seeder(dio, connection, user);
        projectId = await seeder.create('/projects', {'title': 'Undo'});
        await _pace();
        otherProjectId = await seeder.create('/projects', {'title': 'Other'});
        await _pace();
        final views =
            ((await seeder.get('/projects/$projectId'))['views']!
                    as List<Object?>)
                .cast<Map<String, Object?>>();
        listId =
            views.firstWhere((view) => view['view_kind'] == 'list')['id']!
                as int;
        final board = views.firstWhere((view) => view['view_kind'] == 'kanban');
        boardId = board['id']! as int;
        todoId = board['default_bucket_id']! as int;
        doneId = board['done_bucket_id']! as int;
        final buckets =
            (await seeder.get(
                  '/projects/$projectId/views/$boardId/buckets',
                ))['items']!
                as List<Object?>;
        doingId = buckets
            .cast<Map<String, Object?>>()
            .map((bucket) => bucket['id']! as int)
            .firstWhere((id) => id != todoId && id != doneId);
      });

      tearDownAll(() => dio.close(force: true));

      for (final apiVersion in contractApiVersions) {
        group('over ${apiVersion.pathSegment}', () {
          late AppDatabase db;
          late VikunjaReadClient reads;
          late VikunjaWriteClient writes;
          late OutboxSender sender;
          late LocalTaskRepository tasks;

          setUpAll(() async {
            final only = onlyApiVersion(connection, apiVersion);
            final authenticated = createAuthenticatedDio(
              base: dio,
              connection: only,
              tokens: StaticJwt(user.jwt),
            );
            reads = createReadClient(dio: authenticated, connection: only);
            writes = createWriteClient(dio: authenticated, connection: only);
            db = testDatabase();
            final engine = DefaultSyncEngine(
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
            );
            addTearDown(tasks.dispose);
            await engine.ensureInitialSync();
          });

          Future<void> sendAll() async {
            for (var attempt = 1; ; attempt++) {
              final blocked = await tasks.sendPendingChanges();
              await sender.followUpSync;
              if (blocked == null) break;
              if (attempt == 5) fail('the outbox stays blocked by $blocked');
              await Future<void>.delayed(Duration(seconds: attempt));
            }
            expect(await db.outboxDao.loadProblems(), isEmpty);
            await _pace();
          }

          Future<Task> create(NewTask task) async {
            final localId = await tasks.createTask(task);
            await sendAll();
            return (await db.tasksDao.find(
              await db.tasksDao.resolveId(localId),
            ))!;
          }

          /// Queued while paused, so that they merge into one op.
          Future<void> together(List<Future<void> Function()> writes) async {
            sender.pause();
            for (final write in writes) {
              await write();
            }
            expect(await db.outboxDao.count(), 1);
            await sender.resume();
            await sendAll();
          }

          Future<BoardSlot?> storedSlotOf(int taskId) async =>
              (await db.kanbanDao.load(boardId)).slots[taskId];

          Future<BoardSlot> slotOf(int taskId) async {
            await tasks.refreshBoard(projectId, boardId);
            return (await db.kanbanDao.load(boardId)).slots[taskId]!;
          }

          Future<double?> listPositionOf(int taskId) async {
            await tasks.refreshProjectList(projectId, viewId: listId);
            return (await db.listSnapshotsDao.load('view:$listId'))
                .positions[taskId];
          }

          test('dates and reminders edited while a Done waits count for the '
              'occurrence it marks done', () async {
            final task = await create(
              NewTask(
                projectId: projectId,
                title: 'Moved, then done',
                dueDate: due,
                repeatAfter: _day,
              ),
            );
            final later = due.add(const Duration(days: 3));
            final reminder = later.subtract(const Duration(hours: 1));

            await together([
              () => tasks.updateTask(
                task.id,
                TaskChanges(
                  dueDate: DateChange.set(later),
                  reminders: [TaskReminder(reminder: reminder)],
                ),
              ),
              () => tasks.setDone(task.id, done: true),
            ]);

            for (final after in [
              await reads.tasks.read(task.id),
              (await db.tasksDao.find(task.id))!,
            ]) {
              expect(after.done, isFalse);
              expect(after.dueDate, later.add(_day));
              expect(after.reminders.single.reminder, reminder.add(_day));
            }
          });

          test('a repeat set or removed while a Done waits decides whether '
              'the task comes back', () async {
            final once = await create(
              NewTask(projectId: projectId, title: 'Now daily', dueDate: due),
            );
            final daily = await create(
              NewTask(
                projectId: projectId,
                title: 'Now once',
                dueDate: due,
                repeatAfter: _day,
              ),
            );

            await together([
              () => tasks.updateTask(
                once.id,
                const TaskChanges(repeatAfter: _day),
              ),
              () => tasks.setDone(once.id, done: true),
            ]);
            await together([
              () => tasks.updateTask(
                daily.id,
                const TaskChanges(repeatAfter: Duration.zero),
              ),
              () => tasks.setDone(daily.id, done: true),
            ]);

            final back = await reads.tasks.read(once.id);
            expect(back.done, isFalse);
            expect(back.dueDate, due.add(_day));
            final finished = await reads.tasks.read(daily.id);
            expect(finished.done, isTrue);
            expect(finished.dueDate, due);
            expect((await db.tasksDao.find(daily.id))!.done, isTrue);
          });

          test("the Undo of a repeating task's Done brings back its checklist "
              'and its card', () async {
            const ticked =
                '<ul data-type="taskList">'
                '<li data-checked="true" data-type="taskItem"><label>'
                '<input type="checkbox" checked="checked"><span></span></label>'
                '<div><p>Water</p></div></li>'
                '<li data-checked="false" data-type="taskItem"><label>'
                '<input type="checkbox"><span></span></label>'
                '<div><p>Prune</p></div></li></ul>';
            final task = await create(
              NewTask(
                projectId: projectId,
                title: 'Daily with a list',
                description: ticked,
                dueDate: due,
                repeatAfter: _day,
              ),
            );
            await tasks.placeTask(
              task.id,
              viewId: boardId,
              placement: BucketPlacement(bucketId: doingId, position: 4242),
            );
            await sendAll();
            final slot = await slotOf(task.id);
            expect(slot.bucketId, doingId);
            final previous = (await db.tasksDao.find(task.id))!;
            final before = previous.description;
            expect(checklistStatistics(before).checked, 1);

            final places = await tasks.setDone(task.id, done: true);
            await sendAll();
            final next = await reads.tasks.read(task.id);
            expect(next.dueDate, due.add(_day));
            if (connection.info.version!.isAtLeast(2, 4)) {
              expect(next.description, withoutChecklistTicks(before));
            }
            final stored = await storedSlotOf(task.id);
            expect(stored!.bucketId, todoId);
            expect(await slotOf(task.id), stored);

            await tasks.undoDone(previous, places: places!);
            await sendAll();

            final undone = await reads.tasks.read(task.id);
            expect(undone.done, isFalse);
            expect(undone.dueDate, due);
            expect(undone.description, before);
            expect((await db.tasksDao.find(task.id))!.description, before);
            expect(await slotOf(task.id), slot);
          });

          test("the Undo of a Done and of a move brings back any other task's "
              'column and place in the list', () async {
            final task = await create(
              NewTask(projectId: projectId, title: 'Goes and comes back'),
            );
            await tasks.placeTask(
              task.id,
              viewId: boardId,
              placement: BucketPlacement(bucketId: doingId, position: 777),
            );
            await tasks.positionTask(task.id, viewId: listId, position: 888);
            await sendAll();
            final slot = await slotOf(task.id);
            expect(slot.bucketId, doingId);
            final position = await listPositionOf(task.id);
            expect(position, isNotNull);

            var places = await tasks.setDone(task.id, done: true);
            await sendAll();
            final stored = await storedSlotOf(task.id);
            expect(stored!.bucketId, doneId);
            expect(await slotOf(task.id), stored);
            await tasks.undoDone(task, places: places!);
            await sendAll();
            expect(await slotOf(task.id), slot);
            expect((await reads.tasks.read(task.id)).done, isFalse);

            places = await tasks.moveTask(task.id, projectId: otherProjectId);
            await sendAll();
            expect((await reads.tasks.read(task.id)).projectId, otherProjectId);
            expect(await storedSlotOf(task.id), isNull);
            await tasks.undoMove(task, places: places!);
            await sendAll();

            expect((await reads.tasks.read(task.id)).projectId, projectId);
            expect(await slotOf(task.id), slot);
            expect(await listPositionOf(task.id), position);
          });

          test('an Undo leaves the card where the server put it when its old '
              'column is gone or full', () async {
            Future<Task> cardIn(int bucketId, String title) async {
              final task = await create(
                NewTask(
                  projectId: projectId,
                  title: title,
                  dueDate: due,
                  repeatAfter: _day,
                ),
              );
              await tasks.placeTask(
                task.id,
                viewId: boardId,
                placement: BucketPlacement(bucketId: bucketId),
              );
              await sendAll();
              expect((await slotOf(task.id)).bucketId, bucketId);
              return task;
            }

            final gone = await writes.buckets.create(
              projectId,
              boardId,
              title: 'Gone',
            );
            final small = await writes.buckets.create(
              projectId,
              boardId,
              title: 'Small',
              limit: 1,
            );
            for (final bucket in [gone, small]) {
              final task = await cardIn(bucket.id, 'Was in ${bucket.title}');
              final places = await tasks.setDone(task.id, done: true);
              await sendAll();
              if (bucket == gone) {
                await writes.buckets.delete(projectId, boardId, gone.id);
              } else {
                await cardIn(small.id, 'Took the place');
              }

              await tasks.undoDone(task, places: places!);
              await sendAll();

              expect((await reads.tasks.read(task.id)).dueDate, due);
              expect((await storedSlotOf(task.id))!.bucketId, todoId);
              expect((await slotOf(task.id)).bucketId, todoId);
            }
          });
        });
      }
    },
  );
}
