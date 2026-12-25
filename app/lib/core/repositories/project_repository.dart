import 'package:vikunja_domain/vikunja_domain.dart';
import 'package:vikunja_mobile/core/repositories/task_lists.dart';

/// Projects as this device knows them. The stream carries the local state;
/// the first subscription fills it, and a failed first load is the stream's
/// error. [refresh] throws the `VikunjaFailure` and leaves the stale data in
/// the stream.
abstract interface class ProjectRepository {
  Stream<List<Project>> watchAll();

  /// A refresh the user started: a sync of its own, after any under way.
  Future<void> refresh();

  /// From the local state, without a network call.
  Future<Project?> find(int id);

  /// The saved filters the last project sync saw, by title.
  Stream<List<SavedFilterRef>> watchSavedFilters();

  /// Moves the project to [position] under [parentProjectId] (0: the top
  /// level) on the server, online and without the outbox; once answered,
  /// the stored project follows at once and a sync runs quietly. Throws the
  /// `VikunjaFailure` (offline a `NetworkFailure`) and changes nothing
  /// then. A [position] below 0.1 is an `ArgumentError` before any request:
  /// the server would renumber every sibling, at the top level those of
  /// every user.
  ///
  /// Where the server can be asked (Vikunja 2.9 on v2), a move to another
  /// parent without [accessLoss] throws `AccessLossNeedsConfirmation` when
  /// the people who lose access through it own webhooks or created share
  /// links in what moves, and changes nothing; it is sent again with the
  /// user's choice. A move to another parent the server took marks the
  /// project and those below it to be pulled whole by the next run, from
  /// 2.9: the server removed the assignments of whoever lost access without
  /// bumping the tasks' `updated`.
  Future<void> moveProject(
    int projectId, {
    required double position,
    required int parentProjectId,
    AccessLossCleanup? accessLoss,
  });

  /// The writes below are online and never queued, like [moveProject]: the
  /// server's answer goes into the database at once, then a sync runs
  /// quietly; a failure (offline a `NetworkFailure`) changes nothing here.
  ///
  /// Returns the new project's id once it is stored with its views. A blank
  /// title (after trimming) is an `ArgumentError` before any request.
  Future<int> createProject(NewProject project);

  /// Sends only the set fields, nothing for none; a title is trimmed (blank
  /// is an `ArgumentError`), an identifier too (more than 10 characters is
  /// an `ArgumentError`). The stored tasks of the project take a new
  /// identifier at once, the server's are renamed without a trace a sync
  /// could see. Archiving cascades to every stored descendant, unarchiving
  /// too. Refused before any request, as the server would: archiving the
  /// user's default project (`DomainError` code 3013), unarchiving under an
  /// archived parent (code 3016). A [ProjectChanges.position] is ignored:
  /// a project stored below 0.1 is sent a position of 0.1 or more between
  /// its neighbours with the changes, else the server would renumber its
  /// siblings, and the answered position is stored. A new
  /// [ProjectChanges.parentProjectId] is asked about with [accessLoss] and
  /// marked as for [moveProject]. Archiving sends queued moves first, as
  /// [deleteProject] does.
  Future<void> updateProject(
    int projectId,
    ProjectChanges changes, {
    AccessLossCleanup? accessLoss,
  });

  /// Saves [html], an edit that started from the description [base], as
  /// the project's description, online like [updateProject]. Written only
  /// while the server still has [base] (or [html] already, or an empty one
  /// like [base]); a description changed on the web meanwhile is stored
  /// here instead and returned, and nothing is written. Null once saved.
  Future<String?> updateDescription(
    int projectId,
    String html, {
    required String base,
  });

  /// The server deletes the project's whole subtree with its tasks, or
  /// moves it to its trash (Vikunja 2.8.0 and later). The requested project
  /// and descendants confirmed gone are removed here with their views,
  /// boards, list snapshots and list preferences. Local creates in those
  /// projects are cancelled, unless the request may already have created
  /// the task in another project; other unsent task work is dropped only when
  /// the task is confirmed gone too. A task moved elsewhere keeps its
  /// queued work, as does one whose membership could not be verified.
  /// A [restoreProject] does not bring dropped work back: the tasks come
  /// back as the server has them, including tasks whose delete was queued.
  /// Queued moves of tasks are sent first; throws [MovedTasksNotSynced],
  /// with nothing deleted, while the server may still have a task in the
  /// subtree that was moved out of it here, or the failure that kept it from
  /// being asked: no connection or an ended session.
  Future<void> deleteProject(int projectId);

  /// Restores the project from the server's trash (Vikunja 2.8.0 and
  /// later), online like [deleteProject], with every trashed project below
  /// it and their tasks; tasks trashed on their own stay in the trash. Once
  /// answered, the project is stored from the answer and a quiet sync run
  /// starts, which brings its tasks and the projects below it; returns
  /// without waiting for that run, and when it fails the next one brings
  /// them. What [deleteProject] dropped here stays dropped: list preferences,
  /// and the subtree's queued creates, edits, uploads and task deletes and
  /// its sync problems, so a task whose delete was still queued comes back
  /// alive. The default project the server unset on the delete stays unset.
  ///
  /// Throws `Forbidden` for anyone but an admin, `DomainError` code 3019
  /// while a parent is in the trash and 3016 when the parent is archived,
  /// `NotFound` code 3001 when it is gone for good, `NotFound` without a
  /// code on a server without the trash, a `NetworkFailure` offline.
  Future<Project> restoreProject(int projectId);

  /// Returns the copy's id once a sync has stored it with its tasks; when
  /// that sync fails, the copy is stored without them and the next one
  /// brings them. A pseudo project is an `ArgumentError`.
  Future<int> duplicateProject(
    int projectId, {
    required int parentProjectId,
    required bool copyShares,
  });

  void dispose();
}

/// The server may still have tasks in the project that were moved elsewhere
/// here, and would delete or archive them with it: their moves wait or were
/// refused.
final class MovedTasksNotSynced implements Exception {
  const new();

  @override
  String toString() => 'MovedTasksNotSynced';
}
