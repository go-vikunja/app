import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:logging/logging.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vikunja_domain/vikunja_domain.dart';
import 'package:vikunja_logic/vikunja_logic.dart';
import 'package:vikunja_mobile/app/l10n/l10n.dart';
import 'package:vikunja_mobile/core/repositories/bucket_repository.dart';
import 'package:vikunja_mobile/core/repositories/bucket_repository_providers.dart';
import 'package:vikunja_mobile/core/repositories/repository_providers.dart';
import 'package:vikunja_mobile/core/repositories/task_lists.dart';
import 'package:vikunja_mobile/features/common/presentation/announce.dart';
import 'package:vikunja_mobile/features/common/presentation/centered_scroll_view.dart';
import 'package:vikunja_mobile/features/common/presentation/empty_state.dart';
import 'package:vikunja_mobile/features/common/presentation/local_change.dart';
import 'package:vikunja_mobile/features/common/presentation/motion.dart';
import 'package:vikunja_mobile/features/common/presentation/refreshable_list.dart';
import 'package:vikunja_mobile/features/projects/application/board_moves.dart';
import 'package:vikunja_mobile/features/projects/presentation/board/board_card.dart';
import 'package:vikunja_mobile/features/projects/presentation/board/board_column.dart';
import 'package:vikunja_mobile/features/projects/presentation/board/column_changes.dart';
import 'package:vikunja_mobile/features/projects/presentation/board/column_menu.dart';
import 'package:vikunja_mobile/features/projects/presentation/board/column_sheets.dart';
import 'package:vikunja_mobile/features/projects/presentation/board/new_column_tile.dart';
import 'package:vikunja_mobile/features/projects/presentation/reorder_slot.dart';
import 'package:vikunja_mobile/features/tasks/presentation/create/new_task_sheet.dart';
import 'package:vikunja_mobile/features/tasks/presentation/task_detail_pane.dart';

final _log = Logger('Board');

/// A card picked up from the column of [bucketId].
@immutable
final class _CardDrag {
  const new(this.task, this.bucketId);

  final Task task;
  final int bucketId;
}

typedef _DropTarget = ({int bucketId, int index});

/// A column change on its way to the server; a null bucket id for a new
/// column.
typedef _ColumnChangeSent = ({int? bucketId});

/// A kanban view as a board: fixed-width columns side by side, snapping to
/// a column on a phone. Unless [readOnly], a long press lifts a card to
/// drop it elsewhere (the board and the column scroll near their edges),
/// screen readers move cards with the card's actions, and each column adds
/// tasks on its top. Moves queue through the repository like every write.
/// The columns themselves change online, one change at a time, through
/// each header's menu and a "Create a column" tile after the last column,
/// or the empty state's button on a board without columns.
class ProjectBoard extends ConsumerStatefulWidget {
  const new({
    required this.projectId,
    required this.view,
    required this.source,
    required this.readOnly,
    required this.canChangeView,
    required this.offline,
    required this.now,
    required this.minimumPriority,
    required this.pendingIds,
    this.header,
    this.bottomPadding = 0,
    super.key,
  });

  final int projectId;
  final ProjectView view;
  final BoardSource source;

  /// A filter-mode board or an archived project's: nothing moves, adds or
  /// changes its columns.
  final bool readOnly;

  /// Admin permission, a link-share guest's by its share: choosing the
  /// done or the default column changes the view itself, and so does the
  /// new default a delete may need first ([BucketDeletion]'s
  /// `defaultFirst`).
  final bool canChangeView;

  /// Further pages then load only when asked for.
  final bool offline;
  final DateTime now;
  final int minimumPriority;
  final Set<int> pendingIds;

  /// Above the board; on a short screen it gets what the board can spare
  /// and scrolls on its own, so that the columns end on screen.
  final Widget? header;

  /// Room below each column's last item, e.g. to scroll it above a
  /// floating action button.
  final double bottomPadding;

  @override
  ConsumerState<ProjectBoard> createState() => _ProjectBoardState();
}

class _ProjectBoardState extends ConsumerState<ProjectBoard> {
  static const _gap = 12.0;
  static const _sidePadding = 16.0;
  static const _maxColumnWidth = 280.0;
  static const _minBoardHeight = 320.0;
  static const _autoScrollEdge = 48.0;

  /// [NoticeSliver]'s space above the notes.
  static const _noticeTop = 8.0;

  /// Room for the next column to peek in on a phone, at most 280 wide.
  static double _columnWidthIn(double boardWidth) =>
      math.min(boardWidth - 80, _maxColumnWidth);

  final _horizontal = ScrollController();
  final _snapGrid = _SnapGrid();
  var _snaps = false;
  late final _snapPhysics = _ColumnSnapPhysics(_snapGrid);
  var _followScheduled = false;
  final GlobalKey _boardKey = GlobalKey();
  final _columnKeys = <int, GlobalKey<BoardColumnViewState>>{};

  List<BoardColumn> _columns = const [];
  BoardSource? _builtFrom;
  ProjectView? _builtFor;

  _CardDrag? _dragging;
  Offset? _pointer;
  _DropTarget? _dropTarget;
  late final _boardScroller = DragEdgeScroller(
    onScrolled: _followPointer,
    edge: _autoScrollEdge,
  );
  BoardColumnViewState? _scrollingColumn;

  final _loadingMore = <int>{};

  /// By bucket, how many cards the column had when scrolling last loaded
  /// more: it loads again only once that changed, so a page that brought
  /// nothing or failed is not asked for on every scroll step.
  final _scrollLoadedAt = <int, int>{};

  _ColumnChangeSent? _columnChange;

  /// A column moved, which the board brings into view once it shows at its
  /// new index.
  ({int bucketId, int toIndex, bool right})? _following;

  @override
  void initState() {
    super.initState();
    _horizontal.addListener(_boardScrolled);
  }

  @override
  void didUpdateWidget(ProjectBoard oldWidget) {
    super.didUpdateWidget(oldWidget);
    final drag = _dragging;
    if (drag == null || _heldTask(drag) != null) return;
    // A sync took the card out of its column, which unmounts its draggable:
    // the finger's moves no longer reach the board.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (identical(_dragging, drag)) _endDrag();
    });
  }

  @override
  void dispose() {
    _stopAutoScroll();
    _horizontal.dispose();
    super.dispose();
  }

  List<BoardColumn> get _board {
    final source = widget.source;
    final view = widget.view;
    if (!identical(source, _builtFrom) || !identical(view, _builtFor)) {
      _builtFrom = source;
      _builtFor = view;
      _columns = boardColumnsOf(view, source);
    }
    return _columns;
  }

  BoardColumn? _columnOf(int bucketId) =>
      _columns.where((column) => column.bucket.id == bucketId).firstOrNull;

  /// The held card as its column shows it now; null once a sync took it
  /// out of the column it was lifted from.
  Task? _heldTask(_CardDrag drag) => _board
      .where((column) => column.bucket.id == drag.bucketId)
      .firstOrNull
      ?.tasks
      .where((task) => task.id == drag.task.id)
      .firstOrNull;

  void _refuseFullColumn() {
    unawaited(HapticFeedback.heavyImpact());
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(context.l10n.boardColumnLimitReached)),
      );
  }

  /// Puts [task] at [index] of the column of [toBucketId], counted without
  /// the card itself, and announces [moved] once it is queued.
  Future<void> _move(
    Task task, {
    required int toBucketId,
    required int index,
    required String moved,
  }) async {
    final repository = ref.read(taskRepositoryProvider);
    if (repository == null) return;
    final move = planCardMove(
      view: widget.view,
      columns: _columns,
      task: task,
      toBucketId: toBucketId,
      index: index,
    );
    switch (move) {
      case null:
        return;
      case ColumnFull():
        _refuseFullColumn();
      case MarkCardDone() || PlaceCard():
        unawaited(HapticFeedback.selectionClick());
        final announcer = Announcer.of(context);
        final queued = await saveLocalChange(
          context,
          () => queueCardMove(
            repository,
            task.id,
            viewId: widget.view.id,
            move: move,
          ),
          action: 'Moving a card',
        );
        if (queued) announcer.say(moved);
    }
  }

  Map<CustomSemanticsAction, VoidCallback> _actionsFor(
    BoardColumn column,
    Task task,
    int index,
  ) {
    final l10n = context.l10n;
    void moveTo(int bucketId, int index, String moved) => unawaited(
      _move(task, toBucketId: bucketId, index: index, moved: moved),
    );
    // Actions with the same label are one action to the semantics tree, so
    // columns of the same title are told apart by their place.
    final names = columnNamesOf(_columns);
    // A repeating task keeps no place in the done column (it reopens), and
    // nothing goes below the last card loaded of a column with more.
    final doneBucketId = widget.view.doneBucketId;
    final reorders =
        !(task.repeats &&
            doneBucketId != 0 &&
            column.bucket.id == doneBucketId);
    final lowest = column.tasks.length - (column.hasMore ? 2 : 1);
    return {
      for (final other in _columns)
        if (other.bucket.id != column.bucket.id)
          CustomSemanticsAction(
            label: l10n.boardMoveTo(names[other.bucket.id]!),
          ): () => moveTo(
            other.bucket.id,
            0,
            l10n.boardMovedTo(names[other.bucket.id]!),
          ),
      if (reorders && index > 0)
        CustomSemanticsAction(label: l10n.moveUp): () =>
            moveTo(column.bucket.id, index - 1, l10n.movedUp),
      if (reorders && index < lowest)
        CustomSemanticsAction(label: l10n.moveDown): () =>
            moveTo(column.bucket.id, index + 1, l10n.movedDown),
    };
  }

  void _startDrag(Task task, int bucketId) {
    _snapGrid.holding = true;
    setState(() => _dragging = _CardDrag(task, bucketId));
  }

  /// [droppedOn]: the column that took the card, which the board then
  /// settles on.
  void _endDrag({int? droppedOn}) {
    _stopAutoScroll();
    _scrollingColumn = null;
    _pointer = null;
    if (_snapGrid.holding) {
      _snapGrid.holding = false;
      if (mounted && _horizontal.hasClients) {
        final column = droppedOn == null
            ? -1
            : _board.indexWhere((c) => c.bucket.id == droppedOn);
        if (_snaps && column >= 0) {
          _settleOn(column);
        } else {
          // A jump ends ballistic: with no card held, the board settles on
          // a column.
          _horizontal.jumpTo(_horizontal.offset);
        }
      }
    }
    if (!mounted || (_dragging == null && _dropTarget == null)) return;
    setState(() {
      _dragging = null;
      _dropTarget = null;
    });
  }

  void _settleOn(int column) {
    if (!_horizontal.hasClients) return;
    final position = _horizontal.position;
    final target = (column * _snapGrid.step).clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    if (reduceMotionOf(context)) {
      _horizontal.jumpTo(target);
      return;
    }
    _horizontal.animateTo(
      target,
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeOut,
    );
  }

  /// While a card is held, the drop target follows the columns moving
  /// under the finger, once they are laid out at the new offset.
  void _boardScrolled() {
    if (_dragging == null || _followScheduled) return;
    _followScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _followScheduled = false;
      _followPointer();
    });
  }

  void _stopAutoScroll() {
    _boardScroller.stop();
    _scrollingColumn?.stopAutoScroll();
  }

  void _dragMoved(Offset pointer) {
    _pointer = pointer;
    _followPointer();
  }

  /// Where the card under the finger would go, and the scrolling near the
  /// board's sides and the column's ends; again after each scroll step, as
  /// the cards move under a finger that holds still.
  void _followPointer() {
    final pointer = _pointer;
    if (!mounted || pointer == null || _dragging == null) return;
    final boardBox = _boardKey.currentContext?.findRenderObject();
    if (boardBox is! RenderBox ||
        !(boardBox.localToGlobal(Offset.zero) & boardBox.size).contains(
          pointer,
        )) {
      _stopAutoScroll();
      _setDropTarget(null);
      return;
    }
    _boardScroller.followController(_horizontal, pointer);
    final (bucketId, columnState) = _columnAt(pointer);
    if (!identical(columnState, _scrollingColumn)) {
      _scrollingColumn?.stopAutoScroll();
      _scrollingColumn = columnState;
    }
    if (bucketId == null || columnState == null) {
      _setDropTarget(null);
      return;
    }
    columnState.autoScrollNear(pointer, onScrolled: _followPointer);
    _setDropTarget((
      bucketId: bucketId,
      index: columnState.insertionIndexAt(pointer),
    ));
  }

  /// The column under [pointer]; the gap between two columns counts half to
  /// each.
  (int?, BoardColumnViewState?) _columnAt(Offset pointer) {
    for (final column in _columns) {
      final key = _columnKeys[column.bucket.id];
      final box = key?.currentContext?.findRenderObject();
      if (box is! RenderBox || !box.attached || !box.hasSize) continue;
      final left = box.localToGlobal(Offset.zero).dx;
      if (pointer.dx >= left - _gap / 2 &&
          pointer.dx < left + box.size.width + _gap / 2) {
        return (column.bucket.id, key!.currentState);
      }
    }
    return (null, null);
  }

  void _setDropTarget(_DropTarget? target) {
    if (target == _dropTarget) return;
    setState(() => _dropTarget = target);
  }

  /// Where [column] shows the drop line: not for a drop that changes
  /// nothing, nor on a full column the card comes from elsewhere.
  int? _dropLineIn(BoardColumn column) {
    final target = _dropTarget;
    final drag = _dragging;
    if (target == null || drag == null) return null;
    if (target.bucketId != column.bucket.id) return null;
    if (drag.bucketId != column.bucket.id) {
      return columnIsFull(column) ? null : target.index;
    }
    final from = column.tasks.indexWhere((task) => task.id == drag.task.id);
    return target.index == from || target.index == from + 1
        ? null
        : target.index;
  }

  void _drop(_CardDrag drag) {
    final target = _dropTarget;
    _endDrag(droppedOn: target?.bucketId);
    final column = target == null ? null : _columnOf(target.bucketId);
    final held = _heldTask(drag);
    if (target == null || column == null || held == null) return;
    final l10n = context.l10n;
    if (target.bucketId != drag.bucketId) {
      unawaited(
        _move(
          held,
          toBucketId: target.bucketId,
          index: target.index,
          moved: l10n.boardMovedTo(columnNamesOf(_columns)[target.bucketId]!),
        ),
      );
      return;
    }
    final from = column.tasks.indexWhere((task) => task.id == drag.task.id);
    // The index counted the card itself, which still held its place.
    final index = from >= 0 && from < target.index
        ? target.index - 1
        : target.index;
    unawaited(
      _move(
        held,
        toBucketId: target.bucketId,
        index: index,
        moved: index < from ? l10n.movedUp : l10n.movedDown,
      ),
    );
  }

  void _loadMoreOnScroll(BoardColumn column) {
    final bucketId = column.bucket.id;
    if (!column.hasMore ||
        widget.offline ||
        _scrollLoadedAt[bucketId] == column.tasks.length) {
      return;
    }
    _scrollLoadedAt[bucketId] = column.tasks.length;
    unawaited(_loadMore(bucketId));
  }

  Future<void> _loadMore(int bucketId) async {
    if (_loadingMore.contains(bucketId)) return;
    final repository = ref.read(taskRepositoryProvider);
    if (repository == null) return;
    final messenger = ScaffoldMessenger.of(context);
    final failed = context.l10n.boardLoadMoreFailed;
    setState(() => _loadingMore.add(bucketId));
    try {
      await repository.loadMoreOfBucket(
        widget.projectId,
        widget.view.id,
        bucketId,
      );
    } on Object {
      if (mounted) {
        messenger
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text(failed)));
      }
    } finally {
      if (mounted) setState(() => _loadingMore.remove(bucketId));
    }
  }

  void _addTaskTo(BoardColumn column) {
    final view = widget.view;
    final defaultBucket = defaultColumnOf(view, _columns)!.bucket;
    final limit = column.bucket.limit;
    unawaited(
      showNewTaskSheet(
        context,
        projectId: widget.projectId,
        column: NewTaskColumn(
          viewId: view.id,
          bucketId: column.bucket.id,
          defaultBucket: defaultBucket,
          top: () {
            if (!mounted) {
              return (
                position: column.tasks.firstOrNull?.position,
                madeUp: const <int, double>{},
              );
            }
            final current = _board
                .where((shown) => shown.bucket.id == column.bucket.id)
                .firstOrNull;
            return (
              position: current?.tasks.firstOrNull?.position,
              madeUp: current == null
                  ? const <int, double>{}
                  : madeUpPositionsOf(current),
            );
          },
          done: view.doneBucketId != 0 && column.bucket.id == view.doneBucketId,
          // The server puts new tasks into the default column whatever its
          // limit, and moving them there is then no move.
          room: limit > 0 && column.bucket.id != defaultBucket.id
              ? math.max(limit - column.shownCount, 0)
              : null,
        ),
      ),
    );
  }

  /// Sends one column change, announcing [changed] once the server took it
  /// and the stored board follows; a failure changes nothing and says why.
  Future<bool> _changeColumns(
    ColumnChange change, {
    required int? bucketId,
    required String changed,
    required Future<void> Function(BucketRepository repository) send,
  }) async {
    final repository = ref.read(bucketRepositoryProvider);
    if (repository == null) return false;
    final l10n = context.l10n;
    if (_columnChange != null) {
      unawaited(HapticFeedback.heavyImpact());
      announce(context, l10n.boardColumnWait);
      return false;
    }
    final messenger = ScaffoldMessenger.of(context);
    setState(() {
      _columnChange = (bucketId: bucketId);
      _following = null;
    });
    try {
      await send(repository);
      if (!mounted) return true;
      unawaited(HapticFeedback.selectionClick());
      announce(context, changed);
      return true;
    } on Object catch (error) {
      _log.warning('Changing a column failed: ${error.runtimeType}');
      unawaited(HapticFeedback.heavyImpact());
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text(columnChangeFailureText(l10n, error, change))),
        );
      return false;
    } finally {
      if (mounted) setState(() => _columnChange = null);
    }
  }

  Future<void> _createColumn() async {
    final l10n = context.l10n;
    final title = await showColumnTitleSheet(
      context,
      title: l10n.boardNewColumn,
      actionLabel: l10n.boardNewColumnCreate,
    );
    if (title == null || !mounted) return;
    await _changeColumns(
      ColumnChange.create,
      bucketId: null,
      changed: l10n.boardColumnCreated,
      send: (repository) =>
          repository.create(widget.projectId, widget.view.id, title),
    );
  }

  void _onColumnAction(BoardColumn column, ColumnAction action) {
    final bucket = column.bucket;
    final view = widget.view;
    unawaited(switch (action) {
      ColumnAction.rename => _renameColumn(bucket),
      ColumnAction.limit => _limitColumn(column),
      ColumnAction.done => _changeColumns(
        ColumnChange.done,
        bucketId: bucket.id,
        changed: context.l10n.boardDoneColumnSaved,
        send: (repository) => repository.setDoneBucket(
          widget.projectId,
          view.id,
          view.doneBucketId == bucket.id ? null : bucket.id,
        ),
      ),
      ColumnAction.defaultColumn => _changeColumns(
        ColumnChange.defaultColumn,
        bucketId: bucket.id,
        changed: context.l10n.boardDefaultColumnSaved,
        send: (repository) => repository.setDefaultBucket(
          widget.projectId,
          view.id,
          view.defaultBucketId == bucket.id ? null : bucket.id,
        ),
      ),
      ColumnAction.moveLeft => _moveColumn(bucket, by: -1),
      ColumnAction.moveRight => _moveColumn(bucket, by: 1),
      ColumnAction.delete => _deleteColumn(column),
    });
  }

  Future<void> _renameColumn(Bucket bucket) async {
    final l10n = context.l10n;
    final title = await showColumnTitleSheet(
      context,
      title: l10n.boardColumnRenameTitle,
      actionLabel: l10n.boardColumnSave,
      initial: bucket.title,
    );
    if (title == null || title == bucket.title || !mounted) return;
    await _changeColumns(
      ColumnChange.rename,
      bucketId: bucket.id,
      changed: l10n.boardColumnRenamed,
      send: (repository) =>
          repository.rename(widget.projectId, widget.view.id, bucket.id, title),
    );
  }

  Future<void> _limitColumn(BoardColumn column) async {
    final l10n = context.l10n;
    final bucket = column.bucket;
    final limit = await showColumnLimitSheet(
      context,
      current: bucket.limit,
      count: column.shownCount,
    );
    if (limit == null || limit == bucket.limit || !mounted) return;
    await _changeColumns(
      ColumnChange.limit,
      bucketId: bucket.id,
      changed: l10n.boardColumnLimitSaved,
      send: (repository) => repository.setLimit(
        widget.projectId,
        widget.view.id,
        bucket.id,
        limit,
      ),
    );
  }

  /// [by] places to the right, or to the left when negative.
  Future<void> _moveColumn(Bucket bucket, {required int by}) async {
    final l10n = context.l10n;
    final from = _columns.indexWhere((column) => column.bucket.id == bucket.id);
    final to = from + by;
    if (from < 0 || to < 0 || to >= _columns.length) return;
    final moved = await _changeColumns(
      ColumnChange.move,
      bucketId: bucket.id,
      changed: by < 0 ? l10n.boardColumnMovedLeft : l10n.boardColumnMovedRight,
      send: (repository) => repository.move(
        widget.projectId,
        widget.view.id,
        bucket.id,
        toIndex: to,
      ),
    );
    if (moved && mounted) {
      setState(
        () => _following = (bucketId: bucket.id, toIndex: to, right: by > 0),
      );
    }
  }

  BucketDeletion? _deletionOf(BoardColumn column) => planBucketDeletion(
    widget.source.buckets,
    column.bucket.id,
    defaultBucketId: widget.view.defaultBucketId,
    holdsTasks: columnHoldsTasks(column),
  );

  Future<void> _deleteColumn(BoardColumn column) async {
    final l10n = context.l10n;
    final bucket = column.bucket;
    final holdsTasks = columnHoldsTasks(column);
    final plan = _deletionOf(column);
    if (plan == null) return;
    final confirmed = await confirmDeleteColumn(
      context,
      column: bucket.title,
      tasksGoTo: holdsTasks ? plan.tasksGoTo.title : null,
      becomesDefault: plan.defaultFirst,
    );
    if (!confirmed || !mounted) return;
    await _changeColumns(
      ColumnChange.delete,
      bucketId: bucket.id,
      changed: l10n.boardColumnDeleted,
      send: (repository) =>
          repository.delete(widget.projectId, widget.view.id, bucket.id),
    );
  }

  Widget _menuOf(BoardColumn column, int index) {
    final l10n = context.l10n;
    final view = widget.view;
    final bucketId = column.bucket.id;
    final change = _columnChange;
    final needsNewDefault =
        !widget.canChangeView && (_deletionOf(column)?.defaultFirst ?? false);
    return ColumnMenuButton(
      bucket: column.bucket,
      isDone: view.doneBucketId != 0 && view.doneBucketId == bucketId,
      isDefault: view.defaultBucketId != 0 && view.defaultBucketId == bucketId,
      canMoveLeft: _canMove(bucketId, index - 1),
      canMoveRight: _canMove(bucketId, index + 1),
      cannotDelete: _columns.length < 2
          ? l10n.boardColumnDeleteLast
          : needsNewDefault
          ? l10n.boardColumnDeleteMoveTasksFirst
          : null,
      canChangeView: widget.canChangeView,
      saving: change != null && change.bucketId == bucketId,
      enabled: change == null,
      onSelected: (action) => _onColumnAction(column, action),
    );
  }

  /// Not past either end, nor between two columns of one position that
  /// the column's id does not sort between.
  bool _canMove(int bucketId, int toIndex) =>
      toIndex >= 0 &&
      toIndex < _columns.length &&
      planBucketMove(widget.source.buckets, bucketId, toIndex) != null;

  /// Moving the column for screen readers; the rest of the menu is its
  /// button's.
  Map<CustomSemanticsAction, VoidCallback> _headerActionsOf(
    BoardColumn column,
    int index,
  ) {
    final l10n = context.l10n;
    final bucket = column.bucket;
    return {
      if (_canMove(bucket.id, index - 1))
        CustomSemanticsAction(label: l10n.boardColumnMoveLeft): () =>
            unawaited(_moveColumn(bucket, by: -1)),
      if (_canMove(bucket.id, index + 1))
        CustomSemanticsAction(label: l10n.boardColumnMoveRight): () =>
            unawaited(_moveColumn(bucket, by: 1)),
    };
  }

  /// Once a moved column shows at its new place, the board brings it into
  /// view, where the user is still working with it: a phone's settles on
  /// it, a wider one scrolls just far enough.
  void _followMovedColumn(List<BoardColumn> columns) {
    final following = _following;
    if (following == null) return;
    final index = columns.indexWhere(
      (column) => column.bucket.id == following.bucketId,
    );
    if (index != following.toIndex) return;
    _following = null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_horizontal.hasClients) return;
      if (_snaps) {
        _settleOn(index);
        return;
      }
      final column = _columnKeys[following.bucketId]?.currentContext
          ?.findRenderObject();
      if (column == null || !column.attached) return;
      _horizontal.position.ensureVisible(
        column,
        duration: reduceMotionOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 250),
        curve: Curves.easeOut,
        alignmentPolicy: following.right
            ? ScrollPositionAlignmentPolicy.keepVisibleAtEnd
            : ScrollPositionAlignmentPolicy.keepVisibleAtStart,
      );
    });
  }

  Widget _card(
    BuildContext context,
    BoardColumn column,
    Task task,
    int index, {
    required double width,
  }) {
    final pending = widget.pendingIds.contains(task.id);
    final card = BoardCard(
      task: task,
      now: widget.now,
      minimumPriority: widget.minimumPriority,
      pending: pending,
      onTap: () => openTaskDetail(
        context,
        task: task,
        board: TaskBoardOrigin(
          projectId: widget.projectId,
          viewId: widget.view.id,
        ),
      ),
      actions: widget.readOnly ? const {} : _actionsFor(column, task, index),
    );
    if (widget.readOnly) return card;
    return LongPressDraggable<_CardDrag>(
      data: _CardDrag(task, column.bucket.id),
      maxSimultaneousDrags: 1,
      feedback: _LiftedCard(
        width: width,
        child: BoardCard(
          task: task,
          now: widget.now,
          minimumPriority: widget.minimumPriority,
          pending: pending,
        ),
      ),
      childWhenDragging: Opacity(opacity: 0.4, child: card),
      onDragStarted: () => _startDrag(task, column.bucket.id),
      onDragUpdate: (details) => _dragMoved(details.globalPosition),
      onDragEnd: (_) => _endDrag(),
      // Unlike onDragEnd, also called once the draggable is unmounted.
      onDraggableCanceled: (_, _) {
        if (mounted) _endDrag();
      },
      child: card,
    );
  }

  /// A board without columns, such as a list turned into a board on a
  /// server before 2.5, which creates none then.
  Widget _withoutColumns(BuildContext context) {
    final l10n = context.l10n;
    final creating = _columnChange != null;
    return CenteredScrollView(
      header: widget.header,
      child: EmptyState(
        icon: Icons.view_kanban_outlined,
        title: l10n.boardNoColumnsTitle,
        body: l10n.boardNoColumnsBody,
        action: widget.readOnly
            ? null
            : FilledButton.tonalIcon(
                onPressed: creating ? null : () => unawaited(_createColumn()),
                icon: creating
                    ? SizedBox.square(
                        dimension: 20,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.5,
                          semanticsLabel: l10n.boardColumnSaving,
                        ),
                      )
                    : const Icon(Icons.add),
                label: Text(l10n.boardCreateColumn),
              ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final columns = _board;
    if (columns.isEmpty) return _withoutColumns(context);
    final view = widget.view;
    final manages = !widget.readOnly;
    final insets = MediaQuery.paddingOf(context);
    _followMovedColumn(columns);
    return LayoutBuilder(
      builder: (context, constraints) {
        // In landscape the first and last columns stay clear of a notch.
        final boardWidth = constraints.maxWidth - insets.horizontal;
        final columnWidth = _columnWidthIn(boardWidth);
        _snapGrid.step = columnWidth + _gap;
        // A phone shows one column at a time and snaps to the next.
        final snaps = _snaps =
            boardWidth < _sidePadding + 2 * (columnWidth + _gap);
        // The columns end at the bottom of the screen, where their last
        // cards can be scrolled to; on a short screen the notes above take
        // at most what is left above a board of this height.
        final boardHeight = math.min(
          _minBoardHeight,
          constraints.maxHeight * 0.6,
        );
        final board = SingleChildScrollView(
          key: _boardKey,
          controller: _horizontal,
          scrollDirection: Axis.horizontal,
          physics: snaps ? _snapPhysics : null,
          padding: EdgeInsets.fromLTRB(
            _sidePadding + insets.left,
            8,
            _sidePadding + insets.right,
            8,
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final (i, column) in columns.indexed) ...[
                if (i > 0) const SizedBox(width: _gap),
                BoardColumnView(
                  key: _columnKeys.putIfAbsent(column.bucket.id, GlobalKey.new),
                  column: column,
                  width: columnWidth,
                  isDoneColumn:
                      view.doneBucketId != 0 &&
                      column.bucket.id == view.doneBucketId,
                  cardBuilder: (context, task, index) => _card(
                    context,
                    column,
                    task,
                    index,
                    width: columnWidth - 16,
                  ),
                  loadingMore: _loadingMore.contains(column.bucket.id),
                  onLoadMore: () => unawaited(_loadMore(column.bucket.id)),
                  onNearEnd: () => _loadMoreOnScroll(column),
                  onAddTask: widget.readOnly ? null : () => _addTaskTo(column),
                  menu: manages ? _menuOf(column, i) : null,
                  headerActions: manages
                      ? _headerActionsOf(column, i)
                      : const {},
                  draggedTaskId: _dragging?.task.id,
                  dropIndex: _dropLineIn(column),
                  endPadding: widget.bottomPadding,
                ),
              ],
              if (manages) ...[
                const SizedBox(width: _gap),
                NewColumnTile(
                  width: columnWidth,
                  creating: switch (_columnChange) {
                    (bucketId: null) => true,
                    _ => false,
                  },
                  onPressed: _columnChange == null
                      ? () => unawaited(_createColumn())
                      : null,
                ),
              ],
            ],
          ),
        );
        return CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            if (widget.header case final header?)
              SliverSafeArea(
                top: false,
                bottom: false,
                sliver: NoticeSliver(
                  notice: ConstrainedBox(
                    constraints: BoxConstraints(
                      maxHeight: math.max(
                        constraints.maxHeight - boardHeight - _noticeTop,
                        0,
                      ),
                    ),
                    child: ListView(
                      primary: false,
                      shrinkWrap: true,
                      padding: EdgeInsets.zero,
                      children: [header],
                    ),
                  ),
                ),
              ),
            SliverLayoutBuilder(
              builder: (context, sliver) => SliverToBoxAdapter(
                child: SizedBox(
                  height: math.max(
                    sliver.viewportMainAxisExtent -
                        sliver.precedingScrollExtent,
                    boardHeight,
                  ),
                  child: DragTarget<_CardDrag>(
                    onWillAcceptWithDetails: (_) => !widget.readOnly,
                    onAcceptWithDetails: (details) => _drop(details.data),
                    onLeave: (_) => _setDropTarget(null),
                    builder: (context, _, _) => board,
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// The card as it hangs under the finger while dragged.
class _LiftedCard extends StatelessWidget {
  const new({required this.width, required this.child});

  final double width;
  final Widget child;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: width,
    child: Transform.rotate(
      angle: 0.03,
      child: Material(
        elevation: 8,
        borderRadius: BorderRadius.circular(12),
        color: Colors.transparent,
        child: child,
      ),
    ),
  );
}

/// What the column snapping reads when the board settles, kept current by
/// the board: a scrollable keeps the physics it started with while their
/// type stays.
final class _SnapGrid {
  /// From one column start to the next.
  double step = 0;

  /// A card is held over the board, which must not move under the finger.
  bool holding = false;
}

/// Settles on the nearest column start, like a page view with pages as
/// wide as a column, unless a card is held.
class _ColumnSnapPhysics extends ScrollPhysics {
  const new(this.grid, {super.parent});

  final _SnapGrid grid;

  @override
  _ColumnSnapPhysics applyTo(ScrollPhysics? ancestor) =>
      _ColumnSnapPhysics(grid, parent: buildParent(ancestor));

  double _target(ScrollMetrics position, double velocity) {
    final tolerance = toleranceFor(position);
    var column = position.pixels / grid.step;
    if (velocity < -tolerance.velocity) {
      column -= 0.5;
    } else if (velocity > tolerance.velocity) {
      column += 0.5;
    }
    return (column.roundToDouble() * grid.step).clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
  }

  @override
  Simulation? createBallisticSimulation(
    ScrollMetrics position,
    double velocity,
  ) {
    if (grid.holding ||
        grid.step <= 0 ||
        (velocity <= 0 && position.pixels <= position.minScrollExtent) ||
        (velocity >= 0 && position.pixels >= position.maxScrollExtent)) {
      return super.createBallisticSimulation(position, velocity);
    }
    final target = _target(position, velocity);
    if (target == position.pixels) return null;
    return ScrollSpringSimulation(
      spring,
      position.pixels,
      target,
      velocity,
      tolerance: toleranceFor(position),
    );
  }
}
