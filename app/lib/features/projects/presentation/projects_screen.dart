import 'dart:async';

import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:go_router/go_router.dart';
import 'package:logging/logging.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vikunja_domain/vikunja_domain.dart';
import 'package:vikunja_mobile/app/l10n/l10n.dart';
import 'package:vikunja_mobile/app/layout/main_action.dart';
import 'package:vikunja_mobile/app/layout/readable_app_bar.dart';
import 'package:vikunja_mobile/app/layout/readable_width.dart';
import 'package:vikunja_mobile/app/router/app_router.dart';
import 'package:vikunja_mobile/core/auth/auth_providers.dart';
import 'package:vikunja_mobile/core/repositories/list_preferences.dart';
import 'package:vikunja_mobile/core/repositories/list_preferences_providers.dart';
import 'package:vikunja_mobile/core/repositories/repository_providers.dart';
import 'package:vikunja_mobile/core/repositories/task_lists.dart';
import 'package:vikunja_mobile/core/text/project_titles.dart';
import 'package:vikunja_mobile/features/accounts/presentation/account_switcher_button.dart';
import 'package:vikunja_mobile/features/common/presentation/announce.dart';
import 'package:vikunja_mobile/features/common/presentation/centered_scroll_view.dart';
import 'package:vikunja_mobile/features/common/presentation/empty_state.dart';
import 'package:vikunja_mobile/features/common/presentation/list_section_header.dart';
import 'package:vikunja_mobile/features/common/presentation/menu_items.dart';
import 'package:vikunja_mobile/features/common/presentation/refreshable_list.dart';
import 'package:vikunja_mobile/features/common/presentation/screen_title.dart';
import 'package:vikunja_mobile/features/common/presentation/section_card.dart';
import 'package:vikunja_mobile/features/projects/application/project_access.dart';
import 'package:vikunja_mobile/features/projects/application/project_moves.dart';
import 'package:vikunja_mobile/features/projects/application/project_tree.dart';
import 'package:vikunja_mobile/features/projects/application/projects_provider.dart';
import 'package:vikunja_mobile/features/projects/presentation/manage/new_project_sheet.dart';
import 'package:vikunja_mobile/features/projects/presentation/project_move_access_loss.dart';
import 'package:vikunja_mobile/features/projects/presentation/project_move_failure.dart';
import 'package:vikunja_mobile/features/projects/presentation/project_row.dart';
import 'package:vikunja_mobile/features/projects/presentation/reorder_slot.dart';
import 'package:vikunja_mobile/features/search/presentation/search_button.dart';
import 'package:vikunja_mobile/features/smart_lists/application/smart_list_providers.dart';
import 'package:vikunja_mobile/features/smart_lists/presentation/smart_list_row.dart';
import 'package:vikunja_mobile/features/sync/application/offline_state.dart';
import 'package:vikunja_mobile/features/sync/presentation/sync_progress_bar.dart';

final _log = Logger('Projects');

enum _Action { refresh, newSavedFilter, toggleSavedFilters, toggleArchived }

const _menuRouteName = 'project-tree-menu';

/// The web's sidebar: the favourites (the Favorites list, saved filters and
/// projects), the project tree, archived projects on request, and every
/// saved filter, which can be hidden, favourite ones too. In the
/// tree a long press lifts a project with its subprojects, to drop it
/// between other projects or onto one, and screen readers move it with the
/// row's actions; each move goes to the server at once. New projects start
/// from its floating button, in the shell's tabs beside the navigation rail
/// from the rail's; new saved filters from the menu and the end of their
/// section. In the project tree's column, outside the tabs, it keeps its
/// own floating button and marks the rows of [selectedId].
class ProjectsScreen extends ConsumerStatefulWidget {
  const new({this.selectedId, super.key});

  /// The project, saved filter or Favorites list open beside the tree's
  /// column: its rows are marked, and a tap on one of them changes nothing.
  final int? selectedId;

  @override
  ConsumerState<ProjectsScreen> createState() => _ProjectsScreenState();
}

class _ProjectsScreenState extends ConsumerState<ProjectsScreen>
    with RefreshableList<ProjectsScreen> {
  /// Null while the menu is closed.
  NavigatorState? _menuNavigator;

  @override
  void dispose() {
    // A resize across the gate of the tree's column replaces this tree with
    // another; its menu would stay open and drop the choice made in it.
    if (_menuNavigator case final navigator?) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!navigator.mounted) return;
        navigator.popUntil((route) => route.settings.name != _menuRouteName);
      });
    }
    super.dispose();
  }

  @override
  ProviderListenable<Object?> get repositoryProvider =>
      projectRepositoryProvider;

  @override
  Future<void>? startRefresh() =>
      ref.read(projectRepositoryProvider)?.refresh();

  void _save(ProjectTreePreferences preferences) => unawaited(
    ref.read(listPreferencesProvider)?.saveProjectTree(preferences),
  );

  void _toggle(ProjectTreePreferences preferences, int projectId) {
    final collapsed = {...preferences.collapsed};
    if (!collapsed.remove(projectId)) collapsed.add(projectId);
    _save(preferences.copyWith(collapsed: collapsed));
  }

  void _expand(int projectId) {
    final preferences =
        ref.read(projectTreePreferencesProvider).value ??
        const ProjectTreePreferences();
    if (!preferences.collapsed.contains(projectId)) return;
    _save(
      preferences.copyWith(
        collapsed: {...preferences.collapsed}..remove(projectId),
      ),
    );
  }

  void _open(int projectId) {
    if (projectId == widget.selectedId) return;
    context.go(AppRoutes.project(projectId));
  }

  void _createProject() => unawaited(createProjectAndOpen(context));

  void _createSavedFilter() =>
      unawaited(GoRouter.of(context).push(AppRoutes.savedFilterNew));

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final projects = ref.watch(projectsProvider);
    final treePreferences = ref.watch(projectTreePreferencesProvider);
    final preferences = treePreferences.value ?? const ProjectTreePreferences();
    final showSavedFilters = preferences.showSavedFilters;
    final savedFiltersValue = ref.watch(savedFiltersProvider);
    final savedFilters = showSavedFilters
        ? savedFiltersValue.value ?? const <SavedFilterRef>[]
        : const <SavedFilterRef>[];
    final (favoritesLoaded, favoriteTaskCount) = ref.watch(
      favoriteTasksProvider.select(
        (tasks) => (tasks.hasValue || tasks.hasError, tasks.value?.length ?? 0),
      ),
    );
    final openTaskCounts = ref.watch(openTaskCountsProvider);
    // A link-share guest has its one project and no saved filters.
    final guest = ref.watch(activeAccountIsGuestProvider);
    final offline = ref.watch(offlineProvider.select((state) => state != null));
    final newProject = guest
        ? null
        : MainAction(
            icon: Icons.create_new_folder_outlined,
            label: l10n.projectNew,
            offlineReason: offline ? l10n.projectChangeNeedsConnection : null,
            onPressed: _createProject,
          );
    // The tree would otherwise show expanded for a moment, then collapse,
    // and be pushed down by the favourites above it and its rows' counts as
    // they arrive; an account with saved filters only would show the empty
    // state first.
    final ready =
        (treePreferences.hasValue || treePreferences.hasError) &&
        (!showSavedFilters ||
            savedFiltersValue.hasValue ||
            savedFiltersValue.hasError) &&
        favoritesLoaded &&
        (openTaskCounts.hasValue || openTaskCounts.hasError);
    return MainActionClaim(
      action: newProject,
      child: Scaffold(
        appBar: ReadableAppBar(
          maxWidth: ReadableWidth.list,
          title: ScreenTitle(l10n.tabProjects),
          actions: [
            const SearchButton(),
            // Refresh is in the menu, where it leaves the title room on a
            // narrow phone; pulling the list refreshes too.
            PopupMenuButton<_Action>(
              tooltip: l10n.moreActions,
              routeSettings: const RouteSettings(name: _menuRouteName),
              onOpened: () => _menuNavigator = Navigator.of(context),
              onCanceled: () => _menuNavigator = null,
              onSelected: (action) {
                _menuNavigator = null;
                switch (action) {
                  case _Action.refresh:
                    unawaited(refresh());
                  case _Action.newSavedFilter:
                    _createSavedFilter();
                  case _Action.toggleSavedFilters:
                    _save(
                      preferences.copyWith(showSavedFilters: !showSavedFilters),
                    );
                  case _Action.toggleArchived:
                    _save(
                      preferences.copyWith(
                        showArchived: !preferences.showArchived,
                      ),
                    );
                }
              },
              itemBuilder: (context) => [
                menuItem(
                  _Action.refresh,
                  label: l10n.refresh,
                  enabled: !refreshing,
                ),
                if (!guest) ...[
                  menuItem(_Action.newSavedFilter, label: l10n.savedFilterNew),
                  CheckedMenuItem(
                    value: _Action.toggleSavedFilters,
                    checked: showSavedFilters,
                    label: l10n.projectsShowSavedFilters,
                  ),
                ],
                CheckedMenuItem(
                  value: _Action.toggleArchived,
                  checked: preferences.showArchived,
                  label: l10n.projectsShowArchived,
                ),
              ],
            ),
            const AccountSwitcherButton(),
          ],
          bottom: const SyncProgressBar(),
        ),
        floatingActionButton: MainActionButton.unlessBesideRail(
          context,
          newProject,
        ),
        body: buildRefreshable(
          ready ? projects : const AsyncLoading<List<Project>>(),
          loadingLabel: l10n.projectsLoading,
          maxWidth: ReadableWidth.list,
          builder: (projects, notice) => _Sections(
            projects: projects,
            preferences: preferences,
            savedFilters: savedFilters,
            favoriteTaskCount: favoriteTaskCount,
            openTaskCounts: openTaskCounts.value ?? const {},
            notice: notice,
            selectedId: widget.selectedId,
            onOpen: _open,
            // Hidden filters leave it to the menu.
            onCreateSavedFilter: guest || !showSavedFilters
                ? null
                : _createSavedFilter,
            onToggle: (projectId) => _toggle(preferences, projectId),
            onExpand: _expand,
          ),
        ),
      ),
    );
  }
}

@immutable
final class _ProjectDrag {
  const new(this.projectId);

  final int projectId;
}

@immutable
sealed class _TreeDrop {
  const new();
}

/// Into the gap above the row at [rowIndex] (below the last row when it is
/// the row count), on the level of [depth], under [parentId] at [index] of
/// its children counted without the project.
final class _Gap extends _TreeDrop {
  const new({
    required this.rowIndex,
    required this.depth,
    required this.parentId,
    required this.index,
  });

  final int rowIndex;
  final int depth;
  final int parentId;
  final int index;

  @override
  bool operator ==(Object other) =>
      other is _Gap &&
      other.rowIndex == rowIndex &&
      other.depth == depth &&
      other.parentId == parentId &&
      other.index == index;

  @override
  int get hashCode => Object.hash(rowIndex, depth, parentId, index);
}

/// Onto the row at [rowIndex]: the last subproject of [projectId].
final class _Into extends _TreeDrop {
  const new({required this.rowIndex, required this.projectId});

  final int rowIndex;
  final int projectId;

  @override
  bool operator ==(Object other) =>
      other is _Into &&
      other.rowIndex == rowIndex &&
      other.projectId == projectId;

  @override
  int get hashCode => Object.hash(rowIndex, projectId);
}

class _Sections extends ConsumerStatefulWidget {
  const new({
    required this.projects,
    required this.preferences,
    required this.savedFilters,
    required this.favoriteTaskCount,
    required this.openTaskCounts,
    required this.notice,
    required this.selectedId,
    required this.onOpen,
    required this.onCreateSavedFilter,
    required this.onToggle,
    required this.onExpand,
  });

  final List<Project> projects;
  final ProjectTreePreferences preferences;
  final List<SavedFilterRef> savedFilters;

  /// The Favorites list shows while there is one, as on the server.
  final int favoriteTaskCount;

  /// By project id.
  final Map<int, int> openTaskCounts;
  final Widget? notice;
  final int? selectedId;
  final ValueChanged<int> onOpen;
  final VoidCallback? onCreateSavedFilter;
  final ValueChanged<int> onToggle;
  final ValueChanged<int> onExpand;

  @override
  ConsumerState<_Sections> createState() => _SectionsState();
}

class _SectionsState extends ConsumerState<_Sections> {
  /// The part of a row's height at its top and at its bottom that drops
  /// beside it; the middle drops into it.
  static const _edgeShare = 0.25;

  /// Below the tree while a project is held, to drop it on the top level.
  static const _dropRoom = 56.0;

  /// As [SectionCard] lays out its card and header.
  static const _cardMargin = EdgeInsets.symmetric(horizontal: 16);
  static const _cardHeaderPadding = EdgeInsetsDirectional.fromSTEB(
    20,
    16,
    20,
    4,
  );

  final GlobalKey _treeKey = GlobalKey();
  final _slots = <int, BuildContext>{};
  late final _edgeScroller = DragEdgeScroller(onScrolled: _followPointer);

  List<ProjectTreeRow> _rows = const [];
  ProjectTreeMoves _moves = ProjectTreeMoves(const [], all: const []);

  /// The held project and the parent it showed under when lifted.
  ({int projectId, int parentId})? _held;
  Offset? _pointer;
  var _overTree = false;
  ({_TreeDrop drop, ProjectMovePlan plan})? _target;
  MoveProject? _sending;
  var _landed = false;

  @override
  void didUpdateWidget(_Sections oldWidget) {
    super.didUpdateWidget(oldWidget);
    // A move the server took shows until the local write arrives.
    if (_landed && !identical(oldWidget.projects, widget.projects)) {
      _landed = false;
      _sending = null;
    }
    if (_held == null) return;
    // A sync may have moved or removed the held project; a removed row's
    // draggable is unmounted, and the finger's moves no longer reach the
    // tree. Otherwise rows may have shifted under the resting finger.
    // Checked once the tree is rebuilt.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final held = _held;
      if (!mounted || held == null) return;
      if (_showsWhereLifted(held)) {
        _followPointer();
      } else {
        _endDrag();
      }
    });
  }

  @override
  void dispose() {
    _edgeScroller.stop();
    super.dispose();
  }

  /// Sends one move at a time, showing it at once, faded until the server
  /// took it, then announcing [moved]; the subprojects of [expand] show. A
  /// move the server asks about first (`sendAskingAboutAccessLoss`) waits
  /// for the answer, and Cancel puts the project back without a word. A
  /// failure puts the project back and says why.
  Future<void> _send(
    MoveProject move, {
    required String moved,
    int? expand,
  }) async {
    final repository = ref.read(projectRepositoryProvider);
    if (repository == null) return;
    final l10n = context.l10n;
    if (_sending != null) {
      unawaited(HapticFeedback.heavyImpact());
      announce(context, l10n.projectMoveWait);
      return;
    }
    final messenger = ScaffoldMessenger.of(context);
    final project = _moves.projectOf(move.projectId);
    final parentChanged = move.parentProjectId != project?.parentProjectId;
    var projectsBefore = widget.projects;
    if (expand != null) widget.onExpand(expand);
    setState(() => _sending = move);
    try {
      final sent = await sendAskingAboutAccessLoss(
        context,
        project: project?.displayTitle(l10n) ?? l10n.projectUnknownTitle,
        send: (accessLoss) {
          // A sync during the question must not drop the faded move before
          // the answer is stored.
          projectsBefore = widget.projects;
          return repository.moveProject(
            move.projectId,
            position: move.position,
            parentProjectId: move.parentProjectId,
            accessLoss: accessLoss,
          );
        },
      );
      if (!mounted) return;
      if (!sent) {
        setState(() => _sending = null);
        return;
      }
      unawaited(HapticFeedback.selectionClick());
      announce(context, moved);
      if (identical(widget.projects, projectsBefore)) {
        _landed = true;
      } else {
        setState(() => _sending = null);
      }
    } on Object catch (error) {
      _log.warning('Moving a project failed: ${error.runtimeType}');
      unawaited(HapticFeedback.heavyImpact());
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              projectMoveFailureText(l10n, error, parentChanged: parentChanged),
            ),
          ),
        );
      if (mounted) setState(() => _sending = null);
    }
  }

  MoveProject? _planned(
    int projectId, {
    required int parentId,
    required int index,
  }) => switch (_moves.plan(projectId, parentId: parentId, index: index)) {
    final MoveProject move => move,
    _ => null,
  };

  void _refuse(ProjectMoveRefused refused) {
    unawaited(HapticFeedback.heavyImpact());
    final l10n = context.l10n;
    String parentTitle() =>
        _moves.projectOf(refused.parentId)?.displayTitle(l10n) ??
        l10n.projectUnknownTitle;
    final text = switch (refused.reason) {
      ProjectMoveRefusal.adminOnly => l10n.projectMoveAdminOnly,
      ProjectMoveRefusal.parentArchived => l10n.projectMoveArchived,
      ProjectMoveRefusal.parentReadOnly => l10n.projectMoveParentReadOnly(
        parentTitle(),
      ),
      ProjectMoveRefusal.parentAdminOnly => l10n.projectMoveParentAdminOnly(
        parentTitle(),
      ),
      ProjectMoveRefusal.noRoomAtTop => l10n.projectMoveNoRoomAtTop,
      ProjectMoveRefusal.notAllowed => null,
    };
    if (text == null) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  Map<CustomSemanticsAction, VoidCallback> _actionsFor(Project project) {
    final l10n = context.l10n;
    final moves = _moves;
    final parentId = moves.shownParentOf(project.id);
    final siblings = moves.childrenOf(parentId);
    final index = siblings.indexWhere((other) => other.id == project.id);
    final up = index > 0
        ? moves.plan(project.id, parentId: parentId, index: index - 1)
        : null;
    final down = index >= 0 && index < siblings.length - 1
        ? _planned(project.id, parentId: parentId, index: index + 1)
        : null;
    final parent = parentId == 0 ? null : moves.projectOf(parentId);
    final grandparentId = moves.shownParentOf(parentId);
    final out = parent == null
        ? null
        : _planned(
            project.id,
            parentId: grandparentId,
            index:
                moves
                    .childrenOf(grandparentId)
                    .indexWhere((other) => other.id == parentId) +
                1,
          );
    final previous = index > 0 ? siblings[index - 1] : null;
    final into = previous == null
        ? null
        : _planned(
            project.id,
            parentId: previous.id,
            index: moves.childrenOf(previous.id).length,
          );
    final parentTitle = parent?.displayTitle(l10n) ?? '';
    final previousTitle = previous?.displayTitle(l10n) ?? '';
    return {
      if (up case final MoveProject move)
        CustomSemanticsAction(label: l10n.moveUp): () =>
            unawaited(_send(move, moved: l10n.movedUp))
      else if (up case final ProjectMoveRefused refused
          when refused.reason == ProjectMoveRefusal.noRoomAtTop)
        CustomSemanticsAction(label: l10n.moveUp): () => _refuse(refused),
      if (down != null)
        CustomSemanticsAction(label: l10n.moveDown): () =>
            unawaited(_send(down, moved: l10n.movedDown)),
      if (out != null)
        CustomSemanticsAction(label: l10n.projectMoveOut(parentTitle)): () =>
            unawaited(_send(out, moved: l10n.projectMovedOut(parentTitle))),
      if (into != null && previous != null)
        CustomSemanticsAction(label: l10n.projectMoveInto(previousTitle)): () =>
            unawaited(
              _send(
                into,
                moved: l10n.projectMovedInto(previousTitle),
                expand: previous.id,
              ),
            ),
    };
  }

  String _movedBy(MoveProject move) {
    final l10n = context.l10n;
    final project = _moves.projectOf(move.projectId);
    if (project != null && move.parentProjectId == project.parentProjectId) {
      return move.position < project.position ? l10n.movedUp : l10n.movedDown;
    }
    return switch (_moves.projectOf(move.parentProjectId)) {
      final parent? => l10n.projectMovedInto(parent.displayTitle(l10n)),
      null => l10n.projectMovedToTopLevel,
    };
  }

  void _startDrag(int projectId) => setState(
    () => _held = (
      projectId: projectId,
      parentId: _moves.shownParentOf(projectId),
    ),
  );

  /// Whether the held project still shows under the parent it was lifted
  /// from; a sync may have moved or removed it.
  bool _showsWhereLifted(({int projectId, int parentId}) held) =>
      _moves.shows(held.projectId) &&
      _moves.shownParentOf(held.projectId) == held.parentId;

  void _endDrag() {
    _edgeScroller.stop();
    _pointer = null;
    // An accepted drop never calls the target's onLeave.
    _overTree = false;
    if (!mounted || (_held == null && _target == null)) return;
    setState(() {
      _held = null;
      _target = null;
    });
  }

  void _dragMoved(Offset pointer) {
    _pointer = pointer;
    _followPointer();
  }

  void _followPointer() {
    final pointer = _pointer;
    final held = _held?.projectId;
    if (!mounted || pointer == null || held == null) return;
    final inside = _treeKey.currentContext;
    final list = inside
        ?.findAncestorStateOfType<ScrollableState>()
        ?.context
        .findRenderObject();
    if (list is! RenderBox ||
        !list.hasSize ||
        !(list.localToGlobal(Offset.zero) & list.size).contains(pointer)) {
      _edgeScroller.stop();
      _setTarget(null);
      return;
    }
    _edgeScroller.follow(inside, pointer);
    // The floating button over the tree's end takes the pointer, and letting
    // go there drops nothing.
    if (!_overTree) {
      _setTarget(null);
      return;
    }
    final drop = switch (_dropAt(pointer, held)) {
      // Let go on or right around its own row, the project stays without a
      // refusal.
      _Into(:final projectId) ||
      _Gap(parentId: final projectId) when projectId == held => null,
      final drop => drop,
    };
    _setTarget(drop == null ? null : (drop: drop, plan: _planFor(drop, held)));
  }

  ProjectMovePlan _planFor(_TreeDrop drop, int held) => switch (drop) {
    _Gap(:final parentId, :final index) => _moves.plan(
      held,
      parentId: parentId,
      index: index,
    ),
    _Into(:final projectId) => _moves.plan(
      held,
      parentId: projectId,
      index: _moves
          .childrenOf(projectId)
          .where((project) => project.id != held)
          .length,
    ),
  };

  void _setTarget(({_TreeDrop drop, ProjectMovePlan plan})? target) {
    if (target == _target) return;
    setState(() => _target = target);
  }

  /// The drop under [pointer]: beside a row near its top or bottom edge,
  /// into it in the middle, and on the top level below the last row.
  /// Between two rows the level is the lower row's, or the upper row's
  /// after the last row of an open branch.
  _TreeDrop? _dropAt(Offset pointer, int held) {
    final rows = _rows;
    int? lastLaidOut;
    var lastBottom = 0.0;
    for (var index = 0; index < rows.length; index++) {
      final box = _slots[rows[index].node.project.id]?.findRenderObject();
      if (box is! RenderBox || !box.attached || !box.hasSize) continue;
      final top = box.localToGlobal(Offset.zero).dy;
      if (pointer.dy < top) return null;
      final height = box.size.height;
      if (pointer.dy < top + height) {
        final at = (pointer.dy - top) / height;
        if (at < _edgeShare) return _gapAbove(index, held);
        if (at > 1 - _edgeShare) return _gapBelow(index, held);
        return _Into(rowIndex: index, projectId: rows[index].node.project.id);
      }
      lastLaidOut = index;
      lastBottom = top + height;
    }
    // Over the saved filters below the room, nothing.
    if (lastLaidOut != rows.length - 1 || pointer.dy > lastBottom + _dropRoom) {
      return null;
    }
    return _Gap(
      rowIndex: rows.length,
      depth: 0,
      parentId: 0,
      index: _moves.childrenOf(0).where((project) => project.id != held).length,
    );
  }

  /// How many of [projectId]'s siblings, without the held project, come
  /// before it.
  int _siblingsBefore(int projectId, int held) {
    var count = 0;
    for (final sibling in _moves.childrenOf(_moves.shownParentOf(projectId))) {
      if (sibling.id == projectId) break;
      if (sibling.id != held) count++;
    }
    return count;
  }

  _Gap _gapAbove(int rowIndex, int held) {
    final row = _rows[rowIndex];
    final projectId = row.node.project.id;
    return _Gap(
      rowIndex: rowIndex,
      depth: row.depth,
      parentId: _moves.shownParentOf(projectId),
      index: _siblingsBefore(projectId, held),
    );
  }

  _Gap _gapBelow(int rowIndex, int held) {
    final row = _rows[rowIndex];
    final next = rowIndex + 1 < _rows.length ? _rows[rowIndex + 1] : null;
    if (next != null && next.depth >= row.depth) {
      return _gapAbove(rowIndex + 1, held);
    }
    final projectId = row.node.project.id;
    return _Gap(
      rowIndex: rowIndex + 1,
      depth: row.depth,
      parentId: _moves.shownParentOf(projectId),
      index: _siblingsBefore(projectId, held) + (projectId == held ? 0 : 1),
    );
  }

  /// Planned again on the tree as it is now, which a sync may have changed
  /// since the finger last moved.
  void _drop() {
    final held = _held;
    final drop = _target?.drop;
    _endDrag();
    if (held == null || drop == null || !_showsWhereLifted(held)) return;
    switch (_planFor(drop, held.projectId)) {
      case final MoveProject move:
        unawaited(
          _send(
            move,
            moved: _movedBy(move),
            expand: drop is _Into ? drop.projectId : null,
          ),
        );
      case final ProjectMoveRefused refused:
        _refuse(refused);
      case ProjectStays():
        break;
    }
  }

  Set<int> _subtreeRows(int? projectId) {
    if (projectId == null) return const {};
    final start = _rows.indexWhere((row) => row.node.project.id == projectId);
    if (start < 0) return const {};
    final depth = _rows[start].depth;
    return {
      start,
      for (
        var index = start + 1;
        index < _rows.length && _rows[index].depth > depth;
        index++
      )
        index,
    };
  }

  Widget _treeRow(
    BuildContext context,
    int index, {
    required double width,
    required Set<int> heldRows,
  }) {
    final row = _rows[index];
    final project = row.node.project;
    final preferences = widget.preferences;
    final archived = _moves.isArchived(project.id);
    final liftable =
        !archived && ProjectAccess.of(project).canReorder && _sending == null;
    final target = _target;
    final drop = target != null && target.plan is MoveProject
        ? target.drop
        : null;
    final projectRow = ProjectRow(
      project: project,
      openTaskCount: widget.openTaskCounts[project.id] ?? 0,
      depth: row.depth,
      childCount: row.node.children.length,
      expanded: !preferences.collapsed.contains(project.id),
      onToggleExpanded: () => widget.onToggle(project.id),
      onTap: () => widget.onOpen(project.id),
      actions: archived ? const {} : _actionsFor(project),
      selected: project.id == widget.selectedId,
    );
    return ReorderSlot<int>(
      key: ValueKey(('tree', project.id)),
      id: project.id,
      slots: _slots,
      held: heldRows.contains(index),
      lineAbove: switch (drop) {
        _Gap(:final rowIndex, :final depth) when rowIndex == index =>
          ProjectRow.indentOf(depth),
        _ => null,
      },
      lineBelow: switch (drop) {
        _Gap(:final rowIndex, :final depth)
            when rowIndex == _rows.length && index == _rows.length - 1 =>
          ProjectRow.indentOf(depth),
        _ => null,
      },
      dropsInto: drop is _Into && drop.rowIndex == index,
      // The server refuses to move an archived project or one the user may
      // only read, and a move waits for the one before.
      child: GestureDetector(
        onLongPress: liftable
            ? null
            : () => unawaited(HapticFeedback.heavyImpact()),
        excludeFromSemantics: true,
        child: LongPressDraggable<_ProjectDrag>(
          data: _ProjectDrag(project.id),
          maxSimultaneousDrags: liftable ? 1 : 0,
          dragAnchorStrategy: liftedAboveFinger,
          feedback: LiftedRows(
            width: width,
            child: ProjectRow(
              project: project,
              openTaskCount: widget.openTaskCounts[project.id] ?? 0,
              childCount: row.node.children.length,
              onTap: () {},
            ),
          ),
          onDragStarted: () => _startDrag(project.id),
          onDragUpdate: (details) => _dragMoved(details.globalPosition),
          onDragEnd: (_) => _endDrag(),
          // Unlike onDragEnd, also called once the draggable is unmounted.
          onDraggableCanceled: (_, _) {
            if (mounted) _endDrag();
          },
          child: LiftableRow(child: projectRow),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final sending = _sending;
    final projects = sending == null
        ? widget.projects
        : [for (final project in widget.projects) sending.applyTo(project)];
    final preferences = widget.preferences;
    final savedFilters = widget.savedFilters;
    final favouriteFilters = [
      for (final filter in savedFilters)
        if (filter.isFavorite) filter,
    ];
    final favourites = favouriteProjects(projects);
    final tree = buildProjectTree(
      projects,
      includeArchived: preferences.showArchived,
    );
    _moves = ProjectTreeMoves(tree, all: projects);
    final rows = _rows = flattenProjectTree(
      tree,
      collapsedIds: preferences.collapsed,
    );
    final hasFavourites =
        widget.favoriteTaskCount > 0 ||
        favouriteFilters.isNotEmpty ||
        favourites.isNotEmpty;
    if (rows.isEmpty && !hasFavourites && savedFilters.isEmpty) {
      return CenteredScrollView(
        header: widget.notice,
        maxWidth: ReadableWidth.list,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            EmptyState(
              icon: Icons.folder_open,
              title: l10n.projectsEmptyTitle,
              body: l10n.projectsEmptyBody,
            ),
            // Clear of the floating button.
            const SizedBox(height: 88),
          ],
        ),
      );
    }

    Widget filterRow(SavedFilterRef filter, String section) => SmartListRow(
      key: ValueKey((section, filter.projectId)),
      icon: Icons.filter_list,
      title: projectDisplayTitle(
        l10n,
        filter.title,
        projectId: filter.projectId,
      ),
      favorite: filter.isFavorite,
      selected: filter.projectId == widget.selectedId,
      onTap: () => widget.onOpen(filter.projectId),
    );

    final favouriteRows = [
      if (widget.favoriteTaskCount > 0)
        SmartListRow(
          key: const ValueKey('favorites'),
          icon: Icons.star_outline,
          title: l10n.projectsFavouriteTasks,
          subtitle: l10n.smartListOpenTaskCount(widget.favoriteTaskCount),
          selected: widget.selectedId == Project.favoritesId,
          onTap: () => widget.onOpen(Project.favoritesId),
        ),
      for (final filter in favouriteFilters) filterRow(filter, 'favourite'),
      for (final project in favourites)
        ProjectRow(
          key: ValueKey(('favourite', project.id)),
          project: project,
          openTaskCount: widget.openTaskCounts[project.id] ?? 0,
          selected: project.id == widget.selectedId,
          onTap: () => widget.onOpen(project.id),
        ),
    ];
    final filterRows = [
      for (final filter in savedFilters) filterRow(filter, 'filter'),
      if (widget.onCreateSavedFilter case final onCreateSavedFilter?)
        _NewSavedFilterRow(onTap: onCreateSavedFilter),
    ];
    final heldRows = {
      ..._subtreeRows(_held?.projectId),
      ..._subtreeRows(sending?.projectId),
    };
    // Keeps the column's offset across a tab switch, but not into another
    // account's tree.
    final accountId = ref.watch(
      accountsProvider.select((accounts) => accounts.value?.activeAccountId),
    );
    return ReadableWidth.builder(
      maxWidth: ReadableWidth.list,
      builder: (context, contentWidth, inset) => DragTarget<_ProjectDrag>(
        onAcceptWithDetails: (_) => _drop(),
        onMove: (_) => _overTree = true,
        onLeave: (_) {
          _overTree = false;
          _setTarget(null);
        },
        builder: (context, _, _) => CustomScrollView(
          key: PageStorageKey<(String, String?)>(('project tree', accountId)),
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverPadding(
              padding: EdgeInsets.symmetric(horizontal: inset),
              sliver: SliverMainAxisGroup(
                slivers: [
                  if (widget.notice case final notice?)
                    NoticeSliver(notice: notice),
                  if (hasFavourites)
                    SliverSectionCard(
                      title: l10n.projectsFavouritesHeading,
                      itemCount: favouriteRows.length,
                      itemBuilder: (context, index) => favouriteRows[index],
                    ),
                  if (rows.isNotEmpty)
                    SliverMainAxisGroup(
                      slivers: [
                        SliverToBoxAdapter(
                          child: ListSectionHeader(
                            title: l10n.projectsAllHeading,
                            padding: _cardHeaderPadding,
                          ),
                        ),
                        SliverPadding(
                          padding: _cardMargin,
                          sliver: SliverList.builder(
                            key: _treeKey,
                            itemCount: rows.length,
                            findChildIndexCallback: (key) {
                              if (key case ValueKey<(String, int)>(
                                value: (_, final id),
                              )) {
                                final index = rows.indexWhere(
                                  (row) => row.node.project.id == id,
                                );
                                return index < 0 ? null : index;
                              }
                              return null;
                            },
                            itemBuilder: (context, index) => SectionCardItem(
                              key: ValueKey((
                                'tree slot',
                                rows[index].node.project.id,
                              )),
                              first: index == 0,
                              last: index == rows.length - 1,
                              child: _treeRow(
                                context,
                                index,
                                width: contentWidth - _cardMargin.horizontal,
                                heldRows: heldRows,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  SliverToBoxAdapter(
                    child: SizedBox(height: _held == null ? 0 : _dropRoom),
                  ),
                  // Below the tree, which they would push down as they grow.
                  if (savedFilters.isNotEmpty)
                    SliverSectionCard(
                      title: l10n.savedFiltersHeading,
                      itemCount: filterRows.length,
                      itemBuilder: (context, index) => filterRows[index],
                    ),
                  // Room for the floating action button below the last row.
                  const SliverSafeArea(
                    top: false,
                    sliver: SliverToBoxAdapter(child: SizedBox(height: 88)),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _NewSavedFilterRow extends StatelessWidget {
  const new({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return ListTile(
      key: const ValueKey('new saved filter'),
      onTap: onTap,
      contentPadding: const EdgeInsetsDirectional.only(start: 16, end: 8),
      leading: ExcludeSemantics(child: Icon(Icons.add, color: colors.primary)),
      title: Text(
        context.l10n.savedFilterNew,
        style: TextStyle(color: colors.primary),
      ),
    );
  }
}
