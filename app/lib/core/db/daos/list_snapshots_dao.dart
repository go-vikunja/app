import 'package:drift/drift.dart';
import 'package:vikunja_domain/vikunja_domain.dart';
import 'package:vikunja_mobile/core/db/app_database.dart';
import 'package:vikunja_mobile/core/db/sent_view_moves.dart';
import 'package:vikunja_mobile/core/db/tables/lists.dart';
import 'package:vikunja_mobile/core/db/watch_tables.dart';
import 'package:vikunja_mobile/core/filters/local_filters.dart';
import 'package:vikunja_mobile/core/repositories/task_lists.dart';

part 'list_snapshots_dao.g.dart';

@DriftAccessor(tables: [ListSnapshots, ListSnapshotTasks])
final class ListSnapshotsDao extends DatabaseAccessor<AppDatabase>
    with _$ListSnapshotsDaoMixin {
  new(super.attachedDatabase);

  /// The list's snapshot replaced in one transaction, so a reader sees
  /// either the old download or the new one.
  Future<void> replace(
    String listKey,
    Map<int, double> positions, {
    required DateTime loadedAt,
  }) => transaction(() async {
    await (delete(
      listSnapshotTasks,
    )..where((t) => t.listKey.equals(listKey))).go();
    await batch(
      (b) => b.insertAll(listSnapshotTasks, [
        for (final MapEntry(key: taskId, value: position) in positions.entries)
          ListSnapshotTaskRow(
            listKey: listKey,
            taskId: taskId,
            position: position,
          ),
      ]),
    );
    await into(listSnapshots).insertOnConflictUpdate(
      ListSnapshotRow(listKey: listKey, loadedAt: loadedAt),
    );
  });

  /// In list order (by position, then id); an empty snapshot without
  /// `loadedAt` when the list was never downloaded.
  Future<ListSnapshot> load(String listKey) async {
    final header = await (select(
      listSnapshots,
    )..where((s) => s.listKey.equals(listKey))).getSingleOrNull();
    if (header == null) return const ListSnapshot();
    final rows =
        await (select(listSnapshotTasks)
              ..where((t) => t.listKey.equals(listKey))
              ..orderBy([
                (t) => OrderingTerm.asc(t.position),
                (t) => OrderingTerm.asc(t.taskId),
              ]))
            .get();
    return ListSnapshot(
      positions: {for (final row in rows) row.taskId: row.position},
      loadedAt: header.loadedAt,
    );
  }

  Stream<ListSnapshot> watch(String listKey) =>
      watchTables({listSnapshots, listSnapshotTasks}, () => load(listKey));

  /// Where the last downloads have the task, as the changes of an Undo that
  /// puts it back: its columns on the manual boards of its project, and its
  /// positions in the lists of the project and of those above it, which can
  /// include its tasks.
  Future<TaskChanges> placesOf(int taskId, {required int projectId}) async {
    final rows = await (select(
      listSnapshotTasks,
    )..where((t) => t.taskId.equals(taskId) & t.listKey.like('view:%'))).get();
    final columns = <int, BucketPlacement>{};
    final positions = <int, double>{};
    Set<int>? above;
    for (final row in rows) {
      final view = await attachedDatabase.projectsDao.loadView(
        int.parse(row.listKey.substring('view:'.length)),
      );
      if (view == null) continue;
      // 0 is the server's "none yet".
      final position = row.position == 0 ? null : row.position;
      if (view.kind == ProjectViewKind.kanban) {
        if (row.bucketId case final bucketId?
            when view.projectId == projectId &&
                view.bucketConfigurationMode ==
                    BucketConfigurationMode.manual) {
          columns[view.id] = BucketPlacement(
            bucketId: bucketId,
            position: position,
          );
        }
      } else if (position != null &&
          (view.projectId == projectId ||
              (above ??= await attachedDatabase.projectsDao.projectsAbove(
                projectId,
              )).contains(view.projectId))) {
        positions[view.id] = position;
      }
    }
    return TaskChanges(
      kanban: columns.isEmpty ? null : columns,
      positions: positions.isEmpty ? null : positions,
      restoredViews: columns.isEmpty && positions.isEmpty
          ? null
          : {...columns.keys, ...positions.keys},
    );
  }

  /// The server accepted these list positions of the task, by view id:
  /// each downloaded view takes its position until the next download,
  /// which brings the server's (it may have spread equal positions apart).
  /// A view never downloaded is left alone. A download that read the view
  /// before stays behind them ([SentViewMoves]).
  Future<void> applySentPositions(int taskId, Map<int, double> positions) =>
      transaction(() async {
        for (final MapEntry(key: viewId, value: position)
            in positions.entries) {
          final listKey = 'view:$viewId';
          final header = await (select(
            listSnapshots,
          )..where((s) => s.listKey.equals(listKey))).getSingleOrNull();
          if (header == null) continue;
          await into(listSnapshotTasks).insert(
            ListSnapshotTaskRow(
              listKey: listKey,
              taskId: taskId,
              position: position,
            ),
            onConflict: DoUpdate(
              (_) => ListSnapshotTasksCompanion(position: Value(position)),
            ),
          );
          SentViewMoves.of(attachedDatabase).record(viewId, taskId);
        }
      });

  /// The server dropped the task's positions with its project change, and
  /// puts it on top of every list that still has it: without a downloaded
  /// position it sorts there here too. A view whose filter the device cannot
  /// evaluate keeps the place, as it lists only what its download has. A
  /// download that read the view before leaves the position out
  /// ([SentViewMoves]). The boards follow in `KanbanDao.forgetCardsOf`.
  Future<void> forgetPositionsOf(int taskId) => transaction(() async {
    final inLists =
        await (select(listSnapshotTasks)..where(
              (t) =>
                  t.taskId.equals(taskId) &
                  t.listKey.like('view:%') &
                  t.bucketId.isNull(),
            ))
            .get();
    SentViewMoves.of(attachedDatabase).recordProjectChange(taskId);
    for (final row in inLists) {
      final viewId = int.parse(row.listKey.substring('view:'.length));
      final view = await attachedDatabase.projectsDao.loadView(viewId);
      if (refusesViewFilter(view?.filter)) continue;
      await delete(listSnapshotTasks).delete(row);
    }
  });

  Future<void> remove(String listKey) => transaction(() async {
    await (delete(
      listSnapshotTasks,
    )..where((t) => t.listKey.equals(listKey))).go();
    await (delete(listSnapshots)..where((s) => s.listKey.equals(listKey))).go();
  });

  /// Removes the snapshots whose key starts with [prefix], except [keep].
  Future<void> removeAll(String prefix, {Set<String> keep = const {}}) =>
      transaction(() async {
        Expression<bool> doomed(GeneratedColumn<String> key) {
          final matches = key.like('${_escaped(prefix)}%', escapeChar: r'\');
          return keep.isEmpty ? matches : matches & key.isNotIn(keep);
        }

        await (delete(listSnapshotTasks)..where((t) => doomed(t.listKey))).go();
        await (delete(listSnapshots)..where((s) => doomed(s.listKey))).go();
      });

  static String _escaped(String pattern) =>
      pattern.replaceAllMapped(RegExp(r'[\\%_]'), (m) => '\\${m[0]}');
}
