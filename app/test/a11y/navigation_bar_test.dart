import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vikunja_domain/vikunja_domain.dart';
import 'package:vikunja_mobile/app/l10n/l10n.dart';
import 'package:vikunja_mobile/app/router/app_router.dart';
import 'package:vikunja_mobile/features/projects/presentation/board/project_board.dart';
import 'package:vikunja_mobile/features/projects/presentation/timeline/timeline_chart.dart';

import '../helpers/large_screens.dart';
import '../helpers/pump_app.dart';
import '../helpers/sample_data.dart';
import '../helpers/sync_fakes.dart';
import 'sheets_without_scenario.dart';
import 'sweep_data.dart';
import 'sweep_harness.dart';
import 'sweep_suites.dart';
import 'system_insets.dart';

/// Android's bar with three buttons, under which the app draws since
/// Android 15, or an iPhone's home indicator.
double get _barHeight => defaultTargetPlatform == TargetPlatform.iOS ? 34 : 48;

/// So low that nearly every list scrolls: a short one would end above the
/// bar by chance.
const _lowPhone = Size(360, 400);

void _showBar(WidgetTester tester) =>
    useSystemInsets(tester, bottom: _barHeight);

/// With every list in front at its end, nothing shows under the bar.
Future<void> _expectClearOfBar(
  WidgetTester tester, {
  Future<void> Function()? settle,
}) async {
  await scrollListsToEnd(tester, settle: settle ?? tester.pumpAndSettle);
  final size = windowSize(tester);
  final bar = Rect.fromLTRB(
    0,
    size.height - _barHeight,
    size.width,
    size.height,
  );
  expect(contentIn(tester, bar), isEmpty);
}

SyncFakes _readOnlyData() {
  final data = sweepData();
  data.projects.all = [
    for (final project in data.projects.all)
      project.copyWith(maxPermission: Permission.read),
  ];
  final tasks = [
    for (var id = 1; id <= 30; id++)
      sampleTask(
        id: id,
        title: 'Task $id',
        start: sweepNow,
        due: sweepNow.add(const Duration(days: 2)),
      ),
  ];
  data.tasks.all = tasks;
  data.tasks.setBoard(
    data.projects.all.first.views.firstWhere((view) => view.id == kanbanViewId),
    buckets: const [
      Bucket(id: 21, viewId: kanbanViewId, title: 'To do', position: 1),
    ],
    snapshot: {
      for (final task in tasks)
        task.id: (bucketId: 21, position: task.id.toDouble()),
    },
    loadedAt: sweepNow,
  );
  return data;
}

void main() {
  const both = TargetPlatformVariant(bothPlatforms);

  group('ends above the navigation bar:', () {
    for (final scenario in sweepSuites.values.expand((suite) => suite)) {
      Future<void> open(WidgetTester tester, Size size) async {
        final l10n = lookupAppLocalizations(const Locale('en'));
        final phone = size == phoneSize;
        phone
            ? usePhoneSurface(tester, logicalSize: size)
            : useWindow(tester, size);
        _showBar(tester);
        final settle = await openScenario(tester, scenario, l10n);
        await _expectClearOfBar(tester, settle: settle);

        if (phone) {
          usePhoneSurface(tester, logicalSize: _lowPhone);
          await settle();
          await _expectClearOfBar(tester, settle: settle);
        }
        await scenario.tearDown?.call(tester, l10n);
      }

      if (scenario.surfaces.contains(SweepSurface.phone)) {
        testWidgets(
          scenario.title,
          (tester) => open(tester, phoneSize),
          variant: TargetPlatformVariant(scenario.platforms),
        );
      }
      // Beside the rail no tab bar keeps the room free.
      if (scenario.surfaces.contains(SweepSurface.tabletLandscape) &&
          scenario.platforms.contains(TargetPlatform.android)) {
        testWidgets(
          '${scenario.title}, on a tablet',
          (tester) => open(tester, androidTabletLandscape),
          variant: TargetPlatformVariant.only(TargetPlatform.android),
        );
      }
    }

    for (final sheet in sheetsWithoutScenario) {
      testWidgets(sheet.name, (tester) async {
        usePhoneSurface(tester, logicalSize: _lowPhone);
        _showBar(tester);
        await openSheet(tester, sheet);

        await _expectClearOfBar(tester);
      }, variant: both);
    }

    // Without the right to add tasks no button keeps the room free either.
    for (final (name, viewId, body) in [
      ('board', kanbanViewId, ProjectBoard),
      ('timeline', ganttViewId, TimelineChart),
    ]) {
      testWidgets('a read-only $name on a tablet', (tester) async {
        useWindow(tester, androidTabletLandscape);
        _showBar(tester);
        await pumpSweepApp(tester, data: _readOnlyData());
        goTo(tester, AppRoutes.project(workProjectId, viewId: viewId));
        await tester.pumpAndSettle();
        expect(find.byType(body), findsOneWidget);

        await _expectClearOfBar(tester);
      }, variant: both);
    }
  });
}
