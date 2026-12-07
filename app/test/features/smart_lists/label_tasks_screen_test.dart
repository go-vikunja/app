import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vikunja_mobile/app/layout/readable_width.dart';
import 'package:vikunja_mobile/app/router/app_router.dart';
import 'package:vikunja_mobile/core/repositories/repository_providers.dart';
import 'package:vikunja_mobile/core/time/clock_provider.dart';
import 'package:vikunja_mobile/features/common/presentation/list_section_header.dart';
import 'package:vikunja_mobile/features/smart_lists/presentation/label_tasks_screen.dart';
import 'package:vikunja_mobile/features/sync/presentation/sync_progress_bar.dart';
import 'package:vikunja_mobile/features/tasks/presentation/task_row.dart';
import 'package:vikunja_mobile/features/tasks/presentation/task_selection.dart';

import '../../a11y/sweep_data.dart';
import '../../helpers/label_user_fakes.dart';
import '../../helpers/large_screens.dart';
import '../../helpers/pump_app.dart';
import '../../helpers/sample_data.dart';

void main() {
  for (final size in [androidPhone, androidTabletLandscape]) {
    testWidgets("at ${sizeName(size)} the app bar's back button, title and "
        "menu keep to the list's band, where the cards are, and its "
        'surface spans the window over the shell', (tester) async {
      useWindow(tester, size);
      await pumpSweepApp(tester);
      pushTo(tester, AppRoutes.labelTasks(calls.id));
      await tester.pumpAndSettle();

      final screen = find.byType(LabelTasksScreen);
      final band = readableBand(tester, ReadableWidth.list, left: 0);
      expect(band.left, size == androidPhone ? 0 : 220);
      final appBar = find.descendant(of: screen, matching: find.byType(AppBar));
      expect(tester.getRect(appBar).width, size.width);
      expect(
        tester.getCenter(find.byType(BackButton)).dx,
        band.left + kToolbarHeight / 2,
      );
      expect(
        tester
            .getTopLeft(
              find.descendant(of: appBar, matching: find.text('Calls')),
            )
            .dx,
        band.left + kToolbarHeight + NavigationToolbar.kMiddleSpacing,
      );
      expect(
        tester
            .getRect(
              find.ancestor(
                of: find.byTooltip(en.moreActions),
                matching: find.byType(IconButton),
              ),
            )
            .right,
        band.right,
      );
      expectFillsBand(
        tester.getRect(find.widgetWithText(TaskRow, 'Call the plumber')),
        (left: band.left + 16, right: band.right - 16),
      );
    });
  }

  testWidgets("the menu's Refresh runs a sync and its Select tasks starts a "
      'selection as a long press does; the sync bar sits under either bar', (
    tester,
  ) async {
    final data = sweepData();
    await pumpSweepApp(tester, data: data);
    pushTo(tester, AppRoutes.labelTasks(calls.id));
    await tester.pumpAndSettle();
    final screen = find.byType(LabelTasksScreen);
    Finder barOf(Type type) => find.descendant(
      of: find.descendant(of: screen, matching: find.byType(type)),
      matching: find.byType(SyncProgressBar),
    );
    Future<void> choose(String label) async {
      await tester.tap(find.byTooltip(en.moreActions));
      await tester.pumpAndSettle();
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }

    expect(barOf(AppBar), findsOneWidget);
    expect(find.byTooltip(en.refresh), findsNothing);

    await choose(en.refresh);
    expect(data.engine.refreshInNewRunCalls, 1);

    await choose(en.selectTasks);
    expect(find.byType(TaskSelectionBar), findsOneWidget);
    expect(find.text(en.selectionCount(0)), findsOneWidget);
    expect(barOf(TaskSelectionBar), findsOneWidget);
  });

  testWidgets('a label deleted while its list is open says it is gone, and '
      'the menu only refreshes', (tester) async {
    final labels = FakeLabelRepository(labels: sweepLabels());
    await pumpSignedInApp(
      tester,
      sync: sweepData(),
      now: sweepNow,
      overrides: [
        labelRepositoryProvider.overrideWithValue(labels),
        userRepositoryProvider.overrideWithValue(FakeUserRepository()),
      ],
    );
    pushTo(tester, AppRoutes.labelTasks(calls.id));
    await tester.pumpAndSettle();
    expect(find.text(en.labelTasksGoneTitle), findsNothing);

    await labels.delete(calls.id);
    await tester.pumpAndSettle();

    expect(find.text(en.labelTasksGoneTitle), findsOneWidget);
    await tester.tap(find.byTooltip(en.moreActions));
    await tester.pumpAndSettle();
    expect(find.text(en.refresh), findsOneWidget);
    expect(find.text(en.selectTasks), findsNothing);
  });

  testWidgets("at midnight, within a minute while it is open, last night's "
      "task is overdue and tomorrow's is today", (tester) async {
    var current = DateTime(2026, 10, 10, 22);
    final data = sweepData();
    data.tasks.all = [
      sampleTask(
        id: 1,
        title: 'Late call',
        due: DateTime(2026, 10, 10, 23),
        labels: [calls],
      ),
      sampleTask(
        id: 2,
        title: 'Morning call',
        due: DateTime(2026, 10, 11, 10),
        labels: [calls],
      ),
    ];
    await pumpSignedInApp(
      tester,
      sync: data,
      overrides: [
        ...sweepRepositoryOverrides(),
        clockProvider.overrideWithValue(() => current),
      ],
    );
    pushTo(tester, AppRoutes.labelTasks(calls.id));
    await tester.pumpAndSettle();
    List<String> headings() => [
      for (final header in tester.widgetList<ListSectionHeader>(
        find.byType(ListSectionHeader),
      ))
        header.title,
    ];
    expect(headings(), [en.sectionToday, en.sectionNextSevenDays]);

    current = DateTime(2026, 10, 11, 8);
    await tester.pump(const Duration(minutes: 1));
    await tester.pumpAndSettle();

    expect(headings(), [en.sectionOverdue, en.sectionToday]);
    expect(
      [
        for (final row in tester.widgetList<TaskRow>(find.byType(TaskRow)))
          row.task.title,
      ],
      ['Late call', 'Morning call'],
    );
  });
}
