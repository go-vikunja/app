import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart'
    show
        Dio,
        DioException,
        Headers,
        HttpClientAdapter,
        RequestOptions,
        ResponseBody;
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:vikunja_api/vikunja_api.dart'
    show
        AttachmentBlob,
        ClientClosed,
        VikunjaWriteClient,
        createReadClient,
        maxAttachmentBytes;
import 'package:vikunja_domain/vikunja_domain.dart';
import 'package:vikunja_mobile/core/attachments/upload_files.dart';
import 'package:vikunja_mobile/core/attachments/upload_policy.dart';
import 'package:vikunja_mobile/core/auth/link_share_gateway.dart';
import 'package:vikunja_mobile/core/auth/link_share_session.dart';
import 'package:vikunja_mobile/core/auth/session_manager.dart';
import 'package:vikunja_mobile/core/auth/token_store.dart';
import 'package:vikunja_mobile/core/db/app_database.dart';
import 'package:vikunja_mobile/core/db/daos/outbox_dao.dart';
import 'package:vikunja_mobile/core/outbox/failure_json.dart';
import 'package:vikunja_mobile/core/outbox/outbox_sender.dart';
import 'package:vikunja_mobile/core/outbox/set_aside_upload_json.dart';
import 'package:vikunja_mobile/core/outbox/sync_problem.dart';
import 'package:vikunja_mobile/core/outbox/upload_json.dart';
import 'package:vikunja_mobile/core/sync/sync_status.dart';

import '../../helpers/auth_fakes.dart';
import '../../helpers/fake_sync_client.dart';
import '../../helpers/fake_timers.dart';
import '../../helpers/fake_write_client.dart';
import '../../helpers/guest_fakes.dart';
import '../../helpers/recording_sync_engine.dart';
import '../../helpers/sample_data.dart';
import '../../helpers/server_connections.dart';
import '../../helpers/test_database.dart';
import '../../helpers/zero_random.dart';

void main() {
  late AppDatabase db;
  late FakeWriteClient write;
  late FakeSyncClient read;
  late RecordingSyncEngine sync;
  late FakeTimers timers;
  late DateTime now;
  late Directory root;
  late UploadFiles uploads;
  const me = User(id: 42, username: 'me');
  final tasks = [
    sampleTask(id: 1, title: 'One', projectId: 7),
    sampleTask(id: 2, title: 'Two', projectId: 7),
  ];

  OutboxSender sender({
    bool headless = false,
    UploadFiles? files,
    int? maxUploadBytes,
    Duration? serverClockOffset,
    VikunjaWriteClient Function()? writeClient,
    Future<VikunjaFailure?> Function()? ownAccountFailure,
    int? processId,
  }) {
    final sender = OutboxSender.following(
      db: db,
      writeClient: writeClient ?? () => write,
      readClient: () => read,
      sync: () => sync,
      syncStatus: sync.status,
      now: () => now,
      createTimer: timers.create,
      random: ZeroRandom(),
      uploads: files ?? uploads,
      headless: headless,
      currentUserId: () => me.id,
      maxUploadBytes: () => maxUploadBytes,
      serverClockOffset: () async => serverClockOffset,
      ownAccountFailure: ownAccountFailure,
      processId: processId,
    );
    addTearDown(sender.dispose);
    return sender;
  }

  /// Stores [bytes] as a picked file would be and queues its upload.
  Future<String> queueUpload(
    int taskId, {
    String name = 'photo.png',
    List<int> bytes = const [1, 2, 3],
  }) async {
    final source = File(p.join(root.path, 'picked-${bytes.length}'))
      ..writeAsBytesSync(bytes);
    final stored = await uploads.store(source);
    uploads.release(stored.name);
    final id = await db.outboxDao.queueUpload(
      taskId,
      QueuedUpload(
        file: stored.name,
        fileName: name,
        size: stored.size,
        mimeType: 'image/png',
      ),
      now: now,
    );
    return id!;
  }

  Future<List<String>> storedCopies() async {
    final directory = Directory(p.join(root.path, 'uploads'));
    if (!directory.existsSync()) return const [];
    return [for (final entry in directory.listSync()) p.basename(entry.path)];
  }

  void serverHasBytes(TaskAttachment attachment, List<int> bytes) {
    read.attachmentBlobs[(
      attachment.taskId,
      attachment.id,
      null,
    )] = AttachmentBlob(
      bytes: Uint8List.fromList(bytes),
      contentType: 'application/octet-stream',
    );
  }

  /// Holds every upload request until [release] completes; completes once
  /// the first one has reached the server.
  Future<void> holdUploads(Future<void> release) {
    final reached = Completer<void>();
    write.beforeRequest = (request) async {
      if (!request.startsWith('upload')) return;
      if (!reached.isCompleted) reached.complete();
      await release;
    };
    return reached.future;
  }

  /// Waits for [done]: a sweep a timer starts is not awaited, and its file
  /// I/O can outlast any fixed number of event-loop turns.
  Future<void> until(Future<bool> Function() done) async {
    final waited = Stopwatch()..start();
    while (!await done()) {
      if (waited.elapsed > const Duration(seconds: 5)) fail('Timed out');
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
  }

  Future<List<SetAsideUpload>> setAside() async => decodeSetAsideUploads(
    (await db.syncStateDao.readAll())[OutboxDao.setAsideUploadsKey],
  );

  /// Fires the next timer and waits until the drain it starts is done or
  /// waits again: an upload does real file I/O, which no fixed number of
  /// event-loop turns is sure to outlast.
  Future<void> fireNextAndSettle(OutboxSender outbox) async {
    timers.fireNext();
    expect(outbox.state, OutboxSenderState.draining);
    await outbox.states.firstWhere(
      (state) => state != OutboxSenderState.draining,
    );
  }

  setUp(() async {
    db = testDatabase();
    now = DateTime.utc(2026, 10, 20, 12);
    root = Directory.systemTemp.createTempSync('uploads_test');
    addTearDown(() => root.deleteSync(recursive: true));
    uploads = UploadFiles(() async => Directory(p.join(root.path, 'uploads')));
    write = FakeWriteClient(clock: () => now)..uploader = me;
    read = FakeSyncClient()
      ..allProjects = [sampleProject(id: 7, title: 'Work')]
      ..allTasks = tasks;
    sync = RecordingSyncEngine();
    timers = FakeTimers();
    await db.tasksDao.upsertAll(tasks, syncRunId: 'run');
    write.serverTasks.addEntries(tasks.map((t) => MapEntry(t.id, t)));
  });

  group('uploads', () {
    test('one request per file with timeouts for its size; the stored copy '
        'goes and the attachment is reported', () async {
      await queueUpload(1, bytes: List.filled(10, 7));
      await queueUpload(1, name: 'b.txt', bytes: const [9]);
      final outbox = sender();
      final uploaded = <TaskAttachment>[];
      final subscription = outbox.uploadedAttachments.listen(uploaded.add);
      addTearDown(subscription.cancel);

      await outbox.drain();

      expect(write.requests, ['upload 1 photo.png', 'upload 1 b.txt']);
      expect(write.uploadTimeouts, [uploadTimeoutFor(10), uploadTimeoutFor(1)]);
      expect(write.serverAttachments[1]!.map((a) => a.size), [10, 1]);
      expect(write.uploadedBytes[300], List.filled(10, 7));
      expect(await db.outboxDao.count(), 0);
      expect(await storedCopies(), isEmpty);
      await pumpEventQueue();
      expect(uploaded.map((a) => a.name), ['photo.png', 'b.txt']);
      expect(
        sync.refreshAfterWriteCalls,
        0,
        reason: 'an upload changes no task',
      );
    });

    test("an uploaded file joins the task's stored attachments, after "
        'those of the last read; none are stored for a task never '
        'read', () async {
      const listed = TaskAttachment(id: 9, taskId: 1, name: 'a.pdf', size: 4);
      await db.taskDetailsDao.storeDetails(
        1,
        const TaskDetails(attachments: [listed]),
        at: now,
      );
      await queueUpload(1);
      await queueUpload(2, name: 'b.png');

      await sender().drain();

      final stored = (await db.taskDetailsDao.storedDetails(1))!.value;
      expect(stored.attachments.map((a) => a.id), [9, 300]);
      expect(stored.attachments.last.name, 'photo.png');
      expect(await db.taskDetailsDao.storedDetails(2), isNull);
    });

    test('an upload never holds up an edit queued after it', () async {
      await queueUpload(1);
      await db.outboxDao.queueUpdate(
        2,
        const TaskChanges(done: true),
        now: now,
      );

      await sender().drain();

      expect(write.requests, ['update 2', 'upload 1 photo.png']);
    });

    test('an edit queued while an upload is on its way goes at once', () async {
      await queueUpload(1);
      final held = Completer<void>();
      final onItsWay = holdUploads(held.future);
      final outbox = sender();
      final drained = outbox.drain();
      await onItsWay;
      await db.outboxDao.queueUpdate(
        2,
        const TaskChanges(isFavorite: true),
        now: now,
      );
      unawaited(outbox.drain());
      await pumpEventQueue();

      expect(write.requests, ['upload 1 photo.png', 'update 2']);
      expect(await db.outboxDao.count(), 1, reason: 'only the upload is left');
      expect(outbox.state, OutboxSenderState.draining);

      held.complete();
      await drained;
      expect(await db.outboxDao.count(), 0);
      expect(outbox.state, OutboxSenderState.idle);
    });

    test('a drain while an upload is on its way past the stuck-op age leaves '
        'it alone', () async {
      await queueUpload(1);
      final held = Completer<void>();
      final onItsWay = holdUploads(held.future);
      read.taskDetails[1] = const TaskDetails();
      final outbox = sender();
      final drained = outbox.drain();
      await onItsWay;

      now = now.add(OutboxSender.staleSendingAfter);
      unawaited(outbox.drain());
      await pumpEventQueue();
      final op = (await db.outboxDao.all()).single;
      expect(op.state, OutboxState.sending.name);
      expect(op.sentAt, isNull);

      held.complete();
      await drained;
      expect(write.requests, ['upload 1 photo.png']);
      expect(read.requests, ['task details 1'], reason: 'only its fence');
    });

    test('an upload above the limit by now is a too-large problem without a '
        'request', () async {
      await queueUpload(1, bytes: List.filled(10, 1));

      await sender(maxUploadBytes: 9).drain();

      expect(write.requests, isEmpty);
      final problem = (await db.outboxDao.loadProblems()).single;
      expect(
        uploadProblemReason(problem.failure),
        UploadProblemReason.tooLarge,
      );
      expect(await storedCopies(), hasLength(1));
    });

    test('an upload timeout cannot be retried blindly', () async {
      await queueUpload(1);
      write.beforeRequest = (request) async {
        if (request.startsWith('upload')) {
          throw const NetworkFailure(NetworkProblem.timeout);
        }
      };
      read.taskDetails[1] = const TaskDetails();
      final outbox = sender();
      await outbox.drain();
      expect(await db.outboxDao.loadProblems(), isEmpty);
      await outbox.sendNow();
      expect(write.requests, ['upload 1 photo.png']);
      final problem = (await db.outboxDao.loadProblems()).single;
      expect(isUnconfirmedWrite(problem.failure), isTrue);
      expect(timers.active, isEmpty);

      write.beforeRequest = null;
      read.requests.clear();
      await outbox.retry(problem.operationId);

      expect(read.requests, ['task details 1']);
      expect(write.requests, ['upload 1 photo.png']);
      expect(await db.outboxDao.count(), 1);
      expect(await storedCopies(), hasLength(1));
    });

    test('an upload the replaced client refused goes at once over the rebuilt '
        'one, not looked for', () async {
      await queueUpload(1);
      read.taskDetails[1] = const TaskDetails();
      final rebuilt = FakeWriteClient(clock: () => now)..uploader = me;
      rebuilt.serverTasks.addAll(write.serverTasks);
      VikunjaWriteClient current = write;
      write.beforeRequest = (request) async {
        current = rebuilt;
        throw const NetworkFailure(
          NetworkProblem.unreachable,
          cause: ClientClosed(),
        );
      };
      final outbox = sender(writeClient: () => current);

      await outbox.drain();

      expect(write.requests, ['upload 1 photo.png']);
      expect(rebuilt.requests, ['upload 1 photo.png']);
      expect(rebuilt.serverAttachments[1], hasLength(1));
      expect(await db.outboxDao.count(), 0);
      expect(await db.outboxDao.loadProblems(), isEmpty);
      expect(await storedCopies(), isEmpty);
    });

    // Such a request never left the device, though it fails as a network
    // failure (decision log: Sessions).
    for (final failure in const [
      NetworkFailure(NetworkProblem.timeout, cause: RefreshDeferred.race),
      NetworkFailure(
        NetworkProblem.unreachable,
        cause: SecureStorageUnreadable(PlatformException),
      ),
    ]) {
      test('an upload whose request got no token (${failure.cause}) is '
          'neither a timeout nor possibly stored', () async {
        await queueUpload(1);
        write.beforeRequest = (request) async {
          if (request.startsWith('upload')) throw failure;
        };
        final outbox = sender();

        for (var i = 0; i <= maxUploadTimeoutsInARow; i++) {
          await outbox.sendNow();
        }

        expect(await db.outboxDao.loadProblems(), isEmpty);
        final op = (await db.outboxDao.all()).single;
        expect(op.state, OutboxState.pending.name);
        expect(op.sentAt, isNull);
      });
    }

    test("a captive portal's page in the server's place stopped the upload: "
        'it is sent again, not looked for', () async {
      await queueUpload(1);
      write.beforeRequest = (request) async {
        if (request.startsWith('upload')) {
          throw const NotJsonResponse(200, message: 'text/html');
        }
      };
      final outbox = sender();
      await outbox.drain();
      final op = (await db.outboxDao.all()).single;
      expect(op.state, OutboxState.pending.name);
      expect(op.sentAt, isNull);

      write.beforeRequest = null;
      await outbox.sendNow();

      expect(write.requests, ['upload 1 photo.png', 'upload 1 photo.png']);
      expect(write.serverAttachments[1]!.single.name, 'photo.png');
      expect(await db.outboxDao.count(), 0);
    });

    test(
      'an upload behind an unsent create waits and follows the remap',
      () async {
        final localId = await db.outboxDao.queueCreate(
          const NewTask(title: 'New', projectId: 7),
          now: now,
        );
        await queueUpload(localId);
        read.allTasks = [...tasks, sampleTask(id: 100, title: 'New')];

        await sender().drain();

        expect(write.requests, ['create New', 'upload 100 photo.png']);
        expect(write.serverAttachments[100]!.single.name, 'photo.png');
      },
    );

    test('a transient failure waits out its own backoff', () async {
      await queueUpload(1);
      write.beforeRequest = (_) async => throw const ServerFailure(503);
      final outbox = sender();

      await outbox.drain();

      final op = (await db.outboxDao.all()).single;
      expect(op.state, OutboxState.pending.name);
      expect(op.attempts, 1);
      expect(outbox.state, OutboxSenderState.waiting);
      expect(timers.pendingWait, OutboxSender.initialBackoff);
      expect(op.sentAt, now, reason: 'a 5xx may have stored it');

      write.beforeRequest = null;
      read.taskDetails[1] = const TaskDetails();
      now = now.add(const Duration(seconds: 3));
      await fireNextAndSettle(outbox);

      expect(write.requests, ['upload 1 photo.png']);
      expect(read.requests, ['task details 1', 'task details 1']);
      expect(
        isUnconfirmedWrite((await db.outboxDao.loadProblems()).single.failure),
        isTrue,
      );
    });

    test('an upload whose verification keeps getting 5xx becomes a problem '
        'without sending the file again', () async {
      await queueUpload(1);
      write.beforeRequest = (request) async {
        if (request.startsWith('upload')) throw const ServerFailure(500);
      };
      read.taskDetails[1] = const TaskDetails();
      final outbox = sender();
      await outbox.drain();
      read.beforeRequest = (_) async => throw const ServerFailure(500);
      for (
        var attempt = 2;
        attempt <= OutboxSender.maxFailedUploadAnswersInARow;
        attempt++
      ) {
        expect(await db.outboxDao.loadProblems(), isEmpty);
        now = now.add(timers.pendingWait);
        await fireNextAndSettle(outbox);
      }

      expect(write.requests, ['upload 1 photo.png']);
      expect(
        OutboxSender.maxFailedUploadAnswersInARow,
        lessThan(OutboxSender.maxFailedAnswersInARow),
      );
      final problem = (await db.outboxDao.loadProblems()).single;
      expect(problem.kind, OutboxOperationKind.uploadAttachment);
      expect(problem.failure, isA<ServerFailure>());
      expect(timers.active, isEmpty);
    });

    test("a proxy's 502 on an upload and its verification waits while the "
        'server answers nothing else; once another upload got through it '
        'counts', () async {
      await queueUpload(1);
      write.beforeRequest = (request) async {
        if (request == 'upload 1 photo.png') throw const ServerFailure(502);
      };
      read.taskDetails[1] = const TaskDetails();
      final outbox = sender();
      await outbox.drain();
      expect((await db.outboxDao.all()).single.sentAt, now);
      read.beforeRequest = (request) async {
        if (request == 'task details 1') throw const ServerFailure(502);
      };
      for (
        var attempt = 2;
        attempt <= 3 * OutboxSender.maxFailedUploadAnswersInARow;
        attempt++
      ) {
        now = now.add(timers.pendingWait);
        await fireNextAndSettle(outbox);
        expect((await db.outboxDao.all()).single.attempts, attempt);
      }
      expect(await db.outboxDao.loadProblems(), isEmpty);

      now = now.add(const Duration(seconds: 1));
      await queueUpload(2, name: 'b.txt', bytes: const [9]);
      await outbox.drain();
      expect(write.serverAttachments[2]!.single.name, 'b.txt');
      for (
        var counted = 1;
        counted <= OutboxSender.maxFailedUploadAnswersInARow;
        counted++
      ) {
        expect(await db.outboxDao.loadProblems(), isEmpty);
        now = now.add(timers.pendingWait);
        if (counted > 1) sync.emit(SyncIdle(lastSyncedAt: now));
        await fireNextAndSettle(outbox);
      }

      expect(write.requests, ['upload 1 photo.png', 'upload 2 b.txt']);
      final problem = (await db.outboxDao.loadProblems()).single;
      expect(problem.kind, OutboxOperationKind.uploadAttachment);
      expect('${problem.failure}', '${const ServerFailure(502)}');
    });

    test(
      'an upload waiting out its backoff holds up none queued after it',
      () async {
        await queueUpload(1);
        await queueUpload(2, name: 'b.txt', bytes: const [9]);
        write.beforeRequest = (request) async {
          if (request == 'upload 1 photo.png') throw const ServerFailure(503);
        };
        final outbox = sender();

        await outbox.drain();

        expect(write.requests, ['upload 1 photo.png', 'upload 2 b.txt']);
        expect(write.serverAttachments[2]!.single.name, 'b.txt');
        expect((await db.outboxDao.all()).single.taskId, 1);
        expect(outbox.state, OutboxSenderState.waiting);
        expect(timers.pendingWait, OutboxSender.initialBackoff);
      },
    );

    test('an upload a run that died left sending holds up none of the '
        'others', () async {
      final stuck = await queueUpload(1);
      await db.outboxDao.claim(stuck, at: now);
      await queueUpload(2, name: 'b.txt', bytes: const [9]);
      final outbox = sender();

      await outbox.drain();

      expect(write.requests, ['upload 2 b.txt']);
      expect((await db.outboxDao.all()).single.id, stuck);
      expect(timers.pendingWait, OutboxSender.inFlightRecheck);
    });

    test('a lost answer verifies original bytes, not the newest name and '
        'size match', () async {
      await queueUpload(1, bytes: const [1, 2, 3, 4]);
      write.afterRequest = (request) async =>
          throw const NetworkFailure(NetworkProblem.timeout);
      final outbox = sender();
      await outbox.drain();
      expect(write.serverAttachments[1], hasLength(1));
      write.afterRequest = null;
      final stored = write.serverAttachments[1]!.single;
      final newer = TaskAttachment(
        id: 999,
        taskId: 1,
        name: stored.name,
        size: stored.size,
        created: now.add(const Duration(seconds: 5)),
        createdBy: me,
      );
      serverHasBytes(stored, [1, 2, 3, 4]);
      serverHasBytes(newer, [4, 3, 2, 1]);
      read.taskDetails[1] = TaskDetails(
        attachments: [
          TaskAttachment(
            id: 1,
            taskId: 1,
            name: 'photo.png',
            size: 4,
            created: now.subtract(const Duration(days: 2)),
            createdBy: me,
          ),
          TaskAttachment(
            id: 2,
            taskId: 1,
            name: 'photo.png',
            size: 4,
            created: now,
            createdBy: const User(id: 7, username: 'other'),
          ),
          newer,
          stored,
        ],
      );
      final uploaded = <TaskAttachment>[];
      final subscription = outbox.uploadedAttachments.listen(uploaded.add);
      addTearDown(subscription.cancel);

      await outbox.sendNow();
      await pumpEventQueue();

      expect(write.requests.where((r) => r.startsWith('upload')), hasLength(1));
      expect(read.requests, [
        'task details 1',
        'task details 1',
        'attachment 1 999 original',
        'attachment 1 ${stored.id} original',
      ]);
      expect(uploaded, [stored]);
      expect(await db.outboxDao.count(), 0);
      expect(await storedCopies(), isEmpty);
    });

    for (final oldFailure in const <VikunjaFailure?>[
      null,
      NotFound(code: 4011),
      Forbidden(),
      NetworkFailure(NetworkProblem.timeout),
    ]) {
      test(
        'a reclaimed upload ignores the old verification result '
        '(${oldFailure?.code ?? oldFailure?.runtimeType ?? 'match'})',
        () async {
          final id = await queueUpload(1);
          await db.outboxDao.markUncertain(id, sentAt: now);
          final stored = TaskAttachment(
            id: 9,
            taskId: 1,
            name: 'photo.png',
            size: 3,
            created: now,
            createdBy: me,
          );
          read.taskDetails[1] = TaskDetails(attachments: [stored]);
          serverHasBytes(stored, [1, 2, 3]);
          final firstDownload = Completer<void>();
          final secondDownload = Completer<void>();
          final finishFirst = Completer<void>();
          final finishSecond = Completer<void>();
          addTearDown(() {
            if (!finishFirst.isCompleted) finishFirst.complete();
            if (!finishSecond.isCompleted) finishSecond.complete();
          });
          read.beforeRequest = (request) async {
            if (request != 'attachment 1 9 original') return;
            if (!firstDownload.isCompleted) {
              firstDownload.complete();
              await finishFirst.future;
              if (oldFailure != null) throw oldFailure;
            } else {
              secondDownload.complete();
              await finishSecond.future;
            }
          };
          final first = sender();
          final firstReported = <TaskAttachment>[];
          final subscription = first.uploadedAttachments.listen(
            firstReported.add,
          );
          addTearDown(subscription.cancel);
          final old = first.drain();
          await firstDownload.future;
          final initial = (await db.outboxDao.find(id))!;

          // Another drain resets the stale claim. A clock set back before
          // the new claim can give both claims the very same timestamp.
          expect(
            await db.outboxDao.resetSending(
              now: now.add(OutboxSender.staleSendingAfter),
              olderThan: OutboxSender.staleSendingAfter,
            ),
            1,
          );
          final second = sender().drain();
          await secondDownload.future;
          final reclaimed = (await db.outboxDao.find(id))!;
          expect(reclaimed.lastAttemptAt, initial.lastAttemptAt);
          expect(reclaimed.state, OutboxState.sending.name);

          finishFirst.complete();
          await old;
          expect(await db.outboxDao.find(id), reclaimed);
          expect(await storedCopies(), [
            decodeQueuedUpload(reclaimed.payload).file,
          ]);
          expect(firstReported, isEmpty);

          finishSecond.complete();
          await second;
          expect(await db.outboxDao.count(), 0);
          expect(await storedCopies(), isEmpty);
          expect(write.requests, isEmpty);
        },
      );
    }

    TaskAttachment uploadedOnTheWeb(int size) => TaskAttachment(
      id: 999,
      taskId: 1,
      name: 'photo.png',
      size: size,
      created: now.subtract(const Duration(hours: 1)),
      createdBy: me,
    );

    test('a same-named file of that size uploaded on the web hours after a '
        'lost upload is not taken: the one the lost request stored is '
        'adopted', () async {
      await queueUpload(1, bytes: const [1, 2, 3, 4]);
      write.afterRequest = (request) async =>
          throw const NetworkFailure(NetworkProblem.timeout);
      final outbox = sender();
      await outbox.drain();
      write.afterRequest = null;
      final stored = write.serverAttachments[1]!.single;
      serverHasBytes(stored, [1, 2, 3, 4]);
      now = now.add(const Duration(hours: 5));
      read.taskDetails[1] = TaskDetails(
        attachments: [stored, uploadedOnTheWeb(stored.size)],
      );
      final uploaded = <TaskAttachment>[];
      final subscription = outbox.uploadedAttachments.listen(uploaded.add);
      addTearDown(subscription.cancel);

      await outbox.sendNow();
      await pumpEventQueue();

      expect(write.requests.where((r) => r.startsWith('upload')), hasLength(1));
      expect(uploaded, [stored]);
      expect(await db.outboxDao.count(), 0);
      expect(await storedCopies(), isEmpty);
    });

    test('a same-name, same-size attachment with different bytes leaves the '
        'queued copy and exposes a sync problem', () async {
      await queueUpload(1, bytes: const [1, 2, 3, 4]);
      write.beforeRequest = (request) async {
        if (request.startsWith('upload')) {
          throw const NetworkFailure(NetworkProblem.timeout);
        }
      };
      final outbox = sender();
      await outbox.drain();
      expect((await db.outboxDao.all()).single.sentAt, now);
      write.beforeRequest = null;
      final other = uploadedOnTheWeb(4);
      read.taskDetails[1] = TaskDetails(attachments: [other]);
      serverHasBytes(other, [4, 3, 2, 1]);
      final uploaded = <TaskAttachment>[];
      final subscription = outbox.uploadedAttachments.listen(uploaded.add);
      addTearDown(subscription.cancel);

      await outbox.sendNow();
      await pumpEventQueue();

      expect(read.requests, [
        'task details 1',
        'task details 1',
        'attachment 1 999 original',
      ]);
      expect(write.requests, ['upload 1 photo.png']);
      expect(uploaded, isEmpty);
      final failed = (await db.outboxDao.loadProblems()).single;
      expect(isUnconfirmedWrite(failed.failure), isTrue);
      final file = await uploads.fileFor((await storedCopies()).single);
      expect(await file.readAsBytes(), [1, 2, 3, 4]);
    });

    TaskAttachment attachedEarlier() => TaskAttachment(
      id: 250,
      taskId: 1,
      name: 'photo.png',
      size: 3,
      created: now.subtract(const Duration(minutes: 10)),
      createdBy: me,
    );

    test('an identical file attached earlier is not taken for an upload '
        'whose request stored nothing: it stays a sync problem with its '
        'copy', () async {
      final earlier = attachedEarlier();
      read.taskDetails[1] = TaskDetails(attachments: [earlier]);
      serverHasBytes(earlier, [1, 2, 3]);
      await queueUpload(1);
      write.beforeRequest = (request) async {
        if (request.startsWith('upload')) {
          throw const NetworkFailure(NetworkProblem.timeout);
        }
      };
      final outbox = sender();
      await outbox.drain();
      final op = (await db.outboxDao.all()).single;
      expect(op.sentAt, now);
      expect(attachmentsBeforeOf(op.payload), earlier.id);
      write.beforeRequest = null;
      final uploaded = <TaskAttachment>[];
      final subscription = outbox.uploadedAttachments.listen(uploaded.add);
      addTearDown(subscription.cancel);

      await outbox.sendNow();
      await pumpEventQueue();

      expect(read.requests, ['task details 1', 'task details 1']);
      expect(write.requests, ['upload 1 photo.png']);
      expect(uploaded, isEmpty);
      final failed = (await db.outboxDao.loadProblems()).single;
      expect(isUnconfirmedWrite(failed.failure), isTrue);
      expect(await storedCopies(), hasLength(1));
    });

    test('a lost answer adopts the attachment its request stored beside an '
        'identical one attached earlier', () async {
      final earlier = attachedEarlier();
      read.taskDetails[1] = TaskDetails(attachments: [earlier]);
      serverHasBytes(earlier, [1, 2, 3]);
      await queueUpload(1);
      write.afterRequest = (request) async =>
          throw const NetworkFailure(NetworkProblem.timeout);
      final outbox = sender();
      await outbox.drain();
      write.afterRequest = null;
      final stored = write.serverAttachments[1]!.single;
      expect(stored.id, greaterThan(earlier.id));
      serverHasBytes(stored, [1, 2, 3]);
      read.taskDetails[1] = TaskDetails(attachments: [earlier, stored]);
      final uploaded = <TaskAttachment>[];
      final subscription = outbox.uploadedAttachments.listen(uploaded.add);
      addTearDown(subscription.cancel);

      await outbox.sendNow();
      await pumpEventQueue();

      expect(read.requests, [
        'task details 1',
        'task details 1',
        'attachment 1 ${stored.id} original',
      ]);
      expect(uploaded, [stored]);
      expect(await db.outboxDao.count(), 0);
      expect(await storedCopies(), isEmpty);
    });

    test('a failed read before the first request is no sign the file was '
        'stored', () async {
      await queueUpload(1);
      read.beforeRequest = (_) async =>
          throw const NetworkFailure(NetworkProblem.timeout);

      await sender().drain();

      expect(write.requests, isEmpty);
      final op = (await db.outboxDao.all()).single;
      expect(op.state, OutboxState.pending.name);
      expect(op.sentAt, isNull);
      expect(attachmentsBeforeOf(op.payload), isNull);
    });

    test('a task the read before the first request finds gone refuses the '
        'upload without sending it', () async {
      await queueUpload(1);
      read.allTasks = [tasks[1]];

      await sender().drain();

      expect(write.requests, isEmpty);
      final problem = (await db.outboxDao.loadProblems()).single;
      expect(
        uploadProblemReason(problem.failure),
        UploadProblemReason.taskGone,
      );
      expect((await db.outboxDao.all()).single.sentAt, isNull);
      expect(await storedCopies(), hasLength(1));
    });

    for (final (what, answer) in [
      (
        'a 2xx whose body cannot be read',
        () => throw const UnexpectedResponse(200, message: 'not an attachment'),
      ),
      ('an exception after the request', () => throw StateError('a bug')),
    ]) {
      test('$what may have stored the file: it is looked for, not uploaded '
          'again', () async {
        await queueUpload(1, bytes: const [1, 2, 3, 4]);
        write.afterRequest = (request) async => answer();
        final outbox = sender();
        await outbox.drain();

        final op = (await db.outboxDao.all()).single;
        expect(op.state, OutboxState.pending.name);
        expect(op.sentAt, now);
        expect(await db.outboxDao.loadProblems(), isEmpty);

        write.afterRequest = null;
        final stored = write.serverAttachments[1]!.single;
        serverHasBytes(stored, [1, 2, 3, 4]);
        read.taskDetails[1] = TaskDetails(attachments: [stored]);
        now = now.add(OutboxSender.initialBackoff);
        await fireNextAndSettle(outbox);

        expect(
          write.requests.where((r) => r.startsWith('upload')),
          hasLength(1),
        );
        expect(read.requests, [
          'task details 1',
          'task details 1',
          'attachment 1 ${stored.id} original',
        ]);
        expect(await db.outboxDao.count(), 0);
      });
    }

    test('a phone clock hours ahead of the server still finds the stored '
        "file: the window moves by the server's clock offset the session "
        'learned', () async {
      const offset = Duration(hours: -3);
      final id = await queueUpload(1, bytes: const [1, 2, 3, 4]);
      await db.outboxDao.markUncertain(id, sentAt: now);
      final stored = TaskAttachment(
        id: 9,
        taskId: 1,
        name: 'photo.png',
        size: 4,
        created: now.add(offset),
        createdBy: me,
      );
      read.taskDetails[1] = TaskDetails(attachments: [stored]);
      serverHasBytes(stored, [1, 2, 3, 4]);
      final outbox = sender(serverClockOffset: offset);
      final uploaded = <TaskAttachment>[];
      final subscription = outbox.uploadedAttachments.listen(uploaded.add);
      addTearDown(subscription.cancel);

      await outbox.drain();
      await pumpEventQueue();

      expect(write.requests, isEmpty);
      expect(uploaded, [stored]);
      expect(await db.outboxDao.count(), 0);
    });

    test('a phone clock set back after the lost attempt still finds the '
        'stored file: the offset learned since does not move the window past '
        'the attempt', () async {
      final id = await queueUpload(1, bytes: const [1, 2, 3, 4]);
      await db.outboxDao.markUncertain(id, sentAt: now);
      final stored = TaskAttachment(
        id: 9,
        taskId: 1,
        name: 'photo.png',
        size: 4,
        created: now,
        createdBy: me,
      );
      read.taskDetails[1] = TaskDetails(attachments: [stored]);
      serverHasBytes(stored, [1, 2, 3, 4]);
      final outbox = sender(serverClockOffset: const Duration(hours: 2));
      final uploaded = <TaskAttachment>[];
      final subscription = outbox.uploadedAttachments.listen(uploaded.add);
      addTearDown(subscription.cancel);

      await outbox.drain();
      await pumpEventQueue();

      expect(write.requests, isEmpty);
      expect(uploaded, [stored]);
      expect(await db.outboxDao.count(), 0);
    });

    test('a phone clock set back days during an upload backoff holds it no '
        'longer than the backoff: a wait past 15 minutes is due', () async {
      await queueUpload(1);
      write.beforeRequest = (_) async => throw const RateLimited();
      final outbox = sender();
      await outbox.drain();
      expect(timers.pendingWait, OutboxSender.initialBackoff);

      write.beforeRequest = null;
      now = now.subtract(const Duration(days: 2)).add(timers.pendingWait);
      await fireNextAndSettle(outbox);

      expect(write.requests, ['upload 1 photo.png', 'upload 1 photo.png']);
      expect(write.serverAttachments[1]!.single.name, 'photo.png');
      expect(await db.outboxDao.count(), 0);
      expect(timers.active, isEmpty);
    });

    test(
      'a lost answer with two byte-identical candidates stays blocked',
      () async {
        final id = await queueUpload(1);
        await db.outboxDao.markUncertain(id, sentAt: now);
        final candidates = [
          for (final id in [10, 11])
            TaskAttachment(
              id: id,
              taskId: 1,
              name: 'photo.png',
              size: 3,
              created: now,
              createdBy: me,
            ),
        ];
        for (final candidate in candidates) {
          serverHasBytes(candidate, [1, 2, 3]);
        }
        read.taskDetails[1] = TaskDetails(attachments: candidates);

        await sender().drain();

        expect(write.requests, isEmpty);
        expect(
          isUnconfirmedWrite(
            (await db.outboxDao.loadProblems()).single.failure,
          ),
          isTrue,
        );
        expect(await storedCopies(), hasLength(1));
      },
    );

    TaskAttachment lostVideo(int id, int size) => TaskAttachment(
      id: id,
      taskId: 1,
      name: 'video.mp4',
      size: size,
      created: now,
      createdBy: me,
    );

    test('a lost answer of a file as large as the app uploads, above what a '
        'fetch holds in memory, is checked as it streams in: a candidate '
        'differing only in its last byte is passed over, the identical one '
        'adopted', () async {
      final bytes = Uint8List(appMaxUploadBytes)..fillRange(0, 4096, 7);
      expect(bytes.length, greaterThan(maxAttachmentBytes));
      final id = await queueUpload(1, name: 'video.mp4', bytes: bytes);
      await db.outboxDao.markUncertain(id, sentAt: now);
      final differing = lostVideo(10, bytes.length);
      final identical = lostVideo(11, bytes.length);
      serverHasBytes(differing, Uint8List.fromList(bytes)..last = 1);
      serverHasBytes(identical, bytes);
      read.taskDetails[1] = TaskDetails(attachments: [differing, identical]);
      final outbox = sender();
      final uploaded = <TaskAttachment>[];
      final subscription = outbox.uploadedAttachments.listen(uploaded.add);
      addTearDown(subscription.cancel);

      await outbox.drain();
      await pumpEventQueue();

      expect(write.requests, isEmpty);
      expect(read.requests, [
        'task details 1',
        'attachment 1 10 original',
        'attachment 1 11 original',
      ]);
      expect(read.attachments.streamedMaxBytes, [bytes.length, bytes.length]);
      expect(uploaded, [identical]);
      expect(await db.outboxDao.count(), 0);
      expect(await storedCopies(), isEmpty);
    });

    test('a candidate whose body runs past its listed size is not taken: '
        "reading stops at the queued file's length", () async {
      final id = await queueUpload(1, bytes: const [1, 2, 3, 4]);
      await db.outboxDao.markUncertain(id, sentAt: now);
      final longer = TaskAttachment(
        id: 9,
        taskId: 1,
        name: 'photo.png',
        size: 4,
        created: now,
        createdBy: me,
      );
      serverHasBytes(longer, [1, 2, 3, 4, 5]);
      read.taskDetails[1] = TaskDetails(attachments: [longer]);

      await sender().drain();

      expect(read.attachments.streamedMaxBytes, [4]);
      expect(write.requests, isEmpty);
      expect(
        isUnconfirmedWrite((await db.outboxDao.loadProblems()).single.failure),
        isTrue,
      );
      expect(await storedCopies(), hasLength(1));
    });

    test('the streamed check of a file above what a fetch holds counts like '
        "any lookup: its 5xx gives up after the upload's limit, and the file "
        'is never sent again', () async {
      final bytes = Uint8List(maxAttachmentBytes + 1);
      final id = await queueUpload(1, name: 'video.mp4', bytes: bytes);
      await db.outboxDao.markUncertain(id, sentAt: now);
      final stored = lostVideo(9, bytes.length);
      serverHasBytes(stored, bytes);
      read.taskDetails[1] = TaskDetails(attachments: [stored]);
      read.beforeRequest = (request) async {
        if (request == 'attachment 1 9 original') {
          throw const ServerFailure(500);
        }
      };
      final outbox = sender();
      await outbox.drain();
      for (
        var attempt = 2;
        attempt <= OutboxSender.maxFailedUploadAnswersInARow;
        attempt++
      ) {
        expect(await db.outboxDao.loadProblems(), isEmpty);
        now = now.add(timers.pendingWait);
        await fireNextAndSettle(outbox);
      }

      expect(write.requests, isEmpty);
      expect(
        read.requests.where((r) => r == 'attachment 1 9 original'),
        hasLength(OutboxSender.maxFailedUploadAnswersInARow),
      );
      final problem = (await db.outboxDao.loadProblems()).single;
      expect(problem.failure, isA<ServerFailure>());
      expect(await storedCopies(), hasLength(1));
      expect(timers.active, isEmpty);
    });

    /// The read client's own stream of an original, over a transport that
    /// answers as [answer] does.
    void originalsAnswer(ResponseBody Function(RequestOptions) answer) =>
        read.attachments.streamOver = createReadClient(
          dio: Dio()..httpClientAdapter = _Answering(answer),
          connection: fullServer270(),
        ).attachments;

    test('a lookup whose download breaks off after the server answered '
        "counts: after the upload's limit it is a sync problem, and the file "
        'is neither downloaded again nor sent', () async {
      final bytes = List.filled(1000, 7);
      final id = await queueUpload(1, name: 'video.mp4', bytes: bytes);
      await db.outboxDao.markUncertain(id, sentAt: now);
      read.taskDetails[1] = TaskDetails(
        attachments: [lostVideo(9, bytes.length)],
      );
      originalsAnswer((_) {
        final body = StreamController<Uint8List>()
          ..add(Uint8List.fromList(bytes.sublist(0, 400)))
          ..addError(const SocketException('Connection reset by peer'));
        unawaited(body.close());
        return ResponseBody(
          body.stream,
          200,
          headers: {
            Headers.contentLengthHeader: ['${bytes.length}'],
          },
        );
      });
      final outbox = sender();
      await outbox.drain();
      for (
        var attempt = 2;
        attempt <= OutboxSender.maxFailedUploadAnswersInARow;
        attempt++
      ) {
        expect(await db.outboxDao.loadProblems(), isEmpty);
        now = now.add(timers.pendingWait);
        await fireNextAndSettle(outbox);
      }

      expect(write.requests, isEmpty);
      expect(
        read.requests.where((r) => r == 'attachment 1 9 original'),
        hasLength(OutboxSender.maxFailedUploadAnswersInARow),
      );
      final problem = (await db.outboxDao.loadProblems()).single;
      expect(problem.failure, isA<UnexpectedResponse>());
      expect(await storedCopies(), hasLength(1));
      expect(timers.active, isEmpty);
    });

    for (final (what, noAnswer) in [
      (
        'no connection',
        (RequestOptions request) => DioException.connectionError(
          requestOptions: request,
          reason: 'Connection refused',
          error: const SocketException('Connection refused'),
        ),
      ),
      (
        'a timeout before the answer',
        (RequestOptions request) => DioException.receiveTimeout(
          timeout: const Duration(seconds: 30),
          requestOptions: request,
        ),
      ),
    ]) {
      test('a lookup that gets no answer ($what) waits without counting, '
          'however often, and adopts the file once the server '
          'answers', () async {
        final bytes = List.filled(1000, 7);
        final id = await queueUpload(1, name: 'video.mp4', bytes: bytes);
        await db.outboxDao.markUncertain(id, sentAt: now);
        final stored = lostVideo(9, bytes.length);
        read.taskDetails[1] = TaskDetails(attachments: [stored]);
        originalsAnswer((request) => throw noAnswer(request));
        final outbox = sender();
        final uploaded = <TaskAttachment>[];
        final subscription = outbox.uploadedAttachments.listen(uploaded.add);
        addTearDown(subscription.cancel);
        await outbox.drain();
        for (var i = 0; i < OutboxSender.maxFailedUploadAnswersInARow; i++) {
          expect(await db.outboxDao.loadProblems(), isEmpty);
          now = now.add(timers.pendingWait);
          await fireNextAndSettle(outbox);
        }
        expect(await db.outboxDao.loadProblems(), isEmpty);
        expect(
          read.requests.where((r) => r == 'attachment 1 9 original'),
          hasLength(OutboxSender.maxFailedUploadAnswersInARow + 1),
        );

        originalsAnswer(
          (_) => ResponseBody.fromBytes(
            Uint8List.fromList(bytes),
            200,
            headers: {
              Headers.contentLengthHeader: ['${bytes.length}'],
            },
          ),
        );
        now = now.add(timers.pendingWait);
        await fireNextAndSettle(outbox);
        await pumpEventQueue();

        expect(write.requests, isEmpty);
        expect(uploaded, [stored]);
        expect(await db.outboxDao.count(), 0);
        expect(await storedCopies(), isEmpty);
      });
    }

    for (final failure in const [Forbidden(), NotFound()]) {
      test('a lookup the server answers with ${failure.runtimeType} is no '
          'refusal of the upload: Retry looks again and adopts the file the '
          'lost request stored', () async {
        final id = await queueUpload(1, bytes: const [1, 2, 3, 4]);
        write.afterRequest = (request) async =>
            throw const NetworkFailure(NetworkProblem.timeout);
        final outbox = sender();
        await outbox.drain();
        write.afterRequest = null;
        read.beforeRequest = (_) async => throw failure;

        await outbox.sendNow();
        if (failure is NotFound) {
          for (var i = 1; i < OutboxSender.maxFailedUploadAnswersInARow; i++) {
            now = now.add(timers.pendingWait);
            await fireNextAndSettle(outbox);
          }
        }

        final failed = (await db.outboxDao.all()).single;
        expect(failed.state, OutboxState.failed.name);
        expect(failed.sentAt, isNotNull);

        read.beforeRequest = null;
        final stored = write.serverAttachments[1]!.single;
        serverHasBytes(stored, [1, 2, 3, 4]);
        read.taskDetails[1] = TaskDetails(attachments: [stored]);
        await outbox.retry(id);

        expect(
          write.requests.where((r) => r.startsWith('upload')),
          hasLength(1),
        );
        expect(await db.outboxDao.count(), 0);
        expect(await storedCopies(), isEmpty);
      });
    }

    test('an upload refused for an unavailable account is sent again, not '
        'looked up, when the process ended during the check', () async {
      await queueUpload(1);
      write.beforeRequest = (_) async =>
          throw const DomainError(412, code: 1020);
      final checking = Completer<void>();
      final check = Completer<VikunjaFailure?>();
      final first = sender(
        processId: 1,
        ownAccountFailure: () {
          checking.complete();
          return check.future;
        },
      );
      final drained = first.drain();
      await checking.future;
      final refused = (await db.outboxDao.all()).single;
      expect(refused.state, OutboxState.sending.name);

      write.beforeRequest = null;
      await sender(processId: 2).drain();

      expect(write.requests.where((r) => r.startsWith('upload')), hasLength(2));
      expect(write.serverAttachments[1], hasLength(1));
      expect(await db.outboxDao.count(), 0);
      unawaited(first.dispose());
      check.complete(null);
      await drained;
    });

    test("an upload refused for the user's own unavailable account is held "
        'and goes after the sign-in', () async {
      await queueUpload(1);
      write.beforeRequest = (_) async =>
          throw const DomainError(412, code: 1020);
      final outbox = sender(
        ownAccountFailure: () async =>
            const SessionEnded(SessionEndReason.accountDisabled, code: 1020),
      );

      await outbox.drain();

      expect(outbox.state, OutboxSenderState.paused);
      expect(await db.outboxDao.loadProblems(), isEmpty);

      write.beforeRequest = null;
      await outbox.resume();

      expect(write.serverAttachments[1], hasLength(1));
      expect(await db.outboxDao.count(), 0);
    });

    test("a lookup refused for the user's own unavailable account holds the "
        'upload, which looks again after the sign-in', () async {
      await queueUpload(1, bytes: const [1, 2, 3, 4]);
      write.afterRequest = (request) async =>
          throw const NetworkFailure(NetworkProblem.timeout);
      final outbox = sender(
        // Reads the database, which a check inside the claim's transaction
        // would wait for forever.
        ownAccountFailure: () async {
          await db.outboxDao.count();
          return const SessionEnded(
            SessionEndReason.accountDisabled,
            code: 1020,
          );
        },
      );
      await outbox.drain();
      write.afterRequest = null;
      read.beforeRequest = (_) async =>
          throw const DomainError(412, code: 1020);

      await outbox.sendNow();

      expect(outbox.state, OutboxSenderState.paused);
      final held = (await db.outboxDao.all()).single;
      expect(held.state, OutboxState.pending.name);
      expect(held.sentAt, isNotNull);

      read.beforeRequest = null;
      final stored = write.serverAttachments[1]!.single;
      serverHasBytes(stored, [1, 2, 3, 4]);
      read.taskDetails[1] = TaskDetails(attachments: [stored]);
      await outbox.resume();

      expect(write.requests.where((r) => r.startsWith('upload')), hasLength(1));
      expect(await db.outboxDao.count(), 0);
    });

    test('too large, archived, no permission and a gone task are sync problems '
        'that keep the stored copy', () async {
      for (final (taskId, failure) in [
        (1, const FileTooLarge(code: 4012)),
        (2, const DomainError(412, code: 3008)),
      ]) {
        await queueUpload(taskId, bytes: [taskId]);
        write.beforeRequest = (request) async {
          if (request.startsWith('upload $taskId')) throw failure;
        };
        await sender().drain();
      }

      final problems = await db.outboxDao.loadProblems();
      expect(problems.map((problem) => problem.kind), [
        OutboxOperationKind.uploadAttachment,
        OutboxOperationKind.uploadAttachment,
      ]);
      expect(problems.map((problem) => problem.fileName), [
        'photo.png',
        'photo.png',
      ]);
      expect(problems.map((problem) => problem.taskTitle), ['One', 'Two']);
      expect(problems.map((problem) => uploadProblemReason(problem.failure)), [
        UploadProblemReason.tooLarge,
        UploadProblemReason.projectArchived,
      ]);
      expect(await storedCopies(), hasLength(2));
    });

    test(
      'a missing route is final: attachments are off on the server',
      () async {
        await queueUpload(1);
        write.beforeRequest = (_) async => throw const NotFound();

        await sender().drain();

        final problem = (await db.outboxDao.loadProblems()).single;
        expect(
          uploadProblemReason(problem.failure),
          UploadProblemReason.attachmentsDisabled,
        );
        expect(timers.active, isEmpty);
      },
    );

    test("a guest's upload whose token fetch meets a proxy's 404 page while "
        'the server restarts waits like a 5xx, not as attachments being '
        'off', () async {
      final fakes = AuthFakes();
      final guest = await fakes.seedGuest(
        fullServer270(),
        token: issueLinkShareToken(
          issuedAt: now.subtract(const Duration(hours: 80)),
        ),
      );
      final session = LinkShareSessions(
        store: fakes.linkShareStore,
        gateway: ApiLinkShareGateway(Dio()..httpClientAdapter = _ProxyPage()),
        connectionFor: (id) async =>
            (await fakes.registry.find(id))?.connection,
        markNeedsReauth: fakes.registry.markNeedsReauth,
        clock: () => now,
      ).forAccount(guest.id);
      await queueUpload(1);
      write.beforeRequest = (request) async {
        if (request.startsWith('upload')) await session.validAccessToken();
      };
      final outbox = sender();

      await outbox.drain();

      expect(await db.outboxDao.loadProblems(), isEmpty);
      final op = (await db.outboxDao.all()).single;
      expect(op.state, OutboxState.pending.name);
      expect(op.attempts, 1);
      expect(decodeFailure(op.lastError!), isA<ServerFailure>());
      expect(outbox.state, OutboxSenderState.waiting);
      expect(timers.pendingWait, OutboxSender.initialBackoff);
    });

    test('a stored copy that is gone is a problem without a request', () async {
      await queueUpload(1);
      for (final name in await storedCopies()) {
        await uploads.delete(name);
      }

      await sender().drain();

      final problem = (await db.outboxDao.loadProblems()).single;
      expect(
        uploadProblemReason(problem.failure),
        UploadProblemReason.fileMissing,
      );
      expect(write.requests, isEmpty);
    });

    test('Retry sends a failed upload again', () async {
      final id = await queueUpload(1);
      write.beforeRequest = (_) async => throw const Forbidden();
      final outbox = sender();
      await outbox.drain();
      expect(await db.outboxDao.loadProblems(), hasLength(1));

      write.beforeRequest = null;
      await outbox.retry(id);

      expect(await db.outboxDao.count(), 0);
      expect(write.serverAttachments[1], hasLength(1));
    });

    test('Discard drops the op and its stored copy without a read', () async {
      final id = await queueUpload(1);
      write.beforeRequest = (_) async => throw const Forbidden();
      final outbox = sender();
      await outbox.drain();
      read.requests.clear();

      await outbox.discard(id);

      expect(await db.outboxDao.count(), 0);
      expect(await storedCopies(), isEmpty);
      expect(read.requests, isEmpty);
    });

    test('cancel before the send drops the op and the copy', () async {
      final id = await queueUpload(1);

      await sender().cancelUpload(id);

      expect(await db.outboxDao.count(), 0);
      expect(await storedCopies(), isEmpty);
    });

    test('cancel while sending aborts the request and drops the op', () async {
      final id = await queueUpload(1);
      final held = Completer<void>();
      final onItsWay = holdUploads(held.future);
      final outbox = sender();
      final drained = outbox.drain();
      await onItsWay;
      expect(
        (await db.outboxDao.watchPendingUploads(1).first).single.state.name,
        'sending',
      );

      await outbox.cancelUpload(id);
      expect(write.uploadCancelTokens.single!.isCancelled, isTrue);
      held.complete();
      await drained;

      expect(await db.outboxDao.count(), 0);
      expect(write.serverAttachments[1], isNull);
      expect(await storedCopies(), isEmpty);
    });

    test('an upload another isolate sends is waited for, then checked with '
        'no resend once it is stale', () async {
      final id = await queueUpload(1);
      await db.outboxDao.claim(id, at: now);
      await db.outboxDao.markPosted(id, at: now, attachmentsBefore: 0);
      await db.outboxDao.queueUpdate(
        2,
        const TaskChanges(done: true),
        now: now,
      );
      read.taskDetails[1] = const TaskDetails();
      final outbox = sender();

      await outbox.drain();

      expect(write.requests, ['update 2']);
      expect(outbox.state, OutboxSenderState.waiting);
      expect(timers.pendingWait, OutboxSender.inFlightRecheck);

      now = now.add(OutboxSender.staleSendingAfter);
      await fireNextAndSettle(outbox);

      expect(read.requests, ['task details 1']);
      expect(write.requests, ['update 2']);
      expect((await db.outboxDao.loadProblems()).single.operationId, id);
      expect(await storedCopies(), hasLength(1));
    });

    test('an upload another isolate left before its request is sent once it '
        'is stale, not looked up', () async {
      final id = await queueUpload(1);
      await db.outboxDao.claim(id, at: now);
      await db.outboxDao.queueUpdate(
        2,
        const TaskChanges(done: true),
        now: now,
      );
      read.taskDetails[1] = const TaskDetails();
      final outbox = sender();

      await outbox.drain();
      expect(write.requests, ['update 2']);

      now = now.add(OutboxSender.staleSendingAfter);
      await fireNextAndSettle(outbox);

      expect(write.requests.where((r) => r.startsWith('upload')), hasLength(1));
      expect(await db.outboxDao.loadProblems(), isEmpty);
      expect(await db.outboxDao.count(), 0);
      expect(await storedCopies(), isEmpty);
    });

    test('an upload whose sender is disposed during the read before its '
        'request is sent by the next start, not looked up', () async {
      await queueUpload(1);
      final reading = Completer<void>();
      final finishRead = Completer<void>();
      addTearDown(() {
        if (!finishRead.isCompleted) finishRead.complete();
      });
      read.beforeRequest = (request) async {
        if (request != 'task details 1' || reading.isCompleted) return;
        reading.complete();
        await finishRead.future;
      };
      final first = sender();
      final draining = first.drain();
      await reading.future;
      await first.dispose();
      finishRead.complete();
      await draining;
      expect(write.requests, isEmpty);

      await db.outboxDao.resetSending(now: now);
      await sender().drain();

      expect(write.requests.where((r) => r.startsWith('upload')), hasLength(1));
      expect(await db.outboxDao.loadProblems(), isEmpty);
      expect(await db.outboxDao.count(), 0);
    });

    test('a headless sender leaves uploads alone', () async {
      await queueUpload(1);
      await db.outboxDao.queueUpdate(
        2,
        const TaskChanges(done: true),
        now: now,
      );

      final outbox = sender(headless: true);
      await outbox.drain();

      expect(write.requests, ['update 2']);
      expect(outbox.state, OutboxSenderState.idle);
      expect(await db.outboxDao.count(), 1);
    });

    test('the first drain sweeps copies no op names', () async {
      await queueUpload(1);
      final orphan = File(p.join(root.path, 'uploads', 'a' * 32))
        ..writeAsBytesSync(const [0]);
      write.beforeRequest = (_) async => throw const Forbidden();

      await sender().drain();

      expect(orphan.existsSync(), isFalse);
      expect(await storedCopies(), hasLength(1));
    });

    test(
      'a copy being queued is not swept even though no op names it yet',
      () async {
        final source = File(p.join(root.path, 'picked'))
          ..writeAsBytesSync(const [1]);
        final stored = await uploads.store(source);

        await sender().drain();

        expect(await storedCopies(), [stored.name]);
      },
    );

    test('a delete of the task sent sets its uploads aside with their copies '
        'for the Undo; once that is over, the copies go', () async {
      await queueUpload(1);
      write.beforeRequest = (request) async {
        if (request.startsWith('upload')) throw const Forbidden();
      };
      final outbox = sender();
      await outbox.drain();
      await db.outboxDao.queueDelete(1, now: now);

      await outbox.drain();

      expect(await db.outboxDao.count(), 0);
      expect(await storedCopies(), hasLength(1));
      expect(timers.pendingWait, OutboxSender.setAsideFor);

      now = now.add(OutboxSender.setAsideFor);
      timers.fireNext();

      await until(() async => (await storedCopies()).isEmpty);
      expect(await db.outboxDao.uploadFiles(), isEmpty);
      expect(timers.active, isEmpty);
    });
  });

  group('uploads set aside for an Undo', () {
    test('an upload on its way when the delete is applied is set aside as '
        'maybe sent; if it lands after all, its copy goes and nothing goes '
        'back', () async {
      final id = await queueUpload(1);
      final reached = Completer<void>();
      final held = Completer<void>();
      write.afterRequest = (request) async {
        if (!request.startsWith('upload')) return;
        reached.complete();
        await held.future;
      };
      final outbox = sender();
      final uploading = outbox.drain();
      await reached.future;
      await db.outboxDao.queueDelete(1, now: now);

      final deleting = outbox.drain();
      await until(() async => await db.outboxDao.count() == 0);

      expect(write.requests, ['upload 1 photo.png', 'delete 1']);
      final entry = (await setAside()).single;
      expect(entry.op.id, id);
      expect(entry.op.state, OutboxState.pending.name);
      expect(entry.op.sentAt, now);
      expect(entry.op.lastAttemptAt, now);
      expect(await storedCopies(), hasLength(1));

      held.complete();
      await uploading;
      await deleting;

      expect(await storedCopies(), isEmpty);
      expect(await setAside(), isEmpty);
      expect(await db.outboxDao.requeueSetAsideUploads(1), 0);
      expect(await db.outboxDao.count(), 0);
    });

    test(
      'an upload conclusively refused after deletion can go after Undo',
      () async {
        final id = await queueUpload(1);
        final held = Completer<void>();
        final onItsWay = holdUploads(held.future);
        final outbox = sender();
        final uploading = outbox.drain();
        await onItsWay;
        await db.outboxDao.queueDelete(1, now: now);
        final deleting = outbox.drain();
        await until(() async => await db.outboxDao.count() == 0);

        held.complete();
        await uploading;
        await deleting;

        expect(write.requests, ['upload 1 photo.png', 'delete 1']);
        expect(write.serverAttachments[1], isNull);
        expect(await db.outboxDao.loadProblems(), isEmpty);
        final entry = (await setAside()).single;
        expect(entry.op.id, id);
        expect(entry.op.state, OutboxState.pending.name);
        expect(entry.op.sentAt, isNull);
        expect(await storedCopies(), hasLength(1));

        write.serverTasks[1] = tasks[0];
        await db.tasksDao.upsertAll([tasks[0]]);
        expect(await db.outboxDao.requeueSetAsideUploads(1), 1);
        read.taskDetails[1] = const TaskDetails();
        await outbox.drain();

        expect(
          read.requests,
          ['task details 1'],
          reason: 'the fence of the first request stays; nothing is looked for',
        );
        expect(write.requests.last, 'upload 1 photo.png');
        expect(write.serverAttachments[1], hasLength(1));
        expect(await db.outboxDao.count(), 0);
        expect(await storedCopies(), isEmpty);
      },
    );

    for (final recovery in ['not started', 'in flight', 'already failed']) {
      test('Undo before a definitive refusal lets that copy go with recovery '
          '$recovery', () async {
        final id = await queueUpload(1);
        final other = await queueUpload(1, bytes: const [4, 5, 6]);
        await db.outboxDao.markUncertain(other, sentAt: now);
        await db.outboxDao.markGivenUp(other, unconfirmedWrite);

        final reached = Completer<void>();
        final refused = Completer<void>();
        final retryReached = Completer<void>();
        final finishRetry = Completer<void>();
        write.beforeRequest = (request) async {
          if (!request.startsWith('upload')) return;
          if (reached.isCompleted) {
            if (recovery == 'in flight') {
              retryReached.complete();
              await finishRetry.future;
            }
            return;
          }
          reached.complete();
          await refused.future;
          throw const NotFound(code: 4002);
        };
        final outbox = sender();
        final uploading = outbox.drain();
        await reached.future;
        await db.outboxDao.queueDelete(1, now: now);
        final deleting = outbox.drain();
        await until(() async => await db.outboxDao.count() == 0);

        write.serverTasks[1] = tasks[0];
        await db.tasksDao.upsertAll([tasks[0]]);
        expect(await db.outboxDao.requeueSetAsideUploads(1), 2);
        final [restored, untouched] = await db.outboxDao.all();
        expect(restored.id, isNot(id));
        expect(restored.sentAt, now);

        final lookupReached = Completer<void>();
        final finishLookup = Completer<void>();
        Future<void>? recovering;
        if (recovery != 'not started') {
          read.beforeRequest = (request) async {
            if (request != 'task details 1') return;
            lookupReached.complete();
            await finishLookup.future;
          };
          recovering = sender().drain();
          await lookupReached.future;
          if (recovery == 'already failed') {
            finishLookup.complete();
            await recovering;
            expect(
              (await db.outboxDao.find(restored.id))?.state,
              OutboxState.failed.name,
            );
          }
        }

        refused.complete();
        if (recovery == 'in flight') {
          await Future.any([retryReached.future, uploading]);
          finishLookup.complete();
          await recovering;
          expect(retryReached.isCompleted, isTrue);
          final sending = (await db.outboxDao.all()).first;
          expect(sending.state, OutboxState.sending.name);
          expect(sending.sentAt, isNull);
          finishRetry.complete();
        }
        await uploading;
        await deleting;

        expect(read.requests, [
          'task details 1',
          if (recovery != 'not started') 'task details 1',
        ]);
        expect(write.requests, [
          'upload 1 photo.png',
          'delete 1',
          'upload 1 photo.png',
        ]);
        final attachment = write.serverAttachments[1]!.single;
        expect(write.uploadedBytes[attachment.id], [1, 2, 3]);
        expect(await db.outboxDao.all(), [untouched]);
        expect(await storedCopies(), [
          decodeQueuedUpload(untouched.payload).file,
        ]);
      });
    }

    test(
      'Undo before a lost upload answer still only looks for the file',
      () async {
        await queueUpload(1);
        final stored = Completer<void>();
        final lost = Completer<void>();
        write.afterRequest = (request) async {
          if (!request.startsWith('upload') || stored.isCompleted) return;
          stored.complete();
          await lost.future;
          throw const NetworkFailure(NetworkProblem.timeout);
        };
        final outbox = sender();
        final uploading = outbox.drain();
        await stored.future;
        await db.outboxDao.queueDelete(1, now: now);
        final deleting = outbox.drain();
        await until(() async => await db.outboxDao.count() == 0);

        write.serverTasks[1] = tasks[0];
        await db.tasksDao.upsertAll([tasks[0]]);
        expect(await db.outboxDao.requeueSetAsideUploads(1), 1);
        // The read has not caught up with the upload.
        read.taskDetails[1] = const TaskDetails();

        lost.complete();
        await uploading;
        await deleting;

        expect(read.requests, ['task details 1', 'task details 1']);
        expect(write.requests, ['upload 1 photo.png', 'delete 1']);
        expect(write.serverAttachments[1], hasLength(1));
        final op = (await db.outboxDao.all()).single;
        expect(op.sentAt, now);
        expect(op.state, OutboxState.failed.name);
        expect(await storedCopies(), [decodeQueuedUpload(op.payload).file]);
      },
    );

    test('the next start drops every set-aside upload and its copy, even '
        'inside the Undo window; a later sweep keeps them and arms the drop, '
        'and dispose cancels it', () async {
      await queueUpload(1);
      await db.outboxDao.queueDelete(1, now: now);
      final outbox = sender();
      await outbox.drain();
      expect(write.requests, ['delete 1']);
      expect(await storedCopies(), hasLength(1));
      expect(timers.pendingWait, OutboxSender.setAsideFor);

      now = now.add(const Duration(seconds: 5));
      await outbox.sweepUploads();

      expect(await storedCopies(), hasLength(1));
      expect(
        timers.pendingWait,
        OutboxSender.setAsideFor - const Duration(seconds: 5),
      );

      await outbox.dispose();

      expect(timers.active, isEmpty);

      await sender().drain();

      expect(await storedCopies(), isEmpty);
      expect(await setAside(), isEmpty);
      expect(await db.outboxDao.uploadFiles(), isEmpty);
      expect(timers.active, isEmpty);
    });

    test('a headless sender sets the uploads of a deleted task aside and '
        'leaves them and their copies to the app, also past their '
        'time', () async {
      final app = sender();
      await app.drain();
      await queueUpload(1);
      await db.outboxDao.queueDelete(1, now: now);
      final background = sender(headless: true);

      await background.drain();

      expect(write.requests, ['delete 1']);
      expect(await db.outboxDao.count(), 0);
      expect(await db.outboxDao.loadProblems(), isEmpty);
      expect(await db.outboxDao.uploadFiles(), hasLength(1));
      expect(await storedCopies(), hasLength(1));
      expect(timers.active, isEmpty);

      now = now.add(OutboxSender.setAsideFor + const Duration(seconds: 1));
      await background.sweepUploads();

      expect(await db.outboxDao.uploadFiles(), hasLength(1));
      expect(await storedCopies(), hasLength(1));

      await app.sweepUploads();

      expect(await db.outboxDao.uploadFiles(), isEmpty);
      expect(await storedCopies(), isEmpty);
    });
  });

  test('discarding a problem of a task the server no longer has takes its '
      'uploads and their copies with it', () async {
    await db.outboxDao.queueUpdate(
      1,
      const TaskChanges(title: 'Renamed'),
      now: now,
    );
    write.beforeRequest = (_) async => throw const NotFound(code: 4002);
    final outbox = sender();
    await outbox.drain();
    final problem = (await db.outboxDao.loadProblems()).single;
    await queueUpload(1);
    read.allTasks = [tasks[1]];

    await outbox.discard(problem.operationId);

    expect(await db.tasksDao.findRow(1), isNull);
    expect(await db.outboxDao.count(), 0);
    expect(await storedCopies(), isEmpty);
  });

  test("Use the web's for a task the server no longer has takes its uploads "
      'and their copies with it, as Discard does', () async {
    await db.outboxDao.queueUpdate(
      1,
      const TaskChanges(description: '<p>Mine</p>', descriptionBase: ''),
      now: now,
    );
    write.serverTasks[1] = tasks[0].copyWith(description: '<p>Web</p>');
    final outbox = sender();
    await outbox.drain();
    final problem = (await db.outboxDao.loadProblems()).single;
    expect(problem.failure, isA<DescriptionConflict>());
    await queueUpload(1);
    read.allTasks = [tasks[1]];

    await outbox.useWebDescription(problem.operationId);

    expect(write.requests.where((r) => r.startsWith('upload')), isEmpty);
    expect(await db.tasksDao.findRow(1), isNull);
    expect(await db.outboxDao.count(), 0);
    expect(await storedCopies(), isEmpty);
  });

  group('a queued delete', () {
    test('holds the uploads of its task back; once the delete is applied, '
        'they are set aside and their copies go after the Undo', () async {
      await queueUpload(1);
      await queueUpload(2, name: 'other.png', bytes: const [4, 5]);
      await db.outboxDao.queueDelete(1, now: now);
      write.beforeRequest = (request) async {
        if (request.startsWith('delete')) {
          throw const NetworkFailure(NetworkProblem.unreachable);
        }
      };
      final outbox = sender();

      await outbox.drain();

      expect(write.requests, ['delete 1', 'upload 2 other.png']);
      expect(await storedCopies(), hasLength(1));
      expect(outbox.state, OutboxSenderState.waiting);

      write.beforeRequest = null;
      await outbox.sendNow();

      expect(write.requests, ['delete 1', 'upload 2 other.png', 'delete 1']);
      expect(await db.outboxDao.count(), 0);
      expect(await storedCopies(), hasLength(1));
      expect(timers.pendingWait, OutboxSender.setAsideFor);

      now = now.add(OutboxSender.setAsideFor);
      timers.fireNext();

      await until(() async => (await storedCopies()).isEmpty);
    });

    test('taken back, the uploads go on', () async {
      await queueUpload(1);
      await db.outboxDao.queueDelete(1, now: now);
      write.beforeRequest = (_) =>
          throw const NetworkFailure(NetworkProblem.unreachable);
      final outbox = sender();
      await outbox.drain();
      expect(write.requests, ['delete 1']);

      write.beforeRequest = null;
      await db.outboxDao.unqueueDelete(1);
      await outbox.drain();

      expect(write.requests, ['delete 1', 'upload 1 photo.png']);
      expect(await db.outboxDao.count(), 0);
      expect(await storedCopies(), isEmpty);
    });

    test('behind a create never sent drops both without a request and '
        'sweeps the copies', () async {
      final id = await db.outboxDao.queueCreate(
        const NewTask(title: 'New', projectId: 7),
        now: now,
      );
      await queueUpload(id);
      await db.outboxDao.queueDelete(id, now: now);
      expect(await storedCopies(), hasLength(1));

      await sender().drain();

      expect(write.requests, isEmpty);
      expect(await db.outboxDao.count(), 0);
      expect(await db.tasksDao.findRow(id), isNull);
      expect(await storedCopies(), isEmpty);
    });

    test('behind a create the server refuses goes with it, and so do the '
        'copies', () async {
      final id = await db.outboxDao.queueCreate(
        const NewTask(title: 'New', projectId: 7),
        now: now,
      );
      await queueUpload(id);
      await db.outboxDao.queueUpdate(
        id,
        const TaskChanges(done: true),
        now: now,
      );
      write.beforeRequest = (request) async {
        if (request.startsWith('create')) {
          // Deleted while the create is on its way.
          await db.outboxDao.queueDelete(id, now: now);
          throw const DomainError(400, code: 4001);
        }
      };

      await sender().drain();

      expect(write.requests, ['create New']);
      expect(await db.outboxDao.count(), 0);
      expect(await db.tasksDao.findRow(id), isNull);
      expect(await storedCopies(), isEmpty);
    });
  });

  group('dangling cover', () {
    test(
      'an update refused with 4020 goes once more with the cover cleared',
      () async {
        write.covers[1] = 99;
        await db.outboxDao.queueUpdate(
          1,
          const TaskChanges(title: 'Renamed'),
          now: now,
        );

        await sender().drain();

        expect(write.requests, ['update 1', 'update 1']);
        expect(write.updates.single.$2, isA<TaskChanges>());
        expect(write.updates.single.$2.coverImageAttachmentId, 0);
        expect(write.updates.single.$2.title, 'Renamed');
        expect(write.covers[1], 0);
        expect((await db.tasksDao.find(1))!.title, 'Renamed');
        expect(await db.outboxDao.count(), 0);
      },
    );

    test('a cover deleted on the server before its change went is left out, '
        'and the rest of the change goes', () async {
      await db.outboxDao.queueUpdate(
        1,
        const TaskChanges(title: 'Renamed', coverImageAttachmentId: 99),
        now: now,
      );

      await sender().drain();

      expect(write.requests, ['update 1', 'update 1']);
      expect(write.updates.single.$2, const TaskChanges(title: 'Renamed'));
      expect(write.covers[1], isNull);
      expect((await db.tasksDao.find(1))!.title, 'Renamed');
      expect(await db.outboxDao.loadProblems(), isEmpty);
      expect(await db.outboxDao.count(), 0);
    });

    test('a cover deleted meanwhile on a task that still names a deleted one: '
        'left out, then the old one cleared', () async {
      write.covers[1] = 98;
      await db.outboxDao.queueUpdate(
        1,
        const TaskChanges(title: 'Renamed', coverImageAttachmentId: 99),
        now: now,
      );

      await sender().drain();

      expect(write.requests, ['update 1', 'update 1', 'update 1']);
      expect(
        write.updates.single.$2,
        const TaskChanges(title: 'Renamed', coverImageAttachmentId: 0),
      );
      expect(write.covers[1], 0);
      expect(write.serverTasks[1]!.title, 'Renamed');
      expect(await db.outboxDao.loadProblems(), isEmpty);
      expect(await db.outboxDao.count(), 0);
    });

    test('a cover alone whose attachment is gone is not written: the task is '
        'read instead', () async {
      await db.outboxDao.queueUpdate(
        1,
        const TaskChanges(coverImageAttachmentId: 99),
        now: now,
      );

      await sender().drain();

      expect(write.requests, ['update 1']);
      expect(write.updates, isEmpty);
      expect(read.requests, contains('task 1'));
      expect(await db.outboxDao.loadProblems(), isEmpty);
      expect(await db.outboxDao.count(), 0);
    });

    test('a second 4020 is a problem', () async {
      write.beforeRequest = (_) async =>
          throw const DomainError(400, code: 4020);
      await db.outboxDao.queueUpdate(
        1,
        const TaskChanges(title: 'Renamed'),
        now: now,
      );

      await sender().drain();

      expect(write.requests, ['update 1', 'update 1']);
      expect(
        decodeFailure((await db.outboxDao.all()).single.lastError!).code,
        4020,
      );
    });
  });

  group('the queue and the uploads', () {
    void failBoth() => write.beforeRequest = (request) async {
      if (request == 'update 2') {
        throw const NetworkFailure(NetworkProblem.unreachable);
      }
      if (request.startsWith('upload')) throw const ServerFailure(503);
    };

    Future<void> queueBoth() async {
      await queueUpload(1);
      await db.outboxDao.queueUpdate(
        2,
        const TaskChanges(done: true),
        now: now,
      );
    }

    test('an upload waiting out its backoff while the queue is idle is what '
        'the sender waits for, and Send now reports it; with an op of the '
        'queue waiting too, that op is', () async {
      await queueUpload(1);
      failBoth();
      // Its lookups fail; the read before its request does not.
      read.beforeRequest = (_) async {
        if (write.requests.isNotEmpty) throw const ServerFailure(503);
      };
      final outbox = sender();

      await outbox.drain();

      expect(outbox.state, OutboxSenderState.waiting);
      expect(outbox.blockedBy, isA<ServerFailure>());
      expect(await outbox.sendNow(), isA<ServerFailure>());
      expect(write.requests, ['upload 1 photo.png']);

      await db.outboxDao.queueUpdate(
        2,
        const TaskChanges(done: true),
        now: now,
      );
      write.requests.clear();

      expect(await outbox.sendNow(), isA<NetworkFailure>());
      expect(write.requests, ['update 2']);
      expect(outbox.state, OutboxSenderState.waiting);
      expect(timers.active, hasLength(2));
    });

    test('a database error while sending the uploads is logged, not thrown: '
        'the drain resolves, the sender is idle and the same sender sends '
        'the upload later', () async {
      final id = await queueUpload(1);
      await db.customStatement(
        'CREATE TRIGGER claim_fails BEFORE UPDATE ON outbox '
        "WHEN NEW.kind = 'uploadAttachment' "
        "BEGIN SELECT RAISE(ABORT, 'disk full'); END",
      );
      final records = <LogRecord>[];
      final subscription = Logger.root.onRecord.listen(records.add);
      addTearDown(subscription.cancel);
      final outbox = sender();

      await outbox.drain();

      expect(write.requests, isEmpty);
      expect(outbox.state, OutboxSenderState.idle);
      expect([
        for (final record in records) record.message,
      ], contains(startsWith('Sending the uploads failed')));
      expect((await db.outboxDao.find(id))!.state, OutboxState.pending.name);

      await db.customStatement('DROP TRIGGER claim_fails');
      await outbox.drain();

      expect(write.requests, ['upload 1 photo.png']);
      expect(await db.outboxDao.count(), 0);
      expect(outbox.state, OutboxSenderState.idle);
    });

    test('a drain with an edit and an upload is one stretch of draining: the '
        'uploads start before the queue goes idle', () async {
      await queueBoth();
      final outbox = sender();
      final states = <OutboxSenderState>[];
      final subscription = outbox.states.listen(states.add);
      addTearDown(subscription.cancel);

      await outbox.drain();

      expect(write.requests, ['update 2', 'upload 1 photo.png']);
      expect(states, [
        OutboxSenderState.idle,
        OutboxSenderState.draining,
        OutboxSenderState.idle,
      ]);
    });

    test('pause with the queue and the uploads both waiting cancels both '
        'timers', () async {
      await queueBoth();
      failBoth();
      final outbox = sender();
      await outbox.drain();
      expect(outbox.state, OutboxSenderState.waiting);
      expect(timers.active, hasLength(2));

      outbox.pause();

      expect(timers.active, isEmpty);
      expect(outbox.state, OutboxSenderState.paused);
      expect(outbox.blockedBy, isNull);
    });

    test('dispose with the queue and the uploads both waiting cancels both '
        'timers', () async {
      await queueBoth();
      failBoth();
      final outbox = sender();
      await outbox.drain();
      expect(timers.active, hasLength(2));

      await outbox.dispose();

      expect(timers.active, isEmpty);
    });

    test('an upload another isolate sends names no failure, also after an '
        'attempt here failed: the sender only waits for it', () async {
      final id = await queueUpload(1);
      write.beforeRequest = (request) async {
        if (request.startsWith('upload')) throw const ServerFailure(503);
      };
      final outbox = sender();
      await outbox.drain();
      expect(outbox.blockedBy, isA<ServerFailure>());
      now = now.add(const Duration(seconds: 3));
      expect(await db.outboxDao.claim(id, at: now), isNotNull);

      await fireNextAndSettle(outbox);

      expect(outbox.state, OutboxSenderState.waiting);
      expect(timers.pendingWait, OutboxSender.inFlightRecheck);
      expect(outbox.blockedBy, isNull);
      expect(await outbox.sendNow(), isNull);
      expect(write.requests, ['upload 1 photo.png']);
    });

    test('an upload waiting out its own backoff still names its failure '
        'while another one is in flight elsewhere', () async {
      final first = await queueUpload(1);
      await queueUpload(2, name: 'b.txt', bytes: const [9]);
      write.beforeRequest = (request) async {
        if (request.startsWith('upload')) throw const ServerFailure(503);
      };
      final outbox = sender();
      await outbox.drain();
      expect(write.requests, ['upload 1 photo.png', 'upload 2 b.txt']);
      expect(await db.outboxDao.claim(first, at: now), isNotNull);

      await fireNextAndSettle(outbox);

      expect(outbox.state, OutboxSenderState.waiting);
      expect(timers.pendingWait, OutboxSender.initialBackoff);
      expect(outbox.blockedBy, isA<ServerFailure>());
    });
  });
}

/// Traefik's answer while no backend is up.
final class _ProxyPage implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async => ResponseBody.fromString(
    '404 page not found\n',
    404,
    headers: {
      Headers.contentTypeHeader: ['text/plain; charset=utf-8'],
    },
  );

  @override
  void close({bool force = false}) {}
}

/// The server behind a read client's transport, answering every request as
/// [answer] does.
final class _Answering implements HttpClientAdapter {
  new(this.answer);

  final ResponseBody Function(RequestOptions request) answer;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async => answer(options);

  @override
  void close({bool force = false}) {}
}
