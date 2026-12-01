import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:vikunja_logic/vikunja_logic.dart';
import 'package:vikunja_mobile/core/db/app_database.dart';
import 'package:vikunja_mobile/core/db/watch_tables.dart';
import 'package:vikunja_mobile/core/repositories/list_preferences.dart';

/// [ListPreferences] in the account's database, one JSON value per key.
/// Reading never fails: a value this version cannot read is the default,
/// field by field.
final class LocalListPreferences implements ListPreferences {
  new(this._db);

  final AppDatabase _db;

  static String viewKey(String listKey) => 'list:$listKey';
  static String lastViewKey(int projectId) => 'last_view:$projectId';
  static const newTaskKey = 'new_task';
  static const upcomingKey = 'upcoming';
  static const projectTreeKey = 'projects';
  static const tableColumnsKey = 'table_columns';

  @override
  Stream<ViewPreferences> watchView(String listKey) => _db.watchTables(
    {_db.listPreferenceEntries, _db.taskIdRemaps},
    () async => await _followCreates(
      decodeViewPreferences(
        await _db.listPreferencesDao.read(viewKey(listKey)),
      ),
    ),
  ).distinct();

  /// A row collapsed while its task waited to be created stays collapsed
  /// under the id the server gave it.
  Future<ViewPreferences> _followCreates(ViewPreferences preferences) async {
    if (!preferences.collapsed.any((id) => id < 0)) return preferences;
    return preferences.copyWith(
      collapsed: Set.unmodifiable({
        for (final id in preferences.collapsed)
          await _db.tasksDao.resolveId(id),
      }),
    );
  }

  @override
  Future<void> saveView(String listKey, ViewPreferences preferences) => _db
      .listPreferencesDao
      .write(viewKey(listKey), encodeViewPreferences(preferences));

  @override
  Future<void> toggleSubtasks(String listKey, int taskId) =>
      _db.transaction(() async {
        final stored = await _followCreates(
          decodeViewPreferences(
            await _db.listPreferencesDao.read(viewKey(listKey)),
          ),
        );
        await saveView(
          listKey,
          stored.withSubtasksToggled(await _db.tasksDao.resolveId(taskId)),
        );
      });

  // The format earlier versions wrote, so their rows count again.
  @override
  Stream<int?> watchLastView(int projectId) => _db.listPreferencesDao
      .watchValue(lastViewKey(projectId))
      .map(
        (stored) => switch (_decode(stored)) {
          {'view_id': final int viewId} => viewId,
          _ => null,
        },
      )
      .distinct();

  @override
  Future<void> saveLastView(int projectId, int viewId) => _db.listPreferencesDao
      .write(lastViewKey(projectId), jsonEncode({'view_id': viewId}));

  @override
  Stream<bool> watchNewTaskKeepOpen() => _db.listPreferencesDao
      .watchValue(newTaskKey)
      .map((stored) => _decode(stored)['keep_open'] == true)
      .distinct();

  @override
  Future<void> saveNewTaskKeepOpen({required bool keepOpen}) => _db
      .listPreferencesDao
      .write(newTaskKey, jsonEncode({'keep_open': keepOpen}));

  @override
  Stream<UpcomingPreferences> watchUpcoming() => _db.listPreferencesDao
      .watchValue(upcomingKey)
      .map(decodeUpcomingPreferences)
      .distinct();

  @override
  Future<void> saveUpcoming(UpcomingPreferences preferences) => _db
      .listPreferencesDao
      .write(upcomingKey, encodeUpcomingPreferences(preferences));

  @override
  Stream<ProjectTreePreferences> watchProjectTree() => _db.listPreferencesDao
      .watchValue(projectTreeKey)
      .map(decodeProjectTreePreferences)
      .distinct();

  @override
  Future<void> saveProjectTree(ProjectTreePreferences preferences) => _db
      .listPreferencesDao
      .write(projectTreeKey, encodeProjectTreePreferences(preferences));

  @override
  Stream<Set<TableColumn>> watchTableColumns() => _db.listPreferencesDao
      .watchValue(tableColumnsKey)
      .map(decodeTableColumns)
      .distinct(setEquals);

  @override
  Future<void> saveTableColumns(Set<TableColumn> columns) => _db
      .listPreferencesDao
      .write(tableColumnsKey, encodeTableColumns(columns));

  /// Drops what is kept for deleted projects and views: their lists' sort,
  /// done preferences and collapsed rows, a table's sort, a timeline's
  /// range and zoom, the view last left in and the project collapsed in the
  /// Projects tab.
  Future<void> forget({
    Set<int> projectIds = const {},
    Set<int> viewIds = const {},
  }) => _db.transaction(() async {
    final dao = _db.listPreferencesDao;
    await dao.removeAll([
      for (final viewId in viewIds)
        viewKey(listKeyFor(projectId: 0, viewId: viewId)),
      for (final projectId in projectIds) ...[
        viewKey(listKeyFor(projectId: projectId, viewId: 0)),
        lastViewKey(projectId),
      ],
    ]);
    if (projectIds.isEmpty) return;
    final tree = decodeProjectTreePreferences(await dao.read(projectTreeKey));
    if (!tree.collapsed.any(projectIds.contains)) return;
    await saveProjectTree(
      tree.copyWith(collapsed: tree.collapsed.difference(projectIds)),
    );
  });

  static final _idKey = RegExp(r'^(list:view|list:project|last_view):(-?\d+)$');

  /// [forget] for the projects and views no longer stored, as a sync finds
  /// them gone; `KanbanDao.removeGoneViews` drops their downloads by the
  /// same rule. A pseudo project's negative id is never stored and stays.
  Future<void> forgetGone() => _db.transaction(() async {
    final projectIds = await _db.projectsDao.storedIds();
    final viewIds = await _db.projectsDao.storedViewIds();
    bool goneProject(int id) => id > 0 && !projectIds.contains(id);
    final goneProjects = <int>{};
    final goneViews = <int>{};
    for (final key in await _db.listPreferencesDao.keysUnder(const [
      'list:view:',
      'list:project:',
      'last_view:',
    ])) {
      final match = _idKey.firstMatch(key);
      final id = int.tryParse(match?[2] ?? '');
      if (match == null || id == null) continue;
      if (match[1] == 'list:view') {
        if (!viewIds.contains(id)) goneViews.add(id);
      } else if (goneProject(id)) {
        goneProjects.add(id);
      }
    }
    final tree = decodeProjectTreePreferences(
      await _db.listPreferencesDao.read(projectTreeKey),
    );
    goneProjects.addAll(tree.collapsed.where(goneProject));
    if (goneProjects.isEmpty && goneViews.isEmpty) return;
    await forget(projectIds: goneProjects, viewIds: goneViews);
  });
}

String encodeViewPreferences(ViewPreferences preferences) => jsonEncode({
  'sort': preferences.sort.wireName,
  'show_done': preferences.showDone,
  'table_sort': preferences.tableSort.wireName,
  'timeline': _encodeTimeline(preferences.timeline),
  'collapsed': preferences.collapsed.toList()..sort(),
});

ViewPreferences decodeViewPreferences(String? stored) {
  final json = _decode(stored);
  return ViewPreferences(
    sort: TaskListSort.fromWireName(switch (json['sort']) {
      final String sort => sort,
      _ => null,
    }),
    showDone: json['show_done'] == true,
    tableSort: TableSort.fromWireName(switch (json['table_sort']) {
      final String sort => sort,
      _ => null,
    }),
    timeline: _decodeTimeline(json['timeline']),
    collapsed: _decodeIds(json['collapsed']),
  );
}

Map<String, Object?> _encodeTimeline(TimelinePreferences timeline) => {
  'range': timeline.customRange?.toJson() ?? 'default',
  'without_dates': timeline.withoutDates,
  'day_width': timeline.dayWidth,
};

TimelinePreferences _decodeTimeline(Object? stored) {
  const defaults = TimelinePreferences();
  if (stored is! Map<String, Object?>) return defaults;
  return TimelinePreferences(
    customRange: GanttRange.fromJson(stored['range']),
    withoutDates: stored['without_dates'] == true,
    dayWidth: switch (stored['day_width']) {
      final num width when width.isFinite => width.toDouble().clamp(
        TimelinePreferences.minDayWidth,
        TimelinePreferences.maxDayWidth,
      ),
      _ => defaults.dayWidth,
    },
  );
}

/// The web's keys, in its column order.
String encodeTableColumns(Set<TableColumn> columns) => jsonEncode([
  for (final column in TableColumn.values)
    if (columns.contains(column)) column.wireName,
]);

/// [TableColumn.defaults] when none is known.
Set<TableColumn> decodeTableColumns(String? stored) {
  final keys = switch (_decodeJson(stored)) {
    final List<Object?> keys => keys,
    _ => const <Object?>[],
  };
  final columns = {
    for (final key in keys) ?TableColumn.fromWire(key is String ? key : null),
  };
  return columns.isEmpty ? TableColumn.defaults : Set.unmodifiable(columns);
}

String encodeUpcomingPreferences(UpcomingPreferences preferences) =>
    jsonEncode({
      'preset': preferences.preset?.name,
      'custom_from': ?_encodeDate(preferences.customFrom),
      'custom_to': ?_encodeDate(preferences.customTo),
      'show_overdue': preferences.showOverdue,
      'show_without_due_date': preferences.showWithoutDueDate,
    });

UpcomingPreferences decodeUpcomingPreferences(String? stored) {
  final json = _decode(stored);
  const defaults = UpcomingPreferences();
  final customFrom = _decodeDate(json['custom_from']);
  final customTo = _decodeDate(json['custom_to']);
  final custom =
      json.containsKey('preset') &&
      json['preset'] == null &&
      customFrom != null &&
      customTo != null;
  return UpcomingPreferences(
    preset: custom
        ? null
        : DateRangePreset.fromName(switch (json['preset']) {
                final String name => name,
                _ => null,
              }) ??
              defaults.preset,
    customFrom: customFrom,
    customTo: customTo,
    showOverdue: switch (json['show_overdue']) {
      final bool show => show,
      _ => defaults.showOverdue,
    },
    showWithoutDueDate: switch (json['show_without_due_date']) {
      final bool show => show,
      _ => defaults.showWithoutDueDate,
    },
  );
}

String encodeProjectTreePreferences(ProjectTreePreferences preferences) =>
    jsonEncode({
      'show_archived': preferences.showArchived,
      'show_saved_filters': preferences.showSavedFilters,
      'collapsed': preferences.collapsed.toList()..sort(),
    });

ProjectTreePreferences decodeProjectTreePreferences(String? stored) {
  final json = _decode(stored);
  return ProjectTreePreferences(
    showArchived: json['show_archived'] == true,
    showSavedFilters: json['show_saved_filters'] != false,
    collapsed: _decodeIds(json['collapsed']),
  );
}

Set<int> _decodeIds(Object? stored) => switch (stored) {
  final List<Object?> ids => Set.unmodifiable(ids.whereType<int>()),
  _ => const {},
};

Map<String, Object?> _decode(String? stored) => switch (_decodeJson(stored)) {
  final Map<String, Object?> json => json,
  _ => const {},
};

Object? _decodeJson(String? stored) {
  if (stored == null) return null;
  try {
    return jsonDecode(stored);
  } on FormatException {
    return null;
  }
}

/// A local calendar date, `YYYY-MM-DD`.
String? _encodeDate(DateTime? date) {
  if (date == null) return null;
  String two(int value) => value.toString().padLeft(2, '0');
  return '${date.year.toString().padLeft(4, '0')}-${two(date.month)}-'
      '${two(date.day)}';
}

DateTime? _decodeDate(Object? value) {
  if (value is! String) return null;
  final match = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(value);
  if (match == null) return null;
  final [year, month, day] = [
    for (var group = 1; group <= 3; group++) int.parse(match[group]!),
  ];
  final date = DateTime(year, month, day);
  // Rejects dates like 2026-02-31, which DateTime would roll over.
  if (date.year != year || date.month != month || date.day != day) {
    return null;
  }
  return date;
}
