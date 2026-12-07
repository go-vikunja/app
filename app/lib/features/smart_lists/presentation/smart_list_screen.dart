import 'dart:async';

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
import 'package:vikunja_mobile/core/auth/failed_without_token.dart';
import 'package:vikunja_mobile/core/repositories/repository_providers.dart';
import 'package:vikunja_mobile/core/repositories/saved_filter_repository_providers.dart';
import 'package:vikunja_mobile/core/repositories/task_lists.dart';
import 'package:vikunja_mobile/core/text/project_titles.dart';
import 'package:vikunja_mobile/core/time/clock_provider.dart';
import 'package:vikunja_mobile/core/time/clock_tick_provider.dart';
import 'package:vikunja_mobile/features/common/presentation/empty_state.dart';
import 'package:vikunja_mobile/features/common/presentation/list_note.dart';
import 'package:vikunja_mobile/features/common/presentation/menu_items.dart';
import 'package:vikunja_mobile/features/common/presentation/refreshable_list.dart';
import 'package:vikunja_mobile/features/common/presentation/screen_title.dart';
import 'package:vikunja_mobile/features/overview/application/due_date_groups.dart';
import 'package:vikunja_mobile/features/projects/application/projects_provider.dart';
import 'package:vikunja_mobile/features/projects/presentation/project_tree_column.dart';
import 'package:vikunja_mobile/features/smart_lists/application/quiet_download.dart';
import 'package:vikunja_mobile/features/smart_lists/application/smart_list_providers.dart';
import 'package:vikunja_mobile/features/smart_lists/presentation/due_sections_list.dart';
import 'package:vikunja_mobile/features/smart_lists/presentation/saved_filter_failure.dart';
import 'package:vikunja_mobile/features/sync/application/offline_state.dart';
import 'package:vikunja_mobile/features/sync/application/outbox_providers.dart';
import 'package:vikunja_mobile/features/sync/presentation/sync_progress_bar.dart';
import 'package:vikunja_mobile/features/tasks/application/minimum_priority_provider.dart';
import 'package:vikunja_mobile/features/tasks/application/new_task_offered.dart';
import 'package:vikunja_mobile/features/tasks/presentation/bulk_task_actions.dart';
import 'package:vikunja_mobile/features/tasks/presentation/confirm_dialog.dart';
import 'package:vikunja_mobile/features/tasks/presentation/create/new_task_sheet.dart';
import 'package:vikunja_mobile/features/tasks/presentation/favourite_button.dart';
import 'package:vikunja_mobile/features/tasks/presentation/relative_time.dart';
import 'package:vikunja_mobile/features/tasks/presentation/task_list_actions.dart';
import 'package:vikunja_mobile/features/tasks/presentation/task_selection.dart';

final _log = Logger('SmartList');

enum _Action { refresh, select, edit, delete }

/// A list that is no project, grouped by due date like the Overview: the
/// open favourite tasks from the local database (Favorites, -1), or a saved
/// filter's tasks (-2 and below), evaluated here from its stored
/// definition, or as of its last download where the device cannot (the
/// definition is unknown, the engine refuses it, or it needs a board). The
/// done tasks a saved filter matches follow in a Done section unless its
/// text leaves them out. A saved filter's star favourites it and its menu
/// edits and deletes it, online.
class SmartListScreen extends ConsumerStatefulWidget {
  const new({required this.pseudoProjectId, super.key});

  final int pseudoProjectId;

  @override
  ConsumerState<SmartListScreen> createState() => _SmartListScreenState();
}

class _SmartListScreenState extends ConsumerState<SmartListScreen>
    with
        RefreshableList<SmartListScreen>,
        TaskListActions<SmartListScreen>,
        TaskSelectionActions<SmartListScreen> {
  /// A filter's tasks older than this download again when it opens.
  static const _staleAfter = Duration(minutes: 5);

  QuietDownloads _quietDownloads = QuietDownloads.unopened;
  var _downloading = false;
  Object? _quietFailure;
  var _managing = false;

  bool get _isFavorites => widget.pseudoProjectId == Project.favoritesId;

  @override
  ProviderListenable<Object?> get repositoryProvider => taskRepositoryProvider;

  /// Favorites and a filter evaluated here are local; one sync run brings
  /// their changes.
  bool get _isLocal =>
      _isFavorites ||
      ref
              .read(savedFilterTasksProvider(widget.pseudoProjectId))
              .value
              ?.evaluation ==
          FilterEvaluation.local;

  @override
  Future<void>? startRefresh() {
    final repository = ref.read(taskRepositoryProvider);
    final load = _isLocal
        ? repository?.refreshOpenTasks()
        : repository?.refreshSavedFilter(
            widget.pseudoProjectId,
            inNewRun: true,
          );
    return load?.then((_) => _downloaded());
  }

  /// A refresh got through: the quiet download's failure no longer stands,
  /// nor the notice of the connection settings that stopped it.
  void _downloaded() {
    if (mounted && _quietFailure != null) {
      setState(() => _quietFailure = null);
    }
  }

  @override
  void onRepositoryReplaced() {
    super.onRepositoryReplaced();
    clearLeavingTasks();
    endSelection();
    _quietFailure = null;
  }

  /// One from the future was stamped before the clock was set back.
  bool _isStale(DateTime loadedAt) {
    final now = ref.read(clockProvider)();
    return loadedAt.isAfter(now) || now.difference(loadedAt) >= _staleAfter;
  }

  /// See [quietDownloadStep]. Decided in build, as the build reads the
  /// tasks: a page that covers the screen pauses that read until it shows
  /// again, and a download waits for it.
  void _downloadWhenNeeded(DateTime? loadedAt, {required bool listed}) {
    final step = quietDownloadStep(
      _quietDownloads,
      loaded: loadedAt != null,
      stale: loadedAt != null && _isStale(loadedAt),
      listed: listed,
      busy: _downloading || refreshing,
    );
    _quietDownloads = step.next;
    if (!step.start) return;
    // Within this build, so the empty state says so at once.
    _downloading = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_refreshQuietly());
    });
  }

  /// Back online, tasks missing or stale download again: the failure kept
  /// from offline would otherwise promise a download that never comes.
  void _downloadAfterReconnect() {
    if (_downloading || refreshing || _isLocal) return;
    final loadedAt = ref
        .read(savedFilterTasksProvider(widget.pseudoProjectId))
        .value
        ?.loadedAt;
    if (loadedAt != null && !_isStale(loadedAt)) return;
    if (loadedAt == null && _isGone(ref.read(savedFiltersProvider).value)) {
      return;
    }
    setState(() {
      _quietFailure = null;
      if (refreshFailure is NetworkFailure) clearRefreshFailure();
      _downloading = true;
    });
    unawaited(_refreshQuietly());
  }

  /// Offline the banner says so; a failure picks the words of a filter
  /// never downloaded, and one of the connection settings has a notice.
  Future<void> _refreshQuietly() async {
    _downloading = true;
    Object? failure;
    try {
      await ref
          .read(taskRepositoryProvider)
          ?.refreshSavedFilter(widget.pseudoProjectId);
    } on Object catch (error) {
      failure = error;
    }
    if (!mounted) return;
    setState(() {
      _downloading = false;
      _quietFailure = failure;
    });
  }

  SavedFilterRef? _filterIn(List<SavedFilterRef> filters) => filters
      .where((filter) => filter.projectId == widget.pseudoProjectId)
      .firstOrNull;

  /// No longer listed by the last sync: deleted on the web. Null [filters]
  /// are still loading.
  bool _isGone(List<SavedFilterRef>? filters) =>
      filters != null && _filterIn(filters) == null;

  /// The due sections and the Done section. A task marked done here keeps
  /// its place among the open ones while its Undo is offered.
  (List<DueSection>, List<Task>) _sections(
    SavedFilterTasks list,
    DateTime now,
  ) {
    if (!list.includesDone) {
      return (groupTasksByDueDate(withLeavingTasks(list.tasks), now), const []);
    }
    final open = withLeavingTasks([
      for (final task in list.tasks)
        if (!task.done) task,
    ]);
    final shown = {for (final task in open) task.id};
    return (
      groupTasksByDueDate(open, now),
      [
        for (final task in list.tasks)
          if (task.done && !shown.contains(task.id)) task,
      ],
    );
  }

  String _title(AppLocalizations l10n, List<SavedFilterRef>? filters) {
    if (_isFavorites) return l10n.projectFavouritesTitle;
    // Not the generic title for the moment the filters take to load.
    if (filters == null) return '';
    final filter = _filterIn(filters);
    if (filter == null) return l10n.savedFilterUnknownTitle;
    return projectDisplayTitle(l10n, filter.title, projectId: filter.projectId);
  }

  /// One change at a time, said in a snackbar once the server took it, or
  /// why it did not.
  Future<bool> _manage(String done, Future<void> Function() send) async {
    if (_managing) return false;
    final l10n = context.l10n;
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _managing = true);
    try {
      await send();
      unawaited(HapticFeedback.selectionClick());
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(done)));
      return true;
    } on Object catch (error) {
      _log.warning('Changing a saved filter failed: ${error.runtimeType}');
      unawaited(HapticFeedback.heavyImpact());
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(savedFilterFailureText(l10n, error, fromForm: false)),
          ),
        );
      return false;
    } finally {
      if (mounted) setState(() => _managing = false);
    }
  }

  Future<void> _toggleFavourite(SavedFilterRef filter) async {
    final repository = ref.read(savedFilterRepositoryProvider);
    if (repository == null) return;
    final l10n = context.l10n;
    final favourite = !filter.isFavorite;
    await _manage(
      favourite ? l10n.projectFavourited : l10n.projectUnfavourited,
      () => repository.setFavorite(filter.projectId, favorite: favourite),
    );
  }

  Future<void> _delete(SavedFilterRef filter) async {
    final repository = ref.read(savedFilterRepositoryProvider);
    if (repository == null) return;
    final l10n = context.l10n;
    final router = GoRouter.of(context);
    final confirmed = await confirmAdaptive(
      context,
      title: l10n.savedFilterDeleteTitle(
        projectDisplayTitle(l10n, filter.title, projectId: filter.projectId),
      ),
      body: l10n.savedFilterDeleteBody,
      confirmLabel: l10n.projectDelete,
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    final deleted = await _manage(
      l10n.savedFilterDeleted,
      () => repository.delete(filter.projectId),
    );
    if (deleted) router.go(AppRoutes.projects);
  }

  void _onAction(_Action action, SavedFilterRef? filter) {
    switch ((action, filter)) {
      case (_Action.refresh, _):
        unawaited(refresh());
      case (_Action.select, _):
        startSelection();
      case (_Action.edit, final filter?):
        unawaited(
          GoRouter.of(context)
              .push(AppRoutes.savedFilterEdit(filter.projectId)),
        );
      case (_Action.delete, final filter?):
        unawaited(_delete(filter));
      case (_Action.edit || _Action.delete, null):
        break;
    }
  }

  /// Refresh, and Select unless the filter is [gone]; for a saved filter
  /// its own actions too, Delete set apart.
  Widget _menu(
    AppLocalizations l10n,
    SavedFilterRef? filter, {
    required bool gone,
  }) {
    if (_managing) {
      return SizedBox.square(
        dimension: kMinInteractiveDimension,
        child: Center(
          child: SizedBox.square(
            dimension: 20,
            child: CircularProgressIndicator(
              strokeWidth: 2.5,
              semanticsLabel: l10n.projectSaving,
            ),
          ),
        ),
      );
    }
    return PopupMenuButton<_Action>(
      tooltip: l10n.moreActions,
      onSelected: (action) => _onAction(action, filter),
      itemBuilder: (context) => [
        // For whoever cannot pull the list, a screen reader among them.
        menuItem(
          _Action.refresh,
          icon: Icons.refresh,
          label: l10n.refresh,
          enabled: !refreshing,
        ),
        if (!gone)
          menuItem(
            _Action.select,
            icon: Icons.checklist,
            label: l10n.selectTasks,
          ),
        if (filter != null) ...[
          const PopupMenuDivider(),
          menuItem(
            _Action.edit,
            icon: Icons.edit_outlined,
            label: l10n.projectEdit,
          ),
          const PopupMenuDivider(),
          menuItem(
            _Action.delete,
            icon: Icons.delete_outline,
            label: l10n.projectDelete,
            color: Theme.of(context).colorScheme.error,
          ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final filters = _isFavorites ? null : ref.watch(savedFiltersProvider).value;
    if (!_isFavorites) {
      ref.listen(offlineProvider, (previous, next) {
        if (previous != null && next == null) _downloadAfterReconnect();
      });
    }
    final title = _title(l10n, filters);
    final gone = !_isFavorites && _isGone(filters);
    final list = _isFavorites
        ? ref
              .watch(favoriteTasksProvider)
              .whenData((tasks) => SavedFilterTasks(tasks: tasks))
        : ref.watch(savedFilterTasksProvider(widget.pseudoProjectId));
    if (list case AsyncData(:final value)
        when !_isFavorites && value.evaluation == FilterEvaluation.snapshot) {
      _downloadWhenNeeded(value.loadedAt, listed: !gone);
    }
    final listed = filters == null ? null : _filterIn(filters);
    final projects = ref.watch(projectsProvider).value ?? const <Project>[];
    final projectsById = {for (final project in projects) project.id: project};
    final now = ref.watch(clockTickProvider);
    final minimumPriority = ref.watch(minimumPriorityProvider);
    final pendingIds =
        ref.watch(pendingTaskIdsProvider).unwrapPrevious().value ?? const {};
    final offline = ref.watch(offlineProvider) != null;
    final downloadFailure = refreshFailure ?? _quietFailure;
    final selectable = [
      for (final task in list.value?.tasks ?? const <Task>[])
        if (taskChangeable(task, projectsById)) task,
    ];
    final selectableIds = {for (final task in selectable) task.id};

    final offersNewTask = ref.watch(newTaskOfferedProvider) != false;
    final newTask = selecting || !offersNewTask
        ? null
        : MainAction(
            icon: Icons.add,
            label: l10n.newTask,
            onPressed: () => unawaited(showNewTaskSheet(context)),
          );
    return selectionBackHandler(
      child: MainActionClaim(
        action: newTask,
        child: Scaffold(
          appBar: selecting
              ? selectionBar(selectable, bottom: const SyncProgressBar())
              : ReadableAppBar(
                  maxWidth: ReadableWidth.list,
                  // The tree beside it is where to go next; back still goes
                  // back.
                  automaticallyImplyLeading: !ProjectTreeColumnScope.shownOf(
                    context,
                  ),
                  title: ScreenTitle(title),
                  actions: [
                    if (listed != null)
                      AppBarFavouriteStar(
                        label: l10n.savedFilterFavouriteLabel,
                        isFavorite: listed.isFavorite,
                        onPressed: _managing
                            ? null
                            : () => unawaited(_toggleFavourite(listed)),
                      ),
                    _menu(l10n, listed, gone: gone),
                  ],
                  bottom: const SyncProgressBar(),
                ),
          bottomNavigationBar: selecting
              ? selectionActionBar(selectable)
              : null,
          floatingActionButton: MainActionButton.unlessBesideRail(
            context,
            newTask,
          ),
          body: buildRefreshable(
            list,
            loadingLabel: l10n.projectTasksLoading,
            quietFailure: downloadFailure,
            maxWidth: ReadableWidth.list,
            builder: (value, notice) {
              final loadedAt = value.loadedAt;
              final local = value.evaluation == FilterEvaluation.local;
              final (sections, doneTasks) = _sections(value, now);
              final nothingMatches = value.includesDone
                  ? EmptyState(
                      icon: Icons.filter_alt_outlined,
                      title: l10n.savedFilterNoMatchesTitle,
                      body: l10n.savedFilterNoMatchesBody(title),
                    )
                  : EmptyState(
                      icon: Icons.task_alt,
                      title: l10n.overviewEmptyTitle,
                      body: l10n.overviewFilterEmptyBody(title),
                    );
              return DueSectionsList(
                sections: sections,
                doneTasks: doneTasks,
                doneNote: value.omitsDoneTasks
                    ? l10n.savedFilterDoneLimited(SavedFilterTasks.doneLimit)
                    : null,
                projectsById: projectsById,
                pendingIds: pendingIds,
                now: now,
                minimumPriority: minimumPriority,
                header: stackedNotes([
                  ?notice,
                  if (!local && loadedAt != null)
                    ListNote(
                      icon: Icons.filter_list,
                      text: l10n.smartListFilterNotice(
                        formatRelativeTime(
                          l10n,
                          // The tick may lag behind a download just finished.
                          loadedAt.isAfter(now) ? now : loadedAt,
                          now: now,
                        ),
                      ),
                    ),
                ]),
                emptyState: switch ((_isFavorites, loadedAt)) {
                  (true, _) => EmptyState(
                    icon: Icons.star_outline,
                    title: l10n.favoritesEmptyTitle,
                    body: l10n.favoritesEmptyBody,
                  ),
                  _ when local => nothingMatches,
                  (false, null) when gone => EmptyState(
                    icon: Icons.filter_list_off,
                    title: l10n.smartListFilterGoneTitle,
                    body: l10n.smartListFilterGoneBody,
                  ),
                  (false, null)
                      when offline || failedAsOutage(downloadFailure) =>
                    EmptyState(
                      icon: Icons.cloud_download_outlined,
                      title: l10n.overviewFilterNotLoadedTitle,
                      body: l10n.smartListFilterNotLoadedBody(title),
                    ),
                  (false, null) when downloadFailure != null => EmptyState(
                    icon: Icons.cloud_off_outlined,
                    title: l10n.smartListFilterDownloadFailedTitle,
                    body: l10n.smartListFilterDownloadFailedBody(title),
                  ),
                  // A download runs or has just finished, its tasks about to
                  // show; without one, this build started one.
                  (false, null) => EmptyState(
                    icon: Icons.cloud_download_outlined,
                    title: l10n.smartListFilterDownloadingTitle,
                    body: l10n.smartListFilterDownloadingBody(title),
                  ),
                  (false, _) => nothingMatches,
                },
                onDoneChanged: (task, {required done}) =>
                    unawaited(setTaskDone(task, done: done)),
                onFavoriteChanged: (task, {required favorite}) =>
                    unawaited(setTaskFavorite(task, favorite: favorite)),
                onDueDate: (task) => unawaited(changeTaskDueDate(task)),
                onSelect: startSelection,
                selection: (task) => rowSelection(
                  task,
                  changeable: selectableIds.contains(task.id),
                ),
                onReschedule: selecting
                    ? null
                    : (tasks) => unawaited(
                        rescheduleTasks(
                          context,
                          ref,
                          tasks,
                          title: l10n.overdueRescheduleTitle(tasks.length),
                        ),
                      ),
                changeable: (task) => taskChangeable(task, projectsById),
              );
            },
          ),
        ),
      ),
    );
  }
}
