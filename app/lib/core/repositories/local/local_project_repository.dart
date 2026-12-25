import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';
import 'package:vikunja_api/vikunja_api.dart';
import 'package:vikunja_domain/vikunja_domain.dart';
import 'package:vikunja_logic/vikunja_logic.dart';
import 'package:vikunja_mobile/core/auth/failed_without_token.dart';
import 'package:vikunja_mobile/core/db/app_database.dart';
import 'package:vikunja_mobile/core/db/daos/tasks_dao.dart';
import 'package:vikunja_mobile/core/outbox/failure_retry.dart';
import 'package:vikunja_mobile/core/repositories/local/local_list_preferences.dart';
import 'package:vikunja_mobile/core/repositories/project_repository.dart';
import 'package:vikunja_mobile/core/repositories/repository_helpers.dart';
import 'package:vikunja_mobile/core/repositories/task_lists.dart';
import 'package:vikunja_mobile/core/settings/user_settings_json.dart';
import 'package:vikunja_mobile/core/sync/incremental_run.dart';
import 'package:vikunja_mobile/core/sync/moved_projects.dart';
import 'package:vikunja_mobile/core/sync/saved_filters.dart';
import 'package:vikunja_mobile/core/sync/sync_checkpoint.dart';
import 'package:vikunja_mobile/core/sync/sync_engine.dart';

final _log = Logger('AccountData');

/// Below it the server renumbers siblings: before 2.8.0 every one, at the top
/// level every user's.
const _lowestPosition = 0.1;

const _maxIdentifierLength = 10;
const _defaultProjectNotArchivable = 3013;
const _parentArchived = 3016;

/// Projects from the account's database; a refresh is a full sync run. A
/// write goes straight to the server and into the stored projects once
/// answered; the sync that follows quietly brings what else the server
/// changed. Without `trash` a restore is refused as on a server without
/// the trash. `serverVersion`, null when the app cannot read it, decides
/// whether a project moved to another parent is marked to be pulled whole
/// ([moveRemovesLostAccess]). `sendQueue` sends the account's queued task
/// changes at once (`OutboxSender.sendQueueNow`).
final class LocalProjectRepository implements ProjectRepository {
  new(
    this._db,
    this._sync,
    this._write, {
    required this._readProject,
    required this._readTask,
    required this._sendQueue,
    this._trash,
    ServerVersion? serverVersion,
  }) : _marksMovedProjects = moveRemovesLostAccess(serverVersion);

  final AppDatabase _db;
  final SyncEngine _sync;
  final VikunjaWriteClient _write;
  final Future<Project> Function(int) _readProject;
  final Future<Task> Function(int) _readTask;
  final Future<VikunjaFailure?> Function() _sendQueue;
  final TrashPort? _trash;
  final bool _marksMovedProjects;

  @override
  Stream<List<Project>> watchAll() => _db.projectsDao.watchAll();

  @override
  Future<void> refresh() => _sync.refreshInNewRun();

  @override
  Future<Project?> find(int id) => _db.projectsDao.loadProject(id);

  @override
  Stream<List<SavedFilterRef>> watchSavedFilters() => _db.syncStateDao
      .watchValue(SyncStateKeys.savedFilters)
      .map((stored) => sortedByTitle(decodeSavedFilters(stored)))
      .distinct(listEquals);

  @override
  Future<void> moveProject(
    int projectId, {
    required double position,
    required int parentProjectId,
    AccessLossCleanup? accessLoss,
  }) async {
    if (!(position >= _lowestPosition) || position.isInfinite) {
      throw ArgumentError.value(position, 'position');
    }
    final before = await _db.projectsDao.loadProject(projectId);
    final moved = await _write.projects.move(
      projectId,
      position: position,
      parentProjectId: parentProjectId,
      accessLoss: accessLoss,
    );
    await _db.transaction(() async {
      await _db.projectsDao.moveProject(
        projectId,
        position: moved.position,
        parentProjectId: moved.parentProjectId,
      );
      // The server asks only about a move to another parent, so one sent
      // with a choice is one even where the stored parent was stale.
      if (accessLoss != null ||
          before?.parentProjectId != moved.parentProjectId) {
        await _markMoved(projectId);
      }
    });
    _log.fine('Moved project $projectId');
    unawaited(
      refreshQuietly(
        _sync.refreshAfterWrite,
        _log,
        'moving project $projectId',
      ),
    );
  }

  @override
  Future<int> createProject(NewProject project) async {
    final created = await _write.projects.create(
      NewProject(
        title: checkedTitle(project.title),
        parentProjectId: project.parentProjectId,
        hexColor: project.hexColor,
      ),
    );
    await _db.projectsDao.upsertAll([created]);
    _settle('Created project ${created.id}');
    return created.id;
  }

  @override
  Future<void> updateProject(
    int projectId,
    ProjectChanges changes, {
    AccessLossCleanup? accessLoss,
  }) => _update(projectId, changes, accessLoss: accessLoss);

  @override
  Future<String?> updateDescription(
    int projectId,
    String html, {
    required String base,
  }) async {
    String? changed;
    try {
      await _update(
        projectId,
        ProjectChanges(description: html),
        rebaseDescription: (current) {
          if (current == base ||
              current == html ||
              (isRichTextEmpty(current) && isRichTextEmpty(base))) {
            return html;
          }
          changed = current;
          throw const DescriptionConflict();
        },
      );
    } on DescriptionConflict {
      final current = changed;
      if (current == null) rethrow;
      _log.info('The description of project $projectId changed on the server');
      await _db.projectsDao.updateProject(projectId, description: current);
      return current;
    }
    return null;
  }

  Future<void> _update(
    int projectId,
    ProjectChanges changes, {
    String Function(String current)? rebaseDescription,
    AccessLossCleanup? accessLoss,
  }) async {
    final identifier = changes.identifier?.trim();
    if (identifier != null && identifier.runes.length > _maxIdentifierLength) {
      throw ArgumentError.value(changes.identifier, 'identifier');
    }
    final requested = ProjectChanges(
      title: switch (changes.title) {
        final title? => checkedTitle(title),
        null => null,
      },
      description: changes.description,
      identifier: identifier,
      hexColor: changes.hexColor,
      parentProjectId: changes.parentProjectId,
      isFavorite: changes.isFavorite,
      isArchived: changes.isArchived,
    );
    if (requested.isEmpty) return;
    final stored = await _db.projectsDao.loadProject(projectId);
    if (requested.isArchived case final archived?) {
      await _checkArchiving(stored, projectId, archived: archived);
      if (archived) await _sendMovesOutOf(projectId);
    }
    final sent = stored != null && stored.position < _lowestPosition
        ? _withPosition(
            requested,
            await _liftedPosition(
              stored,
              parentId: requested.parentProjectId ?? stored.parentProjectId,
            ),
          )
        : requested;
    final answered = await _write.projects.update(
      projectId,
      sent,
      rebaseDescription: rebaseDescription,
      accessLoss: accessLoss,
    );
    await _db.transaction(() async {
      await _db.projectsDao.updateProject(
        projectId,
        title: sent.title == null ? null : answered.title,
        description: sent.description == null ? null : answered.description,
        identifier: sent.identifier == null ? null : answered.identifier,
        hexColor: sent.hexColor == null ? null : answered.hexColor,
        parentProjectId: sent.parentProjectId == null
            ? null
            : answered.parentProjectId,
        isFavorite: sent.isFavorite == null ? null : answered.isFavorite,
        position: answered.position,
      );
      if (sent.parentProjectId != null &&
          (accessLoss != null ||
              answered.parentProjectId != stored?.parentProjectId)) {
        await _markMoved(projectId);
      }
      if (sent.isArchived == null) return;
      final cascaded = await _db.projectsDao.setArchived(
        projectId,
        archived: answered.isArchived,
      );
      if (!answered.isArchived && (stored?.isArchived ?? false)) {
        await pullWholeOnNextRun(_db, cascaded);
      }
    });
    _settle('Updated project $projectId: $sent');
  }

  /// A position of 0.1 or more for [project] between its neighbours under
  /// [parentId], in the server's order. Any update that leaves a project
  /// below 0.1 renumbers its siblings, at the top level those of every user;
  /// a project gets there through a create or a duplicate, which keep any
  /// position.
  Future<double> _liftedPosition(
    Project project, {
    required int parentId,
  }) async {
    final siblings = [
      for (final other in await _db.projectsDao.loadAll())
        if (other.id == project.id || other.parentProjectId == parentId) other,
    ];
    final at = siblings.indexWhere((other) => other.id == project.id);
    return math.max(
      calculateItemPosition(
        at > 0 ? siblings[at - 1].position : null,
        at + 1 < siblings.length ? siblings[at + 1].position : null,
      ),
      _lowestPosition,
    );
  }

  static ProjectChanges _withPosition(
    ProjectChanges changes,
    double position,
  ) => ProjectChanges(
    title: changes.title,
    description: changes.description,
    identifier: changes.identifier,
    hexColor: changes.hexColor,
    parentProjectId: changes.parentProjectId,
    isFavorite: changes.isFavorite,
    isArchived: changes.isArchived,
    position: position,
  );

  /// The server's refusals, known here before a request.
  Future<void> _checkArchiving(
    Project? stored,
    int projectId, {
    required bool archived,
  }) async {
    if (archived) {
      final settings = decodeUserSettings(
        (await _db.syncStateDao.readAll())[SyncStateKeys.userSettings],
      );
      if (settings.defaultProjectId == projectId) {
        throw const DomainError(412, code: _defaultProjectNotArchivable);
      }
      return;
    }
    final parentId = stored?.parentProjectId ?? 0;
    if (parentId == 0) return;
    final parent = await _db.projectsDao.loadProject(parentId);
    if (parent?.isArchived ?? false) {
      throw const DomainError(412, code: _parentArchived);
    }
  }

  /// The server deletes or archives a project with the tasks it still has in
  /// it, also those whose move elsewhere has not reached it.
  Future<void> _sendMovesOutOf(int projectId) async {
    final subtree = await _db.projectsDao.subtreeOf(projectId);
    final queued = await _db.outboxDao.queuedMovesOutside(subtree);
    if (queued.isEmpty) return;
    final blockedBy = await _sendQueue();
    final left = await _db.outboxDao.queuedMovesOutside(subtree);
    for (final move in left) {
      if (move.underWay || await _serverMayHaveIn(subtree, move.taskId)) {
        _refuseWithMoved(move.taskId, projectId, blockedBy);
      }
    }
    // A move held back meanwhile, as in a repeating task's notice, leaves
    // the task here.
    final settled = {for (final move in queued) move.taskId}
        .difference({for (final move in left) move.taskId});
    for (final taskId in settled) {
      final id = await _db.tasksDao.resolveId(taskId);
      if (subtree.contains((await _db.tasksDao.findRow(id))?.projectId)) {
        _refuseWithMoved(id, projectId, blockedBy);
      }
    }
  }

  Never _refuseWithMoved(int taskId, int projectId, VikunjaFailure? blockedBy) {
    _log.info(
      'Project $projectId stays as it is: the server may still have task '
      '$taskId in it (${blockedBy.runtimeType})',
    );
    throw const MovedTasksNotSynced();
  }

  /// Rethrows a missing connection or an ended session, which stop the
  /// change of the project as well.
  Future<bool> _serverMayHaveIn(Set<int> projectIds, int taskId) async {
    try {
      return projectIds.contains((await _readTask(taskId)).projectId);
    } on Forbidden {
      // Who may delete or archive a project may read every task in it.
      return false;
    } on NotFound catch (failure) {
      return !failure.taskGone && !failure.projectGone;
    } on VikunjaFailure catch (failure) {
      if (failedAsSessionEnd(failure) ||
          (failure is NetworkFailure && !mayHaveReachedServer(failure))) {
        rethrow;
      }
      return true;
    }
  }

  @override
  Future<void> deleteProject(int projectId) async {
    await _sendMovesOutOf(projectId);
    final descendants = (await _db.projectsDao.subtreeOf(projectId))
      ..remove(projectId);
    await _write.projects.delete(projectId);

    final gone = {projectId};
    final survivors = <Project>[];
    var canCheckTasks = true;
    // DELETE does not return the server's subtree. A cached child may
    // have moved; only a coded missing/trashed response proves it is gone.
    for (final id in descendants) {
      try {
        final project = await _readProject(id);
        if (project.id == id) survivors.add(project);
      } on NotFound catch (error) {
        if (error.projectGone) gone.add(id);
      } on Object catch (error) {
        _log.fine('Could not check project $id: ${error.runtimeType}');
        if (_cannotContinueChecking(error)) {
          canCheckTasks = false;
          break;
        }
      }
    }
    final checkedTasks = canCheckTasks
        ? await _checkQueuedTaskMemberships(gone)
        : const <TaskMembership, Task?>{};
    await _db.transaction(() async {
      for (final project in survivors) {
        final stored = await _db.projectsDao.loadProject(project.id);
        await _db.projectsDao.moveProject(
          project.id,
          parentProjectId: project.parentProjectId,
          position: project.position,
        );
        // Stored under its server parent, the next run would not see it
        // moved.
        if (stored != null &&
            stored.parentProjectId != project.parentProjectId) {
          await _markMoved(project.id);
        }
      }
      final viewIds = await _db.projectsDao.purgeDeletedProjects(
        gone,
        checkedTasks: checkedTasks,
      );
      await LocalListPreferences(_db)
          .forget(projectIds: gone, viewIds: viewIds);
    });
    _settle('Deleted project $projectId');
  }

  Future<Map<TaskMembership, Task?>> _checkQueuedTaskMemberships(
    Set<int> gone,
  ) async {
    final checked = <TaskMembership, Task?>{};
    for (final cached in await _db.tasksDao.queuedMembershipsInProjects(gone)) {
      try {
        final task = await _readTask(cached.id);
        if (task.id == cached.id && task.projectId > 0) checked[cached] = task;
      } on NotFound catch (error) {
        // A task can also have moved to an unrelated, now trashed project.
        final trashedProjectId = error.trash?.id;
        if (error.taskGone ||
            (error.projectGone &&
                (trashedProjectId == null ||
                    gone.contains(trashedProjectId) ||
                    gone.contains(error.trash?.trashedRootId)))) {
          checked[cached] = null;
        }
      } on Object catch (error) {
        _log.fine('Could not check task ${cached.id}: ${error.runtimeType}');
        if (_cannotContinueChecking(error)) break;
      }
    }
    return checked;
  }

  static bool _cannotContinueChecking(Object error) =>
      error is NetworkFailure ||
      error is RateLimited ||
      error is TokenRejected ||
      error is SessionEnded;

  /// Unlike a duplicate, whose caller opens the copy, nothing waits for
  /// the run: the project shows from the answer at once, marked so that a
  /// run started after the restore pulls it whole, and finds the projects
  /// below it new.
  @override
  Future<Project> restoreProject(int projectId) async {
    final trash = _trash ?? (throw const NotFound());
    final project = await trash.restoreProject(projectId);
    await _db.transaction(() async {
      if (await _db.projectsDao.loadProject(project.id) == null) {
        await _db.projectsDao.upsertAll([project]);
      }
      await pullWholeOnNextRun(_db, {project.id});
    });
    _settle('Restored project $projectId');
    return project;
  }

  /// The copy comes with a run that starts after the duplicate: it finds
  /// the copy new and pulls it whole. When that run fails before storing
  /// it, the answer is stored and the next run pulls the tasks.
  @override
  Future<int> duplicateProject(
    int projectId, {
    required int parentProjectId,
    required bool copyShares,
  }) async {
    final copy = await _write.projects.duplicate(
      projectId,
      parentProjectId: parentProjectId,
      copyShares: copyShares,
    );
    _log.fine('Duplicated project $projectId as ${copy.id}');
    await refreshQuietly(
      _sync.refreshAfterWrite,
      _log,
      'duplicating project $projectId',
    );
    if (await _db.projectsDao.loadProject(copy.id) == null) {
      await _db.transaction(() async {
        await _db.projectsDao.upsertAll([copy]);
        await pullWholeOnNextRun(_db, {copy.id});
      });
    }
    return copy.id;
  }

  /// A move to another parent may have cost people access, whose
  /// assignments the server then removed without bumping a task's
  /// `updated`: the next run pulls the project and those below it whole.
  Future<void> _markMoved(int projectId) async {
    if (!_marksMovedProjects) return;
    await pullWholeOnNextRun(_db, await _db.projectsDao.subtreeOf(projectId));
  }

  void _settle(String done) {
    _log.fine(done);
    unawaited(
      refreshQuietly(_sync.refreshAfterWrite, _log, 'a project change'),
    );
  }

  @override
  void dispose() {}
}
