import 'dart:math' as math;

import 'package:flutter/foundation.dart' show immutable;
import 'package:material_ui/material_ui.dart' show Color;
import 'package:vikunja_domain/vikunja_domain.dart';
import 'package:vikunja_logic/vikunja_logic.dart';
import 'package:vikunja_mobile/app/l10n/l10n.dart';
import 'package:vikunja_mobile/app/theme/legible_color.dart';
import 'package:vikunja_mobile/core/auth/account_registry.dart';
import 'package:vikunja_mobile/core/auth/account_title.dart';
import 'package:vikunja_mobile/core/db/app_database.dart';
import 'package:vikunja_mobile/core/filters/local_filters.dart';
import 'package:vikunja_mobile/core/links/widget_link.dart';
import 'package:vikunja_mobile/core/repositories/list_preferences.dart';
import 'package:vikunja_mobile/core/repositories/local/local_list_preferences.dart';
import 'package:vikunja_mobile/core/repositories/task_lists.dart';
import 'package:vikunja_mobile/core/settings/user_settings_json.dart';
import 'package:vikunja_mobile/core/sync/archived_projects.dart';
import 'package:vikunja_mobile/core/sync/saved_filters.dart';
import 'package:vikunja_mobile/core/sync/sync_checkpoint.dart';
import 'package:vikunja_mobile/core/text/project_titles.dart';
import 'package:vikunja_mobile/core/text/title_order.dart';
import 'package:vikunja_mobile/core/widgets/widget_catalog.dart';
import 'package:vikunja_mobile/core/widgets/widget_config.dart';
import 'package:vikunja_mobile/core/widgets/widget_snapshot.dart';
import 'package:vikunja_mobile/core/widgets/widget_texts.dart';
import 'package:vikunja_mobile/features/overview/application/due_date_groups.dart';
import 'package:vikunja_mobile/features/projects/application/project_access.dart';
import 'package:vikunja_mobile/features/projects/application/project_list_model.dart';
import 'package:vikunja_mobile/features/projects/application/project_tree.dart';
import 'package:vikunja_mobile/features/tasks/application/default_project.dart';
import 'package:vikunja_mobile/features/tasks/application/display_settings.dart';
import 'package:vikunja_mobile/features/tasks/presentation/moment_formatter.dart';
import 'package:vikunja_mobile/features/tasks/presentation/task_meta.dart';

/// The account a build is for, as the registry knows it.
@immutable
final class WidgetAccount {
  const new({
    required this.id,
    required this.title,
    required this.host,
    required this.isGuest,
    required this.sessionEnded,
    required this.supportsV2,
    this.serverVersion,
    this.showsAccount = false,
    this.endedOnDevice = false,
  });

  /// [showsAccount] while more than one account is signed in.
  factory of(RegisteredAccount entry, {required bool showsAccount}) =>
      WidgetAccount(
        id: entry.id,
        title: accountTitle(entry.account),
        host: entry.account.serverRoot.host,
        isGuest: entry.account.isLinkShare,
        sessionEnded: entry.account.needsReauth,
        supportsV2: entry.connection.apiVersions.contains(ApiVersion.v2),
        serverVersion: entry.connection.info.version,
        showsAccount: showsAccount,
      );

  final String id;
  final String title;
  final String host;
  final bool isGuest;
  final bool sessionEnded;
  final bool supportsV2;

  /// Null when the app cannot read it.
  final ServerVersion? serverVersion;
  final bool showsAccount;

  /// The session's open end happened on this device, not on the server;
  /// read from its record, which the registry does not hold.
  final bool endedOnDevice;

  WidgetAccount withEndedOnDevice({required bool endedOnDevice}) =>
      WidgetAccount(
        id: id,
        title: title,
        host: host,
        isGuest: isGuest,
        sessionEnded: sessionEnded,
        supportsV2: supportsV2,
        serverVersion: serverVersion,
        showsAccount: showsAccount,
        endedOnDevice: endedOnDevice,
      );

  WidgetSnapshotState get state => switch ((sessionEnded, isGuest)) {
    (false, _) => WidgetSnapshotState.ok,
    (true, false) => WidgetSnapshotState.needsReauth,
    (true, true) => WidgetSnapshotState.guestEnded,
  };

  @override
  bool operator ==(Object other) =>
      other is WidgetAccount &&
      other.id == id &&
      other.title == title &&
      other.host == host &&
      other.isGuest == isGuest &&
      other.sessionEnded == sessionEnded &&
      other.supportsV2 == supportsV2 &&
      other.serverVersion == serverVersion &&
      other.showsAccount == showsAccount &&
      other.endedOnDevice == endedOnDevice;

  @override
  int get hashCode => Object.hash(
    id,
    title,
    host,
    isGuest,
    sessionEnded,
    supportsV2,
    serverVersion,
    showsAccount,
    endedOnDevice,
  );
}

/// `showsTaskTitles` as the device's privacy setting was when built.
typedef WidgetBuild = ({
  Map<String, WidgetSnapshot> snapshots,
  WidgetCatalog? catalog,
  bool showsTaskTitles,
});

/// The widgets' content of one account, from its database at one instant,
/// with the account's own display settings: the same sources, order,
/// permissions and texts as the app's screens. Headless: nothing here
/// needs a widget tree. Without `showTaskTitles` (a device privacy
/// setting) a list carries its title and count but no rows, so no task
/// title and no Done reach the home screen. Every link carries the
/// install's widget-link key when there is one.
final class WidgetSnapshotBuilder {
  new({
    required this._db,
    required this._texts,
    this._showTaskTitles = true,
    this._linkKey,
    this._joinsEndValidity = true,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final AppDatabase _db;
  final WidgetTexts _texts;
  final bool _showTaskTitles;
  final bool _joinsEndValidity;
  final String? _linkKey;
  final DateTime Function() _now;

  /// The snapshots of [kinds] by key, and the account's catalog when
  /// [withCatalog]; the database is read once for all of them.
  Future<WidgetBuild> build(
    WidgetAccount account,
    Iterable<WidgetKind> kinds, {
    bool withCatalog = true,
  }) async {
    final build = await _AccountBuild.load(
      _db,
      _texts,
      account,
      _now(),
      showTaskTitles: _showTaskTitles,
      linkKey: _linkKey,
      joinsEndValidity: _joinsEndValidity,
    );
    return (
      snapshots: {
        for (final kind in kinds.toSet())
          snapshotKey(account.id, kind): await build.snapshot(kind),
      },
      catalog: withCatalog ? build.catalog() : null,
      showsTaskTitles: _showTaskTitles,
    );
  }
}

/// What a widget of a signed-out or removed account shows until it is set
/// up again; no row, no title of the account's.
WidgetSnapshot removedAccountSnapshot(
  String key, {
  required String accountId,
  required AppLocalizations l10n,
  required DateTime now,
}) => WidgetSnapshot(
  key: key,
  accountId: accountId,
  state: WidgetSnapshotState.accountRemoved,
  title: l10n.widgetAccountRemovedTitle,
  generatedAt: now,
  validUntil: now.add(const Duration(days: 3650)),
  message: WidgetText(
    l10n.widgetAccountRemovedTitle,
    body: l10n.widgetChooseAnotherList,
  ),
  messageLink: const WidgetOpenLink().toUri().toString(),
);

final class _AccountBuild {
  new _({
    required this.db,
    required this.texts,
    required this.account,
    required this.now,
    required this.projects,
    required this.labels,
    required this.state,
    required this.settings,
    required this.showTaskTitles,
    required this.linkKey,
    required this.joinsEndValidity,
  }) : projectsById = {for (final project in projects) project.id: project},
       archived = archivedProjectIds(projects).toSet(),
       formatter = texts.formatter(DisplaySettings.from(settings)),
       filters = LocalFilters(
         db,
         now: () => now,
         serverVersion: account.serverVersion,
       );

  static Future<_AccountBuild> load(
    AppDatabase db,
    WidgetTexts texts,
    WidgetAccount account,
    DateTime now, {
    required bool showTaskTitles,
    required String? linkKey,
    required bool joinsEndValidity,
  }) async {
    final state = await db.syncStateDao.readAll();
    return _AccountBuild._(
      db: db,
      texts: texts,
      account: account,
      now: now,
      projects: await db.projectsDao.loadAll(),
      labels: await db.labelsDao.loadAll(),
      state: state,
      settings: decodeUserSettings(state[SyncStateKeys.userSettings]),
      showTaskTitles: showTaskTitles,
      linkKey: linkKey,
      joinsEndValidity: joinsEndValidity,
    );
  }

  final AppDatabase db;
  final WidgetTexts texts;
  final WidgetAccount account;
  final DateTime now;
  final List<Project> projects;
  final List<Label> labels;
  final Map<String, String> state;
  final UserSettings settings;
  final bool showTaskTitles;
  final String? linkKey;
  final bool joinsEndValidity;
  final Map<int, Project> projectsById;
  final Set<int> archived;
  final MomentFormatter formatter;
  final LocalFilters filters;

  AppLocalizations get l10n => texts.l10n;

  late final Future<List<Task>> activeOpenTasks = db.tasksDao
      .loadActiveOpenTasks();

  late final bool canAddTasks =
      defaultProjectFor(
        projects,
        defaultProjectId: settings.defaultProjectId,
      ) !=
      null;

  Future<WidgetSnapshot> snapshot(WidgetKind kind) async => switch (kind) {
    TodayKind() => await _today(kind),
    UpcomingKind(:final days) => _list(
      kind,
      title: l10n.widgetUpcomingTitle(days),
      tasks: await _upcoming(days),
      empty: WidgetText(l10n.upcomingEmptyRangeTitle),
      joining: await _intoUpcoming(days),
    ),
    OverdueKind() => _list(
      kind,
      title: l10n.sectionOverdue,
      tasks: [
        for (final task in await activeOpenTasks)
          if (task.isOverdue(now)) task,
      ],
      empty: WidgetText(l10n.widgetOverdueEmptyTitle),
      joining: _byInstant([
        for (final task in await activeOpenTasks)
          if (task.dueDate case final due? when due.isAfter(now)) (task, due),
      ]),
    ),
    ProjectTasksKind(:final projectId) => await _project(kind, projectId),
    LabelTasksKind(:final labelId) => await _label(kind, labelId),
    FavoritesKind() => _list(
      kind,
      title: l10n.projectFavouritesTitle,
      tasks: await db.tasksDao.loadFavoriteTasks(),
      empty: WidgetText(
        l10n.favoritesEmptyTitle,
        body: l10n.favoritesEmptyBody,
      ),
    ),
    SavedFilterKind() => await _savedFilter(kind),
    QuickAddKind() => _quickAdd(kind),
  };

  /// The Overview's source (its saved filter, else every open task outside
  /// archived projects), then its overdue and today sections.
  Future<WidgetSnapshot> _today(WidgetKind kind) async {
    final filter = overviewFilterIn(state);
    final tasks = filter == null
        ? await activeOpenTasks
        : await _openTasksOfSavedFilter(filter);
    return _list(
      kind,
      title: l10n.sectionToday,
      tasks: [
        for (final section in groupTasksByDueDate(tasks ?? const [], now))
          if (section.group == DueGroup.overdue ||
              section.group == DueGroup.today)
            ...section.tasks,
      ],
      empty: filter != null && tasks == null
          ? WidgetText(
              l10n.overviewFilterNotDownloadedTitle,
              body: l10n.overviewFilterNotLoadedBody(
                projectDisplayTitle(
                  l10n,
                  filter.title,
                  projectId: filter.projectId,
                ),
              ),
            )
          : WidgetText(
              l10n.overviewEmptyTitle,
              body: l10n.widgetTodayEmptyBody,
            ),
    );
  }

  Future<List<Task>> _upcoming(int days) async {
    final selection = selectUpcoming(
      await activeOpenTasks,
      range: DateRange(from: now, to: _upcomingEnd(days)),
      now: now,
      showOverdue: true,
      showWithoutDueDate: false,
    );
    return [...selection.overdue, ...selection.inRange];
  }

  DateTime _upcomingEnd(int days) => evaluateDatemath('now+${days}d', now);

  /// The open tasks beyond the range, each with when it comes within [days]
  /// of the clock: its due date that many days earlier, on the wall clock
  /// the range is measured by.
  Future<List<_Join>> _intoUpcoming(int days) async {
    final end = _upcomingEnd(days);
    return _byInstant([
      for (final task in await activeOpenTasks)
        if (task.dueDate case final due? when !due.isBefore(end))
          (
            task,
            evaluateDatemath(
              'now-${days}d',
              now.isUtc ? due.toUtc() : due.toLocal(),
            ),
          ),
    ]);
  }

  /// The joins after now, the earliest first.
  List<_Join> _byInstant(Iterable<_Join> joins) => [
    for (final join in joins)
      if (join.$2.isAfter(now)) join,
  ]..sort((a, b) => a.$2.compareTo(b.$2));

  /// The project's first list view, in its filter and the sort the user
  /// left it in, the open top-level rows, with those of subprojects where
  /// it includes them; a project without a list view lists its open tasks.
  Future<WidgetSnapshot> _project(WidgetKind kind, int projectId) async {
    final project = projectsById[projectId];
    if (project == null) return _gone(kind, l10n.projectGoneTitle);
    final view = shownViewsOf(project)
        .where((view) => view.kind == ProjectViewKind.list)
        .firstOrNull;
    final viewId = view?.id ?? 0;
    final subprojectIds = view != null && view.includesSubprojects
        ? listedSubprojectIds(projects, projectId)
        : const <int>{};
    final source = await db.tasksDao.loadProjectList(
      projectId,
      viewId: viewId,
      includeDone: false,
      subprojectIds: subprojectIds,
      matchingIds: await filters.matchingInProject(
        projectId,
        view?.filter,
        timezoneSetting: settings.timezone,
        subprojectIds: subprojectIds,
      ),
    );
    final preferences = await LocalListPreferences(db)
        .watchView(listKeyFor(projectId: projectId, viewId: viewId))
        .first;
    final model = buildProjectListModel(
      source,
      kind: classifyViewFilter(view?.filter),
      preferences: preferences.copyWith(showDone: false),
    );
    final canAdd =
        !archived.contains(projectId) && ProjectAccess.of(project).canAddTasks;
    return _list(
      kind,
      title: project.displayTitle(l10n),
      tasks: [
        for (final row in model.rows)
          if (row.depth == 0 && !row.task.done) row.task,
      ],
      empty: WidgetText(l10n.projectTasksEmptyTitle),
      listProjectId: projectId,
      newTaskProjectId: canAdd ? projectId : null,
    );
  }

  /// A widget set up for a label created here follows it to its server id.
  Future<WidgetSnapshot> _label(WidgetKind kind, int configuredId) async {
    final labelId = await db.labelsDao.resolveId(configuredId);
    final label = labels.where((label) => label.id == labelId).firstOrNull;
    if (label == null) return _gone(kind, l10n.labelTasksGoneTitle);
    final ids = await filters.matchingForSavedFilter(
      SavedFilterDefinition(
        filter: ViewFilter(filter: 'done = false && labels in $labelId'),
      ),
      timezoneSetting: '',
      openOnly: true,
    );
    return _list(
      kind,
      title: label.title,
      tasks: await db.tasksDao.loadOpenTasksAmong(ids ?? const {}),
      empty: WidgetText(
        l10n.labelTasksEmptyTitle,
        body: l10n.labelTasksEmptyBody(label.title),
      ),
    );
  }

  /// A guest has none.
  Future<WidgetSnapshot> _savedFilter(SavedFilterKind kind) async {
    final filter = account.isGuest
        ? null
        : savedFilterIn(state, kind.pseudoProjectId);
    if (filter == null) return _gone(kind, l10n.smartListFilterGoneTitle);
    final title = projectDisplayTitle(
      l10n,
      filter.title,
      projectId: filter.projectId,
    );
    final tasks = await _openTasksOfSavedFilter(filter);
    return _list(
      kind,
      title: title,
      tasks: tasks ?? const [],
      empty: tasks == null
          ? WidgetText(l10n.overviewFilterNotDownloadedTitle)
          : WidgetText(
              l10n.projectTasksEmptyTitle,
              body: l10n.overviewFilterEmptyBody(title),
            ),
    );
  }

  /// Evaluated here when the device can, else what the sync downloaded or,
  /// until it has, what the filter's page did; null before any download.
  Future<List<Task>?> _openTasksOfSavedFilter(SavedFilterRef filter) async {
    final definition = filter.definition;
    if (definition == null || !evaluatesLocally(definition)) {
      for (final key in [
        shownFilterSnapshotKey(filter.projectId),
        savedFilterSnapshotKey(filter.projectId),
      ]) {
        final list = await db.tasksDao.loadOpenTasksInList(key);
        if (list.loadedAt != null) return list.tasks;
      }
      return null;
    }
    final ids = await filters.matchingForSavedFilter(
      definition,
      timezoneSetting: settings.timezone,
      openOnly: true,
    );
    return await db.tasksDao.loadOpenTasksAmong(ids ?? const {});
  }

  WidgetSnapshot _quickAdd(WidgetKind kind) => WidgetSnapshot(
    key: snapshotKey(account.id, kind),
    accountId: account.id,
    state: account.state,
    title: l10n.newTask,
    subtitle: _subtitle,
    generatedAt: now,
    validUntil: nextLocalMidnight(now),
    message: _sessionMessage,
    messageLink: _sessionMessageLink,
    empty: canAddTasks
        ? null
        : WidgetText(
            account.isGuest
                ? l10n.newTaskNoProjectGuest
                : l10n.newTaskNoProjectError,
          ),
    newTaskLink: canAddTasks ? _newTaskLink(null) : null,
    newTaskLabel: l10n.newTask,
  );

  /// [joining] are the tasks that join a list whose members depend on the
  /// clock, the earliest first. Where [joinsEndValidity], the snapshot is
  /// valid until the first joins at the latest, as the widget worker or the
  /// running app writes it again then; the count changes too, so this holds
  /// while task titles are hidden as well. Elsewhere (iOS) it carries those
  /// that join before midnight, as rows shown from then while there is room
  /// and in the count of each timeline entry.
  WidgetSnapshot _list(
    WidgetKind kind, {
    required String title,
    required List<Task> tasks,
    required WidgetText empty,
    int? listProjectId,
    int? newTaskProjectId,
    List<_Join> joining = const [],
  }) {
    final current = [
      if (showTaskTitles)
        for (final task in tasks.take(WidgetSnapshot.maxRows))
          _row(task, listProjectId: listProjectId),
    ];
    final midnight = nextLocalMidnight(now);
    final nextJoinAt = joining.firstOrNull?.$2;
    final validUntil =
        joinsEndValidity && nextJoinAt != null && nextJoinAt.isBefore(midnight)
        ? nextJoinAt
        : midnight;
    final joins = joinsEndValidity
        ? const <_Join>[]
        : [
            for (final join in joining)
              if (join.$2.isBefore(midnight)) join,
          ];
    final rows = [
      ...current,
      if (showTaskTitles)
        for (final (task, at) in joins.take(
          WidgetSnapshot.maxRows - current.length,
        ))
          _row(task, listProjectId: listProjectId, showsFrom: at),
    ];
    final more = tasks.length - current.length;
    return WidgetSnapshot(
      key: snapshotKey(account.id, kind),
      accountId: account.id,
      state: account.state,
      title: title,
      subtitle: _subtitle,
      generatedAt: now,
      validUntil: validUntil,
      changesAt: {
        for (final row in rows)
          if (row.dueAt case final due?
              when row.tone == WidgetDueTone.today &&
                  due.isAfter(now) &&
                  due.isBefore(validUntil))
            due,
      }.toList()..sort(),
      rows: rows,
      total: tasks.length,
      moreLabel: more > 0 && showTaskTitles ? l10n.widgetMoreTasks(more) : null,
      countLabel: l10n.widgetTaskCount(tasks.length),
      // Both renderers show this text in place of the rows.
      empty: showTaskTitles || tasks.isEmpty
          ? empty
          : WidgetText(
              l10n.widgetTaskCount(tasks.length),
              body: tasks.length == 1
                  ? l10n.widgetTitleHiddenHint
                  : l10n.widgetTitlesHiddenHint(tasks.length),
            ),
      message: _sessionMessage,
      messageLink: _sessionMessageLink,
      link: kind.listLink(account.id)?.withLinkKey(linkKey).toUri().toString(),
      newTaskLink: canAddTasks
          ? _newTaskLink(listProjectId == null ? null : newTaskProjectId)
          : null,
      newTaskLabel: l10n.newTask,
      staleNotice: l10n.widgetStaleNotice,
      joinsAt: [for (final (_, at) in joins) at],
      counts: joinsEndValidity
          ? const []
          : _countTexts(
              from: math.max(0, tasks.length - 2 * rows.length),
              to: tasks.length + joins.length,
            ),
    );
  }

  /// From the fewest an entry may count, after a Done tap on every row, and
  /// "+N more" beside every row it may show, to the most, after every join.
  List<WidgetCountText> _countTexts({required int from, required int to}) => [
    for (var count = from; count <= to; count++)
      WidgetCountText(
        count: count,
        label: l10n.widgetTaskCount(count),
        more: count > 0 ? l10n.widgetMoreTasks(count) : null,
        empty: showTaskTitles || count == 0
            ? null
            : WidgetText(
                l10n.widgetTaskCount(count),
                body: count == 1
                    ? l10n.widgetTitleHiddenHint
                    : l10n.widgetTitlesHiddenHint(count),
              ),
      ),
  ];

  WidgetSnapshot _gone(WidgetKind kind, String title) => WidgetSnapshot(
    key: snapshotKey(account.id, kind),
    accountId: account.id,
    state: WidgetSnapshotState.gone,
    title: title,
    subtitle: _subtitle,
    generatedAt: now,
    validUntil: nextLocalMidnight(now),
    message: WidgetText(title, body: l10n.widgetChooseAnotherList),
    messageLink: WidgetOpenLink(
      accountId: account.id,
      linkKey: linkKey,
    ).toUri().toString(),
  );

  WidgetRow _row(Task task, {int? listProjectId, DateTime? showsFrom}) {
    final project = projectsById[task.projectId];
    final color = _color(project?.hexColor);
    final due = task.dueDate;
    final dueLabel = due == null
        ? null
        : texts.dueLabel(due, now: now, formatter: formatter);
    final absoluteDueLabel = due == null
        ? null
        : texts.absoluteDueLabel(due, now: now, formatter: formatter);
    final tone = texts.tone(task, now);
    final priority =
        PriorityFlag.showsOnRow(
          task,
          minimumPriority: settings.effectiveMinimumPriority,
        )
        ? texts.priority(task.priority)
        : null;
    final projectTitle = project != null && task.projectId != listProjectId
        ? project.displayTitle(l10n)
        : null;
    String semantics(String? shownDue, {required bool overdue}) => [
      task.title,
      ?projectTitle,
      if (shownDue != null && overdue)
        l10n.taskOverdueSemantics(shownDue)
      else if (shownDue != null)
        l10n.taskDueSemantics(shownDue),
      if (priority != null) l10n.prioritySemantics(priority),
    ].join('\n');
    return WidgetRow(
      taskId: task.id,
      title: task.title,
      showsFrom: showsFrom,
      dueLabel: dueLabel,
      absoluteDueLabel: absoluteDueLabel,
      dueAt: due,
      tone: tone,
      priorityLabel: priority,
      priorityLevel: priority == null ? null : task.priority.value,
      projectTitle: projectTitle,
      projectColor: color,
      projectColorLight: _drawnOn(color, _widgetBackgroundLight),
      projectColorDark: _drawnOn(color, _widgetBackgroundDark),
      canDone:
          project != null &&
          !archived.contains(project.id) &&
          ProjectAccess.of(project).canChangeTasks,
      semanticsLabel: semantics(
        dueLabel,
        overdue: tone == WidgetDueTone.overdue,
      ),
      overdueSemanticsLabel: tone == WidgetDueTone.today
          ? semantics(dueLabel, overdue: true)
          : null,
      absoluteSemanticsLabel: absoluteDueLabel == null
          ? null
          : semantics(
              absoluteDueLabel,
              overdue:
                  tone == WidgetDueTone.overdue || tone == WidgetDueTone.today,
            ),
      absoluteOverdueSemanticsLabel: tone == WidgetDueTone.later
          ? semantics(absoluteDueLabel ?? dueLabel, overdue: true)
          : null,
      doneLabel: l10n.widgetMarkDone(task.title),
      link: WidgetTaskLink(
        accountId: account.id,
        taskId: task.id,
        linkKey: linkKey,
      ).toUri().toString(),
    );
  }

  String? get _subtitle => account.showsAccount
      ? l10n.widgetAccountSubtitle(account.title, account.host)
      : null;

  WidgetText? get _sessionMessage => switch (account.state) {
    WidgetSnapshotState.needsReauth => WidgetText(
      account.endedOnDevice ? l10n.reauthTitleOnDevice : l10n.reauthTitle,
      action: l10n.reauthAction,
    ),
    WidgetSnapshotState.guestEnded => WidgetText(
      account.endedOnDevice
          ? l10n.guestReauthTitleOnDevice
          : l10n.guestReauthTitle,
      action: l10n.guestOpenLinkAgain,
    ),
    _ => null,
  };

  String? get _sessionMessageLink => account.sessionEnded
      ? WidgetAccountLink(
          accountId: account.id,
          linkKey: linkKey,
        ).toUri().toString()
      : null;

  String _newTaskLink(int? projectId) => WidgetNewTaskLink(
    accountId: account.id,
    projectId: projectId,
    linkKey: linkKey,
  ).toUri().toString();

  WidgetCatalog catalog() {
    WidgetCatalogList smart(WidgetKind kind, String title) => WidgetCatalogList(
      config: WidgetConfig(accountId: account.id, kind: kind),
      section: WidgetCatalogSection.smart,
      title: title,
    );
    final ancestors = <String>[];
    WidgetCatalogList project(ProjectTreeRow row) {
      final title = row.node.project.displayTitle(l10n);
      ancestors.length = row.depth;
      final parent = ancestors.isEmpty ? null : ancestors.join(' › ');
      ancestors.add(title);
      return WidgetCatalogList(
        config: WidgetConfig(
          accountId: account.id,
          kind: ProjectTasksKind(row.node.project.id),
        ),
        section: WidgetCatalogSection.project,
        title: title,
        color: _color(row.node.project.hexColor),
        writable:
            !archived.contains(row.node.project.id) &&
            ProjectAccess.of(row.node.project).canAddTasks,
        depth: row.depth,
        parent: parent,
      );
    }

    return WidgetCatalog(
      account: WidgetCatalogAccount(
        id: account.id,
        name: account.title,
        host: account.host,
        isGuest: account.isGuest,
        supportsV2: account.supportsV2,
      ),
      generatedAt: now,
      canAddTasks: canAddTasks,
      lists: [
        smart(const TodayKind(), l10n.sectionToday),
        for (final days in WidgetKind.upcomingDays)
          smart(UpcomingKind(days), l10n.widgetUpcomingTitle(days)),
        smart(const OverdueKind(), l10n.sectionOverdue),
        smart(const FavoritesKind(), l10n.projectFavouritesTitle),
        for (final row in flattenProjectTree(
          buildProjectTree(projects),
          collapsedIds: const {},
        ))
          project(row),
        for (final label in [
          ...labels,
        ]..sort((a, b) => compareTitles(a.title, b.title)))
          WidgetCatalogList(
            config: WidgetConfig(
              accountId: account.id,
              kind: LabelTasksKind(label.id),
            ),
            section: WidgetCatalogSection.label,
            title: label.title,
            color: _color(label.hexColor),
          ),
        if (!account.isGuest)
          for (final filter in sortedByTitle(
            decodeSavedFilters(state[SyncStateKeys.savedFilters]),
          ))
            WidgetCatalogList(
              config: WidgetConfig(
                accountId: account.id,
                kind: SavedFilterKind(filter.filterId),
              ),
              section: WidgetCatalogSection.savedFilter,
              title: projectDisplayTitle(
                l10n,
                filter.title,
                projectId: filter.projectId,
              ),
            ),
      ],
    );
  }
}

/// A task and when it joins a list.
typedef _Join = (Task, DateTime);

/// `rrggbb` from the server's hex colour, which may carry a `#`; null when
/// unset.
String? _color(String? hex) {
  final value = hex?.replaceFirst('#', '').toLowerCase() ?? '';
  return RegExp(r'^[0-9a-f]{6}$').hasMatch(value) ? value : null;
}

// The Android widgets' backgrounds in the brand scheme (WidgetTheme.kt).
// The iOS extension's WidgetBackground is #F8F9FF and #111318, and the
// system palette's are as light or dark, all close enough for 3:1.
const _widgetBackgroundLight = Color(0xFFF8F9FF);
const _widgetBackgroundDark = Color(0xFF0E141C);

/// The `rrggbb` [color] as drawn on [background] ([legibleOn]).
String? _drawnOn(String? color, Color background) {
  if (color == null) return null;
  final drawn = legibleOn(
    Color(0xFF000000 | int.parse(color, radix: 16)),
    background,
  );
  return (drawn.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0');
}
