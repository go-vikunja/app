import 'dart:convert';
import 'dart:math';

import 'package:drift/drift.dart';
import 'package:vikunja_domain/vikunja_domain.dart';
import 'package:vikunja_logic/vikunja_logic.dart';
import 'package:vikunja_mobile/core/attachments/pending_upload.dart';
import 'package:vikunja_mobile/core/db/app_database.dart';
import 'package:vikunja_mobile/core/db/epoch_millis.dart';
import 'package:vikunja_mobile/core/db/tables/labels.dart';
import 'package:vikunja_mobile/core/db/tables/outbox.dart';
import 'package:vikunja_mobile/core/db/tables/sync_state.dart';
import 'package:vikunja_mobile/core/db/tables/task_id_remaps.dart';
import 'package:vikunja_mobile/core/db/tables/tasks.dart';
import 'package:vikunja_mobile/core/db/watch_tables.dart';
import 'package:vikunja_mobile/core/outbox/apply_task_changes.dart';
import 'package:vikunja_mobile/core/outbox/failure_json.dart';
import 'package:vikunja_mobile/core/outbox/label_op_json.dart';
import 'package:vikunja_mobile/core/outbox/new_task_json.dart';
import 'package:vikunja_mobile/core/outbox/posted_at_json.dart';
import 'package:vikunja_mobile/core/outbox/set_aside_upload_json.dart';
import 'package:vikunja_mobile/core/outbox/sync_problem.dart';
import 'package:vikunja_mobile/core/outbox/task_changes_json.dart';
import 'package:vikunja_mobile/core/outbox/task_deletion.dart';
import 'package:vikunja_mobile/core/outbox/upload_json.dart';
import 'package:vikunja_mobile/core/repositories/task_lists.dart';

part 'outbox_dao.g.dart';

enum OutboxState { pending, sending, failed }

/// What [OutboxDao.unqueueDelete] found.
enum DeleteUnqueue {
  /// The delete was still here and is gone; the task shows again. It was
  /// never sent, or the server refused it.
  cancelled,

  /// Like [cancelled], but an earlier attempt may have reached the server
  /// without this device seeing the answer (a timeout, a 5xx, a kill in
  /// flight), so the server may have the task in its trash.
  cancelledAfterAttempt,

  /// The delete is on its way to the server; nothing changed.
  sending,

  /// No delete of the task is queued.
  notQueued,
}

/// The queue of task and label writes and the local side of each task
/// write: a queued change is applied to the task row in the same
/// transaction, so the row shows it at once, and `pending_changes` keeps
/// the merged unsent fields for the sync's upserts.
///
/// A delete is an op like the others: it hides the row and waits behind
/// the task's queued ops, which stay, so their changes reach the server
/// first, and it can be taken back ([unqueueDelete]) until it is sent.
///
/// A task created here lives under a temporary negative id until its
/// create is answered. While the create has not left the device an edit
/// folds into it; a delete queues behind it, and once the sender gets to
/// the create both go without a request ([cancelDeletedCreate]). Once the
/// create may be on the server (in flight, or without an answer) later ops
/// queue behind it under the temporary id, which [completeCreate] rewrites
/// to the server id. A relation may name such a task as the other task
/// too: the remap rewrites those references, and an op that still names a
/// temporary id waits.
///
/// An upload is an op of its own per file, never merged or folded: it
/// follows its task's id like any other op, but it never holds up the
/// queue ([nextInLine] leaves uploads out; the sender takes them from
/// [queuedUploads] when nothing else is ready) and waits while a delete of
/// its task is queued; once the server has made the delete it leaves the
/// queue for the Undo ([setAsideUploadsOf]) and comes back after a restore
/// ([requeueSetAsideUploads]). Its stored copy is the caller's to delete.
///
/// Label ops (`createLabel`, `updateLabel`, `deleteLabel`) share the queue
/// and its order under task id 0 with their label in `label_id`; they are
/// queued and completed by `LabelOpsDao`. A task update that names a label
/// created here waits for that label's create, and its label ids follow
/// the remap.
@DriftAccessor(tables: [Outbox, Tasks, TaskIdRemaps, SyncState, Labels])
final class OutboxDao extends DatabaseAccessor<AppDatabase>
    with _$OutboxDaoMixin {
  new(super.attachedDatabase);

  /// `sync_state` key: how many temporary ids were handed out; the next
  /// one is minus one more. Never reused, so a remap stays unambiguous.
  static const localTaskIdsKey = 'local_task_ids';

  /// `sync_state` key: the process whose senders claim ops (see
  /// [resetSending]).
  static const sendingProcessKey = 'outbox_sending_process';

  /// `sync_state` key: the uploads [setAsideUploadsOf] set aside.
  static const setAsideUploadsKey = 'outbox_set_aside_uploads';

  /// The names of the kinds that [OutboxOperationKind.createsOnServer].
  static final createKinds = Set<String>.unmodifiable({
    for (final kind in OutboxOperationKind.values)
      if (kind.createsOnServer) kind.name,
  });

  static final String _recurringScheduleError = encodeFailure(
    recurringScheduleConflict,
  );

  static final String _unconfirmedWriteError = encodeFailure(unconfirmedWrite);

  // Keep the claim with the upload payload, including when it is set aside
  // for Undo. Wall-clock timestamps can repeat across different claims.
  static const _recoveryClaimKey = '_recovery_claim';
  static const _recoveryClaimPath = '\$.$_recoveryClaimKey';

  static Expression<bool> _isNotScheduleNotice($OutboxTable o) =>
      o.lastError.isNull() | o.lastError.equals(_recurringScheduleError).not();

  final _random = Random.secure();

  /// Inserts the task under the next temporary id, with its reminders, and
  /// queues its create; returns that id. The row has no `updated`: that is
  /// a server time, and the sync's watermark must not take a device time.
  Future<int> queueCreate(NewTask task, {required DateTime now}) =>
      transaction(() async {
        final id = await _nextLocalId();
        final row = TaskRow(
          id: id,
          projectId: task.projectId,
          title: task.title,
          description: task.description,
          done: false,
          dueDate: _inWholeSeconds(task.dueDate),
          startDate: _inWholeSeconds(task.startDate),
          endDate: _inWholeSeconds(task.endDate),
          priority: task.priority.value,
          percentDone: task.percentDone,
          hexColor: task.hexColor,
          identifier: '',
          taskIndex: 0,
          isFavorite: task.isFavorite,
          position: 0,
          repeatAfter: task.repeatAfter.inSeconds,
          repeatMode: task.repeatMode.value,
          bucketId: 0,
          created: now.toUtc(),
          commentCount: 0,
          isUnread: false,
          pendingDelete: false,
        );
        await into(tasks).insert(row);
        if (task.reminders.isNotEmpty) {
          await attachedDatabase.tasksDao.applyChildChanges(
            row,
            TaskChanges(reminders: task.reminders),
          );
        }
        await _insert(
          kind: OutboxOperationKind.createTask,
          taskId: id,
          payload: encodeNewTask(task),
          now: now,
        );
        return id;
      });

  /// Queues the upload of the stored copy [upload] to the task, following
  /// a temporary id whose create was answered meanwhile; returns the op's
  /// id. Null when the task is unknown here or queued for deletion.
  Future<String?> queueUpload(
    int localOrServerId,
    QueuedUpload upload, {
    required DateTime now,
  }) => transaction(() async {
    final taskId = await attachedDatabase.tasksDao.resolveId(localOrServerId);
    final row = await _row(taskId);
    if (row == null || row.pendingDelete) return null;
    return await _insert(
      kind: OutboxOperationKind.uploadAttachment,
      taskId: taskId,
      payload: encodeQueuedUpload(upload),
      now: now,
    );
  });

  /// Whether an upload to the task can be queued: its row is here and not
  /// queued for deletion.
  Future<bool> takesUploads(int localOrServerId) async {
    final row = await _row(
      await attachedDatabase.tasksDao.resolveId(localOrServerId),
    );
    return row != null && !row.pendingDelete;
  }

  /// Applies [requested] to the row and its labels, assignees, reminders
  /// and relations, and a cover to the task's stored details (a details
  /// read that started earlier then stores nothing), and queues it, merged
  /// into the task's unsent update op
  /// when there is one that was never sent without an answer (see
  /// [_unsentUpdate]), or into its create while that has not left the
  /// device: reminders fold into the create, while labels, assignees,
  /// relations, kanban placements, list positions and done, which need the
  /// task's id on the server, stay queued behind it; a project move drops
  /// the placements and positions queued before it. A temporary id whose
  /// create was answered meanwhile is followed to the server id, the task's
  /// own and those its relations name, and so is a label created here; one
  /// whose create was discarded is left out. A repeating task's Done queued
  /// while nothing else of the task is carries the occurrence the row shows
  /// as its done base. False when the task is unknown here or queued for
  /// deletion, or its description is not [ifDescription] when that is
  /// given.
  Future<bool> queueUpdate(
    int localOrServerId,
    TaskChanges requested, {
    required DateTime now,
    String? ifDescription,
  }) => transaction(() async {
    final taskId = await attachedDatabase.tasksDao.resolveId(localOrServerId);
    final changes = await _withResolvedLabels(
      await _withResolvedRelations(requested),
      taskId,
    );
    final row = await _row(taskId);
    if (row == null || row.pendingDelete) return false;
    if (ifDescription != null && row.description != ifDescription) {
      return false;
    }
    var queued = _withShownProject(row, _withShownOccurrence(row, changes));
    var pending = _pendingOf(row);
    if (taskId < 0) {
      final create = await _createOf(taskId);
      if (create != null && neverReachedServer(create)) {
        await _write(
          create.id,
          _retaken(
            encodeNewTask(
              applyChangesToNewTask(decodeNewTask(create.payload), changes),
            ),
          ),
        );
        queued = changesAfterCreate(changes);
        if (changes.projectId != null) {
          await _dropUnsentPlacements(taskId);
          pending = withoutPlacements(pending);
        }
      }
    }
    if (!queued.isEmpty) {
      final existing = await _unsentUpdate(taskId);
      if (existing != null) {
        var earlier = decodeTaskChanges(existing.payload);
        // The Undo takes its Done's base back too: kept, a later Done after
        // one on the web would send only the dates the Undo restored and
        // rewind the task.
        if (queued.done == false) earlier = withoutDoneBase(earlier);
        final merged = await _merged(earlier, queued);
        await _write(existing.id, _retaken(encodeTaskChanges(merged)));
      } else {
        await _insert(
          kind: OutboxOperationKind.updateTask,
          taskId: taskId,
          payload: encodeTaskChanges(queued),
          now: now,
        );
      }
      pending = await _merged(pending, queued);
    }
    final applied = applyTaskChanges(row, changes, now: now).copyWith(
      pendingChanges: Value(
        pending.isEmpty ? null : encodeTaskChanges(pending),
      ),
    );
    await update(tasks).replace(applied);
    await attachedDatabase.tasksDao.applyChildChanges(applied, changes);
    if (changes.coverImageAttachmentId case final cover?) {
      await attachedDatabase.taskDetailsDao.storeCover(taskId, cover);
    }
    return true;
  });

  /// [queueUpdate] for a change with which the server moves the task in its
  /// views: where it was before, for the Undo ([queueUndoDone],
  /// [queueUndoMove]). Null when nothing was changed.
  Future<TaskPlaces?> queueMoving(
    int localOrServerId,
    TaskChanges changes, {
    required DateTime now,
  }) => transaction(() async {
    final taskId = await attachedDatabase.tasksDao.resolveId(localOrServerId);
    final row = await _row(taskId);
    if (row == null) return null;
    final places = await _placesOf(row);
    return await queueUpdate(taskId, changes, now: now) ? places : null;
  });

  Future<TaskPlaces> _placesOf(TaskRow row) async {
    final pending = _pendingOf(row);
    return (
      stored: await attachedDatabase.listSnapshotsDao.placesOf(
        row.id,
        projectId: row.projectId,
      ),
      queued: TaskChanges(
        kanban: pending.kanban,
        positions: pending.positions,
        restoredViews: pending.restoredViews,
      ),
    );
  }

  /// Queues the Undo of a Done as [queueUpdate] does, with what the server
  /// changes with it as it was in [previous] and [places]: a repeating
  /// task's dates and reminders, which it moves on, and its checklist, which
  /// it clears, and the card's columns. While the Done has not left the
  /// device it changed nothing there: only a card move goes back that was
  /// queued before it, which it dropped ([TaskChanges.merge]). What an edit
  /// queued since has set stays (it is what the user set last).
  Future<bool> queueUndoDone(
    Task previous,
    TaskPlaces places, {
    required DateTime now,
  }) => transaction(() async {
    final taskId = await attachedDatabase.tasksDao.resolveId(previous.id);
    final row = await _row(taskId);
    if (row == null) return false;
    final unsent = switch (await _unsentUpdate(taskId)) {
      final op? => decodeTaskChanges(op.payload),
      null => const TaskChanges(),
    };
    final pending = _pendingOf(row);
    final sent = unsent.done != true;
    var undo = const TaskChanges(done: false);
    if (sent && previous.repeats) {
      undo = TaskChanges(
        done: false,
        dueDate: unsent.dueDate == null ? _setTo(previous.dueDate) : null,
        startDate: unsent.startDate == null ? _setTo(previous.startDate) : null,
        endDate: unsent.endDate == null ? _setTo(previous.endDate) : null,
        reminders: unsent.reminders == null && previous.reminders.isNotEmpty
            ? previous.reminders
            : null,
      );
      if (unsent.description == null) {
        undo = undo.merge(
          _ticksRestored(
            previous.description,
            shown: row.description,
            answered: pending.done != true,
          ),
        );
      }
    }
    if (row.projectId == previous.projectId) {
      if (sent) {
        undo = undo.merge(
          await _columnsBack(
            places.stored,
            done: false,
            // Without such a column the Done left the card in its own.
            on: (view) =>
                (previous.repeats ? view.defaultBucketId : view.doneBucketId) !=
                0,
          ),
        );
      }
      undo = undo
          .merge(await _columnsBack(places.queued, done: false))
          .merge(await _columnsBack(pending, done: false));
    }
    return await queueUpdate(taskId, undo, now: now);
  });

  /// The columns of [places] on the boards the test [on] takes, without one
  /// that contradicts [done]: a move there would change it.
  Future<TaskChanges> _columnsBack(
    TaskChanges places, {
    required bool done,
    bool Function(ProjectView view)? on,
  }) async {
    final columns = <int, BucketPlacement>{};
    for (final MapEntry(key: viewId, value: placement)
        in places.kanban?.entries ?? const <MapEntry<int, BucketPlacement>>[]) {
      final view = await attachedDatabase.projectsDao.loadView(viewId);
      if (view == null) continue;
      final doneBucket = view.doneBucketId;
      if (doneBucket != 0 && (placement.bucketId == doneBucket) != done) {
        continue;
      }
      if (on == null || on(view)) columns[viewId] = placement;
    }
    return columns.isEmpty
        ? const TaskChanges()
        : TaskChanges(
            kanban: columns,
            restoredViews: _restoredOf(places, columns.keys),
          );
  }

  static Set<int>? _restoredOf(TaskChanges places, Iterable<int> viewIds) {
    final views = viewIds.toSet().intersection(places.restoredViews ?? {});
    return views.isEmpty ? null : views;
  }

  /// Queues the way back to the project of [previous], and to its [places]
  /// there: the server forgets them with the move, and a change of project
  /// drops the queued ones ([TaskChanges.merge]).
  Future<bool> queueUndoMove(
    Task previous,
    TaskPlaces places, {
    required DateTime now,
  }) => transaction(() async {
    final taskId = await attachedDatabase.tasksDao.resolveId(previous.id);
    final row = await _row(taskId);
    if (row == null) return false;
    final sent = switch (await _unsentUpdate(taskId)) {
      final op? => decodeTaskChanges(op.payload).projectId == null,
      null => true,
    };
    var undo = TaskChanges(projectId: previous.projectId);
    for (final back in [if (sent) places.stored, places.queued]) {
      undo = undo.merge(await _columnsBack(back, done: row.done));
      if (back.positions case final positions?) {
        undo = undo.merge(
          TaskChanges(
            positions: positions,
            restoredViews: _restoredOf(back, positions.keys),
          ),
        );
      }
    }
    return await queueUpdate(taskId, undo, now: now);
  });

  /// Only a date the task had: the server never moves an unset one.
  static DateChange? _setTo(DateTime? date) =>
      date == null ? null : DateChange.set(date);

  /// The checklist ticks of [previous] put back. While the Done is not
  /// [answered], the server's description is taken to be [previous] without
  /// them, or [shown] when that is neither. Once it is, [shown] still being
  /// [previous] means a server before 2.4, which keeps them.
  static TaskChanges _ticksRestored(
    String previous, {
    required String shown,
    required bool answered,
  }) {
    final ticks = checklistTicksOf(previous);
    if (ticks.isEmpty || (answered && shown == previous)) {
      return const TaskChanges();
    }
    final cleared = withoutChecklistTicks(previous);
    final edited = shown != previous && shown != cleared;
    final base = edited ? shown : cleared;
    final restored = edited ? rebaseChecklistToggles(shown, ticks) : previous;
    return restored == base
        ? const TaskChanges()
        : TaskChanges(
            description: restored,
            descriptionBase: base,
            checklistToggles: ticks,
          );
  }

  /// A move carries the project the row shows as its base; merged into an
  /// unsent move it keeps that one's, so the sender can tell a move taken
  /// back.
  static TaskChanges _withShownProject(TaskRow row, TaskChanges changes) =>
      changes.projectId == null
      ? changes
      : withProjectBase(changes, row.projectId);

  /// A Done of a repeating task carries the occurrence the row shows as its
  /// done base, so the sender can tell a Done made on the web meanwhile.
  /// Only while nothing of the task is queued: then the row is the server's
  /// task as last seen, not a local edit.
  static TaskChanges _withShownOccurrence(TaskRow row, TaskChanges changes) {
    final repeats =
        row.repeatAfter > 0 || row.repeatMode == RepeatMode.monthly.value;
    if (row.id < 0 ||
        changes.done != true ||
        changes.doneBase != null ||
        row.done ||
        !repeats ||
        row.pendingChanges != null) {
      return changes;
    }
    return withDoneBase(
      changes,
      DoneBase(
        dueDate: row.dueDate,
        startDate: row.startDate,
        endDate: row.endDate,
        doneAt: row.doneAt,
      ),
    );
  }

  /// Hides the row and queues the delete behind the task's other ops,
  /// which stay with the row's `pending_changes`; the delete is sent once
  /// they are. A temporary id whose create was answered meanwhile is
  /// followed to the server id. A create that has not left the device goes
  /// with the delete once the sender gets to it; one the server refused, or
  /// a row without its create, is discarded at once with every op. A failed
  /// create that may have reached the server (`sent_at`) keeps the delete
  /// behind it.
  /// [TaskDeletion.none] when the task is unknown here or already queued
  /// for deletion.
  Future<TaskDeletion> queueDelete(
    int localOrServerId, {
    required DateTime now,
  }) => transaction(() async {
    final taskId = await attachedDatabase.tasksDao.resolveId(localOrServerId);
    final row = await _row(taskId);
    if (row == null || row.pendingDelete) return TaskDeletion.none;
    if (taskId < 0) {
      final create = await _createOf(taskId);
      if (create == null ||
          (create.state == OutboxState.failed.name && create.sentAt == null)) {
        await cancelCreate(taskId);
        return TaskDeletion.discarded;
      }
    }
    await _insert(
      kind: OutboxOperationKind.deleteTask,
      taskId: taskId,
      payload: '{}',
      now: now,
    );
    await (update(tasks)..where((t) => t.id.equals(taskId))).write(
      const TasksCompanion(pendingDelete: Value(true)),
    );
    return TaskDeletion.queued;
  });

  /// Follows a temporary id whose create was answered meanwhile.
  Future<TaskOnServer> taskOnServer(int localOrServerId) async {
    final taskId = await attachedDatabase.tasksDao.resolveId(localOrServerId);
    if (taskId > 0) return TaskOnServer.yes;
    final create = await _createOf(taskId);
    return create == null || neverReachedServer(create)
        ? TaskOnServer.no
        : TaskOnServer.maybe;
  }

  /// Takes the task's queued delete back while it is pending or failed:
  /// the op goes and the row shows again, with its `pending_changes`. One
  /// on its way is left alone. Follows a temporary id whose create was
  /// answered meanwhile.
  ///
  /// A pending delete that was tried before is
  /// [DeleteUnqueue.cancelledAfterAttempt]: it is back in the queue after a
  /// transient failure or a kill in flight ([resetSending]), so the server
  /// may have acted on it. A failed one is [DeleteUnqueue.cancelled]: the
  /// server answered its last attempt with a refusal.
  Future<DeleteUnqueue> unqueueDelete(int localOrServerId) => transaction(
    () async {
      final taskId = await attachedDatabase.tasksDao.resolveId(localOrServerId);
      final op = await _deleteOf(taskId);
      if (op == null) return DeleteUnqueue.notQueued;
      if (op.state == OutboxState.sending.name) return DeleteUnqueue.sending;
      await (delete(outbox)..where((o) => o.id.equals(op.id))).go();
      await clearPendingDelete(taskId);
      return op.state == OutboxState.pending.name && op.lastAttemptAt != null
          ? DeleteUnqueue.cancelledAfterAttempt
          : DeleteUnqueue.cancelled;
    },
  );

  /// The task's queued delete, whatever its state; null without one.
  /// Follows a temporary id whose create was answered meanwhile.
  Future<OutboxRow?> queuedDeleteOf(int localOrServerId) async {
    final taskId = await attachedDatabase.tasksDao.resolveId(localOrServerId);
    return await _deleteOf(taskId);
  }

  /// Drops a never-sent create and all its dependent ops when a delete is
  /// queued. False if the create may have reached the server or the delete
  /// was taken back first.
  Future<bool> cancelDeletedCreate(String createOperationId) =>
      transaction(() async {
        final create = await find(createOperationId);
        if (create == null ||
            create.kind != OutboxOperationKind.createTask.name ||
            create.sentAt != null ||
            !await hasQueuedDelete(create.taskId)) {
          return false;
        }
        await cancelCreate(create.taskId);
        return true;
      });

  /// The head of the queue: the oldest op that has not failed, whatever
  /// its `next_attempt_at`; the sender waits for that itself. Uploads are
  /// not part of it (see [queuedUploads]). It may be `sending`, in another
  /// isolate or left by a run that died, and then nothing may overtake
  /// it. An update or delete under a temporary id waits for its create,
  /// which is ahead of it or failed, and so does a label's edit or delete
  /// under a temporary label id; so does an update whose relations name a
  /// task, or whose labels name a label, whose create has not been
  /// answered, wherever that create is, and every later op of its task, so
  /// a delete never goes before the task's edits.
  Future<OutboxRow?> nextInLine() async {
    var after = 0;
    final waiting = <int>{};
    while (true) {
      final op =
          await (select(outbox)
                ..where(
                  (o) =>
                      o.sequence.isBiggerThanValue(after) &
                      o.state.equals(OutboxState.failed.name).not() &
                      o.kind
                          .equals(OutboxOperationKind.uploadAttachment.name)
                          .not() &
                      (o.taskId.isBiggerThanValue(0) |
                          o.kind.equals(OutboxOperationKind.createTask.name) |
                          o.labelId.isBiggerThanValue(0) |
                          o.kind.equals(OutboxOperationKind.createLabel.name)),
                )
                ..orderBy([(o) => OrderingTerm.asc(o.sequence)])
                ..limit(1))
              .getSingleOrNull();
      if (op == null ||
          op.state != OutboxState.pending.name ||
          op.labelId != null) {
        return op;
      }
      if (!waiting.contains(op.taskId) &&
          !await waitsForRelatedCreate(op) &&
          !await attachedDatabase.labelOpsDao.waitsForCreate(op)) {
        return op;
      }
      waiting.add(op.taskId);
      after = op.sequence;
    }
  }

  /// The uploads that may go once their backoff is over, oldest first:
  /// not failed, the task has a server id and no queued delete. Some may be
  /// `sending`, in a run that died or another isolate.
  Future<List<OutboxRow>> queuedUploads() {
    final deleting = selectOnly(tasks)
      ..addColumns([tasks.id])
      ..where(tasks.pendingDelete.equals(true));
    return (select(outbox)
          ..where(
            (o) =>
                o.kind.equals(OutboxOperationKind.uploadAttachment.name) &
                o.state.equals(OutboxState.failed.name).not() &
                o.taskId.isBiggerThanValue(0) &
                o.taskId.isNotInQuery(deleting),
          )
          ..orderBy([(o) => OrderingTerm.asc(o.sequence)]))
        .get();
  }

  /// Every stored copy a queued or set-aside upload names, whatever its
  /// state, read in one snapshot.
  Future<Set<String>> uploadFiles() => transaction(() async {
    final ops =
        await (select(outbox)..where(
              (o) => o.kind.equals(OutboxOperationKind.uploadAttachment.name),
            ))
            .get();
    return {
      for (final op in ops) decodeQueuedUpload(op.payload).file,
      for (final entry in await _setAside())
        decodeQueuedUpload(entry.op.payload).file,
    };
  });

  /// Removes the upload op, whatever its state; returns its stored copy's
  /// name for the caller to delete, null when the op is gone or not an
  /// upload. With no op of [id], a set-aside upload of that id goes
  /// instead: one set aside while on its way that then reached the server,
  /// so it never comes back. A recovery with [ifRecoveryClaim] must still
  /// own that claim; a set-aside copy qualifies only for the same claim.
  Future<String?> removeUpload(String id, {OutboxRow? ifRecoveryClaim}) =>
      transaction(() async {
        final op = await find(id);
        if (op == null) {
          final entries = await _setAside();
          final entry = entries.where((entry) => entry.op.id == id).firstOrNull;
          if (entry == null ||
              (ifRecoveryClaim != null &&
                  (entry.op.state != OutboxState.pending.name ||
                      !_sameUploadRecovery(entry.op, ifRecoveryClaim)))) {
            return null;
          }
          await _storeSetAside([
            for (final other in entries)
              if (other.op.id != id) other,
          ]);
          return decodeQueuedUpload(entry.op.payload).file;
        }
        if (op.kind != OutboxOperationKind.uploadAttachment.name ||
            (ifRecoveryClaim != null &&
                !_ownsUploadRecovery(op, ifRecoveryClaim))) {
          return null;
        }
        await (delete(outbox)..where((o) => o.id.equals(id))).go();
        return decodeQueuedUpload(op.payload).file;
      });

  /// Takes the task's uploads out of the queue's reach for a delete's
  /// Undo, in send order, each kept as it was until [until]; returns how
  /// many. One on its way is kept pending; once its request went out it
  /// may have reached the server, so it is marked so, as [resetSending]
  /// marks one. It does not
  /// remove them: the caller removes the task's ops in the same
  /// transaction.
  Future<int> setAsideUploadsOf(
    int taskId, {
    required DateTime until,
    required DateTime now,
  }) => transaction(() async {
    final ops =
        await (select(outbox)
              ..where(
                (o) =>
                    o.taskId.equals(taskId) &
                    o.kind.equals(OutboxOperationKind.uploadAttachment.name),
              )
              ..orderBy([(o) => OrderingTerm.asc(o.sequence)]))
            .get();
    if (ops.isEmpty) return 0;
    await _storeSetAside([
      ...await _setAside(),
      for (final op in ops)
        SetAsideUpload(
          op: op.state == OutboxState.sending.name
              ? op.copyWith(
                  state: OutboxState.pending.name,
                  sentAt: Value(
                    op.sentAt ??
                        (_postedUnderClaim(op)
                            ? op.lastAttemptAt ?? now.toUtc()
                            : null),
                  ),
                )
              // A claim reset or failed before the delete was applied no
              // longer owns its earlier verification result.
              : op.copyWith(payload: _withoutUploadRecoveryClaim(op.payload)),
          until: until,
        ),
    ]);
    return ops.length;
  });

  /// Records a definitive refusal of an upload to a gone task. If its
  /// delete has already been applied, the upload can safely go after Undo.
  /// Undo assigns a new id but keeps the payload (including the stored
  /// copy's unique name) and the uncertainty from this particular attempt.
  /// [postedAt] and [attachmentsBefore] are what the attempt passed to
  /// [markPosted]; a null [postedAt] is a refusal of the read before it.
  Future<void> refuseUploadToGoneTask(
    OutboxRow attempt, {
    required DateTime? postedAt,
    required NotFound failure,
    int? attachmentsBefore,
  }) => transaction(() async {
    final sentAt = attempt.lastAttemptAt;
    if (sentAt == null || attempt.sentAt != null) return;
    final posted = postedAt == null
        ? attempt.payload
        : _posted(attempt.payload, postedAt, attachmentsBefore);
    final current = await find(attempt.id);
    if (current != null) {
      if (current.state == OutboxState.sending.name &&
          current.sentAt == null &&
          current.lastAttemptAt == sentAt &&
          current.payload == posted) {
        await markFailed(attempt.id, failure);
      }
      return;
    }
    // The delete can set the op aside even before markPosted writes.
    final previousPayload = _withoutUploadRecoveryClaim(attempt.payload);
    final postedPayload = _withoutUploadRecoveryClaim(posted);
    bool matches(OutboxRow op) {
      if (op.taskId != attempt.taskId || op.sentAt != sentAt) return false;
      final payload = _withoutUploadRecoveryClaim(op.payload);
      return payload == postedPayload || payload == previousPayload;
    }

    final entries = await _setAside();
    if (entries.any((entry) => matches(entry.op))) {
      await _storeSetAside([
        for (final entry in entries)
          if (matches(entry.op))
            SetAsideUpload(
              op: entry.op.copyWith(
                payload: _withoutUploadRecoveryClaim(entry.op.payload),
                sentAt: const Value(null),
              ),
              until: entry.until,
            )
          else
            entry,
      ]);
      return;
    }

    final candidates =
        await (select(outbox)..where(
              (o) =>
                  o.taskId.equals(attempt.taskId) &
                  o.id.equals(attempt.id).not() &
                  o.kind.equals(OutboxOperationKind.uploadAttachment.name) &
                  o.sentAt.equals(const EpochMillis().toSql(sentAt)),
            ))
            .get();
    final restored = candidates.where(matches).singleOrNull;
    if (restored == null) return;
    await _write(
      restored.id,
      _retaken(null).copyWith(
        payload: Value(_withoutUploadRecoveryClaim(restored.payload)),
        sentAt: const Value(null),
        // A lookup already in flight must not finish against the new send.
        id: restored.state == OutboxState.sending.name
            ? Value(_newId())
            : const Value.absent(),
      ),
    );
  });

  /// Keeps the task's set-aside uploads until [until]; nothing is written
  /// when it has none.
  Future<void> holdSetAsideUploads(int taskId, {required DateTime until}) =>
      transaction(() async {
        final entries = await _setAside();
        if (!entries.any((entry) => entry.op.taskId == taskId)) return;
        await _storeSetAside([
          for (final entry in entries)
            if (entry.op.taskId == taskId)
              SetAsideUpload(op: entry.op, until: until)
            else
              entry,
        ]);
      });

  /// The task's set-aside uploads go back to the queue behind what was
  /// queued since, each under a new id, as the old one may still be on its
  /// way, and otherwise as they were; returns how many.
  Future<int> requeueSetAsideUploads(int taskId) => transaction(() async {
    final entries = await _setAside();
    final requeued = [
      for (final entry in entries)
        if (entry.op.taskId == taskId) entry,
    ];
    if (requeued.isEmpty) return 0;
    for (final entry in requeued) {
      await into(outbox).insert(
        entry.op.copyWith(id: _newId(), sequence: await _nextSequence()),
      );
    }
    await _storeSetAside([
      for (final entry in entries)
        if (entry.op.taskId != taskId) entry,
    ]);
    return requeued.length;
  });

  /// Forgets the set-aside uploads whose time is over: every one with
  /// [all], else those whose `until` is not after [now] or is after
  /// [latest] (only a clock set back leaves one further ahead than any
  /// hold). Those of the tasks in [keep] stay whatever their time. Returns
  /// the earliest `until` left outside [keep], null when none is.
  Future<DateTime?> dropSetAsideUploads({
    required DateTime now,
    required DateTime latest,
    bool all = false,
    Set<int> keep = const {},
  }) => transaction(() async {
    final entries = await _setAside();
    final kept = [
      for (final entry in entries)
        if (keep.contains(entry.op.taskId) ||
            (!all && entry.until.isAfter(now) && !entry.until.isAfter(latest)))
          entry,
    ];
    // With [all] the key goes even when nothing in it could be read.
    if (all || kept.length < entries.length) await _storeSetAside(kept);
    DateTime? earliest;
    for (final entry in kept) {
      if (keep.contains(entry.op.taskId)) continue;
      if (earliest == null || entry.until.isBefore(earliest)) {
        earliest = entry.until;
      }
    }
    return earliest;
  });

  Future<List<SetAsideUpload>> _setAside() async {
    final row = await (select(
      syncState,
    )..where((s) => s.key.equals(setAsideUploadsKey))).getSingleOrNull();
    return decodeSetAsideUploads(row?.value);
  }

  Future<void> _storeSetAside(List<SetAsideUpload> entries) async {
    if (entries.isEmpty) {
      await (delete(
        syncState,
      )..where((s) => s.key.equals(setAsideUploadsKey))).go();
      return;
    }
    await into(syncState).insert(
      SyncStateRow(
        key: setAsideUploadsKey,
        value: encodeSetAsideUploads(entries),
      ),
      mode: InsertMode.insertOrReplace,
    );
  }

  /// The task's queued uploads, oldest first, following the task across
  /// the id change of its create.
  Stream<List<PendingUpload>> watchPendingUploads(
    int localOrServerId,
  ) => watchTables({outbox, taskIdRemaps}, () async {
    final taskId = await attachedDatabase.tasksDao.resolveId(localOrServerId);
    final ops =
        await (select(outbox)
              ..where(
                (o) =>
                    o.taskId.equals(taskId) &
                    o.kind.equals(OutboxOperationKind.uploadAttachment.name),
              )
              ..orderBy([(o) => OrderingTerm.asc(o.sequence)]))
            .get();
    return [for (final op in ops) _pendingUploadOf(op)];
  });

  static PendingUpload _pendingUploadOf(OutboxRow op) {
    final upload = decodeQueuedUpload(op.payload);
    return PendingUpload(
      operationId: op.id,
      taskId: op.taskId,
      fileName: upload.fileName,
      size: upload.size,
      mimeType: upload.mimeType,
      state: switch (OutboxState.values.asNameMap()[op.state]) {
        OutboxState.sending => PendingUploadState.sending,
        OutboxState.failed => PendingUploadState.failed,
        OutboxState.pending || null => PendingUploadState.waiting,
      },
      queuedAt: op.createdAt,
      lastFailure: switch (op.lastError) {
        final json? => decodeFailure(json),
        null => null,
      },
    );
  }

  /// Whether [op] names in its relations a task created here whose create
  /// has not been answered.
  Future<bool> waitsForRelatedCreate(OutboxRow op) async {
    if (op.kind != OutboxOperationKind.updateTask.name ||
        !op.payload.contains('"relations"')) {
      return false;
    }
    for (final id in relatedTaskIds(decodeTaskChanges(op.payload))) {
      if (id < 0 && await attachedDatabase.tasksDao.resolveId(id) < 0) {
        return true;
      }
    }
    return false;
  }

  Future<OutboxRow?> find(String id) =>
      (select(outbox)..where((o) => o.id.equals(id))).getSingleOrNull();

  /// Every op in send order.
  Future<List<OutboxRow>> all() =>
      (select(outbox)..orderBy([(o) => OrderingTerm.asc(o.sequence)])).get();

  Future<void> markSending(String id, {required DateTime at}) => _write(
    id,
    OutboxCompanion(
      state: Value(OutboxState.sending.name),
      lastAttemptAt: Value(at.toUtc()),
    ),
  );

  /// Marks the op `sending` and returns it as it is now, so an edit merged
  /// in after the sender read the queue is sent too. Null when the op is
  /// no longer pending: it was taken back, discarded or dropped meanwhile,
  /// or another sender has it.
  Future<OutboxRow?> claim(
    String id, {
    required DateTime at,
  }) => transaction(() async {
    final claimed =
        await (update(outbox)..where(
              (o) => o.id.equals(id) & o.state.equals(OutboxState.pending.name),
            ))
            .write(
              OutboxCompanion.custom(
                state: Variable.withString(OutboxState.sending.name),
                lastAttemptAt: Variable.withInt(const EpochMillis().toSql(at)),
                payload: CaseWhenExpression(
                  cases: [
                    CaseWhen(
                      outbox.kind.equals(
                            OutboxOperationKind.uploadAttachment.name,
                          ) &
                          outbox.sentAt.isNotNull(),
                      then: FunctionCallExpression('json_set', [
                        outbox.payload,
                        const Constant(_recoveryClaimPath),
                        Variable.withString(_newId()),
                      ]),
                    ),
                  ],
                  orElse: outbox.payload,
                ),
              ),
            );
    return claimed == 0 ? null : await find(id);
  });

  static String _withoutUploadRecoveryClaim(String payload) {
    final decoded = jsonDecode(payload);
    if (decoded is! Map<String, Object?> ||
        !decoded.containsKey(_recoveryClaimKey)) {
      return payload;
    }
    return jsonEncode(decoded..remove(_recoveryClaimKey));
  }

  // Recovery never rewrites its payload. Its nonce distinguishes even
  // two claims made at the same wall-clock time.
  static bool _sameUploadRecovery(OutboxRow current, OutboxRow attempt) =>
      attempt.sentAt != null &&
      current.sentAt == attempt.sentAt &&
      current.payload == attempt.payload;

  static bool _ownsUploadRecovery(OutboxRow current, OutboxRow attempt) =>
      current.state == OutboxState.sending.name &&
      _sameUploadRecovery(current, attempt);

  /// Applies an upload lookup's failure only while [attempt] still owns
  /// the claim. The check and the caller's database writes are atomic.
  Future<void> withUploadRecoveryClaim(
    OutboxRow attempt,
    Future<void> Function() apply,
  ) => transaction(() async {
    final current = await find(attempt.id);
    if (current == null || !_ownsUploadRecovery(current, attempt)) return;
    await apply();
  });

  /// A claimed op that cannot go yet goes back to the queue as it was; with
  /// [claimedAt], its `last_attempt_at`, only while no other sender has
  /// claimed it since.
  Future<void> unclaim(String id, {DateTime? claimedAt}) =>
      (update(outbox)..where(
            (o) =>
                o.id.equals(id) &
                o.state.equals(OutboxState.sending.name) &
                (claimedAt == null
                    ? const Constant(true)
                    : o.lastAttemptAt.equalsValue(claimedAt)),
          ))
          .write(OutboxCompanion(state: Value(OutboxState.pending.name)));

  /// [attempts] is the count including the one that just failed;
  /// [countedInARow] as for [encodeFailure].
  Future<void> scheduleRetry(
    String id, {
    required int attempts,
    required VikunjaFailure failure,
    required DateTime nextAttemptAt,
    int? countedInARow,
  }) => _write(
    id,
    OutboxCompanion(
      state: Value(OutboxState.pending.name),
      attempts: Value(attempts),
      nextAttemptAt: Value(nextAttemptAt.toUtc()),
      lastError: Value(encodeFailure(failure, countedInARow: countedInARow)),
    ),
  );

  /// Back to pending without counting an attempt: the session must be
  /// signed in again before the op can go.
  Future<void> holdForSession(String id, VikunjaFailure failure) => _write(
    id,
    OutboxCompanion(
      state: Value(OutboxState.pending.name),
      nextAttemptAt: const Value(null),
      lastError: Value(encodeFailure(failure)),
    ),
  );

  /// The first attempt of an update with a repeating task's Done: [base] is
  /// what the server had right before it, [sentAt] the attempt. Only while
  /// the op is still claimed (`sending`) and has no `sent_at`; false
  /// otherwise.
  Future<bool> markDoneAttempt(
    String id, {
    required DoneBase base,
    required DateTime sentAt,
  }) => transaction(() async {
    final op = await find(id);
    if (op == null ||
        op.kind != OutboxOperationKind.updateTask.name ||
        op.state != OutboxState.sending.name ||
        op.sentAt != null) {
      return false;
    }
    await _write(
      id,
      OutboxCompanion(
        payload: Value(
          encodeTaskChanges(withDoneBase(decodeTaskChanges(op.payload), base)),
        ),
        sentAt: Value(sentAt.toUtc()),
      ),
    );
    return true;
  });

  /// The occurrence the Done of [op] is for, before its dates, reminders or
  /// repeat go out ahead of it: without `sent_at`, as the Done itself has not
  /// been sent and an edit may still join it.
  Future<void> noteOccurrence(OutboxRow op, DoneBase base) =>
      transaction(() async {
        final stored = await find(op.id);
        if (stored == null || !_sameClaim(stored, op)) return;
        await _write(
          op.id,
          OutboxCompanion(
            payload: Value(
              encodeTaskChanges(
                withDoneBase(decodeTaskChanges(stored.payload), base),
              ),
            ),
          ),
        );
      });

  static bool _sameClaim(OutboxRow stored, OutboxRow claimed) =>
      stored.state == OutboxState.sending.name &&
      stored.lastAttemptAt == claimed.lastAttemptAt;

  /// The server took the first part of [op] as [current] shows; what is left
  /// goes next, as [rest]. With a done base in it that is a repeating task's
  /// first Done attempt, made at [sentAt] (see [markDoneAttempt]). False,
  /// with nothing written, when the claim [op] no longer holds: an edit made
  /// since may be in its payload.
  Future<bool> settleSentPart(
    OutboxRow op,
    TaskChanges rest,
    Task current, {
    required DateTime sentAt,
  }) => transaction(() async {
    final stored = await find(op.id);
    if (stored == null || !_sameClaim(stored, op)) return false;
    await _write(
      op.id,
      OutboxCompanion(
        payload: Value(encodeTaskChanges(rest)),
        sentAt: Value(rest.doneBase == null ? null : sentAt.toUtc()),
      ),
    );
    await _refreshPendingChanges(op.taskId);
    await attachedDatabase.tasksDao.upsertAll([current]);
    return true;
  });

  /// The occurrence moved on. Retire its Done before sending [rest], so
  /// another failure (including a description conflict) never revives it.
  /// Keep [unmatched] separately, as a notice rather than a pending edit:
  /// nothing should merge it back into a write or overlay it on [current].
  Future<void> settleDone(
    OutboxRow op,
    TaskChanges rest,
    Task current, {
    required TaskChanges unmatched,
    TaskChanges heldBase = const TaskChanges(),
  }) => transaction(() async {
    await storeRewritten(op, rest, retake: false);
    if (!unmatched.isEmpty) {
      final at = op.lastAttemptAt ?? op.createdAt;
      final id = await _insert(
        kind: OutboxOperationKind.updateTask,
        taskId: op.taskId,
        // The base rides along unread by everything but [keepHeldChanges].
        payload: jsonEncode({
          ...taskChangesToJson(unmatched),
          if (!heldBase.isEmpty) _heldBaseKey: taskChangesToJson(heldBase),
        }),
        now: at,
      );
      await _write(id, failedWith(recurringScheduleConflict));
    }
    await _refreshPendingChanges(op.taskId);
    await attachedDatabase.tasksDao.upsertAll([current]);
    await attachedDatabase.kanbanDao.followDone(current, done: true);
  });

  /// "Keep my version" for a repeating task's notice ([settleDone]): what
  /// it held back is queued again as a new edit of the task as it is now,
  /// except its dates and reminders, set for the previous occurrence, and
  /// any field whose value here is no longer the server's from when the
  /// notice was made (changed since, here or on the web). The notice goes.
  /// False, with the notice kept, when the task is no longer here or is
  /// queued for deletion, or the op is no notice. [serverCover] stands in
  /// for the cover when this device has none ([localCover]).
  Future<bool> keepHeldChanges(
    String id, {
    required DateTime now,
    int? serverCover,
  }) => transaction(() async {
    final op = await find(id);
    if (op == null || op.lastError != _recurringScheduleError) {
      return false;
    }
    final task = await attachedDatabase.tasksDao.find(op.taskId);
    final row = await _row(op.taskId);
    if (task == null || row == null || row.pendingDelete) return false;
    final json = jsonDecode(op.payload) as Map<String, Object?>;
    final kept = stillApplicable(
      taskChangesFromJson(json),
      switch (json[_heldBaseKey]) {
        final Map<String, Object?> base => taskChangesFromJson(base),
        _ => const TaskChanges(),
      },
      task,
      coverImageAttachmentId: await localCover(op.taskId) ?? serverCover,
    );
    if (!kept.isEmpty && !await queueUpdate(op.taskId, kept, now: now)) {
      return false;
    }
    await (delete(outbox)..where((o) => o.id.equals(id))).go();
    return true;
  });

  static const _heldBaseKey = 'held_base';

  /// The cover this device shows for the task: a queued change, else its
  /// stored details; null when it knows neither.
  Future<int?> localCover(int taskId) async =>
      (await pendingChangesFor(taskId))?.coverImageAttachmentId ??
      await _storedCover(taskId);

  /// The cover the task's stored details show; null when none are stored.
  Future<int?> _storedCover(int taskId) async {
    final loads = attachedDatabase.taskDetailLoads;
    final query = selectOnly(loads)
      ..addColumns([loads.coverImageAttachmentId])
      ..where(loads.taskId.equals(taskId));
    final row = await query.getSingleOrNull();
    return row?.read(loads.coverImageAttachmentId);
  }

  /// A create or upload whose request may have reached the server: the
  /// first such attempt's time stays, so the lookup reaches back before
  /// every attempt; the last request's time ([markPosted]) bounds it.
  Future<void> markUncertain(String id, {required DateTime sentAt}) =>
      transaction(() async {
        final op = await find(id);
        if (op == null || op.sentAt != null) return;
        await _write(id, OutboxCompanion(sentAt: Value(sentAt.toUtc())));
      });

  /// The request of the task create or upload [id] leaves the device at
  /// [at]; the last such time bounds the lookup for a lost answer. An
  /// upload also keeps [attachmentsBefore], the fence of its first request
  /// (see [withAttachmentsBefore]). Other ops are left alone.
  Future<void> markPosted(
    String id, {
    required DateTime at,
    int? attachmentsBefore,
  }) => transaction(() async {
    final op = await find(id);
    if (op == null ||
        (op.kind != OutboxOperationKind.createTask.name &&
            op.kind != OutboxOperationKind.uploadAttachment.name)) {
      return;
    }
    await _write(
      id,
      OutboxCompanion(
        payload: Value(_posted(op.payload, at, attachmentsBefore)),
      ),
    );
  });

  /// The request of the claimed task create [claim] leaves the device at
  /// [at]. False, with nothing written, when [claim] no longer holds the op
  /// (a reset handed it back, or another sender took it since): its request
  /// must not go then.
  Future<bool> markCreatePosted(OutboxRow claim, {required DateTime at}) =>
      transaction(() async {
        final op = await find(claim.id);
        if (op == null ||
            op.kind != OutboxOperationKind.createTask.name ||
            op.state != OutboxState.sending.name ||
            op.lastAttemptAt != claim.lastAttemptAt) {
          return false;
        }
        await _write(
          op.id,
          OutboxCompanion(payload: Value(_posted(op.payload, at, null))),
        );
        return true;
      });

  /// The server refused the request of the task create or upload [claim],
  /// which it therefore never made: a reset before the refusal is stored
  /// sends the op again. Nothing for an op an earlier attempt may have made.
  Future<void> forgetPosted(OutboxRow claim) => transaction(() async {
    final op = await find(claim.id);
    if (op == null ||
        op.sentAt != null ||
        op.state != OutboxState.sending.name ||
        op.lastAttemptAt != claim.lastAttemptAt ||
        (op.kind != OutboxOperationKind.createTask.name &&
            op.kind != OutboxOperationKind.uploadAttachment.name)) {
      return;
    }
    await _write(
      op.id,
      OutboxCompanion(payload: Value(withoutPostedAt(op.payload))),
    );
  });

  /// Whether the claim of the task create or upload [op] left `sending`
  /// may have reached the server: only once it reached [markPosted] or
  /// [markCreatePosted]. Before that it only read (the create's project, the
  /// upload's fence), so it must not become a create blocked for good or a
  /// lookup that can never find the file. A `posted_at` older than the claim
  /// is a past attempt's.
  static bool _postedUnderClaim(OutboxRow op) {
    final posted = postedAtOf(op.payload);
    final attempt = op.lastAttemptAt;
    return posted != null && (attempt == null || !posted.isBefore(attempt));
  }

  // What [markPosted] writes; [refuseUploadToGoneTask] compares with it.
  static String _posted(String payload, DateTime at, int? attachmentsBefore) =>
      withPostedAt(
        attachmentsBefore == null
            ? payload
            : withAttachmentsBefore(payload, attachmentsBefore),
        at,
      );

  /// A failed op whose task has a newer queued op is folded into that op
  /// instead: an update takes the fields the newer update does not set, a
  /// delete makes it moot. So a task never has two ops the sender could
  /// send in either order, and a Retry can never overwrite a newer edit.
  /// Two updates are not folded when either has `sent_at` (its Done may
  /// have reached the server, see [markDoneAttempt]): the failed one stays
  /// failed for Retry or Discard, so its occurrence check stays separate
  /// from a later edit.
  /// A rejected create takes the edit queued behind it while it was in
  /// flight, so that edit cannot revert a later one folded into the
  /// create; only done, labels and assignees stay queued behind it. A
  /// delete queued behind it cancels it: the server never had the task,
  /// so both go. A related task the server no longer has is forgotten (see
  /// [forgetRelatedTasks]), in this op too, which stays failed to say why
  /// the edge is gone: the write client tried every other request of the
  /// op first, so it holds nothing back, and an edit merged into it later
  /// goes out without that edge.
  Future<void> markFailed(
    String id,
    VikunjaFailure failure,
  ) => transaction(() async {
    final op = await find(id);
    if (op == null) return;
    if (op.labelId != null) {
      await attachedDatabase.labelOpsDao.markFailed(op, failure);
      return;
    }
    if (op.kind == OutboxOperationKind.uploadAttachment.name) {
      // A refusal means the server stored nothing; after a timeout a
      // retry must look for the file first.
      final mayBeStored = failure is NetworkFailure || failure is ServerFailure;
      await _write(id, failedWith(failure, forgetSentAt: !mayBeStored));
      return;
    }
    var payload = op.payload;
    if (failure case RelatedTaskMissing(:final otherTaskId)
        when op.kind == OutboxOperationKind.updateTask.name) {
      await _forgetRelatedTasks({otherTaskId}, except: op.id);
      payload = encodeTaskChanges(
        withoutRelatedTasks(decodeTaskChanges(payload), {otherTaskId}),
      );
    }
    // Found before the body goes out, so the Done of this op is still here:
    // an Undo must be able to take it back.
    final neverSent = failure is DescriptionConflict;
    final newer = await _newerUnsent(op);
    if (op.kind == OutboxOperationKind.createTask.name) {
      if (await hasQueuedDelete(op.taskId)) {
        await cancelCreate(op.taskId);
        return;
      }
      if (newer != null) {
        final edit = decodeTaskChanges(newer.payload);
        payload = encodeNewTask(
          applyChangesToNewTask(decodeNewTask(payload), edit),
        );
        await storeRewritten(newer, changesAfterCreate(edit), retake: false);
        await _refreshPendingChanges(op.taskId);
      }
      await _write(
        id,
        failedWith(failure, payload: payload, forgetSentAt: true),
      );
      return;
    }
    if (newer == null ||
        (newer.kind == OutboxOperationKind.updateTask.name &&
            (op.sentAt != null && !neverSent || newer.sentAt != null))) {
      await _write(
        id,
        failedWith(failure, payload: payload, forgetSentAt: neverSent),
      );
      await _refreshPendingChanges(op.taskId);
      return;
    }
    if (newer.kind == OutboxOperationKind.updateTask.name) {
      final folded = await _merged(
        decodeTaskChanges(payload),
        decodeTaskChanges(newer.payload),
      );
      await _write(
        newer.id,
        OutboxCompanion(payload: Value(encodeTaskChanges(folded))),
      );
    }
    await remove(op.id);
  });

  /// The sender gave up on answers that were not the server's last word
  /// (a 5xx, an answer it could not read), any of which may have reached
  /// the server, or on the lookup for what such an answer may have left
  /// there: a create or upload marked so (`sent_at`) keeps the mark,
  /// so its Retry looks first, and such a create takes no edit and no
  /// delete into it, as the server may have the task. Otherwise as
  /// [markFailed]. A label's create keeps the mark too.
  Future<void> markGivenUp(String id, VikunjaFailure failure) =>
      transaction(() async {
        final op = await find(id);
        if (op == null) return;
        if (op.sentAt == null || !createKinds.contains(op.kind)) {
          await markFailed(id, failure);
          return;
        }
        await _write(id, failedWith(failure));
      });

  /// The op becomes a sync problem: [failure], and [payload] when given.
  /// [forgetSentAt] drops the mark that its request may have reached the
  /// server, for an answer that says it did not.
  static OutboxCompanion failedWith(
    VikunjaFailure failure, {
    String? payload,
    bool forgetSentAt = false,
  }) => OutboxCompanion(
    payload: Value.absentIfNull(payload),
    state: Value(OutboxState.failed.name),
    nextAttemptAt: const Value(null),
    lastError: Value(encodeFailure(failure)),
    sentAt: forgetSentAt ? const Value(null) : const Value.absent(),
  );

  /// Labels gone from the server for this user (deleted, or no longer
  /// visible) can never be attached or detached, so their ids leave every
  /// unsent update: an add of one would otherwise fail the op for good and
  /// hold back every edit merged into it. An op left empty goes; a failed
  /// one that changed goes back to the queue, since what failed may have
  /// been that label.
  Future<void> forgetLabels(Set<int> labelIds) => transaction(() async {
    if (labelIds.isEmpty) return;
    final ops =
        await (select(outbox)..where(
              (o) =>
                  o.kind.equals(OutboxOperationKind.updateTask.name) &
                  o.state.equals(OutboxState.sending.name).not(),
            ))
            .get();
    for (final op in ops) {
      final changes = decodeTaskChanges(op.payload);
      final labels = changes.labels;
      if (labels == null ||
          (!labels.added.any(labelIds.contains) &&
              !labels.removed.any(labelIds.contains))) {
        continue;
      }
      await storeRewritten(
        op,
        withoutLabels(changes, labelIds),
        retake: op.state == OutboxState.failed.name,
      );
      await _refreshPendingChanges(op.taskId);
    }
  });

  /// Tasks the server no longer has for this user (deleted, or no longer
  /// visible) can never be related to, so edges naming them leave every
  /// unsent update and every stored row, as [forgetLabels] does for
  /// labels. An op left empty goes; a failed one that changed goes back to
  /// the queue, since what failed may have been that edge.
  Future<void> forgetRelatedTasks(Set<int> taskIds) =>
      transaction(() => _forgetRelatedTasks(taskIds));

  Future<void> _forgetRelatedTasks(Set<int> taskIds, {String? except}) async {
    if (taskIds.isEmpty) return;
    final query = select(outbox)
      ..where(
        (o) =>
            o.kind.equals(OutboxOperationKind.updateTask.name) &
            o.payload.like('%"relations"%') &
            o.state.equals(OutboxState.sending.name).not(),
      );
    if (except != null) query.where((o) => o.id.equals(except).not());
    for (final op in await query.get()) {
      final changes = decodeTaskChanges(op.payload);
      if (!relatedTaskIds(changes).any(taskIds.contains)) continue;
      await storeRewritten(
        op,
        withoutRelatedTasks(changes, taskIds),
        retake: op.state == OutboxState.failed.name,
      );
      await _refreshPendingChanges(op.taskId);
    }
    await attachedDatabase.tasksDao.forgetRelatedTasks(taskIds);
  }

  /// A failed update goes back to the queue with [base] as its description
  /// base, so its description overwrites the server's while that is still
  /// [base] and fails again when it changed once more.
  Future<void> retryOverwritingDescription(String id, {required String base}) =>
      transaction(() async {
        final op = await find(id);
        if (op == null || !_isFailedUpdate(op)) return;
        await _write(
          id,
          _retaken(
            encodeTaskChanges(
              withDescriptionBase(decodeTaskChanges(op.payload), base),
            ),
          ),
        );
        await _refreshPendingChanges(op.taskId);
      });

  /// A failed update without its description, back in the queue with what
  /// else it changes, or gone when that was all; false when the op is gone,
  /// not an update or no longer failed. The row keeps the description until
  /// the server's is stored.
  Future<bool> dropDescription(String id) => transaction(() async {
    final op = await find(id);
    if (op == null || !_isFailedUpdate(op)) return false;
    await storeRewritten(
      op,
      withoutDescription(decodeTaskChanges(op.payload)),
      retake: true,
    );
    await _refreshPendingChanges(op.taskId);
    return true;
  });

  static bool _isFailedUpdate(OutboxRow op) =>
      op.kind == OutboxOperationKind.updateTask.name &&
      op.state == OutboxState.failed.name &&
      op.lastError != _recurringScheduleError;

  /// Neither an outdated schedule edit nor a task create that may be on
  /// the server can be safely sent again.
  static Expression<bool> _isRetryable($OutboxTable o) =>
      _isNotScheduleNotice(o) &
      (o.kind.equals(OutboxOperationKind.createTask.name) &
              o.lastError.equals(_unconfirmedWriteError))
          .not();

  /// A failed op goes back to the queue with a clean slate, unless it is
  /// not [_isRetryable].
  Future<void> retry(String id) => (update(
    outbox,
  )..where((o) => o.id.equals(id) & _isRetryable(o))).write(_retaken(null));

  /// [retry] for each op of [ids] that is still failed; one that went
  /// meanwhile, or is on its way again, is left alone. Returns how many.
  Future<int> retryFailed(Iterable<String> ids) =>
      (update(outbox)..where(
            (o) =>
                o.id.isIn(ids) &
                o.state.equals(OutboxState.failed.name) &
                _isRetryable(o),
          ))
          .write(_retaken(null));

  /// The task's failed ops the server refused because the task or its
  /// project was gone or in its trash go back to the queue, as with
  /// [retry], for when the task is back on the server. Returns how many.
  Future<int> retryRefusedAsGone(int taskId) => transaction(() async {
    final failed =
        await (select(outbox)..where(
              (o) =>
                  o.taskId.equals(taskId) &
                  o.state.equals(OutboxState.failed.name),
            ))
            .get();
    var retried = 0;
    for (final op in failed) {
      final error = op.lastError;
      if (error == null) continue;
      if (decodeFailure(error)
          case NotFound(taskGone: true) || NotFound(projectGone: true)) {
        await retry(op.id);
        retried++;
      }
    }
    return retried;
  });

  /// Ops left in `sending` for at least [olderThan] go back to pending: a
  /// killed run, a disposed sender or a failed local apply may leave them.
  /// A younger one may still be on its way in another isolate and stays,
  /// and so do the uploads in [keep]. A live upload lookup can outlast
  /// [olderThan], so its result must still match its claim. A label create
  /// among the reset ops, or a task create or upload whose request went out
  /// under that claim, may have reached the server, so it is marked
  /// uncertain as of its attempt (an earlier `sent_at` stays), and the next
  /// attempt uses its recovery path. A task create stopped before its
  /// request goes again as if never tried.
  ///
  /// The first call with a [process] (the caller's process id) other than
  /// the one stored ([sendingProcessKey]) resets every op `sending` at
  /// once, as every isolate of the app runs in one process, so a process
  /// that left them has died, and stores [process]. One that finds no
  /// process stored, the first after an update to this version, keeps
  /// the age rule. A new process that got the dead one's id keeps it too.
  Future<int> resetSending({
    required DateTime now,
    Duration olderThan = Duration.zero,
    Set<String> keep = const {},
    int? process,
  }) => transaction(() async {
    final orphaned = process != null && await _takeOverSending(process);
    final age = orphaned ? Duration.zero : olderThan;
    const millis = EpochMillis();
    // A clock set back since the attempt must not hold the op for good.
    final sending =
        outbox.state.equals(OutboxState.sending.name) &
        (outbox.lastAttemptAt.isNull() |
            outbox.lastAttemptAt.isSmallerOrEqualValue(
              millis.toSql(now.subtract(age)),
            ) |
            outbox.lastAttemptAt.isBiggerOrEqualValue(
              millis.toSql(now.add(age)),
            )) &
        outbox.id.isNotIn(keep);
    final upload = outbox.kind.equals(
      OutboxOperationKind.uploadAttachment.name,
    );
    final taskCreate = outbox.kind.equals(OutboxOperationKind.createTask.name);
    final creates = update(outbox)
      ..where(
        (o) =>
            sending &
            o.kind.isIn(createKinds) &
            upload.not() &
            taskCreate.not(),
      );
    await creates.write(
      OutboxCompanion.custom(
        sentAt: coalesce([
          outbox.sentAt,
          outbox.lastAttemptAt,
          Constant(const EpochMillis().toSql(now)),
        ]),
      ),
    );
    final posted = await (select(
      outbox,
    )..where((o) => sending & (upload | taskCreate) & o.sentAt.isNull())).get();
    for (final op in posted) {
      if (!_postedUnderClaim(op)) continue;
      await _write(
        op.id,
        OutboxCompanion(sentAt: Value(op.lastAttemptAt ?? now.toUtc())),
      );
    }
    return await (update(outbox)..where((o) => sending)).write(
      OutboxCompanion(state: Value(OutboxState.pending.name)),
    );
  });

  /// Stores [process] as the one whose senders claim ops from now on;
  /// true when another one was stored.
  Future<bool> _takeOverSending(int process) async {
    final stored = await (select(
      syncState,
    )..where((s) => s.key.equals(sendingProcessKey))).getSingleOrNull();
    if (stored?.value == '$process') return false;
    await into(syncState).insert(
      SyncStateRow(key: sendingProcessKey, value: '$process'),
      mode: InsertMode.insertOrReplace,
    );
    return stored != null;
  }

  /// Drops every backoff, for "Send now"; without [uploads] the uploads
  /// keep theirs.
  Future<int> clearBackoff({bool uploads = true}) {
    final statement = update(outbox)..where((o) => o.nextAttemptAt.isNotNull());
    if (!uploads) {
      statement.where(
        (o) => o.kind.equals(OutboxOperationKind.uploadAttachment.name).not(),
      );
    }
    return statement.write(const OutboxCompanion(nextAttemptAt: Value(null)));
  }

  /// Removes the op and recomputes the task's `pending_changes` from the
  /// ops that remain.
  Future<void> remove(String id) => transaction(() async {
    final op = await find(id);
    if (op == null) return;
    await (delete(outbox)..where((o) => o.id.equals(id))).go();
    await _refreshPendingChanges(op.taskId);
  });

  Future<void> _refreshPendingChanges(int taskId) async {
    final remaining = await pendingChangesFor(taskId);
    await (update(tasks)..where((t) => t.id.equals(taskId))).write(
      TasksCompanion(
        pendingChanges: Value(
          remaining == null ? null : encodeTaskChanges(remaining),
        ),
      ),
    );
  }

  /// Every op of a task that is gone, whatever its state.
  Future<void> removeAllOf(int taskId) =>
      (delete(outbox)..where((o) => o.taskId.equals(taskId))).go();

  /// A task created here that the server will never be asked for: the
  /// row and every op go, nothing is sent, and relations of other tasks
  /// that name it are dropped from their queued changes, which would
  /// otherwise wait for it forever.
  Future<void> cancelCreate(int localId) => transaction(() async {
    await removeAllOf(localId);
    await (delete(tasks)..where((t) => t.id.equals(localId))).go();
    await _rewriteRelationRefs(localId, null);
    await attachedDatabase.tasksDao.forgetRelatedTasks({localId});
  });

  /// The server has the task as [created]: the row moves to the server id
  /// with the response applied, the ops queued behind the create follow
  /// (their fields, labels, assignees, reminders and relations stay on top
  /// of the response), the remap is recorded and the create op goes. A row
  /// the sync pulled meanwhile under the server id is replaced. Relations
  /// of other tasks that name the temporary id, queued or stored, name the
  /// server id from now on.
  Future<void> completeCreate(
    String operationId,
    Task created, {
    required DateTime at,
  }) => transaction(() async {
    final op = await find(operationId);
    if (op == null) return;
    final localId = op.taskId;
    final local = await _row(localId);
    await (delete(outbox)..where((o) => o.id.equals(operationId))).go();
    await (update(outbox)..where((o) => o.taskId.equals(localId))).write(
      OutboxCompanion(taskId: Value(created.id)),
    );
    await _rewriteRelationRefs(localId, created.id);
    await attachedDatabase.tasksDao.remapRelatedTask(localId, created.id);
    await (delete(tasks)..where((t) => t.id.equals(localId))).go();
    await attachedDatabase.tasksDao.upsertAll([created]);
    final pending = await pendingChangesFor(created.id);
    final deleting = await hasQueuedDelete(created.id);
    if (pending != null || deleting) {
      var row = (await _row(created.id))!;
      if (pending != null) {
        row = applyTaskChanges(row, pending, now: local?.doneAt ?? at);
      }
      row = row.copyWith(
        pendingChanges: Value(
          pending == null ? null : encodeTaskChanges(pending),
        ),
        pendingDelete: deleting,
      );
      await update(tasks).replace(row);
      if (pending != null) {
        await attachedDatabase.tasksDao.applyChildChanges(row, pending);
      }
    }
    await into(taskIdRemaps).insert(
      TaskIdRemapRow(localId: localId, serverId: created.id, at: at.toUtc()),
      mode: InsertMode.insertOrReplace,
    );
  });

  Future<bool> hasQueuedOps(int taskId) async {
    final op =
        await (select(outbox)
              ..where((o) => o.taskId.equals(taskId) & _isNotScheduleNotice(o))
              ..limit(1))
            .getSingleOrNull();
    return op != null;
  }

  /// The tasks with a queued move, a refused one included, to a project
  /// outside [projectIds]. Which project the server has them in, only the
  /// server knows: an attempt without an answer or the web may have moved
  /// them. It cannot be asked while a request of the task's is under way,
  /// nor for a new task of [projectIds] before its create is through. Not
  /// for a task whose delete is queued, nor for one whose refused or
  /// unconfirmed create keeps it here.
  Future<List<({int taskId, bool underWay})>> queuedMovesOutside(
    Set<int> projectIds,
  ) => transaction(() async {
    final updates =
        await (select(outbox)..where(
              (o) =>
                  o.kind.equals(OutboxOperationKind.updateTask.name) &
                  _isNotScheduleNotice(o),
            ))
            .get();
    final moved = <({int taskId, bool underWay})>[];
    for (final taskId in {for (final op in updates) op.taskId}) {
      final target = (await pendingChangesFor(taskId))?.projectId;
      if (target == null ||
          projectIds.contains(target) ||
          await hasQueuedDelete(taskId)) {
        continue;
      }
      if (taskId < 0) {
        final create = await _createOf(taskId);
        if (create == null ||
            create.state == OutboxState.failed.name ||
            !projectIds.contains(decodeNewTask(create.payload).projectId)) {
          continue;
        }
        moved.add((taskId: taskId, underWay: true));
        continue;
      }
      moved.add((
        taskId: taskId,
        underWay: updates.any(
          (op) => op.taskId == taskId && op.state == OutboxState.sending.name,
        ),
      ));
    }
    return moved;
  });

  Future<void> clearPendingDelete(int taskId) =>
      (update(tasks)..where((t) => t.id.equals(taskId))).write(
        const TasksCompanion(pendingDelete: Value(false)),
      );

  /// The merge of the task's update ops in send order, excluding old
  /// schedule notices; null without one.
  Future<TaskChanges?> pendingChangesFor(int taskId) async {
    final ops =
        await (select(outbox)
              ..where(
                (o) =>
                    o.taskId.equals(taskId) &
                    o.kind.equals(OutboxOperationKind.updateTask.name) &
                    _isNotScheduleNotice(o),
              )
              ..orderBy([(o) => OrderingTerm.asc(o.sequence)]))
            .get();
    if (ops.isEmpty) return null;
    final changes = [for (final op in ops) decodeTaskChanges(op.payload)];
    final keepOnDone = await _viewsWithoutDoneColumn(changes);
    return changes.reduce(
      (earlier, later) =>
          earlier.merge(later, viewsWithoutDoneColumn: keepOnDone),
    );
  }

  /// [earlier] merged with [later]; see [_viewsWithoutDoneColumn].
  Future<TaskChanges> _merged(TaskChanges earlier, TaskChanges later) async =>
      earlier.merge(
        later,
        viewsWithoutDoneColumn: later.done == null
            ? const {}
            : await _viewsWithoutDoneColumn([earlier]),
      );

  /// The views [changes] place the task on that have no done column: a
  /// change of the done state keeps the placements queued before it there,
  /// as no move on such a view sets the done state back. A view not stored
  /// here counts as one with a done column (decision log: Sets, relations,
  /// positions, labels).
  Future<Set<int>> _viewsWithoutDoneColumn(
    Iterable<TaskChanges> changes,
  ) async {
    final viewIds = {for (final change in changes) ...?change.kanban?.keys};
    if (viewIds.isEmpty) return const {};
    final views = attachedDatabase.projectViews;
    final query = selectOnly(views)
      ..addColumns([views.id])
      ..where(views.id.isIn(viewIds) & views.doneBucketId.equals(0));
    return {for (final row in await query.get()) row.read(views.id)!};
  }

  /// Every queued op, whatever its state: all of them are changes the
  /// server has not accepted yet.
  Stream<int> watchCount() => watchTables({outbox}, count);

  Future<int> count() {
    final count = outbox.id.count();
    final query = selectOnly(outbox)..addColumns([count]);
    return query.map((row) => row.read(count)!).getSingle();
  }

  /// [count] plus the uploads set aside for a delete's Undo: everything a
  /// wipe of the account's data would lose.
  Future<int> countWithSetAside() =>
      transaction(() async => await count() + (await _setAside()).length);

  /// The tasks with a queued op, whatever its state, except schedule
  /// notices, which never have any pending changes.
  Stream<Set<int>> watchPendingTaskIds() =>
      watchTables({outbox}, loadPendingTaskIds);

  Future<Set<int>> loadPendingTaskIds() async {
    final query = selectOnly(outbox, distinct: true)
      ..addColumns([outbox.taskId])
      ..where(outbox.labelId.isNull() & _isNotScheduleNotice(outbox));
    return {for (final row in await query.get()) row.read(outbox.taskId)!};
  }

  Stream<List<SyncProblem>> watchProblems() =>
      watchTables({outbox, tasks, labels}, loadProblems);

  Future<List<SyncProblem>> loadProblems() async {
    final query =
        select(outbox).join([
            leftOuterJoin(tasks, tasks.id.equalsExp(outbox.taskId)),
            leftOuterJoin(labels, labels.id.equalsExp(outbox.labelId)),
          ])
          ..where(outbox.state.equals(OutboxState.failed.name))
          ..orderBy([OrderingTerm.asc(outbox.sequence)]);
    final rows = await query.get();
    return [
      for (final row in rows)
        ?_problemOf(
          row.readTable(outbox),
          row.readTableOrNull(tasks),
          row.readTableOrNull(labels),
        ),
    ];
  }

  SyncProblem? _problemOf(OutboxRow op, TaskRow? task, LabelRow? label) {
    final kind = OutboxOperationKind.values.asNameMap()[op.kind];
    final error = op.lastError;
    if (kind == null || error == null) return null;
    return SyncProblem(
      operationId: op.id,
      kind: kind,
      taskId: op.taskId,
      taskTitle: switch (kind) {
        OutboxOperationKind.createLabel =>
          label?.title ?? decodeLabelCreate(op.payload).label.title,
        _ when kind.isLabelOp =>
          label?.title ?? queuedLabelTitle(op.payload) ?? '',
        _ => task?.title ?? '',
      },
      labelId: op.labelId,
      failure: decodeFailure(error),
      failedAt: op.lastAttemptAt ?? op.createdAt,
      changes: kind == OutboxOperationKind.updateTask
          ? decodeTaskChanges(op.payload)
          : null,
      fileName: kind == OutboxOperationKind.uploadAttachment
          ? decodeQueuedUpload(op.payload).fileName
          : null,
    );
  }

  /// [changes] with every other-task id of its relations followed to the
  /// server id when its create was answered meanwhile.
  ///
  /// A temporary id with neither a row nor a remap is a create that was
  /// cancelled; an edge to it is dropped, as it would wait forever.
  Future<TaskChanges> _withResolvedRelations(TaskChanges changes) async {
    final relations = changes.relations;
    if (relations == null) return changes;
    final resolved = <int, int>{};
    for (final id in relatedTaskIds(changes)) {
      final serverId = await attachedDatabase.tasksDao.resolveId(id);
      if (serverId > 0 || await _row(serverId) != null) {
        resolved[id] = serverId;
      }
    }
    bool known(TaskRelationRef ref) => resolved.containsKey(ref.otherTaskId);
    return withRelations(
      changes,
      RelationChange(
        added: relations.added.where(known).toSet(),
        removed: relations.removed.where(known).toSet(),
      ).mapTaskIds((id) => resolved[id]!),
    );
  }

  Future<TaskChanges> _withResolvedLabels(
    TaskChanges changes,
    int taskId,
  ) async => (await attachedDatabase.labelOpsDao.resolveLabels(
    changes,
    taskId: taskId,
  )).changes;

  /// Every queued relation that names the task [from] names [to] instead,
  /// or is dropped when [to] is null; an update left empty goes. The
  /// tasks' `pending_changes` follow.
  Future<void> _rewriteRelationRefs(int from, int? to) async {
    final ops =
        await (select(outbox)..where(
              (o) =>
                  o.kind.equals(OutboxOperationKind.updateTask.name) &
                  o.payload.like('%"relations"%'),
            ))
            .get();
    final touched = <int>{};
    for (final op in ops) {
      final changes = decodeTaskChanges(op.payload);
      final relations = changes.relations;
      if (relations == null || !relatedTaskIds(changes).contains(from)) {
        continue;
      }
      final rewritten = to == null
          ? withoutRelatedTasks(changes, {from})
          : withRelations(
              changes,
              relations.mapTaskIds((id) => id == from ? to : id),
            );
      await storeRewritten(op, rewritten, retake: false);
      touched.add(op.taskId);
    }
    for (final taskId in touched) {
      await _refreshPendingChanges(taskId);
    }
  }

  Future<TaskRow?> _row(int taskId) =>
      (select(tasks)..where((t) => t.id.equals(taskId))).getSingleOrNull();

  Future<OutboxRow?> _createOf(int localId) =>
      (select(outbox)..where(
            (o) =>
                o.taskId.equals(localId) &
                o.kind.equals(OutboxOperationKind.createTask.name),
          ))
          .getSingleOrNull();

  /// A create (of a task or a label) the server was never asked for, or
  /// rejected: it still takes edits. In flight, or sent without an answer
  /// (also one the sender gave up on), the server may have it, so later ops
  /// queue behind it.
  static bool neverReachedServer(OutboxRow create) =>
      create.state != OutboxState.sending.name && create.sentAt == null;

  /// Whether a delete of the task is queued, whatever its state.
  Future<bool> hasQueuedDelete(int taskId) async =>
      await _deleteOf(taskId) != null;

  Future<OutboxRow?> _deleteOf(int taskId) =>
      (select(outbox)
            ..where(
              (o) =>
                  o.taskId.equals(taskId) &
                  o.kind.equals(OutboxOperationKind.deleteTask.name),
            )
            ..orderBy([(o) => OrderingTerm.asc(o.sequence)])
            ..limit(1))
          .getSingleOrNull();

  /// The op goes back to the queue with [payload] and a clean slate.
  Future<void> retake(String id, String payload) =>
      _write(id, _retaken(payload));

  /// Queues a label op: [labelId] is its label, the task id 0.
  Future<String> queueLabelOp({
    required OutboxOperationKind kind,
    required int labelId,
    required String payload,
    required DateTime now,
  }) => _insert(
    kind: kind,
    taskId: 0,
    labelId: labelId,
    payload: payload,
    now: now,
  );

  /// The task's `pending_changes` from the ops that remain.
  Future<void> refreshPendingChanges(int taskId) =>
      _refreshPendingChanges(taskId);

  /// Back in the queue with a clean slate, like the first time, and with
  /// the merged [payload] when given.
  static OutboxCompanion _retaken(String? payload) => OutboxCompanion(
    payload: Value.absentIfNull(payload),
    state: Value(OutboxState.pending.name),
    attempts: const Value(0),
    nextAttemptAt: const Value(null),
    lastError: const Value(null),
  );

  /// [op], a task update, with [kept] as its payload, or gone when that is
  /// empty. With [retake] it goes back to the queue with a clean slate: a
  /// failed op whose failure the change may fix. Otherwise its state stays:
  /// ids that moved, or a part dropped that was never sent. The caller
  /// refreshes `pending_changes`.
  Future<void> storeRewritten(
    OutboxRow op,
    TaskChanges kept, {
    required bool retake,
  }) async {
    if (kept.isEmpty) {
      await (delete(outbox)..where((o) => o.id.equals(op.id))).go();
      return;
    }
    final payload = encodeTaskChanges(kept);
    await _write(
      op.id,
      retake ? _retaken(payload) : OutboxCompanion(payload: Value(payload)),
    );
  }

  Future<int> _nextLocalId() async {
    final row = await (select(
      syncState,
    )..where((s) => s.key.equals(localTaskIdsKey))).getSingleOrNull();
    final next = (int.tryParse(row?.value ?? '') ?? 0) + 1;
    await into(syncState).insert(
      SyncStateRow(key: localTaskIdsKey, value: '$next'),
      mode: InsertMode.insertOrReplace,
    );
    return -next;
  }

  /// The newest one: an older one, left behind failed while a later edit
  /// was in flight, must not take an edit the newer op would then revert.
  /// None when that one's Done may have reached the server (`sent_at`):
  /// its occurrence check must stay separate from later edits.
  Future<OutboxRow?> _unsentUpdate(int taskId) async {
    final newest =
        await (select(outbox)
              ..where(
                (o) =>
                    o.taskId.equals(taskId) &
                    o.kind.equals(OutboxOperationKind.updateTask.name) &
                    o.state.equals(OutboxState.sending.name).not() &
                    _isNotScheduleNotice(o),
              )
              ..orderBy([(o) => OrderingTerm.desc(o.sequence)])
              ..limit(1))
            .getSingleOrNull();
    return newest?.sentAt == null ? newest : null;
  }

  /// The create now goes to another project, so the placements and
  /// positions queued behind it would name views of the previous one.
  Future<void> _dropUnsentPlacements(int taskId) async {
    final existing = await _unsentUpdate(taskId);
    if (existing == null) return;
    await storeRewritten(
      existing,
      withoutPlacements(decodeTaskChanges(existing.payload)),
      retake: false,
    );
  }

  /// Uploads are not among them: they never fold, and an upload after a
  /// failed update must not make the update look superseded.
  Future<OutboxRow?> _newerUnsent(OutboxRow op) =>
      (select(outbox)
            ..where(
              (o) =>
                  o.taskId.equals(op.taskId) &
                  o.sequence.isBiggerThanValue(op.sequence) &
                  o.kind.isIn([
                    OutboxOperationKind.updateTask.name,
                    OutboxOperationKind.deleteTask.name,
                  ]) &
                  o.state.equals(OutboxState.sending.name).not() &
                  _isNotScheduleNotice(o),
            )
            ..orderBy([(o) => OrderingTerm.asc(o.sequence)])
            ..limit(1))
          .getSingleOrNull();

  Future<String> _insert({
    required OutboxOperationKind kind,
    required int taskId,
    required String payload,
    required DateTime now,
    int? labelId,
  }) async {
    final id = _newId();
    await into(outbox).insert(
      OutboxRow(
        id: id,
        sequence: await _nextSequence(),
        kind: kind.name,
        taskId: taskId,
        payload: payload,
        createdAt: now.toUtc(),
        attempts: 0,
        state: OutboxState.pending.name,
        labelId: labelId,
      ),
    );
    return id;
  }

  Future<int> _nextSequence() async {
    final highest = outbox.sequence.max();
    final query = selectOnly(outbox)..addColumns([highest]);
    final last = await query.map((row) => row.read(highest)).getSingle();
    return (last ?? 0) + 1;
  }

  Future<void> _write(String id, Insertable<OutboxRow> values) =>
      (update(outbox)..where((o) => o.id.equals(id))).write(values);

  static DateTime? _inWholeSeconds(DateTime? date) =>
      date == null ? null : inWholeSeconds(date.toUtc());

  static TaskChanges _pendingOf(TaskRow row) => switch (row.pendingChanges) {
    final json? => decodeTaskChanges(json),
    null => const TaskChanges(),
  };

  /// A random UUID (version 4).
  String _newId() {
    final bytes = List<int>.generate(16, (_) => _random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final hex = [
      for (final byte in bytes) byte.toRadixString(16).padLeft(2, '0'),
    ].join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
        '${hex.substring(12, 16)}-${hex.substring(16, 20)}-'
        '${hex.substring(20)}';
  }
}
