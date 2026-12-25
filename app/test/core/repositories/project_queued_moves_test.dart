import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vikunja_domain/vikunja_domain.dart';
import 'package:vikunja_mobile/core/auth/token_store.dart';
import 'package:vikunja_mobile/core/db/app_database.dart';
import 'package:vikunja_mobile/core/db/daos/outbox_dao.dart';
import 'package:vikunja_mobile/core/outbox/outbox_sender.dart';
import 'package:vikunja_mobile/core/repositories/local/local_project_repository.dart';
import 'package:vikunja_mobile/core/repositories/local/local_task_repository.dart';
import 'package:vikunja_mobile/core/repositories/project_repository.dart';

import '../../helpers/fake_sync_client.dart';
import '../../helpers/fake_timers.dart';
import '../../helpers/fake_write_client.dart';
import '../../helpers/recording_sync_engine.dart';
import '../../helpers/sample_data.dart';
import '../../helpers/test_database.dart';

// The real queue and repositories over a fake server: a project is deleted
// or archived while moves of its tasks still wait.
void main() {
  late AppDatabase db;
  late FakeWriteClient server;
  late FakeSyncClient read;
  late OutboxSender sender;
  late LocalTaskRepository tasks;
  late LocalProjectRepository projects;
  VikunjaFailure? readsFail;
  const toHome = TaskChanges(projectId: 4);

  setUp(() async {
    readsFail = null;
    db = testDatabase();
    final sync = RecordingSyncEngine();
    server = FakeWriteClient();
    sender = OutboxSender(
      db: db,
      writeClient: server,
      readClient: read = FakeSyncClient()
        ..allProjects = [sampleProject(id: 1, title: 'Work')],
      sync: sync,
      createTimer: FakeTimers().create,
    );
    addTearDown(sender.dispose);
    tasks = LocalTaskRepository(db, sync, sender, server);
    addTearDown(tasks.dispose);
    projects = LocalProjectRepository(
      db,
      sync,
      server,
      readProject: (id) async =>
          server.serverProjects[id] ?? (throw const NotFound(code: 3001)),
      readTask: (id) async {
        if (readsFail case final failure?) throw failure;
        return server.serverTasks[id] ?? (throw const NotFound(code: 4002));
      },
      sendQueue: sender.sendQueueNow,
      serverVersion: const ServerVersion(2, 7, 1),
    );
    addTearDown(projects.dispose);
    final all = [
      sampleProject(id: 1, title: 'Work'),
      sampleProject(id: 2, title: 'Reports', parent: 1),
      sampleProject(id: 4, title: 'Home'),
      sampleProject(id: 5, title: 'Garden'),
    ];
    await db.projectsDao.upsertAll(all);
    server.serverProjects.addAll({for (final p in all) p.id: p});
    final stored = [
      sampleTask(id: 10, title: 'Report'),
      sampleTask(id: 11, title: 'Invoice'),
      sampleTask(id: 20, title: 'Draft', projectId: 2),
    ];
    await db.tasksDao.upsertAll(stored, syncRunId: 'run');
    server.serverTasks.addAll({for (final t in stored) t.id: t});
  });

  Iterable<String> projectRequests() =>
      server.requests.where((request) => request.contains('project'));

  Set<int> onServerIn(int projectId) => {
    for (final task in server.serverTasks.values)
      if (task.projectId == projectId) task.id,
  };

  Matcher refused() => throwsA(isA<MovedTasksNotSynced>());

  test('deleting a project waits for the moves out of it and out of its '
      'subprojects, so the moved tasks survive', () async {
    final slow = Completer<void>();
    server.beforeRequest = (request) async {
      if (request.startsWith('update')) await slow.future;
    };
    for (final id in [10, 11, 20]) {
      await tasks.updateTask(id, toHome);
    }

    final deleting = projects.deleteProject(1);
    await pumpEventQueue();
    expect(projectRequests(), isEmpty);
    slow.complete();
    await deleting;

    expect(server.requests, [
      'update 10',
      'update 11',
      'update 20',
      'delete project 1',
    ]);
    expect(onServerIn(4), {10, 11, 20});
    expect(await tasks.countInProjects({4}), 3);
    expect(await db.outboxDao.count(), 0);
  });

  test('a move that waits out a backoff goes at once', () async {
    server.beforeRequest = (_) async => throw const ServerFailure(500);
    await tasks.updateTask(10, toHome);
    await sender.drain();
    expect(sender.state, OutboxSenderState.waiting);
    server.beforeRequest = null;

    await projects.deleteProject(1);

    expect(onServerIn(4), {10});
  });

  test('a move that cannot go keeps the project and its tasks', () async {
    server.beforeRequest = (request) async {
      if (request.startsWith('update')) throw const ServerFailure(500);
    };
    await tasks.updateTask(10, toHome);

    await expectLater(projects.deleteProject(1), refused());

    expect(projectRequests(), isEmpty);
    expect(await db.projectsDao.loadProject(1), isNotNull);
    expect(server.serverTasks, hasLength(3));

    server.beforeRequest = null;
    await projects.deleteProject(1);
    expect(onServerIn(4), {10});
  });

  test('a move the server refused keeps the project until the problem is '
      'settled', () async {
    server.beforeRequest = (request) async {
      if (request.startsWith('update')) throw const Forbidden();
    };
    await tasks.updateTask(10, toHome);
    await sender.drain();
    final problem = (await db.outboxDao.loadProblems()).single;

    await expectLater(projects.deleteProject(1), refused());
    // An edit queued since does not hide the refused move.
    await tasks.updateTask(10, const TaskChanges(title: 'Report 2026'));
    await expectLater(projects.deleteProject(1), refused());
    expect(projectRequests(), isEmpty);

    server.beforeRequest = null;
    for (final op in await db.outboxDao.loadProblems()) {
      await sender.retry(op.operationId);
    }
    expect(problem.taskId, 10);
    await projects.deleteProject(1);
    expect(onServerIn(4), {10});
  });

  test('archiving waits for the moves in the same way', () async {
    const archived = ProjectChanges(isArchived: true);
    server.beforeRequest = (request) async {
      if (request.startsWith('update 1')) throw const ServerFailure(500);
    };
    await tasks.updateTask(10, toHome);

    await expectLater(projects.updateProject(1, archived), refused());
    expect(projectRequests(), isEmpty);

    server.beforeRequest = null;
    await projects.updateProject(1, archived);

    expect(server.requests.last, contains('project 1'));
    expect(onServerIn(4), {10});
    expect((await db.projectsDao.loadProject(1))!.isArchived, isTrue);
  });

  test('a move out of a subproject alone is waited for too', () async {
    await tasks.updateTask(20, toHome);

    await projects.deleteProject(1);

    expect(server.requests, ['update 20', 'delete project 1']);
    expect(onServerIn(4), {20});
  });

  test('archiving a project stops for a move out of a subproject', () async {
    server.beforeRequest = (_) async => throw const ServerFailure(500);
    await tasks.updateTask(20, toHome);

    await expectLater(
      projects.updateProject(1, const ProjectChanges(isArchived: true)),
      refused(),
    );
    expect(projectRequests(), isEmpty);
  });

  group('a project the task only passed through', () {
    // The server has the task in 4, the device does not know.
    Future<void> loseTheAnswerOfTheMove() async {
      server.afterRequest = (request) async =>
          throw const NetworkFailure(NetworkProblem.timeout);
      await tasks.updateTask(10, toHome);
      await sender.drain();
      server
        ..afterRequest = null
        ..beforeRequest = (request) async {
          if (request.startsWith('update')) throw const ServerFailure(500);
        };
      expect(onServerIn(4), {10});
    }

    for (final (name, next) in [('moved on', 5), ('moved back', 1)]) {
      test('$name after a lost answer: its delete waits for that '
          'move', () async {
        await loseTheAnswerOfTheMove();
        await tasks.updateTask(10, TaskChanges(projectId: next));
        expect(await tasks.countInProjects({4}), 0);

        await expectLater(projects.deleteProject(4), refused());
        expect(projectRequests(), isEmpty);

        server.beforeRequest = null;
        await projects.deleteProject(4);
        expect(onServerIn(next), contains(10));
      });
    }

    test('moved on while the first move is on its way: its delete waits for '
        'both', () async {
      final answer = Completer<void>();
      server.afterRequest = (request) async {
        if (request == 'update 10') await answer.future;
      };
      await tasks.updateTask(10, toHome);
      await pumpEventQueue();
      await tasks.updateTask(10, const TaskChanges(projectId: 5));

      final deleting = projects.deleteProject(4);
      await pumpEventQueue();
      expect(projectRequests(), isEmpty);
      answer.complete();
      await deleting;

      expect(server.requests, ['update 10', 'update 10', 'delete project 4']);
      expect(onServerIn(5), {10});
    });

    test('moved on while another isolate sends the first move: its delete is '
        'refused, whatever the server says meanwhile', () async {
      await db.outboxDao.queueUpdate(10, toHome, now: DateTime.now());
      final sending = (await db.outboxDao.all()).single;
      await db.outboxDao.claim(sending.id, at: DateTime.now());
      await tasks.updateTask(10, const TaskChanges(projectId: 5));

      await expectLater(projects.deleteProject(4), refused());

      expect(server.requests, isEmpty);
      expect(onServerIn(1), contains(10));
    });
  });

  group('a move the server refused, with the task', () {
    Future<void> refuseTheMove() async {
      server.beforeRequest = (request) async {
        if (request.startsWith('update')) throw const Forbidden();
      };
      await tasks.updateTask(10, toHome);
      await sender.drain();
      expect(await db.outboxDao.loadProblems(), hasLength(1));
    }

    test('moved elsewhere on the web: that project stays, the one it left '
        'goes', () async {
      await refuseTheMove();
      final moved = server.serverTasks[10]!.copyWith(projectId: 5);
      server.serverTasks[10] = moved;
      await db.tasksDao.upsertAll([moved], syncRunId: 'run 2');
      expect(await tasks.countInProjects({5}), 0);

      await expectLater(projects.deleteProject(5), refused());
      await projects.deleteProject(1);

      expect(projectRequests(), ['delete project 1']);
      expect(onServerIn(5), {10});
    });

    test('in its new project all the same, as only the rest of the change '
        'failed: the old project goes', () async {
      await refuseTheMove();
      server.serverTasks[10] = server.serverTasks[10]!.copyWith(projectId: 4);

      await projects.deleteProject(1);

      expect(onServerIn(4), {10});
    });

    test('gone from the server: the project goes', () async {
      await refuseTheMove();
      server.serverTasks.remove(10);

      await projects.deleteProject(1);

      expect(projectRequests(), ['delete project 1']);
    });

    test('no longer readable: the project goes, as its own tasks '
        'are', () async {
      await refuseTheMove();
      server.serverProjects[6] = sampleProject(id: 6, title: 'Shed');
      await db.projectsDao.upsertAll([server.serverProjects[6]!]);
      for (final (project, failure) in const <(int, VikunjaFailure)>[
        (6, Forbidden()),
        (5, NotFound(code: 3018)),
        (2, NotFound(code: 3001)),
      ]) {
        readsFail = failure;
        await projects.deleteProject(project);
      }

      expect(projectRequests(), [
        'delete project 6',
        'delete project 5',
        'delete project 2',
      ]);
    });

    test('nowhere to be read: the project stays', () async {
      await refuseTheMove();
      for (final failure in const <VikunjaFailure>[
        NetworkFailure(NetworkProblem.timeout),
        ServerFailure(500),
        NotFound(),
      ]) {
        readsFail = failure;
        await expectLater(
          projects.deleteProject(1),
          refused(),
          reason: '$failure',
        );
      }
      expect(projectRequests(), isEmpty);
    });

    test('not asked about without a connection or session: the project stays '
        'and that is the reason given', () async {
      await refuseTheMove();
      for (final failure in const <VikunjaFailure>[
        NetworkFailure(
          NetworkProblem.unreachable,
          cause: SecureStorageUnreadable(PlatformException),
        ),
        SessionEnded(SessionEndReason.expired),
        TokenRejected(),
      ]) {
        readsFail = failure;
        await expectLater(projects.deleteProject(1), throwsA(same(failure)));
      }
      expect(projectRequests(), isEmpty);
    });
  });

  test("a move that ends in a repeating task's notice while it is sent keeps "
      'the project, which has the task again', () async {
    final weekly = sampleTask(
      id: 30,
      title: 'Backup',
      due: DateTime.utc(2026, 10, 20, 9),
      repeatAfter: const Duration(days: 7),
    );
    await db.tasksDao.upsertAll([weekly], syncRunId: 'run');
    server.serverTasks[30] = weekly;
    read.allTasks = [weekly];
    server.beforeRequest = (request) async =>
        throw const NetworkFailure(NetworkProblem.timeout);
    await tasks.updateTask(30, toHome);
    await tasks.setDone(30, done: true);
    await sender.drain();
    expect(await tasks.countInProjects({1}), 2);
    final next = weekly.copyWith(
      dueDate: DateTime.utc(2026, 10, 27, 9),
      doneAt: DateTime.utc(2026, 10, 20, 10),
    );
    read.allTasks = [next];
    server
      ..beforeRequest = null
      ..serverTasks[30] = next;

    await expectLater(projects.deleteProject(1), refused());

    expect(projectRequests(), isEmpty);
    expect(await tasks.countInProjects({1}), 3);
  });

  test('other waiting changes hold nothing back: moves elsewhere, into or '
      'within the project, one taken back, and a moved task that is to be '
      'deleted', () async {
    server.beforeRequest = (request) async {
      if (!request.contains('project')) throw const ServerFailure(500);
    };
    await tasks.updateTask(11, toHome);
    await tasks.updateTask(11, const TaskChanges(projectId: 1));
    await tasks.updateTask(20, const TaskChanges(projectId: 1));
    await tasks.updateTask(10, toHome);
    await tasks.deleteTask(10);
    final other = sampleTask(id: 40, title: 'Bread', projectId: 4);
    await db.tasksDao.upsertAll([other], syncRunId: 'run');
    server.serverTasks[40] = other;
    await tasks.updateTask(40, const TaskChanges(projectId: 5));

    await projects.deleteProject(1);

    expect(projectRequests(), ['delete project 1']);
  });

  test('a new task moved while its create is on its way holds only its first '
      'project', () async {
    final answer = Completer<void>();
    server.afterRequest = (request) async {
      if (request.startsWith('create')) await answer.future;
    };
    final id = await tasks.createTask(
      const NewTask(projectId: 1, title: 'Milk'),
    );
    await pumpEventQueue();
    await tasks.updateTask(id, toHome);

    expect(await db.outboxDao.queuedMovesOutside({5}), isEmpty);
    final deleting = projects.deleteProject(1);
    await pumpEventQueue();
    expect(projectRequests(), isEmpty);
    answer.complete();
    await deleting;

    expect(server.requests, ['create Milk', 'update 100', 'delete project 1']);
    expect(onServerIn(4), {100});
  });

  test('a new task moved while its create is unconfirmed holds nothing back: '
      'its draft stays here', () async {
    server.afterRequest = (request) async =>
        throw const NetworkFailure(NetworkProblem.timeout);
    final lost = await tasks.createTask(
      const NewTask(projectId: 1, title: 'Eggs'),
    );
    await sender.drain();
    await tasks.updateTask(lost, toHome);
    final create = (await db.outboxDao.all()).first;
    expect(create.state, OutboxState.failed.name);

    expect(await db.outboxDao.queuedMovesOutside({1}), isEmpty);
  });
}
