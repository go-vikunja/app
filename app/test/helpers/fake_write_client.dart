import 'dart:async';

import 'package:dio/dio.dart';
import 'package:vikunja_api/vikunja_api.dart';
import 'package:vikunja_domain/vikunja_domain.dart';
import 'package:vikunja_logic/vikunja_logic.dart';
import 'package:vikunja_mobile/core/outbox/apply_task_changes.dart';

import 'sample_data.dart';
import 'task_edits.dart';

/// A server-like fake for the outbox sender: [serverTasks] are the tasks
/// as the server holds them, a create stores the task under the next id
/// from [nextId] and answers with it, an update applies the changes and
/// answers with the stored task (a repeating task marked done comes back
/// open with shifted dates and reminders), a delete removes the task and
/// never fails for a task that is already gone. Labels and assignees an
/// update adds must be in [serverLabels] and [serverUsers] or already on
/// the task, else it fails like the server: `NotFound` 8002 for a label,
/// 1005 for a user. Relations go onto both tasks, the inverse edge onto
/// the other one; an edge to a task the server does not hold fails with
/// `RelatedTaskMissing` once the rest of the update is applied, as the
/// real port tries every other request first, and a temporary id with an
/// `ArgumentError`, as the real port refuses one. Kanban placements follow
/// as a move, then a position, per view (see [bucketSlots]), and list
/// positions after them (see [listPositions]). Attachments live in
/// [serverAttachments] and the cover in [covers]: an update of a task
/// whose cover is not one of its attachments fails with code 4020 unless
/// it clears the cover, like the server after the cover was deleted.
/// Every request is logged; [beforeRequest] can fail or hold a request,
/// [afterRequest] can lose its answer.
final class FakeWriteClient implements VikunjaWriteClient {
  new({DateTime Function()? clock}) : _clock = clock ?? DateTime.now;

  final DateTime Function() _clock;
  final Map<int, Task> serverTasks = {};
  final Map<int, Label> serverLabels = {};
  final Map<int, User> serverUsers = {};

  /// The id the next create gets.
  int nextId = 100;

  /// Each task's attachments as the server holds them, by task id.
  final Map<int, List<TaskAttachment>> serverAttachments = {};

  /// The cover attachment id per task id (0 or absent: none).
  final Map<int, int> covers = {};

  /// Like a server without the v2 API, an update reads the whole task and
  /// its cover before [beforeRequest] and writes all of it back with the
  /// changes on top, so one held between its read and its write puts back
  /// what another update changed meanwhile.
  bool replacesWholeTask = false;

  /// Whether a repeating task's Done clears its checklist, as from 2.4 on.
  bool resetsChecklists = true;

  /// The id the next upload gets, and who the server names as uploader.
  int nextAttachmentId = 300;
  User? uploader;

  /// Who the server names as the creator of the tasks and labels created
  /// here, as the lost-answer lookups compare it; null leaves it unset.
  User? creator;

  /// The bytes of each upload by attachment id, and every upload's timeout
  /// and cancel token in order.
  final Map<int, List<int>> uploadedBytes = {};
  final List<Duration?> uploadTimeouts = [];
  final List<CancelToken?> uploadCancelTokens = [];

  /// The bucket and position of each task per kanban view, by view id,
  /// then task id, as the server holds them.
  final Map<int, Map<int, ({int bucketId, double position})>> bucketSlots = {};

  /// The done and default bucket of each kanban view by view id (0: none),
  /// for the server's done rules: a move into the done bucket marks the
  /// task done, and a repeating one comes back open into the default
  /// bucket, which the move's answer names; a move out of it marks the
  /// task undone; a done update puts the task into every done bucket and
  /// fails as a whole when one of them is refused, a repeating one's into
  /// every default bucket, an undone one takes it
  /// from the done bucket to the default bucket.
  final Map<int, ({int doneBucketId, int defaultBucketId})> kanbanViews = {};

  /// What a move into a bucket fails with, by bucket id, like a full one
  /// (`DomainError(412, code: 10004)`).
  final Map<int, VikunjaFailure> refusedBuckets = {};

  /// The buckets of each kanban view by view id, then bucket id, for
  /// [buckets] and [views]; their counts are not kept.
  final Map<int, Map<int, Bucket>> serverBuckets = {};

  /// [views] stores a done or default bucket that does not exist as sent,
  /// like servers before 2.5, instead of as 0.
  bool storesUnknownBuckets = false;

  /// The kanban views [views] answers with, by id; a view missing here is
  /// answered as a plain manual board.
  final Map<int, ProjectView> serverViews = {};

  /// The position of each task per list view, by view id, then task id,
  /// as the server holds them: stored as sent.
  final Map<int, Map<int, double>> listPositions = {};

  /// What a list position write fails with, by view id, like a read share
  /// (`Forbidden`) or a view that is gone (`NotFound` code 3014).
  final Map<int, VikunjaFailure> refusedListViews = {};

  /// The projects [projects] writes, by id, with their views, which
  /// [views] creates, edits and deletes.
  final Map<int, Project> serverProjects = {};

  /// What moving, editing or deleting a project fails with, by project id,
  /// like a write share moving it under another project
  /// (`Forbidden(code: 1)`).
  final Map<int, VikunjaFailure> refusedProjects = {};

  /// What a move or edit of a project to another parent without a choice
  /// throws, with nothing changed, by project id, like a server that asks
  /// first (`AccessLossNeedsConfirmation`).
  final Map<int, AccessLossNeedsConfirmation> accessLossQuestions = {};

  /// What creating, editing or deleting a view fails with, by project id,
  /// like a write share (`Forbidden()`): views need admin permission.
  final Map<int, VikunjaFailure> refusedViewProjects = {};

  /// What a view write with this filter text fails with, like one the
  /// server cannot parse (`DomainError(400, code: 4024)`).
  final Map<String, VikunjaFailure> refusedFilters = {};

  /// The user's default project: archiving it fails with code 3013, and
  /// deleting it makes it 0.
  int defaultProjectId = 0;

  /// `create <title>`, `update <id>`, `delete <id>`,
  /// `upload <task> <name>`, `delete attachment <task> <id>`,
  /// `move <id> view <view> bucket <bucket>`,
  /// `position <id> view <view> <position>` (kanban and list views alike),
  /// `move project <id> to <position> under <parent>`,
  /// `create project <title> under <parent>`,
  /// `update project <id> <ProjectChanges>`, `delete project <id>`,
  /// `duplicate project <id> under <parent> shares <bool>`,
  /// `create label <title>`,
  /// `create bucket view <view> <title> limit <limit> at <position>`,
  /// `update bucket <id> view <view> <title> limit <limit> at <position>`,
  /// `delete bucket <id> view <view>`,
  /// `view <view> buckets done <id> default <id>` (null: unchanged),
  /// `read view <view>` (both null),
  /// `create view project <project> <title> <kind>`,
  /// `update view <view> project <project> <title> <kind>`,
  /// `move view <view> project <project> to <position>`,
  /// `delete view <view> project <project>`, `read filter <id>`,
  /// `create filter <title>`, `update filter <id> <title>`,
  /// `favorite filter <id> <bool>`, `delete filter <id>`,
  /// `create comment <task>`, `update comment <task> <id>`,
  /// `delete comment <task> <id>`, `react <tasks|comments> <id> <value>`
  /// and `unreact <tasks|comments> <id> <value>`, in order; an update's
  /// moves and positions follow it.
  final List<String> requests = [];
  final List<NewTask> creates = [];
  final List<(int, TaskChanges)> updates = [];
  final List<int> deletes = [];

  /// Called before every request with its description; throwing fails the
  /// request, awaiting holds it.
  Future<void> Function(String request)? beforeRequest;

  /// Called once the server has stored the request's result, with its
  /// description; throwing loses the answer on its way back.
  Future<void> Function(String request)? afterRequest;

  @override
  late final FakeTasksWritePort tasks = FakeTasksWritePort(this);

  @override
  late final FakeAttachmentsWritePort attachments = FakeAttachmentsWritePort(
    this,
  );

  @override
  late final FakeLabelsWritePort labels = FakeLabelsWritePort(this);

  @override
  late final FakeNotificationsWritePort notifications =
      FakeNotificationsWritePort(this);

  @override
  late final FakeSubscriptionsWritePort subscriptions =
      FakeSubscriptionsWritePort(this);

  @override
  late final FakeBucketsWritePort buckets = FakeBucketsWritePort(this);

  @override
  late final FakeProjectViewsWritePort views = FakeProjectViewsWritePort(this);

  @override
  late final FakeProjectsWritePort projects = FakeProjectsWritePort(this);

  /// The saved filters [savedFilters] reads and writes, by id; a filter
  /// text in [refusedFilters] is refused with its failure.
  final Map<int, SavedFilter> serverSavedFilters = {};

  @override
  late final FakeSavedFiltersPort savedFilters = FakeSavedFiltersPort(this);

  /// Each task's comments as the server holds them, by task id, and the
  /// id the next one gets. [commenter] is the signed-in user: the author
  /// of new comments and the one who reacts.
  final Map<int, List<TaskComment>> serverComments = {};
  int nextCommentId = 700;
  User commenter = const User(id: 1, username: 'me', name: 'Me');

  /// The reactions of each task and comment, by kind and id.
  final Map<(ReactionEntity, int), Reactions> serverReactions = {};

  @override
  late final FakeCommentsWritePort comments = FakeCommentsWritePort(this);

  @override
  late final FakeReactionsWritePort reactions = FakeReactionsWritePort(this);

  Future<void> _request(String description) async {
    requests.add(description);
    await beforeRequest?.call(description);
  }

  /// A comment bumps its task's `updated`, as on the server.
  void _touch(int taskId) {
    final task = serverTasks[taskId];
    if (task == null) return;
    serverTasks[taskId] = task.copyWith(updated: _clock().toUtc());
  }

  /// To-Do, Doing and Done for a new manual board, the first as its
  /// default, the last as its done bucket, as the server makes them.
  ({int defaultBucketId, int doneBucketId}) _defaultBuckets(int viewId) {
    final ids = [
      for (final (index, title) in const ['To-Do', 'Doing', 'Done'].indexed)
        _storeBucket(
          Bucket(
            id: buckets.nextBucketId++,
            viewId: viewId,
            title: title,
            position: (index + 1) * 100.0,
          ),
        ),
    ];
    kanbanViews[viewId] = (defaultBucketId: ids.first, doneBucketId: ids.last);
    return (defaultBucketId: ids.first, doneBucketId: ids.last);
  }

  int _storeBucket(Bucket bucket) {
    (serverBuckets[bucket.viewId] ??= {})[bucket.id] = bucket;
    return bucket.id;
  }

  /// [view] under a new id in [projectId] with copies of its buckets, the
  /// done and default bucket remapped, as a duplicate makes it.
  ProjectView _copyView(ProjectView view, {required int projectId}) {
    final id = views.nextViewId++;
    var defaultBucketId = 0;
    var doneBucketId = 0;
    for (final bucket in [...?serverBuckets[view.id]?.values]) {
      final copyId = _storeBucket(
        Bucket(
          id: buckets.nextBucketId++,
          viewId: id,
          title: bucket.title,
          limit: bucket.limit,
          position: bucket.position,
        ),
      );
      if (bucket.id == view.defaultBucketId) defaultBucketId = copyId;
      if (bucket.id == view.doneBucketId) doneBucketId = copyId;
    }
    if (view.kind == ProjectViewKind.kanban) {
      kanbanViews[id] = (
        defaultBucketId: defaultBucketId,
        doneBucketId: doneBucketId,
      );
    }
    return ProjectView(
      id: id,
      projectId: projectId,
      title: view.title,
      kind: view.kind,
      position: view.position,
      filter: view.filter,
      bucketConfigurationMode: view.bucketConfigurationMode,
      defaultBucketId: defaultBucketId,
      doneBucketId: doneBucketId,
    );
  }

  void _forgetViews(Set<int> viewIds) {
    for (final id in viewIds) {
      serverViews.remove(id);
      kanbanViews.remove(id);
      serverBuckets.remove(id);
      bucketSlots.remove(id);
      listPositions.remove(id);
    }
  }
}

final class FakeTasksWritePort implements TasksWritePort {
  new(this._client);

  final FakeWriteClient _client;

  @override
  Future<Task> create(NewTask task) async {
    final description = 'create ${task.title}';
    await _client._request(description);
    final id = _client.nextId++;
    final created = taskFromNewTask(
      task,
      id: id,
      now: _client._clock().toUtc(),
    ).copyWith(createdBy: _client.creator);
    _client.serverTasks[id] = created;
    _client.creates.add(task);
    await _client.afterRequest?.call(description);
    return created;
  }

  /// With [rebaseDescription] the description stored (and recorded in
  /// `updates`) is what it returns for the server's; what it throws ends
  /// the call before anything changes.
  @override
  Future<Task> update(
    int id,
    TaskChanges requested, {
    String Function(String current)? rebaseDescription,
  }) async {
    final read = _client.replacesWholeTask
        ? (task: _client.serverTasks[id], cover: _client.covers[id] ?? 0)
        : null;
    await _client._request('update $id');
    final current = read != null ? read.task : _client.serverTasks[id];
    if (current == null) throw const NotFound(code: 4002);
    final cover =
        requested.coverImageAttachmentId ??
        read?.cover ??
        _client.covers[id] ??
        0;
    if (cover != 0 &&
        !(_client.serverAttachments[id] ?? const []).any(
          (attachment) => attachment.id == cover,
        )) {
      throw const DomainError(400, code: 4020);
    }
    if (requested.coverImageAttachmentId case final chosen?) {
      _client.covers[id] = chosen;
    } else if (read != null) {
      _client.covers[id] = read.cover;
    }
    final changes = rebaseDescription == null || requested.description == null
        ? requested
        : requested.merge(
            TaskChanges(description: rebaseDescription(current.description)),
          );
    final labelIds = {
      ..._client.serverLabels.keys,
      ...current.labels.map((label) => label.id),
    };
    if (!labelIds.containsAll(changes.labels?.added ?? const <int>{})) {
      throw const NotFound(code: 8002);
    }
    final userIds = {
      ..._client.serverUsers.keys,
      ...current.assignees.map((user) => user.id),
    };
    if (!userIds.containsAll(changes.assignees?.added ?? const <int>{})) {
      throw const NotFound(code: 1005);
    }
    final relations = changes.relations;
    for (final ref in [...?relations?.added, ...?relations?.removed]) {
      if (ref.otherTaskId <= 0) {
        throw ArgumentError.value(ref.otherTaskId, 'otherTaskId');
      }
    }
    final missing = [
      for (final ref in relations?.added ?? const <TaskRelationRef>{})
        if (!_client.serverTasks.containsKey(ref.otherTaskId)) ref.otherTaskId,
    ];
    if (changes.done case final done? when done != current.done) {
      _checkDoneBuckets(id, done: done, repeats: current.repeats);
    }
    final applied = withoutRelatedTasks(changes, missing.toSet());
    final now = _client._clock().toUtc();
    var next = applyChangesToTask(
      current,
      applied,
      now: now,
      labels: _client.serverLabels,
      users: _client.serverUsers,
    );
    if ((changes.done ?? false) && !current.done && current.repeats) {
      next = completeOccurrence(
        current,
        next,
        now: now,
        resetsChecklist: _client.resetsChecklists,
      );
    }
    _client.serverTasks[id] = next;
    if (next.projectId != current.projectId) {
      _moveForProject(next);
    } else if (changes.done case final done? when done != current.done) {
      _moveForDone(id, done: done, repeats: current.repeats);
    }
    if (applied.relations case final sent?) {
      final related = applyRelationChange(
        [..._client.serverTasks.values],
        id,
        sent,
      );
      _client.serverTasks
        ..clear()
        ..addEntries([for (final task in related) MapEntry(task.id, task)]);
    }
    if (missing.isNotEmpty) throw RelatedTaskMissing(missing.first);
    for (final MapEntry(key: viewId, value: placement)
        in changes.kanban?.entries ?? _noPlacements) {
      await _place(id, viewId, placement, now: now);
    }
    for (final MapEntry(key: viewId, value: position)
        in changes.positions?.entries ?? const <MapEntry<int, double>>[]) {
      await _client._request('position $id view $viewId $position');
      if (_client.refusedListViews[viewId] case final failure?) throw failure;
      (_client.listPositions[viewId] ??= {})[id] = position;
    }
    _client.updates.add((id, changes));
    await _client.afterRequest?.call('update $id');
    return _client.serverTasks[id]!;
  }

  void _checkDoneBuckets(int id, {required bool done, required bool repeats}) {
    if (!done || repeats) return;
    for (final MapEntry(key: viewId, value: view)
        in _client.kanbanViews.entries) {
      final slot = _client.bucketSlots[viewId]?[id];
      if (view.doneBucketId == 0 || slot?.bucketId == view.doneBucketId) {
        continue;
      }
      if (_client.refusedBuckets[view.doneBucketId] case final failure?) {
        throw failure;
      }
    }
  }

  void _moveForDone(int id, {required bool done, required bool repeats}) {
    for (final MapEntry(key: viewId, value: view)
        in _client.kanbanViews.entries) {
      final slots = _client.bucketSlots[viewId] ??= {};
      final slot = slots[id];
      final target = switch ((done, repeats)) {
        (true, false) when view.doneBucketId != 0 => view.doneBucketId,
        (true, true) when view.defaultBucketId != 0 => view.defaultBucketId,
        (true, true) => slot?.bucketId,
        (false, _) when slot != null && slot.bucketId == view.doneBucketId =>
          view.defaultBucketId,
        _ => null,
      };
      if (target == null || target == 0) continue;
      slots[id] = (
        bucketId: target,
        position: _positionOf(_client.serverTasks[id]!),
      );
    }
  }

  /// The server's default position of a task moved by an update.
  static double _positionOf(Task task) => task.index * 65536;

  /// The task leaves every view, and enters the boards of its new project
  /// that [FakeWriteClient.serverViews] names, in the default column or,
  /// when done, the done one.
  void _moveForProject(Task task) {
    for (final places in [
      ..._client.bucketSlots.values,
      ..._client.listPositions.values,
    ]) {
      places.remove(task.id);
    }
    for (final MapEntry(key: viewId, value: view)
        in _client.kanbanViews.entries) {
      if (_client.serverViews[viewId]?.projectId != task.projectId) continue;
      final bucketId = task.done && view.doneBucketId != 0
          ? view.doneBucketId
          : view.defaultBucketId;
      (_client.bucketSlots[viewId] ??= {})[task.id] = (
        bucketId: bucketId,
        position: _positionOf(task),
      );
    }
  }

  /// The move, then the position when the task stayed in the bucket: a
  /// repeating task moved into the done bucket goes to the default one.
  Future<void> _place(
    int id,
    int viewId,
    BucketPlacement placement, {
    required DateTime now,
  }) async {
    final bucketId = placement.bucketId;
    await _client._request('move $id view $viewId bucket $bucketId');
    final slots = _client.bucketSlots[viewId] ??= {};
    final previous = slots[id];
    if (previous?.bucketId != bucketId) {
      if (_client.serverBuckets[viewId] case final buckets?
          when !buckets.containsKey(bucketId)) {
        throw const NotFound(code: 10001);
      }
      if (_client.refusedBuckets[bucketId] case final failure?) throw failure;
    }
    var answered = bucketId;
    final view = _client.kanbanViews[viewId];
    final task = _client.serverTasks[id]!;
    if (view != null && view.doneBucketId != 0) {
      if (bucketId == view.doneBucketId && !task.done) {
        if (task.repeats) {
          _client.serverTasks[id] = reopenRepeating(
            copyTask(task, done: true, doneAt: now),
            now: now,
          );
          answered = view.defaultBucketId == 0
              ? previous?.bucketId ?? bucketId
              : view.defaultBucketId;
        } else {
          _client.serverTasks[id] = copyTask(task, done: true, doneAt: now);
        }
      } else if (previous?.bucketId == view.doneBucketId &&
          bucketId != view.doneBucketId &&
          task.done) {
        _client.serverTasks[id] = copyTask(task, done: false, doneAt: null);
      }
    }
    slots[id] = (bucketId: answered, position: previous?.position ?? 0);
    final position = placement.position;
    if (position == null || answered != bucketId) return;
    await _client._request('position $id view $viewId $position');
    slots[id] = (bucketId: answered, position: position);
  }

  @override
  Future<Task> duplicate(int id) async {
    await _client._request('duplicate $id');
    final source = _client.serverTasks[id];
    if (source == null) throw const NotFound(code: 4002);
    final copyId = _client.nextId++;
    final copy = Task(
      id: copyId,
      title: source.title,
      projectId: source.projectId,
      description: source.description,
      dueDate: source.dueDate,
      startDate: source.startDate,
      endDate: source.endDate,
      priority: source.priority,
      percentDone: source.percentDone,
      hexColor: source.hexColor,
      identifier: '-$copyId',
      index: copyId,
      repeatAfter: source.repeatAfter,
      repeatMode: source.repeatMode,
      labels: source.labels,
      assignees: source.assignees,
      reminders: source.reminders,
      relatedTasks: {
        TaskRelationKind.copiedFrom: [source],
      },
      created: _client._clock().toUtc(),
      updated: _client._clock().toUtc(),
    );
    _client.serverTasks[copyId] = copy;
    return copy;
  }

  @override
  Future<void> markRead(int id) => _client._request('markRead $id');

  @override
  Future<void> delete(int id) async {
    await _client._request('delete $id');
    _client.deletes.add(id);
    _client.serverTasks.remove(id);
  }
}

/// Reads the whole body like the server; an upload to a task the server
/// does not hold fails with `NotFound` 4002 after the body, and the bytes
/// must be exactly the given length. A delete leaves the cover as it is,
/// like the server.
final class FakeAttachmentsWritePort implements AttachmentsWritePort {
  new(this._client);

  final FakeWriteClient _client;

  @override
  Future<TaskAttachment> upload(
    int taskId, {
    required String fileName,
    required Stream<List<int>> bytes,
    required int length,
    String? mimeType,
    Duration? timeout,
    CancelToken? cancel,
  }) async {
    final description = 'upload $taskId $fileName';
    _client
      ..uploadTimeouts.add(timeout)
      ..uploadCancelTokens.add(cancel);
    await _client._request(description);
    if (cancel?.isCancelled ?? false) {
      throw DioException.requestCancelled(
        requestOptions: RequestOptions(),
        reason: cancel!.cancelError,
      );
    }
    final body = [await for (final chunk in bytes) ...chunk];
    if (body.length != length) {
      throw StateError('${body.length} bytes sent, $length announced');
    }
    if (!_client.serverTasks.containsKey(taskId)) {
      throw const NotFound(code: 4002);
    }
    final attachment = TaskAttachment(
      id: _client.nextAttachmentId++,
      taskId: taskId,
      name: fileName,
      mime: mimeType ?? '',
      size: body.length,
      created: _client._clock().toUtc(),
      createdBy: _client.uploader,
    );
    (_client.serverAttachments[taskId] ??= []).add(attachment);
    _client.uploadedBytes[attachment.id] = body;
    await _client.afterRequest?.call(description);
    return attachment;
  }

  @override
  Future<void> delete(int taskId, int attachmentId) async {
    await _client._request('delete attachment $taskId $attachmentId');
    _client.serverAttachments[taskId]?.removeWhere(
      (attachment) => attachment.id == attachmentId,
    );
  }
}

/// Comments as the server keeps them: a create on a task the server does
/// not hold fails with `NotFound` 4002; an update or delete of a comment
/// [FakeWriteClient.commenter] did not write fails with `Forbidden`, an
/// update of one that is gone with `NotFound` 4015, a delete of one that is
/// gone passes. An update answers without reactions, like the real port.
final class FakeCommentsWritePort implements CommentsWritePort {
  new(this._client);

  final FakeWriteClient _client;

  @override
  Future<TaskComment> create(int taskId, String html) async {
    final description = 'create comment $taskId';
    await _client._request(description);
    if (!_client.serverTasks.containsKey(taskId)) {
      throw const NotFound(code: 4002);
    }
    final now = _client._clock().toUtc();
    final comment = TaskComment(
      id: _client.nextCommentId++,
      html: html,
      author: _client.commenter,
      created: now,
      updated: now,
    );
    (_client.serverComments[taskId] ??= []).add(comment);
    _client._touch(taskId);
    await _client.afterRequest?.call(description);
    return comment;
  }

  @override
  Future<TaskComment> update(int taskId, int commentId, String html) async {
    final description = 'update comment $taskId $commentId';
    await _client._request(description);
    final stored = _own(taskId, commentId);
    if (stored == null) throw const NotFound(code: 4015);
    final updated = stored.copyWith(
      html: html,
      updated: _client._clock().toUtc(),
    );
    final comments = _client.serverComments[taskId]!;
    comments[comments.indexOf(stored)] = updated;
    _client._touch(taskId);
    await _client.afterRequest?.call(description);
    return updated.copyWith(reactions: const {});
  }

  @override
  Future<void> delete(int taskId, int commentId) async {
    final description = 'delete comment $taskId $commentId';
    await _client._request(description);
    final stored = _own(taskId, commentId);
    if (stored == null) return;
    _client.serverComments[taskId]!.remove(stored);
    _client.serverReactions.remove((ReactionEntity.comment, commentId));
    _client._touch(taskId);
    await _client.afterRequest?.call(description);
  }

  TaskComment? _own(int taskId, int commentId) {
    final stored = _client.serverComments[taskId]
        ?.where((comment) => comment.id == commentId)
        .firstOrNull;
    if (stored != null && stored.author.id != _client.commenter.id) {
      throw const Forbidden();
    }
    return stored;
  }
}

/// The reactions of [FakeWriteClient.commenter] in
/// [FakeWriteClient.serverReactions]: adding a value twice and removing
/// one that is not there change nothing; an added value outside 1 to 20
/// code points is an `ArgumentError` before the request, like the real
/// port.
final class FakeReactionsWritePort implements ReactionsWritePort {
  new(this._client);

  final FakeWriteClient _client;

  @override
  Future<void> add(ReactionEntity kind, int id, String value) async {
    final length = value.runes.length;
    if (length == 0 || length > maxReactionLength) {
      throw ArgumentError.value(value, 'value');
    }
    await _client._request('react ${kind.wireName} $id $value');
    final reactions = _client.serverReactions[(kind, id)] ?? const {};
    final users = reactions[value] ?? const <User>[];
    if (users.any((user) => user.id == _client.commenter.id)) return;
    _client.serverReactions[(kind, id)] = {
      ...reactions,
      value: [...users, _client.commenter],
    };
  }

  @override
  Future<void> remove(ReactionEntity kind, int id, String value) async {
    await _client._request('unreact ${kind.wireName} $id $value');
    final reactions = _client.serverReactions[(kind, id)] ?? const {};
    final users = [
      for (final user in reactions[value] ?? const <User>[])
        if (user.id != _client.commenter.id) user,
    ];
    _client.serverReactions[(kind, id)] = {
      for (final MapEntry(key: other, value: others) in reactions.entries)
        if (other != value)
          other: others
        else if (users.isNotEmpty)
          other: users,
    };
  }
}

final class FakeLabelsWritePort implements LabelsWritePort {
  new(this._client);

  final FakeWriteClient _client;

  /// The id the next label create gets.
  int nextLabelId = 900;

  /// Stored in [FakeWriteClient.serverLabels], so tasks can take it.
  @override
  Future<Label> create(NewLabel label) async {
    final description = 'create label ${label.title}';
    await _client._request(description);
    final created = Label(
      id: nextLabelId++,
      title: label.title,
      description: label.description,
      hexColor: label.hexColor,
      createdBy: _client.creator,
      created: _client._clock().toUtc(),
    );
    _client.serverLabels[created.id] = created;
    await _client.afterRequest?.call(description);
    return created;
  }

  /// Labels of other users: changing or deleting one is `Forbidden`, as on
  /// the server; reading one is not.
  final Set<int> othersLabels = {};

  /// Applies what [changes] set to the label in
  /// [FakeWriteClient.serverLabels]; one it does not hold is a `NotFound`
  /// code 8002. Empty [changes] are a read.
  @override
  Future<Label> update(int id, LabelChanges changes) async {
    final description = 'update label $id $changes';
    await _client._request(description);
    if (othersLabels.contains(id) && !changes.isEmpty) {
      throw const Forbidden();
    }
    final current = _client.serverLabels[id];
    if (current == null) throw const NotFound(code: 8002);
    final updated = Label(
      id: id,
      title: changes.title ?? current.title,
      description: changes.description ?? current.description,
      hexColor: changes.hexColor ?? current.hexColor,
      createdBy: current.createdBy,
      created: current.created,
      updated: _client._clock().toUtc(),
    );
    _client.serverLabels[id] = updated;
    await _client.afterRequest?.call(description);
    return updated;
  }

  /// One that is gone already counts as deleted.
  @override
  Future<void> delete(int id) async {
    final description = 'delete label $id';
    await _client._request(description);
    if (othersLabels.contains(id)) throw const Forbidden();
    _client.serverLabels.remove(id);
    for (final task in [..._client.serverTasks.values]) {
      if (task.labels.any((label) => label.id == id)) {
        _client.serverTasks[task.id] = task.copyWith(
          labels: [
            for (final label in task.labels)
              if (label.id != id) label,
          ],
        );
      }
    }
    await _client.afterRequest?.call(description);
  }
}

final class FakeNotificationsWritePort implements NotificationsWritePort {
  new(this._client);

  final FakeWriteClient _client;
  final List<(int, bool)> marked = [];
  int markedAll = 0;

  @override
  Future<void> markRead(int id, {bool read = true}) async {
    await _client._request('notification read $id $read');
    marked.add((id, read));
  }

  @override
  Future<void> markAllRead() async {
    await _client._request('notifications read all');
    markedAll++;
  }
}

final class FakeSubscriptionsWritePort implements SubscriptionsWritePort {
  new(this._client);

  final FakeWriteClient _client;

  /// What the fake server holds, `<entity>:<id>`.
  final Set<String> subscribed = {};

  @override
  Future<void> subscribe(SubscriptionEntity entity, int id) async {
    await _client._request('subscribe ${entity.wireName} $id');
    subscribed.add('${entity.wireName}:$id');
  }

  @override
  Future<void> unsubscribe(SubscriptionEntity entity, int id) async {
    await _client._request('unsubscribe ${entity.wireName} $id');
    subscribed.remove('${entity.wireName}:$id');
  }
}

/// Like the server: a create without a position lands at `id × 65536`; an
/// update replaces title, limit and position and answers with what was
/// sent; a delete refuses the last bucket of a view (412 code 10003),
/// clears the view's done or default bucket when it was this one, and
/// moves the bucket's tasks (in [FakeWriteClient.bucketSlots]) to the
/// default bucket, else to the leftmost one counted before the delete, so
/// deleting the leftmost while no other default is set leaves them in no
/// bucket, as the server's bug does. A bucket that is gone counts as
/// deleted, as the real port tolerates it.
final class FakeBucketsWritePort implements BucketsWritePort {
  new(this._client);

  final FakeWriteClient _client;

  /// The id the next bucket create gets.
  int nextBucketId = 700;

  @override
  Future<Bucket> create(
    int projectId,
    int viewId, {
    required String title,
    int limit = 0,
    double? position,
  }) async {
    final description =
        'create bucket view $viewId $title limit $limit at $position';
    await _client._request(description);
    final id = nextBucketId++;
    final created = Bucket(
      id: id,
      viewId: viewId,
      title: title,
      limit: limit,
      position: position == null || position == 0 ? id * 65536.0 : position,
    );
    (_client.serverBuckets[viewId] ??= {})[id] = created;
    await _client.afterRequest?.call(description);
    return created;
  }

  @override
  Future<Bucket> update(
    int projectId,
    int viewId, {
    required int bucketId,
    required String title,
    required int limit,
    required double position,
  }) async {
    await _client._request(
      'update bucket $bucketId view $viewId $title limit $limit at $position',
    );
    final buckets = _client.serverBuckets[viewId] ?? const {};
    if (!buckets.containsKey(bucketId)) throw const NotFound(code: 10001);
    return _client.serverBuckets[viewId]![bucketId] = Bucket(
      id: bucketId,
      viewId: viewId,
      title: title,
      limit: limit,
      position: position,
    );
  }

  @override
  Future<void> delete(int projectId, int viewId, int bucketId) async {
    await _client._request('delete bucket $bucketId view $viewId');
    final buckets = _client.serverBuckets[viewId];
    if (buckets == null || !buckets.containsKey(bucketId)) return;
    if (buckets.length <= 1) throw const DomainError(412, code: 10003);
    var view =
        _client.kanbanViews[viewId] ?? (doneBucketId: 0, defaultBucketId: 0);
    view = (
      doneBucketId: view.doneBucketId == bucketId ? 0 : view.doneBucketId,
      defaultBucketId: view.defaultBucketId == bucketId
          ? 0
          : view.defaultBucketId,
    );
    _client.kanbanViews[viewId] = view;
    if (_client.serverViews[viewId] case final stored?) {
      _client.serverViews[viewId] = _withBuckets(
        stored,
        doneBucketId: view.doneBucketId,
        defaultBucketId: view.defaultBucketId,
      );
    }
    final leftmost = ([...buckets.values]..sort(compareBucketOrder)).first;
    final target = view.defaultBucketId != 0
        ? view.defaultBucketId
        : leftmost.id;
    if (_client.bucketSlots[viewId] case final slots?) {
      final moved = [
        for (final MapEntry(key: taskId, value: slot) in slots.entries)
          if (slot.bucketId == bucketId) (taskId, slot.position),
      ];
      for (final (taskId, position) in moved) {
        if (target == bucketId) {
          slots.remove(taskId);
        } else {
          slots[taskId] = (bucketId: target, position: position);
        }
      }
    }
    buckets.remove(bucketId);
  }
}

/// [setBuckets] stores the done and default bucket in
/// [FakeWriteClient.kanbanViews] and [FakeWriteClient.serverViews]: 0
/// clears one, a bucket of another view fails with 400 code 10002, an
/// unknown id is stored as 0 (as sent with
/// [FakeWriteClient.storesUnknownBuckets]).
///
/// The view writes change the views of [FakeWriteClient.serverProjects] like
/// the server, without touching the project's `updated`: a new view without
/// a position lands at `id × 65536`; a board without a manual or filter mode
/// becomes manual, with To-Do, Doing and Done when it has no buckets yet
/// (in [FakeWriteClient.serverBuckets] and [FakeWriteClient.kanbanViews]);
/// the other kinds store `none`; an update writes title, kind and filter
/// and keeps a mode or position left null; a move changes the position
/// alone; a delete of a view that is gone
/// counts as done. They refuse what [FakeWriteClient.refusedViewProjects]
/// and [FakeWriteClient.refusedFilters] hold, an empty title
/// (`ValidationFailed` code 2002), a project that does not exist on create
/// (`NotFound` code 3001) and a view that is not the project's on update
/// (`NotFound` code 3014). Placements and positions are not made.
final class FakeProjectViewsWritePort implements ProjectViewsWritePort {
  new(this._client);

  final FakeWriteClient _client;

  /// The id the next view gets, also those of a new or duplicated project.
  int nextViewId = 800;

  @override
  Future<ProjectView> create(int projectId, ViewDraft view) async {
    final description =
        'create view project $projectId ${view.title} ${view.kind.wireName}';
    await _client._request(description);
    final project = _client.serverProjects[projectId];
    if (project == null) throw const NotFound(code: 3001);
    _check(projectId, view);
    final id = nextViewId++;
    final mode = storedBucketMode(view.kind, view.bucketConfigurationMode);
    final buckets = mode == BucketConfigurationMode.manual
        ? _client._defaultBuckets(id)
        : null;
    final created = ProjectView(
      id: id,
      projectId: projectId,
      title: view.title,
      kind: view.kind,
      position: view.position ?? id * 65536.0,
      filter: view.filter,
      bucketConfigurationMode: mode,
      defaultBucketId: buckets?.defaultBucketId ?? 0,
      doneBucketId: buckets?.doneBucketId ?? 0,
    );
    _client.serverProjects[projectId] = copyProject(
      project,
      views: [...project.views, created],
    );
    await _client.afterRequest?.call(description);
    return created;
  }

  @override
  Future<ProjectView> update(int projectId, int viewId, ViewDraft view) async {
    final description =
        'update view $viewId project $projectId ${view.title} '
        '${view.kind.wireName}';
    await _client._request(description);
    final project = _client.serverProjects[projectId];
    final current = project?.views.where((v) => v.id == viewId).firstOrNull;
    if (project == null || current == null) throw const NotFound(code: 3014);
    _check(projectId, view);
    // Left out of the body, so the server keeps its own.
    bool sends(ViewDraftField field) => !view.unchanged.contains(field);
    final kind = sends(ViewDraftField.kind) ? view.kind : current.kind;
    final mode = storedBucketMode(
      kind,
      (sends(ViewDraftField.bucketConfigurationMode)
              ? view.bucketConfigurationMode
              : null) ??
          current.bucketConfigurationMode,
    );
    var buckets = (
      defaultBucketId: current.defaultBucketId,
      doneBucketId: current.doneBucketId,
    );
    if (mode == BucketConfigurationMode.manual &&
        (_client.serverBuckets[viewId]?.isEmpty ?? true)) {
      buckets = _client._defaultBuckets(viewId);
    }
    final updated = ProjectView(
      id: viewId,
      projectId: projectId,
      title: sends(ViewDraftField.title) ? view.title : current.title,
      kind: kind,
      position: view.position ?? current.position,
      filter: sends(ViewDraftField.filter) ? view.filter : current.filter,
      bucketConfigurationMode: mode,
      defaultBucketId: buckets.defaultBucketId,
      doneBucketId: buckets.doneBucketId,
    );
    _client.serverProjects[projectId] = copyProject(
      project,
      views: [
        for (final existing in project.views)
          if (existing.id == viewId) updated else existing,
      ],
    );
    if (_client.serverViews.containsKey(viewId)) {
      _client.serverViews[viewId] = updated;
    }
    await _client.afterRequest?.call(description);
    return updated;
  }

  @override
  Future<ProjectView> move(
    int projectId,
    int viewId, {
    required double position,
  }) async {
    final description = 'move view $viewId project $projectId to $position';
    await _client._request(description);
    final project = _client.serverProjects[projectId];
    final current = project?.views.where((v) => v.id == viewId).firstOrNull;
    if (project == null || current == null) throw const NotFound(code: 3014);
    if (_client.refusedViewProjects[projectId] case final failure?) {
      throw failure;
    }
    final moved = ProjectView(
      id: viewId,
      projectId: projectId,
      title: current.title,
      kind: current.kind,
      position: position,
      filter: current.filter,
      bucketConfigurationMode: current.bucketConfigurationMode,
      defaultBucketId: current.defaultBucketId,
      doneBucketId: current.doneBucketId,
    );
    _client.serverProjects[projectId] = copyProject(
      project,
      views: [
        for (final existing in project.views)
          if (existing.id == viewId) moved else existing,
      ],
    );
    if (_client.serverViews.containsKey(viewId)) {
      _client.serverViews[viewId] = moved;
    }
    await _client.afterRequest?.call(description);
    return moved;
  }

  @override
  Future<void> delete(int projectId, int viewId) async {
    final description = 'delete view $viewId project $projectId';
    await _client._request(description);
    final project = _client.serverProjects[projectId];
    if (project == null || !project.views.any((v) => v.id == viewId)) return;
    if (_client.refusedViewProjects[projectId] case final failure?) {
      throw failure;
    }
    _client.serverProjects[projectId] = copyProject(
      project,
      views: [
        for (final view in project.views)
          if (view.id != viewId) view,
      ],
    );
    _client._forgetViews({viewId});
    await _client.afterRequest?.call(description);
  }

  void _check(int projectId, ViewDraft view) {
    if (_client.refusedViewProjects[projectId] case final failure?) {
      throw failure;
    }
    if (view.title.isEmpty) throw const ValidationFailed(code: 2002);
    if (_client.refusedFilters[view.filter?.filter] case final failure?) {
      throw failure;
    }
  }

  @override
  Future<ProjectView> setBuckets(
    int projectId,
    int viewId, {
    int? doneBucketId,
    int? defaultBucketId,
  }) async {
    await _client._request(
      doneBucketId == null && defaultBucketId == null
          ? 'read view $viewId'
          : 'view $viewId buckets done $doneBucketId default $defaultBucketId',
    );
    int? checked(int? id) {
      if (id == null || id == 0) return id;
      if (_client.serverBuckets[viewId]?.containsKey(id) ?? false) return id;
      final elsewhere = _client.serverBuckets.entries.any(
        (entry) => entry.key != viewId && entry.value.containsKey(id),
      );
      if (elsewhere) throw const DomainError(400, code: 10002);
      return _client.storesUnknownBuckets ? id : 0;
    }

    final done = checked(doneBucketId);
    final defaultId = checked(defaultBucketId);
    final current =
        _client.kanbanViews[viewId] ?? (doneBucketId: 0, defaultBucketId: 0);
    final next = (
      doneBucketId: done ?? current.doneBucketId,
      defaultBucketId: defaultId ?? current.defaultBucketId,
    );
    _client.kanbanViews[viewId] = next;
    return _client.serverViews[viewId] = _withBuckets(
      _client.serverViews[viewId] ??
          ProjectView(
            id: viewId,
            projectId: projectId,
            title: 'Kanban',
            kind: ProjectViewKind.kanban,
            bucketConfigurationMode: BucketConfigurationMode.manual,
          ),
      doneBucketId: next.doneBucketId,
      defaultBucketId: next.defaultBucketId,
    );
  }
}

/// Like the server, on [FakeWriteClient.serverProjects]: every write
/// answers with the project as stored, `updated` bumped and every other
/// field kept, or refuses as the server does: a project or parent that does
/// not exist (`NotFound` code 3001), an archived project or parent
/// (`DomainError` code 3008), the project itself as the parent (3010), one
/// of its descendants (3011), a pseudo project (3009), and what
/// [FakeWriteClient.refusedProjects] holds for the project. A position
/// below 0.1 is an `ArgumentError` before any request, as in the real port.
/// A move or update to another parent without a choice throws what
/// [FakeWriteClient.accessLossQuestions] holds for the project; a request
/// with a choice names it at the end of its description.
///
/// A create lands at `id × 65536` with the four default views (see
/// [defaultViews]) and the kanban's buckets. An update that leaves the
/// project below 0.1 renumbers its siblings to `2^32 / n × (i + 1)`, their
/// `updated` bumped, as the server does. An update stores the
/// identifier upper-case (another project's is code 3007) and renames the
/// project's tasks in [FakeWriteClient.serverTasks]; archiving the default
/// project is code 3013, unarchiving under an archived parent code 3016;
/// archiving and unarchiving cascade to every descendant. A delete takes
/// the subtree with its tasks, views and boards, and counts a project that
/// is gone as deleted. A duplicate copies the project as "<title> -
/// duplicate" without identifier and favourite, its views with their
/// buckets, and its tasks with their index (placements and relations are
/// not copied).
final class FakeProjectsWritePort implements ProjectsWritePort {
  new(this._client);

  final FakeWriteClient _client;

  /// The id the next created or duplicated project gets.
  int nextProjectId = 500;

  Map<int, Project> get _projects => _client.serverProjects;

  @override
  Future<Project> move(
    int projectId, {
    required double position,
    required int parentProjectId,
    AccessLossCleanup? accessLoss,
  }) async {
    if (!(position >= 0.1)) throw ArgumentError.value(position, 'position');
    final description =
        'move project $projectId to $position under $parentProjectId'
        '${_withChoice(accessLoss)}';
    await _client._request(description);
    final project = _projects[projectId];
    if (project == null) throw const NotFound(code: 3001);
    if (project.isArchived) throw const DomainError(412, code: 3008);
    if (_client.refusedProjects[projectId] case final failure?) throw failure;
    _askAboutAccessLoss(project, parentProjectId, accessLoss);
    _checkParent(projectId, parentProjectId);
    final moved = _projects[projectId] = movedProject(
      project,
      position: position,
      parentProjectId: parentProjectId,
      updated: _client._clock().toUtc(),
    );
    await _client.afterRequest?.call(description);
    return moved;
  }

  @override
  Future<Project> create(NewProject project) async {
    final description =
        'create project ${project.title} under ${project.parentProjectId}';
    await _client._request(description);
    if (project.title.isEmpty) throw const ValidationFailed(code: 2002);
    _checkParent(0, project.parentProjectId);
    final id = nextProjectId++;
    final firstViewId = _client.views.nextViewId;
    _client.views.nextViewId += 4;
    final buckets = _client._defaultBuckets(firstViewId + 3);
    final now = _client._clock().toUtc();
    final created = _projects[id] = Project(
      id: id,
      title: project.title,
      hexColor: _normalizedHex(project.hexColor),
      parentProjectId: project.parentProjectId,
      position: id * 65536.0,
      views: defaultViews(
        id,
        firstViewId: firstViewId,
        defaultBucketId: buckets.defaultBucketId,
        doneBucketId: buckets.doneBucketId,
      ),
      created: now,
      updated: now,
    );
    await _client.afterRequest?.call(description);
    return created;
  }

  /// With [rebaseDescription], what it returns for the project's
  /// description is written; what it throws ends the call before that.
  @override
  Future<Project> update(
    int projectId,
    ProjectChanges requested, {
    String Function(String current)? rebaseDescription,
    AccessLossCleanup? accessLoss,
  }) async {
    if (requested.position case final position? when !(position >= 0.1)) {
      throw ArgumentError.value(position, 'changes.position');
    }
    final description =
        'update project $projectId $requested${_withChoice(accessLoss)}';
    await _client._request(description);
    final project = _projects[projectId];
    if (project == null) throw const NotFound(code: 3001);
    if (requested.isEmpty) return project;
    _askAboutAccessLoss(project, requested.parentProjectId, accessLoss);
    final changes = rebaseDescription == null || requested.description == null
        ? requested
        : ProjectChanges(
            title: requested.title,
            description: rebaseDescription(project.description),
            identifier: requested.identifier,
            hexColor: requested.hexColor,
            parentProjectId: requested.parentProjectId,
            isFavorite: requested.isFavorite,
            isArchived: requested.isArchived,
            position: requested.position,
          );
    if (_client.refusedProjects[projectId] case final failure?) throw failure;
    final unarchiving = changes.isArchived == false && project.isArchived;
    if (project.isArchived && !unarchiving) {
      if (changes == const ProjectChanges(isArchived: true)) return project;
      throw const DomainError(412, code: 3008);
    }
    if (unarchiving &&
        (_projects[project.parentProjectId]?.isArchived ?? false)) {
      throw const DomainError(412, code: 3016);
    }
    if (changes.isArchived == true && projectId == _client.defaultProjectId) {
      throw const DomainError(412, code: 3013);
    }
    if (changes.title case final title? when title.isEmpty) {
      throw const ValidationFailed(code: 2002);
    }
    final identifier = changes.identifier?.toUpperCase();
    if (identifier != null &&
        identifier.isNotEmpty &&
        _projects.values.any(
          (other) =>
              other.id != projectId &&
              other.identifier.toUpperCase() == identifier,
        )) {
      throw const DomainError(400, code: 3007);
    }
    if (changes.parentProjectId case final parentId?
        when parentId != project.parentProjectId) {
      _checkParent(projectId, parentId);
    }
    final now = _client._clock().toUtc();
    final updated = _projects[projectId] = copyProject(
      project,
      title: changes.title,
      description: changes.description,
      identifier: identifier,
      hexColor: switch (changes.hexColor) {
        final hex? => _normalizedHex(hex),
        null => null,
      },
      parentProjectId: changes.parentProjectId,
      isFavorite: changes.isFavorite,
      isArchived: changes.isArchived,
      position: changes.position,
      updated: now,
    );
    if (updated.position < 0.1) {
      _renumberChildren(updated.parentProjectId, now);
    }
    if (changes.isArchived case final archived?
        when archived != project.isArchived) {
      for (final id in subtreeIds(
        _projects.values,
        projectId,
      )..remove(projectId)) {
        _projects[id] = copyProject(
          _projects[id]!,
          isArchived: archived,
          updated: now,
        );
      }
    }
    if (identifier != null && identifier != project.identifier) {
      for (final task in [..._client.serverTasks.values]) {
        if (task.projectId != projectId) continue;
        _client.serverTasks[task.id] = task.copyWith(
          identifier: identifier.isEmpty
              ? '#${task.index}'
              : '$identifier-${task.index}',
        );
      }
    }
    await _client.afterRequest?.call(description);
    return _projects[projectId]!;
  }

  void _renumberChildren(int parentId, DateTime now) {
    final children =
        [
          for (final project in _projects.values)
            if (project.parentProjectId == parentId) project,
        ]..sort((a, b) {
          final byPosition = a.position.compareTo(b.position);
          return byPosition != 0 ? byPosition : a.id.compareTo(b.id);
        });
    for (final (index, child) in children.indexed) {
      _projects[child.id] = copyProject(
        child,
        position: 4294967296 / children.length * (index + 1),
        updated: now,
      );
    }
  }

  @override
  Future<void> delete(int projectId) async {
    final description = 'delete project $projectId';
    await _client._request(description);
    if (!_projects.containsKey(projectId)) return;
    if (_client.refusedProjects[projectId] case final failure?) throw failure;
    final doomed = subtreeIds(_projects.values, projectId);
    _client._forgetViews({
      for (final id in doomed)
        for (final view in _projects[id]!.views) view.id,
    });
    _projects.removeWhere((id, _) => doomed.contains(id));
    _client.serverTasks.removeWhere(
      (_, task) => doomed.contains(task.projectId),
    );
    if (doomed.contains(_client.defaultProjectId)) _client.defaultProjectId = 0;
    await _client.afterRequest?.call(description);
  }

  @override
  Future<Project> duplicate(
    int projectId, {
    required int parentProjectId,
    required bool copyShares,
  }) async {
    if (projectId < 1) throw ArgumentError.value(projectId, 'projectId');
    final description =
        'duplicate project $projectId under $parentProjectId '
        'shares $copyShares';
    await _client._request(description);
    final source = _projects[projectId];
    if (source == null) throw const NotFound(code: 3001);
    _checkParent(0, parentProjectId);
    final id = nextProjectId++;
    final now = _client._clock().toUtc();
    final copy = _projects[id] = copyProject(
      source,
      id: id,
      title: '${source.title} - duplicate',
      identifier: '',
      parentProjectId: parentProjectId,
      isFavorite: false,
      views: [
        for (final view in source.views) _client._copyView(view, projectId: id),
      ],
      created: now,
      updated: now,
    );
    for (final task in [..._client.serverTasks.values]) {
      if (task.projectId != projectId) continue;
      final copyId = _client.nextId++;
      _client.serverTasks[copyId] = taskWithId(task, copyId).copyWith(
        projectId: id,
        identifier: '#${task.index}',
        relatedTasks: const {},
        created: now,
        updated: now,
      );
    }
    await _client.afterRequest?.call(description);
    return copy;
  }

  static String _withChoice(AccessLossCleanup? accessLoss) =>
      accessLoss == null ? '' : ' with $accessLoss';

  void _askAboutAccessLoss(
    Project project,
    int? parentProjectId,
    AccessLossCleanup? accessLoss,
  ) {
    if (accessLoss != null ||
        parentProjectId == null ||
        parentProjectId == project.parentProjectId) {
      return;
    }
    if (_client.accessLossQuestions[project.id] case final question?) {
      throw question;
    }
  }

  /// [parentProjectId] as the parent of [projectId] (0 for a new project).
  void _checkParent(int projectId, int parentProjectId) {
    if (parentProjectId == 0) return;
    if (parentProjectId == projectId) throw const DomainError(412, code: 3010);
    if (parentProjectId < 0) throw const DomainError(412, code: 3009);
    final parent = _projects[parentProjectId];
    if (parent == null) throw const NotFound(code: 3001);
    if (parent.isArchived) throw const DomainError(412, code: 3008);
    for (Project? above = parent; above != null && !above.isTopLevel;) {
      if (above.parentProjectId == projectId) {
        throw const DomainError(412, code: 3011);
      }
      above = _projects[above.parentProjectId];
    }
  }

  /// One leading `#` dropped, cut to six characters, as the server stores
  /// it.
  static String _normalizedHex(String hex) {
    final bare = hex.startsWith('#') ? hex.substring(1) : hex;
    return bare.length > 6 ? bare.substring(0, 6) : bare;
  }
}

ProjectView _withBuckets(
  ProjectView view, {
  required int doneBucketId,
  required int defaultBucketId,
}) => ProjectView(
  id: view.id,
  projectId: view.projectId,
  title: view.title,
  kind: view.kind,
  position: view.position,
  filter: view.filter,
  bucketConfigurationMode: view.bucketConfigurationMode,
  defaultBucketId: defaultBucketId,
  doneBucketId: doneBucketId,
);

const _noPlacements = <MapEntry<int, BucketPlacement>>[];

/// Saved filters as the server keeps them in [FakeWriteClient.
/// serverSavedFilters]: a create takes the next id from [nextFilterId] and
/// stamps `updated` from the client's clock, like every write; an update
/// keeps what its draft left unchanged, its request named without the
/// title when that is unchanged; a filter
/// text in `refusedFilters` fails with its failure; an unknown id is a
/// `NotFound` code 11001, except for a delete, which counts it as deleted.
final class FakeSavedFiltersPort implements SavedFiltersPort {
  new(this._client);

  final FakeWriteClient _client;

  int nextFilterId = 300;

  @override
  Future<SavedFilter> read(int id) async {
    await _client._request('read filter $id');
    return _stored(id);
  }

  @override
  Future<SavedFilter> create(SavedFilterDraft draft) async {
    await _client._request('create filter ${draft.title}');
    _checkFilter(draft.filter);
    final id = nextFilterId++;
    final now = _client._clock().toUtc();
    return _client.serverSavedFilters[id] = SavedFilter(
      id: id,
      title: draft.title,
      description: draft.description,
      filter: draft.filter,
      isFavorite: draft.isFavorite,
      created: now,
      updated: now,
    );
  }

  @override
  Future<SavedFilter> update(int id, SavedFilterDraft draft) async {
    await _client._request(
      draft.unchanged.contains(SavedFilterDraftField.title)
          ? 'update filter $id'
          : 'update filter $id ${draft.title}',
    );
    final stored = _stored(id);
    T pick<T>(SavedFilterDraftField field, T sent, T kept) =>
        draft.unchanged.contains(field) ? kept : sent;
    final filter = ViewFilter(
      filter: pick(
        SavedFilterDraftField.filterText,
        draft.filter.filter,
        stored.filter.filter,
      ),
      search: pick(
        SavedFilterDraftField.search,
        draft.filter.search,
        stored.filter.search,
      ),
      sortBy: pick(
        SavedFilterDraftField.sort,
        draft.filter.sortBy,
        stored.filter.sortBy,
      ),
      orderBy: pick(
        SavedFilterDraftField.sort,
        draft.filter.orderBy,
        stored.filter.orderBy,
      ),
      includeNulls: pick(
        SavedFilterDraftField.includeNulls,
        draft.filter.includeNulls,
        stored.filter.includeNulls,
      ),
    );
    _checkFilter(filter);
    return _client.serverSavedFilters[id] = SavedFilter(
      id: id,
      title: pick(SavedFilterDraftField.title, draft.title, stored.title),
      description: pick(
        SavedFilterDraftField.description,
        draft.description,
        stored.description,
      ),
      filter: filter,
      isFavorite: pick(
        SavedFilterDraftField.isFavorite,
        draft.isFavorite,
        stored.isFavorite,
      ),
      timezone: stored.timezone,
      created: stored.created,
      updated: _client._clock().toUtc(),
    );
  }

  @override
  Future<SavedFilter> setFavorite(int id, {required bool favorite}) async {
    await _client._request('favorite filter $id $favorite');
    final stored = _stored(id);
    return _client.serverSavedFilters[id] = SavedFilter(
      id: id,
      title: stored.title,
      description: stored.description,
      filter: stored.filter,
      isFavorite: favorite,
      timezone: stored.timezone,
      created: stored.created,
      updated: stored.updated,
    );
  }

  @override
  Future<void> delete(int id) async {
    await _client._request('delete filter $id');
    _client.serverSavedFilters.remove(id);
  }

  SavedFilter _stored(int id) =>
      _client.serverSavedFilters[id] ?? (throw const NotFound(code: 11001));

  void _checkFilter(ViewFilter filter) {
    if (_client.refusedFilters[filter.filter] case final failure?) {
      throw failure;
    }
  }
}
