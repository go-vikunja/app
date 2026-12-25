import 'dart:math';

import 'package:drift/drift.dart';
import 'package:vikunja_domain/vikunja_domain.dart';
import 'package:vikunja_logic/vikunja_logic.dart';
import 'package:vikunja_mobile/core/db/app_database.dart';
import 'package:vikunja_mobile/core/db/chunks.dart';
import 'package:vikunja_mobile/core/db/sent_view_moves.dart';
import 'package:vikunja_mobile/core/db/tables/kanban.dart';
import 'package:vikunja_mobile/core/db/tables/lists.dart';
import 'package:vikunja_mobile/core/db/tables/projects.dart';
import 'package:vikunja_mobile/core/repositories/task_lists.dart';

part 'kanban_dao.g.dart';

/// A kanban view's board as of its downloads: the buckets, and the cards
/// as the view's snapshot (`view:<id>`) rows with their bucket.
typedef StoredBoard = ({
  List<Bucket> buckets,
  Map<int, BoardSlot> slots,
  DateTime? loadedAt,
});

@DriftAccessor(
  tables: [KanbanBuckets, ListSnapshots, ListSnapshotTasks, ProjectViews],
)
final class KanbanDao extends DatabaseAccessor<AppDatabase>
    with _$KanbanDaoMixin {
  new(super.attachedDatabase);

  static String boardKey(int viewId) => 'view:$viewId';

  /// The view's buckets and cards replaced in one transaction, so a reader
  /// sees either the old board or the new one. [loadedPages] by bucket id;
  /// a bucket without an entry holds one page.
  Future<void> replaceBoard(
    int viewId, {
    required List<Bucket> buckets,
    required Map<int, BoardSlot> slots,
    required Map<int, int> loadedPages,
    required DateTime loadedAt,
  }) => transaction(() async {
    final key = boardKey(viewId);
    await (delete(kanbanBuckets)..where((b) => b.viewId.equals(viewId))).go();
    await (delete(listSnapshotTasks)..where((t) => t.listKey.equals(key))).go();
    await batch(
      (b) => b
        ..insertAll(kanbanBuckets, [
          for (final bucket in buckets)
            KanbanBucketRow(
              viewId: viewId,
              bucketId: bucket.id,
              title: bucket.title,
              taskLimit: bucket.limit,
              taskCount: bucket.count,
              position: bucket.position,
              loadedPages: loadedPages[bucket.id] ?? 1,
            ),
        ])
        ..insertAll(listSnapshotTasks, [
          for (final MapEntry(key: taskId, value: slot) in slots.entries)
            ListSnapshotTaskRow(
              listKey: key,
              taskId: taskId,
              position: slot.position,
              bucketId: slot.bucketId,
            ),
        ]),
    );
    await into(
      listSnapshots,
    ).insertOnConflictUpdate(ListSnapshotRow(listKey: key, loadedAt: loadedAt));
  });

  /// The next page of one bucket's cards: a card listed in another bucket
  /// moves here, as the server's answer is newer, and leaves that bucket's
  /// count. [count] is the server's new total when the page reported one;
  /// after the [last] page the bucket counts the cards it holds, so that a
  /// card the server lists in two buckets (filter mode) cannot leave it
  /// wanting more for good. False when the board no longer has the bucket,
  /// and nothing is written then.
  Future<bool> appendToBucket(
    int viewId,
    int bucketId, {
    required Map<int, double> positions,
    required int loadedPages,
    int? count,
    bool last = false,
  }) => transaction(() async {
    final target = await _bucket(viewId, bucketId);
    if (target == null) return false;
    final key = boardKey(viewId);
    final movedFrom =
        await (select(listSnapshotTasks)..where(
              (t) =>
                  t.listKey.equals(key) &
                  t.taskId.isIn(positions.keys) &
                  t.bucketId.equals(bucketId).not(),
            ))
            .get();
    for (final row in movedFrom) {
      if (row.bucketId case final from?) {
        if (await _bucket(viewId, from) case final source?) {
          await _setCount(source, max(source.taskCount - 1, 0));
        }
      }
    }
    await batch(
      (b) => b.insertAllOnConflictUpdate(listSnapshotTasks, [
        for (final MapEntry(key: taskId, value: position) in positions.entries)
          ListSnapshotTaskRow(
            listKey: key,
            taskId: taskId,
            position: position,
            bucketId: bucketId,
          ),
      ]),
    );
    final held = last ? await _cardsIn(key, bucketId) : null;
    await (update(kanbanBuckets)
          ..where((b) => b.viewId.equals(viewId) & b.bucketId.equals(bucketId)))
        .write(
          KanbanBucketsCompanion(
            loadedPages: Value(loadedPages),
            taskCount: switch ((held, count)) {
              (final held?, _) => Value(held),
              (null, final count?) => Value(count),
              (null, null) => const Value.absent(),
            },
          ),
        );
    return true;
  });

  /// In bucket position order (then id); empty without a download.
  Future<StoredBoard> load(int viewId) async {
    final key = boardKey(viewId);
    final header = await (select(
      listSnapshots,
    )..where((s) => s.listKey.equals(key))).getSingleOrNull();
    final rows = await (select(
      listSnapshotTasks,
    )..where((t) => t.listKey.equals(key) & t.bucketId.isNotNull())).get();
    return (
      buckets: await buckets(viewId),
      slots: {
        for (final row in rows)
          row.taskId: (bucketId: row.bucketId!, position: row.position),
      },
      loadedAt: header?.loadedAt,
    );
  }

  /// In position order, then id.
  Future<List<Bucket>> buckets(int viewId) async {
    final rows =
        await (select(kanbanBuckets)
              ..where((b) => b.viewId.equals(viewId))
              ..orderBy([
                (b) => OrderingTerm.asc(b.position),
                (b) => OrderingTerm.asc(b.bucketId),
              ]))
            .get();
    return [
      for (final row in rows)
        Bucket(
          id: row.bucketId,
          viewId: viewId,
          title: row.title,
          limit: row.taskLimit,
          count: row.taskCount,
          position: row.position,
        ),
    ];
  }

  /// A bucket the server just created, holding [Bucket.count] tasks and one
  /// page of them. A download that already stored it keeps its count.
  Future<void> putBucket(Bucket bucket) => into(kanbanBuckets).insert(
    KanbanBucketRow(
      viewId: bucket.viewId,
      bucketId: bucket.id,
      title: bucket.title,
      taskLimit: bucket.limit,
      taskCount: bucket.count,
      position: bucket.position,
      loadedPages: 1,
    ),
    onConflict: DoUpdate(
      (_) => KanbanBucketsCompanion(
        title: Value(bucket.title),
        taskLimit: Value(bucket.limit),
        position: Value(bucket.position),
      ),
    ),
  );

  /// Title, limit and position as the server stored them; the count and
  /// the pages loaded stay. False when the board does not have the bucket.
  Future<bool> updateBucket(
    int viewId,
    int bucketId, {
    required String title,
    required int limit,
    required double position,
  }) async {
    final updated =
        await (update(kanbanBuckets)..where(
              (b) => b.viewId.equals(viewId) & b.bucketId.equals(bucketId),
            ))
            .write(
              KanbanBucketsCompanion(
                title: Value(title),
                taskLimit: Value(limit),
                position: Value(position),
              ),
            );
    return updated > 0;
  }

  /// The server deleted the bucket and moved its tasks to [movesTo] with
  /// their positions: the cards follow, and so does the count. Without
  /// [movesTo], or when the board does not have it, the cards leave the
  /// board until the next download.
  Future<void> removeBucket(
    int viewId,
    int bucketId, {
    int? movesTo,
  }) => transaction(() async {
    final doomed = await _bucket(viewId, bucketId);
    if (doomed == null) return;
    final key = boardKey(viewId);
    final target = movesTo == null || movesTo == bucketId
        ? null
        : await _bucket(viewId, movesTo);
    if (target == null) {
      await (delete(listSnapshotTasks)
            ..where((t) => t.listKey.equals(key) & t.bucketId.equals(bucketId)))
          .go();
    } else {
      await (update(listSnapshotTasks)
            ..where((t) => t.listKey.equals(key) & t.bucketId.equals(bucketId)))
          .write(ListSnapshotTasksCompanion(bucketId: Value(target.bucketId)));
      await _setCount(target, target.taskCount + doomed.taskCount);
    }
    await (delete(kanbanBuckets)
          ..where((b) => b.viewId.equals(viewId) & b.bucketId.equals(bucketId)))
        .go();
  });

  /// How many pages of each bucket's cards the board holds, by bucket id.
  Future<Map<int, int>> loadedPages(int viewId) async {
    final rows = await (select(
      kanbanBuckets,
    )..where((b) => b.viewId.equals(viewId))).get();
    return {for (final row in rows) row.bucketId: row.loadedPages};
  }

  /// The server accepted these placements of the task: its card moves on
  /// each downloaded board, and the counts of the buckets it left and
  /// entered follow, until the next download says otherwise. A placement
  /// without a position keeps the card's, and a card new to the board
  /// goes on top of its bucket, as the server keeps a task's position on a
  /// move. A download that read the board before stays behind them
  /// ([SentViewMoves]).
  Future<void> applySentPlacements(
    int taskId,
    Map<int, BucketPlacement> placements,
  ) => transaction(() async {
    for (final MapEntry(key: viewId, value: placement) in placements.entries) {
      final key = boardKey(viewId);
      final target = await _bucket(viewId, placement.bucketId);
      if (target == null) continue;
      final current =
          await (select(listSnapshotTasks)
                ..where((t) => t.listKey.equals(key) & t.taskId.equals(taskId)))
              .getSingleOrNull();
      final position =
          placement.position ??
          current?.position ??
          await _topOf(key, placement.bucketId);
      await into(listSnapshotTasks).insertOnConflictUpdate(
        ListSnapshotTaskRow(
          listKey: key,
          taskId: taskId,
          position: position,
          bucketId: placement.bucketId,
        ),
      );
      SentViewMoves.of(attachedDatabase).record(viewId, taskId);
      final from = current?.bucketId;
      if (from == placement.bucketId) continue;
      await _setCount(target, target.taskCount + 1);
      if (from == null) continue;
      if (await _bucket(viewId, from) case final source?) {
        await _setCount(source, max(source.taskCount - 1, 0));
      }
    }
  });

  /// The server answered an update that set [done] with [task], and moves
  /// its card with it: to the done column, a repeating task's to the default
  /// one, and out of the done column when reopened. The downloaded boards
  /// that have the card follow.
  Future<void> followDone(Task task, {required bool done}) async {
    final moved = <int, BucketPlacement>{};
    for (final (view, card) in await _cardsOf(task.id)) {
      if (view.projectId != task.projectId) continue;
      final from = card.bucketId!;
      final to = switch ((done, task.done)) {
        (true, true) when from != view.doneBucketId => view.doneBucketId,
        (true, false) when view.defaultBucketId == 0 => from,
        (true, false) => view.defaultBucketId,
        (false, _) when view.doneBucketId != 0 && from == view.doneBucketId =>
          view.defaultBucketId != 0
              ? view.defaultBucketId
              : (await buckets(view.id)).firstOrNull?.id ?? 0,
        _ => 0,
      };
      if (to == 0) continue;
      moved[view.id] = BucketPlacement(
        bucketId: to,
        position: task.index * calculateItemPosition(null, null),
      );
    }
    await applySentPlacements(task.id, moved);
  }

  /// The server took the task's cards off every board with its project
  /// change: back in the project, it starts in the default column. Only
  /// [onView] is for a board downloaded just before that.
  Future<void> forgetCardsOf(int taskId, {int? onView}) =>
      transaction(() async {
        for (final (view, card) in await _cardsOf(taskId)) {
          if (onView != null && view.id != onView) continue;
          await delete(listSnapshotTasks).delete(card);
          if (await _bucket(view.id, card.bucketId!) case final bucket?) {
            await _setCount(bucket, max(bucket.taskCount - 1, 0));
          }
        }
      });

  /// The task's cards on the downloaded boards whose columns the server does
  /// not work out from a filter.
  Future<List<(ProjectView, ListSnapshotTaskRow)>> _cardsOf(int taskId) async {
    final cards =
        await (select(listSnapshotTasks)..where(
              (t) =>
                  t.taskId.equals(taskId) &
                  t.listKey.like('view:%') &
                  t.bucketId.isNotNull(),
            ))
            .get();
    return [
      for (final card in cards)
        if (await attachedDatabase.projectsDao.loadView(
              int.parse(card.listKey.substring('view:'.length)),
            )
            case final view?
            when view.kind == ProjectViewKind.kanban &&
                view.bucketConfigurationMode == BucketConfigurationMode.manual)
          (view, card),
    ];
  }

  /// Before [views] are stored over the stored ones: drops the downloads of
  /// those that turn into a board or stop being one, as the board and the
  /// list snapshot share the key `view:<id>` and the new kind then counts
  /// as never downloaded; a former board's columns go too.
  Future<void> forgetKindChanges(Iterable<ProjectView> views) async {
    final isBoard = {
      for (final view in views) view.id: view.kind == ProjectViewKind.kanban,
    };
    final kanban = ProjectViewKind.kanban.wireName;
    final changed = <int>[];
    for (final chunk in chunksOf(isBoard.keys.toList())) {
      final query = selectOnly(projectViews)
        ..addColumns([projectViews.id, projectViews.kind])
        ..where(projectViews.id.isIn(chunk));
      changed.addAll([
        for (final row in await query.get())
          if ((row.read(projectViews.kind) == kanban) !=
              isBoard[row.read(projectViews.id)!])
            row.read(projectViews.id)!,
      ]);
    }
    for (final chunk in chunksOf(changed)) {
      final keys = [for (final viewId in chunk) boardKey(viewId)];
      await (delete(
        listSnapshotTasks,
      )..where((t) => t.listKey.isIn(keys))).go();
      await (delete(listSnapshots)..where((s) => s.listKey.isIn(keys))).go();
      await (delete(kanbanBuckets)..where((b) => b.viewId.isIn(chunk))).go();
    }
  }

  /// Removes the boards and list snapshots of views this device no longer
  /// has; the sync's project phase calls it after writing the views.
  Future<void> removeGoneViews() async {
    final viewKeys = selectOnly(projectViews)
      ..addColumns([const Constant('view:') + projectViews.id.cast<String>()]);
    Expression<bool> gone(GeneratedColumn<String> key) =>
        key.like('view:%') & key.isNotInQuery(viewKeys);
    await (delete(listSnapshotTasks)..where((t) => gone(t.listKey))).go();
    await (delete(listSnapshots)..where((s) => gone(s.listKey))).go();
    await (delete(kanbanBuckets)..where(
          (b) => b.viewId.isNotInQuery(
            selectOnly(projectViews)..addColumns([projectViews.id]),
          ),
        ))
        .go();
  }

  Future<KanbanBucketRow?> _bucket(int viewId, int bucketId) =>
      (select(kanbanBuckets)..where(
            (b) => b.viewId.equals(viewId) & b.bucketId.equals(bucketId),
          ))
          .getSingleOrNull();

  Future<int> _cardsIn(String key, int bucketId) {
    final cards = listSnapshotTasks.taskId.count();
    final query = selectOnly(listSnapshotTasks)
      ..addColumns([cards])
      ..where(
        listSnapshotTasks.listKey.equals(key) &
            listSnapshotTasks.bucketId.equals(bucketId),
      );
    return query.map((row) => row.read(cards)!).getSingle();
  }

  Future<void> _setCount(KanbanBucketRow bucket, int count) =>
      (update(kanbanBuckets)..where(
            (b) =>
                b.viewId.equals(bucket.viewId) &
                b.bucketId.equals(bucket.bucketId),
          ))
          .write(KanbanBucketsCompanion(taskCount: Value(count)));

  /// Above the bucket's first card, as the server puts a task on top.
  Future<double> _topOf(String key, int bucketId) async {
    final lowest = listSnapshotTasks.position.min();
    final query = selectOnly(listSnapshotTasks)
      ..addColumns([lowest])
      ..where(
        listSnapshotTasks.listKey.equals(key) &
            listSnapshotTasks.bucketId.equals(bucketId),
      );
    final value = await query.map((row) => row.read(lowest)).getSingle();
    return calculateItemPosition(null, value);
  }
}
