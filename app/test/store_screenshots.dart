import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:vikunja_domain/vikunja_domain.dart';
import 'package:vikunja_mobile/app/l10n/l10n.dart';
import 'package:vikunja_mobile/app/layout/window_layout.dart';
import 'package:vikunja_mobile/app/router/app_router.dart';
import 'package:vikunja_mobile/core/repositories/task_lists.dart';
import 'package:vikunja_mobile/core/time/clock_provider.dart';
import 'package:vikunja_mobile/features/upcoming/presentation/upcoming_screen.dart';

import 'helpers/auth_fakes.dart';
import 'helpers/large_screens.dart';
import 'helpers/pump_app.dart';
import 'helpers/sample_data.dart';
import 'helpers/server_connections.dart';
import 'helpers/sync_fakes.dart';
import 'helpers/task_detail_panes.dart';

typedef _Json = Map<String, dynamic>;

final _now = DateTime(2026, 10, 12, 9, 41);

SyncFakes _demo(_Json data) {
  final sync = SyncFakes(now: _now);
  final work = data['work'] as int;
  final views = defaultViews(
    work,
    firstViewId: 11,
    defaultBucketId: 1,
    doneBucketId: 3,
  );
  sync.projects.all = [
    for (final p in (data['projects'] as List<Object?>).cast<_Json>())
      sampleProject(
        id: p['id'] as int,
        title: p['title'] as String,
        identifier: p['identifier'] as String,
        hexColor: p['color'] as String,
        parent: p['parent'] as int,
        views: p['id'] == work ? views : const [],
      ),
  ];
  final tasks = <String, Task>{};
  for (final entry in (data['tasks'] as _Json).entries) {
    final t = entry.value as _Json;
    final id = t['id'] as int;
    final due = switch (t['due']) {
      [final int days, final int hours] =>
        _now.copyWith(minute: 0).add(Duration(days: days, hours: hours)),
      _ =>
        t['due_today'] == null
            ? null
            : _now.copyWith(hour: t['due_today'] as int, minute: 0),
    };
    tasks[entry.key] = sampleTask(
      id: id,
      projectId: t['project'] as int,
      title: t['title'] as String,
      identifier: t['project'] == work ? 'WORK-$id' : null,
      description: t['description'] as String? ?? '',
      priority: TaskPriority.fromValue(t['priority'] as int? ?? 0),
      percentDone: t['percent_done'] as double? ?? 0,
      done: t['done'] as bool? ?? false,
      favorite: t['is_favorite'] as bool? ?? false,
      hexColor: t['hex_color'] as String? ?? '',
      due: due,
      labels: [
        for (final label in (t['labels'] as List<Object?>).cast<_Json>())
          sampleLabel(
            id: label['id'] as int,
            title: label['title'] as String,
            hexColor: label['color'] as String,
          ),
      ],
    );
  }
  sync.tasks.all = tasks.values.toList();
  final project = tasks.entries.where((e) => e.value.projectId == work);
  sync.tasks.setSnapshot(
    'view:11',
    ListSnapshot(
      positions: {for (final e in project) e.value.id: e.value.id * 100.0},
      loadedAt: _now,
    ),
  );
  final columns = (data['columns'] as List<Object?>).cast<String>();
  final progress = (data['progress'] as List<Object?>).cast<String>();
  sync.tasks.setBoard(
    views.last,
    loadedAt: _now,
    buckets: [
      for (final (i, title) in columns.indexed)
        Bucket(id: i + 1, viewId: 14, title: title, position: i.toDouble()),
    ],
    snapshot: {
      for (final e in project)
        e.value.id: (
          bucketId: e.value.done
              ? 3
              : progress.contains(e.key)
              ? 2
              : 1,
          position: e.value.id * 100.0,
        ),
    },
  );
  return sync;
}

Future<void> _session(WidgetTester tester, String locale, bool live) async {
  final language = Locale(locale.split('-').first, locale.split('-').last);
  final data =
      (jsonDecode(const String.fromEnvironment('STORE_DATA'))
              as _Json)[language.languageCode]
          as _Json;
  final size = tester.view.physicalSize / tester.view.devicePixelRatio;
  final tablet = WindowLayout(size).twoPane;
  if (live) await tester.binding.setSurfaceSize(size);
  useLocale(tester, language);
  tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
  addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
  useDevice24HourClock(tester);
  final auth = AuthFakes();
  await auth.seedAccount(
    fullServer270(),
    tokens: issueTokens(issuedAt: DateTime.now().toUtc(), username: 'tara'),
    displayName: data['name'] as String,
  );
  await pumpVikunjaApp(
    tester,
    auth: auth,
    sync: _demo(data),
    overrides: [clockProvider.overrideWithValue(() => _now)],
  );
  final router = containerOf(tester).read(appRouterProvider);
  final l10n = lookupAppLocalizations(language);
  int task(String key) => ((data['tasks'] as _Json)[key] as _Json)['id'] as int;
  Future<void> go(String route) async {
    router.go(route);
    await tester.pumpAndSettle();
  }

  Future<void> capture(String motif) async {
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    if (!live) return;
    final dir = await getApplicationSupportDirectory();
    final ready = File('${dir.path}/$locale-$motif');
    await ready.create();
    while (ready.existsSync()) {
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
  }

  final dishwasher = task('dishwasher');
  expect(taskRowOf(dishwasher), findsWidgets);
  expect(
    Localizations.localeOf(tester.element(taskRowOf(dishwasher).first))
        .languageCode,
    language.languageCode,
  );
  if (tablet) {
    await tapTaskRow(tester, dishwasher);
    expectPane(tester, taskId: dishwasher);
    await capture('list-detail');
  } else {
    await capture('overview');
  }
  final work = AppRoutes.project(data['work'] as int);
  await go(work);
  expect(taskRowOf(task('report')), findsWidgets);
  if (!tablet) await capture('project-list');
  await tester.ensureVisible(find.text(l10n.projectViewKanban));
  await tester.pumpAndSettle();
  await tester.tap(find.text(l10n.projectViewKanban));
  await tester.pumpAndSettle();
  expect(boardCardOf(task('report')), findsWidgets);
  await capture('kanban');

  if (!tablet) {
    await go(AppRoutes.overview);
    await tapTaskRow(tester, dishwasher);
    expectSheet(tester, taskId: dishwasher);
    final sheet = find.byType(DraggableScrollableSheet);
    if (sheet.evaluate().isNotEmpty) {
      final widget = tester.widget<DraggableScrollableSheet>(sheet);
      widget.controller!.jumpTo(widget.maxChildSize);
    }
    await capture('task-detail');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.tap(find.byType(FloatingActionButton));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byType(TextField),
      locale == 'en-US' ? 'Pick up the bike' : 'Fahrrad abholen',
    );
    await tester.pumpAndSettle();
    final tomorrow = find.ancestor(
      of: find.text(l10n.shortcutTomorrow),
      matching: find.byType(ChoiceChip),
    );
    await tester.ensureVisible(tomorrow);
    await tester.pumpAndSettle();
    await tester.tap(tomorrow);
    await capture('new-task');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.taskEditDiscard));
    await tester.pumpAndSettle();
  }
  await go(AppRoutes.upcoming);
  if (tablet) {
    await tapTaskRow(tester, task('one_to_one'));
    expectPane(tester, taskId: task('one_to_one'));
    await capture('upcoming-detail');
    await go(work);
    await tester.tap(find.text(l10n.projectViewList));
    await tester.pumpAndSettle();
    await tapTaskRow(tester, task('report'));
    expectPane(tester, taskId: task('report'));
    await capture('project-detail');
  } else {
    await tester.drag(find.byType(UpcomingScreen), const Offset(0, -1200));
    await capture('upcoming');
    await go(AppRoutes.overview);
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    await tester.pumpAndSettle();
    final context = tester.element(taskRowOf(dishwasher).first);
    expect(Theme.of(context).brightness, Brightness.dark);
    await capture('dark');
  }
}

// Keep the test name out of the bottom corner.
class _CaptureBinding extends LiveTestWidgetsFlutterBinding {
  @override
  void setLabel(String value) {}
}

void main() {
  WidgetController.hitTestWarningShouldBeFatal = true;
  final live = Platform.isAndroid || Platform.isIOS;
  if (live) _CaptureBinding();
  for (final locale in ['en-US', 'de-DE']) {
    if (live) {
      testWidgets(
        locale,
        (tester) => _session(tester, locale, true),
        timeout: Timeout.none,
      );
    } else {
      for (final size in [
        const Size(393, 698),
        const Size(1280, 720),
        const Size(440, 956),
        const Size(402, 874),
        const Size(1032, 1376),
      ]) {
        testWidgets(
          '$locale $size',
          (tester) async {
            useWindow(tester, size);
            await _session(tester, locale, false);
          },
          variant: TargetPlatformVariant({
            if (size == const Size(393, 698) || size.width == 1280)
              TargetPlatform.android
            else
              TargetPlatform.iOS,
          }),
        );
      }
    }
  }
}
