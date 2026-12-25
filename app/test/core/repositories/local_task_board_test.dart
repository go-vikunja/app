import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:vikunja_domain/vikunja_domain.dart';
import 'package:vikunja_logic/vikunja_logic.dart';
import 'package:vikunja_mobile/core/db/app_database.dart';
import 'package:vikunja_mobile/core/filters/filter_zone.dart';
import 'package:vikunja_mobile/core/outbox/outbox_sender.dart';
import 'package:vikunja_mobile/core/outbox/task_changes_json.dart';
import 'package:vikunja_mobile/core/repositories/local/local_task_repository.dart';
import 'package:vikunja_mobile/core/repositories/task_lists.dart';
import 'package:vikunja_mobile/core/settings/user_settings_json.dart';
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
  final now = DateTime.utc(2026, 10, 19, 12);
  final monday = DateTime.utc(2026, 10, 12, 9);
  final board = sampleKanbanView(
    id: 80,
    projectId: 7,
    defaultBucketId: 1,
    doneBucketId: 3,
  );
  const todo = Bucket(id: 1, viewId: 80, title: 'To-Do', position: 100);
  const doing = Bucket(id: 2, viewId: 80, title: 'Doing', position: 200);
  const doneBucket = Bucket(id: 3, viewId: 80, title: 'Done', position: 300);
  final tasks = [
    for (var id = 1; id <= 7; id++)
      sampleTask(id: id, title: 'Task $id', projectId: 7, done: id == 7),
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
      sampleProject(id: 7, title: 'Work', views: [board]),
    ];
    await db.projectsDao.upsertAll(projects);
    await db.tasksDao.upsertAll(tasks, syncRunId: 'run');
    read
      ..allProjects = projects
      ..allTasks = tasks
      ..viewBuckets[80] = const [doneBucket, todo, doing]
      ..bucketSlots[80] = {
        1: (bucketId: 1, position: 10),
        2: (bucketId: 1, position: 20),
        3: (bucketId: 1, position: 30),
        4: (bucketId: 1, position: 40),
        5: (bucketId: 1, position: 50),
        6: (bucketId: 2, position: 5),
        7: (bucketId: 3, position: 1),
      };
  });

  List<int> counts(List<Bucket> buckets) => [
    for (final bucket in buckets) bucket.count,
  ];

  test('a refresh syncs, then stores the board: every bucket with its '
      'first page and count', () async {
    await repository.refreshBoard(7, 80);

    expect(sync.refreshCalls, 1);
    expect(read.requests, ['board project 7 view 80 per_page=2']);
    final source = await repository.watchBoard(7, 80).first;
    expect(source.view, board);
    expect([for (final b in source.buckets) b.id], [1, 2, 3]);
    expect(counts(source.buckets), [5, 1, 1]);
    expect(source.snapshot, {
      1: (bucketId: 1, position: 10.0),
      2: (bucketId: 1, position: 20.0),
      6: (bucketId: 2, position: 5.0),
      7: (bucketId: 3, position: 1.0),
    });
    expect(source.loadedAt, now);
    expect(
      [for (final task in source.projectTasks) task.id],
      [7, 6, 5, 4, 3, 2, 1],
      reason: 'the done task the board lists comes along',
    );
  });

  test('the board counts as loaded when its request went out, so what '
      'the server changes meanwhile is newer', () async {
    var clock = now;
    final timed = LocalTaskRepository(
      db,
      sync,
      sender,
      write,
      read: read,
      perPage: 2,
      now: () => clock,
    );
    addTearDown(timed.dispose);
    read.beforeRequest = (request) async {
      if (request.startsWith('board')) {
        clock = now.add(const Duration(minutes: 1));
      }
    };

    await timed.refreshBoard(7, 80);

    expect((await timed.watchBoard(7, 80).first).loadedAt, now);
  });

  test("the page size is the server's, at most 50 per bucket", () async {
    final wide = LocalTaskRepository(
      db,
      sync,
      sender,
      write,
      read: read,
      perPage: 250,
      now: () => now,
    );
    addTearDown(wide.dispose);

    await wide.refreshBoard(7, 80);

    expect(read.requests, ['board project 7 view 80 per_page=50']);
  });

  test('more of a bucket comes page by page, and a refresh downloads again '
      'every page loaded', () async {
    await repository.refreshBoard(7, 80);
    read.requests.clear();

    await repository.loadMoreOfBucket(7, 80, 1);
    await repository.loadMoreOfBucket(7, 80, 1);

    expect(sync.refreshCalls, 1, reason: 'loading more does not sync');
    expect(read.requests, [
      'bucket 1 of view 80 page 2 per_page=2',
      'bucket 1 of view 80 page 3 per_page=2',
    ]);
    var source = await repository.watchBoard(7, 80).first;
    expect([
      for (final MapEntry(:key, :value) in source.snapshot.entries)
        if (value.bucketId == 1) key,
    ], unorderedEquals([1, 2, 3, 4, 5]));

    read
      ..requests.clear()
      ..bucketSlots[80]![8] = (bucketId: 1, position: 1)
      ..allTasks = [...tasks, sampleTask(id: 8, title: 'Task 8', projectId: 7)];
    await repository.refreshBoard(7, 80);

    expect(read.requests, [
      'board project 7 view 80 per_page=2',
      'bucket 1 of view 80 page 2 per_page=2',
      'bucket 1 of view 80 page 3 per_page=2',
    ]);
    source = await repository.watchBoard(7, 80).first;
    expect(source.snapshot.keys, containsAll([8, 1, 2, 3, 4, 5]));
    expect(counts(source.buckets), [6, 1, 1]);
    expect(await db.kanbanDao.loadedPages(80), {1: 3, 2: 1, 3: 1});
  });

  test('a download that read the board before a move was sent cannot '
      'overwrite the one asked for after it', () async {
    await repository.refreshBoard(7, 80);
    await repository.loadMoreOfBucket(7, 80, 1);
    final held = Completer<void>();
    var holding = true;
    read.beforeRequest = (request) async {
      if (holding && request.startsWith('bucket 1')) {
        holding = false;
        await held.future;
      }
    };

    final pull = repository.refreshBoard(7, 80);
    await pumpEventQueue();
    read.bucketSlots[80]![1] = (bucketId: 2, position: 1);
    final followUp = repository.refreshBoard(7, 80);
    await pumpEventQueue();
    held.complete();
    await pull;
    await followUp;

    final source = await repository.watchBoard(7, 80).first;
    expect(source.snapshot[1], (bucketId: 2, position: 1.0));
  });

  test('a download that read the board before a move was sent keeps the '
      'card where the sent move put it', () async {
    await repository.refreshBoard(7, 80);
    await repository.loadMoreOfBucket(7, 80, 1);
    final held = Completer<void>();
    var holding = true;
    read.beforeRequest = (request) async {
      if (holding && request.startsWith('bucket 1')) {
        holding = false;
        await held.future;
      }
    };

    final pull = repository.refreshBoard(7, 80);
    await pumpEventQueue();
    read.bucketSlots[80]![1] = (bucketId: 2, position: 1);
    await db.kanbanDao.applySentPlacements(1, {
      80: const BucketPlacement(bucketId: 2, position: 1),
    });
    held.complete();
    await pull;

    final source = await repository.watchBoard(7, 80).first;
    expect(source.snapshot[1], (bucketId: 2, position: 1.0));
    expect(source.snapshot[2], (bucketId: 1, position: 20.0));
  });

  test('a board download that ends after the view stopped being a board '
      'stores nothing', () async {
    final held = Completer<void>();
    read.beforeRequest = (request) async {
      if (request.startsWith('board')) await held.future;
    };

    final download = repository.refreshBoard(7, 80);
    await pumpEventQueue();
    await db.projectsDao.putView(
      const ProjectView(
        id: 80,
        projectId: 7,
        title: 'Kanban',
        kind: ProjectViewKind.list,
      ),
    );
    held.complete();
    await download;

    final stored = await db.kanbanDao.load(80);
    expect(stored.loadedAt, isNull);
    expect(stored.buckets, isEmpty);
  });

  test('a refresh stops at the pages a bucket still has', () async {
    await repository.refreshBoard(7, 80);
    await repository.loadMoreOfBucket(7, 80, 1);
    await repository.loadMoreOfBucket(7, 80, 1);
    read
      ..requests.clear()
      ..bucketSlots[80]!.removeWhere((id, slot) => id > 2 && id < 6);

    await repository.refreshBoard(7, 80);

    expect(read.requests, ['board project 7 view 80 per_page=2']);
    expect(await db.kanbanDao.loadedPages(80), {1: 1, 2: 1, 3: 1});
  });

  test('loading more of a board never downloaded does nothing', () async {
    await repository.loadMoreOfBucket(7, 80, 1);

    expect(read.requests, isEmpty);
  });

  test("the board's relative dates are rounded in the zone the device's "
      "filters use: the user's time zone setting, else the device's", () async {
    await repository.refreshBoard(7, 80);
    expect(read.buckets.timezones, [deviceLocation().name]);

    await db.syncStateDao.write({
      SyncStateKeys.userSettings: encodeUserSettings(
        const UserSettings(timezone: 'Europe/Berlin'),
      ),
    });
    await repository.refreshBoard(7, 80);
    await repository.loadMoreOfBucket(7, 80, 1);

    expect(read.buckets.timezones.skip(1), ['Europe/Berlin', 'Europe/Berlin']);
  });

  test('a failed sync or download passes through and keeps the previous '
      'board', () async {
    await db.kanbanDao.replaceBoard(
      80,
      buckets: const [todo],
      slots: const {1: (bucketId: 1, position: 1)},
      loadedPages: const {},
      loadedAt: monday,
    );

    sync.error = const ServerFailure(502);
    await expectLater(
      repository.refreshBoard(7, 80),
      throwsA(isA<ServerFailure>()),
    );
    expect(read.requests, isEmpty);

    sync.error = null;
    read.beforeRequest = (_) async =>
        throw const NetworkFailure(NetworkProblem.unreachable);
    await expectLater(
      repository.refreshBoard(7, 80),
      throwsA(isA<NetworkFailure>()),
    );
    await expectLater(
      repository.loadMoreOfBucket(7, 80, 1),
      throwsA(isA<NetworkFailure>()),
    );
    final source = await repository.watchBoard(7, 80).first;
    expect(source.loadedAt, monday);
    expect(source.snapshot, {1: (bucketId: 1, position: 1.0)});
  });

  test('placing a task queues the placement with the done change and the '
      'board shows it at once', () async {
    await repository.refreshBoard(7, 80);
    write.requests.clear();
    sender.pause();

    await repository.placeTask(
      2,
      viewId: 80,
      placement: const BucketPlacement(bucketId: 3, position: 0.5),
      done: true,
    );

    final row = (await db.tasksDao.findRow(2))!;
    expect(
      decodeTaskChanges(row.pendingChanges!),
      const TaskChanges(
        done: true,
        kanban: {80: BucketPlacement(bucketId: 3, position: 0.5)},
      ),
    );
    final source = await repository.watchBoard(7, 80).first;
    expect(source.queued, {
      2: const BucketPlacement(bucketId: 3, position: 0.5),
    });
    expect(source.projectTasks.firstWhere((task) => task.id == 2).done, isTrue);
    expect(write.requests, isEmpty);
  });

  test('undoing a drop into the done column drops the placement, whose '
      'move would mark the task done again', () async {
    await repository.refreshBoard(7, 80);
    sender.pause();
    await repository.placeTask(
      2,
      viewId: 80,
      placement: const BucketPlacement(bucketId: 3, position: 0.5),
      done: true,
    );

    await repository.undoDone(
      (await db.tasksDao.find(2))!,
      places: unknownPlaces,
    );

    final row = (await db.tasksDao.findRow(2))!;
    expect(
      decodeTaskChanges(row.pendingChanges!),
      const TaskChanges(done: false),
    );
    expect((await repository.watchBoard(7, 80).first).queued, isEmpty);
  });

  group('the Undo of what moves a card puts it back', () {
    final daily = sampleTask(
      id: 20,
      title: 'Daily',
      projectId: 7,
      due: monday,
      repeatAfter: const Duration(days: 1),
    ).copyWith(index: 20);
    final plain = tasks[1].copyWith(index: 2);
    // Without a done column.
    final phases = sampleKanbanView(id: 81, projectId: 7, defaultBucketId: 11);
    final list = sampleListView(id: 82, projectId: 7, filter: '');
    final parentList = sampleListView(id: 90, projectId: 6, filter: '');
    final parentBoard = sampleKanbanView(id: 91, projectId: 6);
    final filterList = sampleListView(id: 95, projectId: -2, filter: '');
    final homeBoard = sampleKanbanView(
      id: 83,
      projectId: 8,
      defaultBucketId: 31,
      doneBucketId: 33,
    );
    const inDoing = BucketPlacement(bucketId: 2, position: 5);
    const inPhase = BucketPlacement(bucketId: 12, position: 7);

    setUp(() async {
      final projects = [
        sampleProject(id: 6, title: 'All', views: [parentList, parentBoard]),
        sampleProject(
          id: 7,
          title: 'Work',
          parent: 6,
          views: [board, phases, list],
        ),
        sampleProject(id: 8, title: 'Home', views: [homeBoard]),
        sampleProject(id: -2, title: 'Filter', views: [filterList]),
      ];
      await db.projectsDao.upsertAll(projects);
      await db.tasksDao.upsertAll([plain, daily], syncRunId: 'run');
      read
        ..allProjects = projects
        ..beforeRequest = (_) async {
          read.allTasks = [...write.serverTasks.values];
        };
      for (final view in [board, phases, homeBoard]) {
        write.serverViews[view.id] = view;
        write.kanbanViews[view.id] = (
          defaultBucketId: view.defaultBucketId,
          doneBucketId: view.doneBucketId,
        );
      }
      for (final task in [plain, daily]) {
        write.serverTasks[task.id] = task;
        write.bucketSlots
          ..[80] = {...?write.bucketSlots[80], task.id: _slot(inDoing)}
          ..[81] = {...?write.bucketSlots[81], task.id: _slot(inPhase)};
        write.listPositions
          ..[82] = {...?write.listPositions[82], task.id: 3}
          ..[90] = {...?write.listPositions[90], task.id: 4}
          ..[95] = {...?write.listPositions[95], task.id: 6};
      }
      await db.kanbanDao.replaceBoard(
        80,
        buckets: const [todo, doing, doneBucket],
        slots: write.bucketSlots[80]!,
        loadedPages: const {},
        loadedAt: now,
      );
      await db.kanbanDao.replaceBoard(
        81,
        buckets: const [
          Bucket(id: 11, viewId: 81, title: 'Idea', position: 100),
          Bucket(id: 12, viewId: 81, title: 'Draft', position: 200),
        ],
        slots: write.bucketSlots[81]!,
        loadedPages: const {},
        loadedAt: now,
      );
      for (final viewId in [82, 90, 95]) {
        await db.listSnapshotsDao.replace(
          'view:$viewId',
          write.listPositions[viewId]!,
          loadedAt: now,
        );
      }
    });

    Future<Map<int, BoardSlot>> boardHere(int viewId) async =>
        (await db.kanbanDao.load(viewId)).slots;

    test("a repeating task's Done, on every board", () async {
      final places = await repository.setDone(20, done: true);
      await sender.drain();
      expect(write.bucketSlots[80]![20]!.bucketId, 1);
      expect(write.bucketSlots[81]![20]!.bucketId, 11);

      await repository.undoDone(daily, places: places!);
      await sender.drain();

      expect(write.updates.skip(1), [
        (20, TaskChanges(done: false, dueDate: DateChange.set(monday))),
        (
          20,
          const TaskChanges(
            kanban: {80: inDoing, 81: inPhase},
            restoredViews: {80, 81},
          ),
        ),
      ]);
      expect(write.bucketSlots[80]![20], _slot(inDoing));
      expect(write.bucketSlots[81]![20], _slot(inPhase));
      expect((await boardHere(80))[20], _slot(inDoing));
      expect(write.serverTasks[20]!.done, isFalse);
      expect(write.serverTasks[20]!.dueDate, monday);
      expect(await db.outboxDao.count(), 0);
    });

    test("any other task's Done, only where there is a done column", () async {
      final places = await repository.setDone(2, done: true);
      await sender.drain();
      expect(write.bucketSlots[80]![2]!.bucketId, 3);

      await repository.undoDone(plain, places: places!);
      await sender.drain();

      expect(write.updates.skip(1), const [
        (2, TaskChanges(done: false)),
        (2, TaskChanges(kanban: {80: inDoing}, restoredViews: {80})),
      ]);
      expect(write.bucketSlots[80]![2], _slot(inDoing));
      expect(write.bucketSlots[81]![2], _slot(inPhase));
      expect(write.serverTasks[2]!.done, isFalse);
    });

    test('a Done that also dropped a queued card move', () async {
      sender.pause();
      const review = BucketPlacement(bucketId: 1, position: 9);
      await repository.placeTask(2, viewId: 80, placement: review);
      final places = await repository.setDone(2, done: true);
      await sender.resume();
      await sender.drain();
      expect(write.bucketSlots[80]![2]!.bucketId, 3);

      await repository.undoDone(plain, places: places!);
      await sender.drain();

      expect(write.bucketSlots[80]![2], _slot(review));
    });

    test('but nothing while the Done or the move has not left the device, '
        'as while offline: the web may have changed it since', () async {
      const elsewhere = (bucketId: 1, position: 50.0);
      final friday = monday.add(const Duration(days: 4));
      final online = read.beforeRequest;
      Never offline(_) => throw const NetworkFailure(
        NetworkProblem.unreachable,
        cause: 'Failed host lookup',
      );
      read.beforeRequest = (request) async => offline(request);
      write.beforeRequest = (request) async => offline(request);

      for (final task in [daily, plain]) {
        final places = await repository.setDone(task.id, done: true);
        await sender.sendNow();
        await repository.undoDone(task, places: places!);
      }
      final places = await repository.moveTask(2, projectId: 8);
      await sender.sendNow();
      await repository.undoMove(plain, places: places!);

      write.serverTasks[20] = daily.copyWith(dueDate: friday);
      write.bucketSlots[80] = {2: elsewhere, 20: elsewhere};
      write.listPositions[82]![2] = 60;
      read.beforeRequest = online;
      write.beforeRequest = null;
      await sender.sendNow();

      expect(await db.outboxDao.count(), 0);
      expect(write.serverTasks[20]!.dueDate, friday);
      expect(write.serverTasks[20]!.done, isFalse);
      expect(write.bucketSlots[80], {2: elsewhere, 20: elsewhere});
      expect(write.listPositions[82]![2], 60);
    });

    test('nor over a card move queued since the Done that never left the '
        'device', () async {
      const first = BucketPlacement(bucketId: 11, position: 9);
      const last = BucketPlacement(bucketId: 13, position: 1);
      sender.pause();
      await repository.placeTask(2, viewId: 81, placement: first);
      final places = await repository.setDone(2, done: true);
      await repository.placeTask(2, viewId: 81, placement: last);

      await repository.undoDone(plain, places: places!);

      final row = (await db.tasksDao.findRow(2))!;
      expect(decodeTaskChanges(row.pendingChanges!).kanban, const {81: last});
    });

    test('nor over a card move queued since', () async {
      final places = await repository.setDone(20, done: true);
      await sender.drain();
      sender.pause();
      const since = BucketPlacement(bucketId: 1, position: 2);
      await repository.placeTask(20, viewId: 80, placement: since);

      await repository.undoDone(daily, places: places!);

      final row = (await db.tasksDao.findRow(20))!;
      final pending = decodeTaskChanges(row.pendingChanges!);
      expect(pending.kanban, const {80: since, 81: inPhase});
      expect(pending.restoredViews, const {81});
    });

    test('nor once the task is in another project', () async {
      final places = await repository.setDone(20, done: true);
      await sender.drain();
      await repository.moveTask(20, projectId: 8);
      await sender.drain();

      await repository.undoDone(daily, places: places!);
      await sender.drain();

      expect(write.updates.last.$2.kanban, isNull);
      expect(write.serverTasks[20]!.projectId, 8);
      expect(await db.outboxDao.loadProblems(), isEmpty);
    });

    test('a move to another project, with its places in the lists of the '
        'project and of the one above', () async {
      final places = await repository.moveTask(2, projectId: 8);
      await sender.drain();
      expect(write.bucketSlots[80], isNot(contains(2)));
      expect(write.bucketSlots[83]![2]!.bucketId, 31);
      expect(write.listPositions[82], isNot(contains(2)));

      await repository.undoMove(plain, places: places!);
      await sender.drain();

      expect(write.updates.skip(1), const [
        (2, TaskChanges(projectId: 7, projectBase: 8)),
        (
          2,
          TaskChanges(
            kanban: {80: inDoing, 81: inPhase},
            positions: {82: 3, 90: 4},
            restoredViews: {80, 81, 82, 90},
          ),
        ),
      ]);
      expect(write.serverTasks[2]!.projectId, 7);
      expect(write.bucketSlots[80]![2], _slot(inDoing));
      expect(write.bucketSlots[81]![2], _slot(inPhase));
      expect(write.listPositions[82]![2], 3);
      expect(write.listPositions[90]![2], 4);
      expect((await boardHere(80))[2], _slot(inDoing));
      expect((await db.listSnapshotsDao.load('view:82')).positions[2], 3);
      expect(await db.outboxDao.count(), 0);
    });

    test('a move that has not left the device needs no places', () async {
      sender.pause();
      final places = await repository.moveTask(2, projectId: 8);

      await repository.undoMove(plain, places: places!);

      final pending = decodeTaskChanges(
        (await db.tasksDao.findRow(2))!.pendingChanges!,
      );
      expect(pending.projectId, 7);
      expect(pending.kanban, isNull);
      expect(pending.positions, isNull);
    });

    test('a move, but not into a column that would set back a Done made '
        'since, or a reopening', () async {
      final places = await repository.moveTask(2, projectId: 8);
      await sender.drain();
      await repository.setDone(2, done: true);
      await sender.drain();

      await repository.undoMove(plain, places: places!);
      await sender.drain();

      expect(write.serverTasks[2]!.done, isTrue);
      expect(write.serverTasks[2]!.projectId, 7);
      expect(write.bucketSlots[80]![2]!.bucketId, 3);
      expect(write.bucketSlots[81]![2], _slot(inPhase));

      final done = (await db.tasksDao.find(2))!;
      final doneIn = await repository.moveTask(2, projectId: 8);
      await sender.drain();
      await repository.setDone(2, done: false);
      await sender.drain();

      await repository.undoMove(done, places: doneIn!);
      await sender.drain();

      expect(write.serverTasks[2]!.done, isFalse);
      expect(write.bucketSlots[80]![2]!.bucketId, 1);
    });

    test('a Done, to where the last Done or reopening sent from here had '
        'left it', () async {
      await repository.setDone(20, done: true);
      await repository.setDone(2, done: true);
      await sender.drain();
      expect((await boardHere(80))[20], write.bucketSlots[80]![20]);
      expect((await boardHere(80))[2], write.bucketSlots[80]![2]);
      expect((await boardHere(81))[2], _slot(inPhase));
      await repository.setDone(2, done: false);
      await sender.drain();
      expect((await boardHere(80))[2], write.bucketSlots[80]![2]);
      final dailyBefore = (await db.tasksDao.find(20))!;
      final plainBefore = (await db.tasksDao.find(2))!;
      final dailyIn = await repository.setDone(20, done: true);
      final plainIn = await repository.setDone(2, done: true);
      await sender.drain();

      await repository.undoDone(dailyBefore, places: dailyIn!);
      await repository.undoDone(plainBefore, places: plainIn!);
      await sender.drain();

      expect(write.bucketSlots[80]![20]!.bucketId, 1);
      expect(write.bucketSlots[81]![20]!.bucketId, 11);
      expect(write.bucketSlots[80]![2]!.bucketId, 1);
      expect(await boardHere(80), write.bucketSlots[80]);
    });

    test('a Done whose own Undo and next Done were still queued', () async {
      var places = await repository.setDone(20, done: true);
      await sender.drain();
      sender.pause();
      await repository.undoDone(daily, places: places!);
      places = await repository.setDone(20, done: true);
      await repository.undoDone(daily, places: places!);
      await sender.resume();
      await sender.drain();

      expect(write.bucketSlots[80]![20], _slot(inDoing));
      expect(write.bucketSlots[81]![20], _slot(inPhase));
      expect(write.serverTasks[20]!.dueDate, monday);
    });

    test('a card move queued before a Done or a move that never left the '
        'device', () async {
      const moved = BucketPlacement(bucketId: 1, position: 9);
      sender.pause();
      await repository.placeTask(2, viewId: 80, placement: moved);
      await repository.positionTask(2, viewId: 82, position: 8);
      var places = await repository.setDone(2, done: true);

      await repository.undoDone(plain, places: places!);
      expect(
        decodeTaskChanges((await db.tasksDao.findRow(2))!.pendingChanges!),
        const TaskChanges(done: false, kanban: {80: moved}, positions: {82: 8}),
      );
      places = await repository.moveTask(2, projectId: 8);
      await repository.undoMove(plain, places: places!);
      await sender.resume();
      await sender.drain();

      expect(write.bucketSlots[80]![2], _slot(moved));
      expect(write.listPositions[82]![2], 8);
      expect(write.serverTasks[2]!.projectId, 7);
      expect(write.serverTasks[2]!.done, isFalse);
    });

    test('the column a task was made in, while its create waits', () async {
      sender.pause();
      final id = await repository.createTask(
        const NewTask(projectId: 7, title: 'New'),
      );
      const start = BucketPlacement(bucketId: 2, position: 1);
      await repository.placeTask(id, viewId: 80, placement: start);
      final before = (await db.tasksDao.find(id))!;
      final places = await repository.setDone(id, done: true);
      await repository.undoDone(before, places: places!);
      await sender.resume();
      await sender.drain();

      final serverId = await db.tasksDao.resolveId(id);
      expect(write.bucketSlots[80]![serverId], _slot(start));
      expect(write.serverTasks[serverId]!.done, isFalse);
    });

    test("also when the answer to a repeating task's Done was lost", () async {
      write.afterRequest = (_) {
        write.afterRequest = null;
        throw const NetworkFailure(NetworkProblem.timeout);
      };
      final places = await repository.setDone(20, done: true);
      await sender.drain();
      expect(await db.outboxDao.count(), 1);

      await repository.undoDone(daily, places: places!);
      await sender.sendNow();
      await sender.drain();

      expect(await db.outboxDao.count(), 0);
      expect(write.serverTasks[20]!.dueDate, monday);
      expect(write.bucketSlots[80]![20], _slot(inDoing));
      expect((await boardHere(80))[20], _slot(inDoing));
    });

    test('and the card here follows a Done whose answer was lost', () async {
      write.afterRequest = (_) {
        write.afterRequest = null;
        throw const NetworkFailure(NetworkProblem.timeout);
      };
      await repository.setDone(20, done: true);
      await sender.drain();

      await sender.sendNow();

      expect(await db.outboxDao.count(), 0);
      expect(write.updates, hasLength(1));
      expect((await boardHere(80))[20], write.bucketSlots[80]![20]);
    });

    test('but another Done after the Undo leaves it in the default column, '
        'also without a done column', () async {
      final places = await repository.setDone(20, done: true);
      await sender.drain();
      sender.pause();
      await repository.undoDone(daily, places: places!);
      await repository.setDone(20, done: true);
      await sender.resume();
      await sender.drain();

      expect(write.bucketSlots[80]![20]!.bucketId, 1);
      expect(write.bucketSlots[81]![20]!.bucketId, 11);
      expect((await boardHere(81))[20], write.bucketSlots[81]![20]);
    });

    test('and a refused place neither sends a Done twice nor keeps the other '
        'places out', () async {
      final tuesday = monday.add(const Duration(days: 1));
      write.refusedListViews[90] = const Forbidden();
      final places = await repository.moveTask(20, projectId: 8);
      await sender.drain();
      sender.pause();
      await repository.undoMove(daily, places: places!);
      await repository.setDone(20, done: true);
      await sender.resume();
      await sender.drain();

      expect(await db.outboxDao.count(), 0);
      expect(write.serverTasks[20]!.dueDate, tuesday);
      expect(write.listPositions[82]![20], 3);
      expect((await db.listSnapshotsDao.load('view:82')).positions[20], 3);
      expect(
        (await db.listSnapshotsDao.load('view:90')).positions,
        isNot(contains(20)),
      );
    });

    test('and a column gone from one board does not keep the card out of its '
        'column on another', () async {
      write.serverBuckets[81] = const {
        11: Bucket(id: 11, viewId: 81, title: 'Idea', position: 100),
      };
      final places = await repository.setDone(20, done: true);
      await sender.drain();

      await repository.undoDone(daily, places: places!);
      await sender.drain();

      expect(await db.outboxDao.count(), 0);
      expect(write.bucketSlots[80]![20], _slot(inDoing));
      expect((await boardHere(80))[20], _slot(inDoing));
      expect(write.bucketSlots[81]![20]!.bucketId, 11);
      expect((await boardHere(81))[20], write.bucketSlots[81]![20]);
    });

    for (final (name, refuse) in [
      ('is gone', () => write.serverBuckets[80] = {1: todo, 3: doneBucket}),
      (
        'is full',
        () => write.refusedBuckets[2] = const DomainError(412, code: 10004),
      ),
    ]) {
      test('or leaves it where the server put it, without a problem, when '
          'its column $name', () async {
        final places = await repository.setDone(20, done: true);
        await sender.drain();
        refuse();

        await repository.undoDone(daily, places: places!);
        await sender.drain();

        expect(await db.outboxDao.count(), 0);
        expect(await db.outboxDao.loadProblems(), isEmpty);
        expect(write.serverTasks[20]!.dueDate, monday);
        expect(write.bucketSlots[80]![20]!.bucketId, 1);
        expect((await boardHere(80))[20]!.bucketId, 1);
      });
    }

    test("but the user's own card move into it stays a problem", () async {
      write.serverBuckets[80] = {1: todo, 3: doneBucket};

      await repository.placeTask(
        2,
        viewId: 80,
        placement: const BucketPlacement(bucketId: 2, position: 1),
      );
      await repository.placeTask(
        20,
        viewId: 80,
        placement: const BucketPlacement(bucketId: 2, position: 2),
      );
      write.bucketSlots[80]!.clear();
      await sender.drain();

      expect(await db.outboxDao.loadProblems(), isNotEmpty);
    });

    test("but not a repeating task's on a board without a default column: its "
        'Done leaves the column, which the web may have changed', () async {
      final views = [board, sampleKanbanView(id: 81, projectId: 7), list];
      await db.projectsDao.upsertAll([
        sampleProject(id: 7, title: 'Work', parent: 6, views: views),
      ]);
      write.kanbanViews[81] = (defaultBucketId: 0, doneBucketId: 0);
      final places = await repository.setDone(20, done: true);
      await sender.drain();
      expect((await boardHere(81))[20], write.bucketSlots[81]![20]);
      write.bucketSlots[81]![20] = (bucketId: 11, position: 1);

      await repository.undoDone(daily, places: places!);
      await sender.drain();

      expect(write.bucketSlots[80]![20], _slot(inDoing));
      expect(write.bucketSlots[81]![20], (bucketId: 11, position: 1.0));
    });

    test('and a retry of the places alone, not over what the web changed '
        'after the rest was sent', () async {
      final tuesday = monday.add(const Duration(days: 1));
      var updates = 0;
      Future<void> cutBeforePlaces(String request) async {
        if (request.startsWith('update ') && ++updates == 2) {
          throw const NetworkFailure(NetworkProblem.timeout);
        }
      }

      var places = await repository.setDone(20, done: true);
      await sender.drain();
      write.beforeRequest = cutBeforePlaces;
      await repository.undoDone(daily, places: places!);
      await sender.drain();
      expect(write.serverTasks[20]!.dueDate, monday);
      expect((await db.tasksDao.find(20))!.dueDate, monday);
      write.serverTasks[20] = write.serverTasks[20]!.copyWith(dueDate: tuesday);
      await sender.sendNow();

      expect(write.serverTasks[20]!.dueDate, tuesday);
      expect(write.bucketSlots[80]![20], _slot(inDoing));
      expect((await boardHere(80))[20], _slot(inDoing));

      write.beforeRequest = null;
      places = await repository.moveTask(2, projectId: 8);
      await sender.drain();
      updates = 0;
      write.beforeRequest = cutBeforePlaces;
      await repository.undoMove(plain, places: places!);
      await sender.drain();
      expect(write.serverTasks[2]!.projectId, 7);
      write.serverTasks[2] = write.serverTasks[2]!.copyWith(title: 'Web');
      await sender.sendNow();

      expect(write.updates.last.$2.projectId, isNull);
      expect(write.bucketSlots[80]![2], _slot(inDoing));
      expect(write.listPositions[82]![2], 3);
      expect((await db.tasksDao.find(2))!.title, 'Web');
      expect(await db.outboxDao.count(), 0);
    });

    test('a board read before a Done or a move and stored after it counts '
        'the cards where they went', () async {
      read
        ..viewBuckets[80] = const [todo, doing, doneBucket]
        ..bucketSlots[80] = {...write.bucketSlots[80]!};
      final link = read.beforeRequest!;
      final held = Completer<void>();
      final reached = Completer<void>();
      read.beforeRequest = (request) async {
        if (!request.startsWith('board ')) return await link(request);
        reached.complete();
        await held.future;
        read.allTasks = [plain, daily];
      };
      final download = repository.refreshBoard(7, 80);
      await reached.future;
      await repository.setDone(2, done: true);
      await repository.moveTask(20, projectId: 8);
      await sender.drain();
      held.complete();
      await download;

      expect(await boardHere(80), {2: write.bucketSlots[80]![2]});
      expect(counts(await db.kanbanDao.buckets(80)), [0, 0, 1]);
    });

    test('a board read after a task was moved into its project, but before '
        'that is stored here, shows the card', () async {
      const inbox = Bucket(id: 31, viewId: 83, title: 'Inbox', position: 1);
      read.viewBuckets[83] = const [inbox];
      final link = read.beforeRequest!;
      final held = Completer<void>();
      final reached = Completer<void>();
      read.beforeRequest = (request) async {
        if (!request.startsWith('board ')) return await link(request);
        reached.complete();
        await held.future;
        read
          ..allTasks = [write.serverTasks[2]!]
          ..bucketSlots[83] = write.bucketSlots[83]!;
      };
      final download = repository.refreshBoard(8, 83);
      await reached.future;
      await repository.moveTask(2, projectId: 8);
      await sender.drain();
      held.complete();
      await download;

      expect(await boardHere(83), {2: write.bucketSlots[83]![2]});
      expect(counts(await db.kanbanDao.buckets(83)), [1]);
    });

    test('a board read after a Done, with the card on a page not read, counts '
        'it once', () async {
      final others = [
        for (var id = 31; id <= 33; id++)
          sampleTask(id: id, title: 'Task $id', projectId: 7, done: true),
      ];
      read.viewBuckets[80] = const [todo, doing, doneBucket];
      final link = read.beforeRequest!;
      final held = Completer<void>();
      final reached = Completer<void>();
      read.beforeRequest = (request) async {
        if (!request.startsWith('board ')) return await link(request);
        reached.complete();
        await held.future;
        read
          ..allTasks = [...others, write.serverTasks[2]!]
          ..bucketSlots[80] = {
            for (final task in others)
              task.id: (bucketId: 3, position: task.id.toDouble()),
            2: write.bucketSlots[80]![2]!,
          };
      };
      final download = repository.refreshBoard(7, 80);
      await reached.future;
      await repository.setDone(2, done: true);
      await sender.drain();
      held.complete();
      await download;

      expect((await boardHere(80)).keys, unorderedEquals([31, 32, 2]));
      expect(counts(await db.kanbanDao.buckets(80)), [0, 0, 4]);
    });

    test('and a change that finds no task answers no places', () async {
      expect(await repository.moveTask(99, projectId: 8), isNull);
      expect(await db.outboxDao.count(), 0);
    });
  });

  test('a task whose move into the project is not sent yet is marked as '
      'moved here', () async {
    await db.projectsDao.upsertAll([sampleProject(id: 8, title: 'Home')]);
    await db.tasksDao.upsertAll([
      sampleTask(id: 20, title: 'Elsewhere', projectId: 8, done: true),
    ], syncRunId: 'run');
    await repository.refreshBoard(7, 80);
    sender.pause();

    await repository.updateTask(20, const TaskChanges(projectId: 7));

    final source = await repository.watchBoard(7, 80).first;
    expect(source.movedHere, {20});
    expect(source.projectTasks.map((task) => task.id), contains(20));
  });

  test('the tasks whose done change is not sent yet are named, a title '
      'that reads "done" is not one', () async {
    await repository.refreshBoard(7, 80);
    sender.pause();

    await repository.updateTask(7, const TaskChanges(done: false));
    await repository.updateTask(1, const TaskChanges(title: 'done'));

    final source = await repository.watchBoard(7, 80).first;
    expect(source.queuedDoneChanges, {7});
    final reopened = buildBoard(
      view: board,
      buckets: source.buckets,
      snapshot: source.snapshot,
      loadedAt: source.loadedAt,
      projectTasks: source.projectTasks,
      queued: source.queued,
      queuedDoneChanges: source.queuedDoneChanges,
    ).firstWhere((column) => column.tasks.any((task) => task.id == 7));
    expect(reopened.bucket.id, todo.id);
  });
}

BoardSlot _slot(BucketPlacement placement) =>
    (bucketId: placement.bucketId, position: placement.position!);
