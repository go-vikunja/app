import 'dart:async';

import 'package:logging/logging.dart';
import 'package:vikunja_api/vikunja_api.dart';
import 'package:vikunja_domain/vikunja_domain.dart';
import 'package:vikunja_mobile/core/db/app_database.dart';
import 'package:vikunja_mobile/core/db/sent_view_moves.dart';
import 'package:vikunja_mobile/core/filters/filter_zone.dart';
import 'package:vikunja_mobile/core/filters/local_filters.dart';
import 'package:vikunja_mobile/core/repositories/list_preferences.dart';
import 'package:vikunja_mobile/core/repositories/task_lists.dart';
import 'package:vikunja_mobile/core/settings/user_settings_json.dart';
import 'package:vikunja_mobile/core/sync/saved_filters.dart';
import 'package:vikunja_mobile/core/sync/stable_pages.dart';
import 'package:vikunja_mobile/core/sync/sync_checkpoint.dart';

final _log = Logger('SyncEngine');

typedef PageRequest = Future<Page<Task>> Function(
  Future<Page<Task>> Function() send,
);

Future<Page<Task>> _direct(Future<Page<Task>> Function() send) => send();

/// The saved filters the account's home-screen widgets show, by pseudo
/// project id.
typedef WidgetFiltersSource = Future<Set<int>> Function();

/// The open tasks of the saved filters that show while their own page is
/// closed, the Overview's and those of [widgetFilters], each into its
/// snapshot (`GET /projects/{pseudo}/tasks`, the web's Home request); only
/// those the last project list named and the device cannot evaluate (its
/// definition is unknown here, or the engine refuses it). A snapshot is
/// rewritten only when its tasks or their order changed, so an unchanged
/// filter leaves the lists on screen alone; the snapshots of other filters
/// go. Relative dates in a filter are rounded in the zone of the device's
/// filters ([_filterZone]). Every request goes through [request]. A failed
/// download is logged, not thrown: the filter keeps the previous one, and
/// the others are not tried without a connection or once the server asks to
/// wait.
Future<void> downloadShownFilters({
  required AppDatabase db,
  required VikunjaReadClient client,
  required int perPage,
  required String runId,
  required DateTime Function() now,
  WidgetFiltersSource? widgetFilters,
  PageRequest request = _direct,
}) async {
  Set<int>? onWidgets;
  try {
    onWidgets = await widgetFilters?.call() ?? const {};
  } on Object catch (error) {
    _log.warning(
      'Sync run $runId: the placed widgets were not read: '
      '${error.runtimeType}',
    );
  }
  final state = await db.syncStateDao.readAll();
  // The Overview's first: a failure can end the downloads.
  final shown = {?overviewFilterIn(state)?.projectId, ...?onWidgets};
  final filterIds = [
    for (final id in shown)
      if (savedFilterIn(state, id) case final filter?
          when !evaluatesLocally(filter.definition))
        id,
  ];
  // Unread widgets may still show any of them.
  if (onWidgets != null) {
    await db.listSnapshotsDao.removeAll(
      shownFilterSnapshotPrefix,
      keep: {for (final id in filterIds) shownFilterSnapshotKey(id)},
    );
  }
  if (filterIds.isEmpty) return;
  final zone = await _filterZone(db);
  for (final filterId in filterIds) {
    final Map<int, Task> tasks;
    try {
      tasks = await collectPages<Task>(
        fetch: (page) => request(
          () => client.tasks.listInProject(
            filterId,
            TaskQuery(
              filter: 'done = false',
              sort: TaskQuery.dueDateSort,
              page: page,
              perPage: perPage,
              filterTimezone: zone,
            ),
          ),
        ),
        idOf: (task) => task.id,
      );
    } on VikunjaFailure catch (failure) {
      _log.warning(
        'Sync run $runId: the saved filter $filterId was not downloaded: '
        '${failure.runtimeType}',
      );
      if (failure is NetworkFailure || failure is RateLimited) return;
      continue;
    }
    final key = shownFilterSnapshotKey(filterId);
    final positions = {
      for (final (index, id) in tasks.keys.indexed) id: index.toDouble(),
    };
    final stored = await db.listSnapshotsDao.load(key);
    if (stored.loadedAt == null || !_sameOrder(stored.positions, positions)) {
      await db.listSnapshotsDao.replace(
        key,
        positions,
        loadedAt: now().toUtc(),
      );
    }
    _log.info('Sync run $runId: saved filter $filterId, ${tasks.length} tasks');
  }
}

/// Whether the saved filter waits for its first [downloadShownFilters].
Future<bool> awaitsDownload(AppDatabase db, int pseudoProjectId) async {
  final filter = savedFilterIn(
    await db.syncStateDao.readAll(),
    pseudoProjectId,
  );
  if (filter == null || evaluatesLocally(filter.definition)) return false;
  final key = shownFilterSnapshotKey(pseudoProjectId);
  return (await db.listSnapshotsDao.load(key)).loadedAt == null;
}

/// A saved filter's tasks into its page's snapshot: the Overview's request
/// without its `done = false`, so the done tasks come too unless the filter
/// leaves them out itself, as in the web's list of it; relative dates in
/// the filter rounded in the zone of the device's filters ([_filterZone]).
/// The open ones come first, all of them; the done ones, most recently done
/// first, only until more than [SavedFilterTasks.doneLimit] are in, as the
/// list shows no more. Always rewritten, so its `loadedAt` says when the
/// list was last checked. Throws the download's `VikunjaFailure`; the
/// previous snapshot stays then.
Future<void> downloadSavedFilter({
  required AppDatabase db,
  required VikunjaReadClient client,
  required int perPage,
  required int pseudoProjectId,
  required DateTime Function() now,
}) async {
  final zone = await _filterZone(db);
  final tasks = await collectPages<Task>(
    fetch: (page) => client.tasks.listInProject(
      pseudoProjectId,
      TaskQuery(
        sort: _openThenRecentlyDone,
        page: page,
        perPage: perPage,
        filterTimezone: zone,
      ),
    ),
    idOf: (task) => task.id,
    enough: (collected) =>
        collected.values.where((task) => task.done).length >
        SavedFilterTasks.doneLimit,
  );
  await db.listSnapshotsDao.replace(savedFilterSnapshotKey(pseudoProjectId), {
    for (final (index, id) in tasks.keys.indexed) id: index.toDouble(),
  }, loadedAt: now().toUtc());
  _log.fine('Saved filter $pseudoProjectId: ${tasks.length} tasks');
}

// The lists order the open ones by due date themselves.
const _openThenRecentlyDone = [
  TaskSort(TaskSortField.done),
  TaskSort(TaskSortField.doneAt, descending: true),
  TaskSort(TaskSortField.id, descending: true),
];

/// A view's tasks with their positions in it, all pages, sorted by
/// position like the web's List view, into the view's snapshot. Relative
/// dates in the view's filter are rounded in the zone of the device's
/// filters ([_filterZone]). Throws the download's `VikunjaFailure`; the
/// previous snapshot stays then.
Future<void> downloadViewSnapshot({
  required AppDatabase db,
  required VikunjaReadClient client,
  required int perPage,
  required int projectId,
  required int viewId,
  required DateTime Function() now,
}) => _inTurn(db, viewId, () async {
  final mark = SentViewMoves.of(db).mark;
  final zone = await _filterZone(db);
  final tasks = await collectPages<Task>(
    fetch: (page) => client.tasks.listInView(
      projectId,
      viewId,
      TaskQuery(
        sort: const [TaskSort(TaskSortField.position)],
        page: page,
        perPage: perPage,
        filterTimezone: zone,
      ),
    ),
    idOf: (task) => task.id,
  );
  final key = listKeyFor(projectId: projectId, viewId: viewId);
  final positions = {for (final task in tasks.values) task.id: task.position};
  final written = await db.transaction(() async {
    if (!await _stillOfKind(db, viewId, board: false)) return false;
    final moves = SentViewMoves.of(db);
    final moved = moves.since(viewId, mark);
    final changedProject = moves.projectChangesSince(mark);
    if (moved.isNotEmpty || changedProject.isNotEmpty) {
      final stored = (await db.listSnapshotsDao.load(key)).positions;
      final view = await db.projectsDao.loadView(viewId);
      if (!refusesViewFilter(view?.filter)) {
        changedProject.forEach(positions.remove);
      }
      for (final taskId in moved) {
        if (stored[taskId] case final position?) positions[taskId] = position;
      }
    }
    await db.listSnapshotsDao.replace(key, positions, loadedAt: now().toUtc());
    return true;
  });
  if (!written) return;
  _log.fine('View $viewId of project $projectId: ${tasks.length} tasks');
});

/// The server's cap on a board's page size, per bucket.
const _boardPageLimit = 50;

/// A kanban view's board into its buckets and snapshot, in one write: one
/// board request (the first page of every bucket), then for every bucket
/// of which more pages were loaded before, those pages again, so the
/// cards the user scrolled to stay. A card the server lists in two buckets
/// (a filter-mode board) stays in the first. Relative dates in the view's
/// filter are rounded in the zone of the device's filters ([_filterZone]).
/// Throws the download's `VikunjaFailure`; the previous board stays then.
Future<void> downloadBoard({
  required AppDatabase db,
  required VikunjaReadClient client,
  required int perPage,
  required int projectId,
  required int viewId,
  required DateTime Function() now,
}) => _inTurn(db, viewId, () async {
  // A change the server makes while the board is read counts as newer.
  final startedAt = now().toUtc();
  final mark = SentViewMoves.of(db).mark;
  final zone = await _filterZone(db);
  final size = _boardPageSize(perPage);
  final loadedBefore = await db.kanbanDao.loadedPages(viewId);
  final columns = await client.buckets.board(
    projectId,
    viewId,
    perPage: size,
    filterTimezone: zone,
  );
  final slots = <int, BoardSlot>{};
  final loadedPages = <int, int>{};
  for (final column in columns) {
    final bucket = column.bucket;
    void take(Iterable<Task> cards) {
      for (final task in cards) {
        slots.putIfAbsent(
          task.id,
          () => (bucketId: bucket.id, position: task.position),
        );
      }
    }

    take(column.tasks);
    var pages = 1;
    final wanted = loadedBefore[bucket.id] ?? 1;
    while (pages < wanted && bucket.count > pages * size) {
      final page = await client.buckets.bucketTasks(
        projectId,
        viewId,
        bucket.id,
        page: pages + 1,
        perPage: size,
        filterTimezone: zone,
      );
      pages++;
      take(page.items);
      if (page.items.isEmpty) break;
    }
    loadedPages[bucket.id] = pages;
  }
  final written = await db.transaction(() async {
    if (!await _stillOfKind(db, viewId, board: true)) return false;
    final moves = SentViewMoves.of(db);
    final moved = moves.since(viewId, mark);
    final changedProject = moves.projectChangesSince(mark);
    final stored = moved.isEmpty && changedProject.isEmpty
        ? const <int, BoardSlot>{}
        : (await db.kanbanDao.load(viewId)).slots;
    // A card the download did not list may be on a page not read, and counted.
    for (final taskId in moved) {
      if (stored[taskId] case final slot?
          when columns.any((column) => column.bucket.id == slot.bucketId)) {
        slots.putIfAbsent(taskId, () => slot);
      }
    }
    await db.kanbanDao.replaceBoard(
      viewId,
      buckets: [for (final column in columns) column.bucket],
      slots: slots,
      loadedPages: loadedPages,
      loadedAt: startedAt,
    );
    for (final taskId in changedProject) {
      if ((await db.tasksDao.find(taskId))?.projectId != projectId) {
        await db.kanbanDao.forgetCardsOf(taskId, onView: viewId);
      }
    }
    for (final taskId in moved) {
      if (stored[taskId] case (:final bucketId, :final position)) {
        await db.kanbanDao.applySentPlacements(taskId, {
          viewId: BucketPlacement(bucketId: bucketId, position: position),
        });
      }
    }
    return true;
  });
  if (!written) return;
  _log.fine(
    'Board $viewId of project $projectId: ${columns.length} buckets, '
    '${slots.length} cards',
  );
});

/// Whether the stored view is still a board, or still not one, as the
/// download read it: one whose kind changed meanwhile had its downloads
/// dropped (`KanbanDao.forgetKindChanges`), which a download of the old
/// kind must not bring back. A view not stored counts as unchanged.
Future<bool> _stillOfKind(
  AppDatabase db,
  int viewId, {
  required bool board,
}) async {
  final view = await db.projectsDao.loadView(viewId);
  return view == null || (view.kind == ProjectViewKind.kanban) == board;
}

/// The end of the last download asked for of each view, by database;
/// it completes also when the download fails.
final _lastViewDownload = Expando<Map<int, Future<void>>>();

/// Runs [download] of the view [viewId] once the one asked for before it
/// is through: a download that read the server before a move was sent
/// would otherwise write after the one that follows the move, and put the
/// card or row back.
Future<void> _inTurn(
  AppDatabase db,
  int viewId,
  Future<void> Function() download,
) async {
  final last = _lastViewDownload[db] ??= {};
  final before = last[viewId];
  final turn = Completer<void>();
  last[viewId] = turn.future;
  try {
    await before;
    await download();
  } finally {
    turn.complete();
    last.removeWhere((id, end) => id == viewId && identical(end, turn.future));
  }
}

/// The next page of one bucket's cards onto the board. Nothing happens
/// while the board has not been downloaded or no longer has the bucket.
/// Throws the download's `VikunjaFailure`.
Future<void> downloadNextBucketPage({
  required AppDatabase db,
  required VikunjaReadClient client,
  required int perPage,
  required int projectId,
  required int viewId,
  required int bucketId,
}) async {
  final loaded = (await db.kanbanDao.loadedPages(viewId))[bucketId];
  if (loaded == null) return;
  final size = _boardPageSize(perPage);
  final page = await client.buckets.bucketTasks(
    projectId,
    viewId,
    bucketId,
    page: loaded + 1,
    perPage: size,
    filterTimezone: await _filterZone(db),
  );
  await db.kanbanDao.appendToBucket(
    viewId,
    bucketId,
    positions: {for (final task in page.items) task.id: task.position},
    loadedPages: loaded + 1,
    count: page.total,
    last: page.items.length < size,
  );
  _log.fine(
    'Bucket $bucketId of board $viewId: page ${loaded + 1}, '
    '${page.items.length} cards',
  );
}

int _boardPageSize(int perPage) =>
    perPage < 1 || perPage > _boardPageLimit ? _boardPageLimit : perPage;

/// The zone the device's filters use: the user's timezone setting, else
/// the device's, so that a list the server filters agrees with one the
/// device filters, also while the setting is empty.
Future<String> _filterZone(AppDatabase db) async {
  final setting = decodeUserSettings(
    (await db.syncStateDao.readAll())[SyncStateKeys.userSettings],
  ).timezone;
  return locationForFilters([setting]).name;
}

bool _sameOrder(Map<int, double> a, Map<int, double> b) {
  if (a.length != b.length) return false;
  for (final MapEntry(:key, :value) in b.entries) {
    if (a[key] != value) return false;
  }
  return true;
}
