import 'package:vikunja_mobile/core/db/app_database.dart';

/// The card and row moves the server accepted, applied to a database's
/// boards and list snapshots (`KanbanDao.applySentPlacements`,
/// `ListSnapshotsDao.applySentPositions` and `forgetPositionsOf`), in the
/// order they were applied. A view's download that started before one of
/// them read the server before that move and keeps the applied place of
/// the task, or none, instead of what it read.
///
/// Kept in memory: views are downloaded only by the app in front, whose
/// sender applies the moves.
final class SentViewMoves {
  factory of(AppDatabase db) => _ofDatabase[db] ??= SentViewMoves._();

  new _();

  static final _ofDatabase = Expando<SentViewMoves>();

  var _clock = 0;
  final _byView = <int, Map<int, int>>{};
  final _changedProject = <int, int>{};

  /// Where a download that starts now stands among the applied moves.
  int get mark => _clock;

  void record(int viewId, int taskId) =>
      (_byView[viewId] ??= {})[taskId] = ++_clock;

  /// The task went to another project, which drops its place in every list:
  /// also in one whose first download is still under way.
  void recordProjectChange(int taskId) => _changedProject[taskId] = ++_clock;

  /// The tasks that went to another project after [mark].
  Set<int> projectChangesSince(int mark) => {
    for (final MapEntry(key: taskId, value: at) in _changedProject.entries)
      if (at > mark) taskId,
  };

  /// The tasks of [viewId] whose move was applied after [mark]. The moves
  /// applied before it are forgotten: the download that took [mark] read
  /// the server after them, and the downloads of a view run one after
  /// another.
  Set<int> since(int viewId, int mark) {
    final moves = _byView[viewId];
    if (moves == null) return const {};
    moves.removeWhere((_, at) => at <= mark);
    if (moves.isEmpty) _byView.remove(viewId);
    return {...moves.keys};
  }
}
