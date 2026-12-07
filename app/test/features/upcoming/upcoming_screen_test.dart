import 'dart:async';
import 'dart:ui' show Tristate;

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/semantics.dart' show SemanticsAction;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vikunja_domain/vikunja_domain.dart';
import 'package:vikunja_logic/vikunja_logic.dart';
import 'package:vikunja_mobile/app/router/app_router.dart';
import 'package:vikunja_mobile/core/repositories/list_preferences.dart';
import 'package:vikunja_mobile/core/time/clock_provider.dart';
import 'package:vikunja_mobile/features/accounts/application/account_switcher.dart';
import 'package:vikunja_mobile/features/common/presentation/list_section_header.dart';
import 'package:vikunja_mobile/features/common/presentation/menu_items.dart';
import 'package:vikunja_mobile/features/inbox/presentation/inbox_button.dart';
import 'package:vikunja_mobile/features/inbox/presentation/inbox_screen.dart';
import 'package:vikunja_mobile/features/overview/presentation/overview_screen.dart';
import 'package:vikunja_mobile/features/tasks/presentation/swipe_actions.dart';
import 'package:vikunja_mobile/features/tasks/presentation/task_row.dart';
import 'package:vikunja_mobile/features/tasks/presentation/task_write_feedback.dart';
import 'package:vikunja_mobile/features/upcoming/presentation/day_strip.dart';
import 'package:vikunja_mobile/features/upcoming/presentation/timeline_day.dart';
import 'package:vikunja_mobile/features/upcoming/presentation/upcoming_screen.dart';

import '../../helpers/large_screens.dart';
import '../../helpers/menu_layout.dart';
import '../../helpers/pump_app.dart';
import '../../helpers/sample_data.dart';
import '../../helpers/sync_fakes.dart';
import '../accounts/accounts_harness.dart';

void main() {
  // A Tuesday.
  final now = DateTime(2026, 10, 13, 12);
  late SyncFakes data;

  setUp(() {
    data = SyncFakes(now: now);
    data.projects.all = [
      sampleProject(id: 1, title: 'Work', hexColor: '1973ff'),
      sampleProject(id: 3, title: 'Old', archived: true),
    ];
    data.tasks.all = [
      sampleTask(id: 1, title: 'Pay the bill', due: DateTime(2026, 10, 12, 10)),
      sampleTask(id: 2, title: 'Earlier today', due: DateTime(2026, 10, 13, 9)),
      sampleTask(id: 3, title: 'Call mum', due: DateTime(2026, 10, 13, 18)),
      sampleTask(id: 4, title: 'Water plants', due: DateTime(2026, 10, 14, 9)),
      sampleTask(id: 5, title: 'Write report', due: DateTime(2026, 10, 16, 9)),
      sampleTask(id: 6, title: 'Plan trip', due: DateTime(2026, 10, 25)),
      sampleTask(id: 7, title: 'Someday'),
      sampleTask(
        id: 8,
        title: 'Already done',
        due: DateTime(2026, 10, 14),
        done: true,
      ),
      sampleTask(
        id: 9,
        title: 'Archived',
        projectId: 3,
        due: DateTime(2026, 10, 14),
      ),
    ];
    data.tasks.archivedProjectIds = {3};
  });

  Future<void> pumpUpcoming(WidgetTester tester) async {
    usePhoneSurface(tester, logicalSize: const Size(360, 2000));
    await pumpSignedInApp(tester, sync: data, now: now);
    await openTab(tester, en.tabUpcoming);
  }

  List<String> sectionTitles(WidgetTester tester) => [
    for (final header in tester.widgetList<ListSectionHeader>(
      find.byType(ListSectionHeader),
    ))
      header.title,
  ];

  List<String> rowTitles(WidgetTester tester) => [
    for (final row in tester.widgetList<TaskRow>(find.byType(TaskRow)))
      row.task.title,
  ];

  Future<void> toggleMenuItem(WidgetTester tester, String label) async {
    await tester.tap(find.byTooltip(en.moreActions));
    await tester.pumpAndSettle();
    await tester.tap(
      find.ancestor(
        of: find.text(label),
        matching: find.byWidgetPredicate((widget) => widget is CheckedMenuItem),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> openRangeSheet(WidgetTester tester) async {
    await tester.tap(find.byTooltip(en.upcomingSelectRange));
    await tester.pumpAndSettle();
  }

  Finder day(String label) =>
      find.bySemanticsLabel(RegExp('^(?:Today, )?$label, '));

  testWidgets('shows the next seven days by day below the pinned overdue '
      "tasks, with each task's project", (tester) async {
    await pumpUpcoming(tester);

    expect(find.byType(UpcomingScreen), findsOneWidget);
    // The overdue bill and this morning's task are not in the range.
    expect(
      find.text(en.upcomingSubtitle(en.rangeNext7Days, 'Oct 13 – Oct 20', 3)),
      findsOneWidget,
    );
    expect(sectionTitles(tester), [
      en.sectionOverdue,
      en.sectionToday,
      en.sectionTomorrow,
      'Fri, Oct 16',
    ]);
    expect(rowTitles(tester), [
      'Pay the bill',
      'Earlier today',
      'Call mum',
      'Water plants',
      'Write report',
    ]);
    expect(
      find.descendant(
        of: find.ancestor(
          of: find.text('Call mum'),
          matching: find.byType(TaskRow),
        ),
        matching: find.text('Work'),
      ),
      findsOneWidget,
    );
    expect(find.textContaining('#3'), findsNothing);
    expect(data.listPreferences.saves, isEmpty);
  });

  testWidgets('offers New task only while a project takes new tasks', (
    tester,
  ) async {
    final projects = data.projects.all;
    data.projects.all = [
      for (final project in projects)
        project.copyWith(maxPermission: Permission.read),
    ];
    await pumpUpcoming(tester);

    expect(find.byType(UpcomingScreen), findsOneWidget);
    expect(find.byType(FloatingActionButton), findsNothing);

    data.projects.all = projects;
    await tester.pumpAndSettle();

    expect(
      find.widgetWithText(FloatingActionButton, en.newTask),
      findsOneWidget,
    );
  });

  testWidgets('the range button in the app bar reads as one button with the '
      'range', (tester) async {
    final semantics = tester.ensureSemantics();
    await pumpUpcoming(tester);

    final button = find.byTooltip(en.upcomingSelectRange);
    expect(
      find.descendant(of: find.byType(AppBar), matching: button),
      findsOneWidget,
    );
    final node = tester.getSemantics(button);
    expect(
      node.label,
      en.upcomingRangeSemantics(en.rangeNext7Days, 'Oct 13 – Oct 20'),
    );
    expect(node.hint, en.upcomingSelectRange);
    expect(node.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
    semantics.dispose();
  });

  testWidgets('the overflow toggles the overdue and the undated tasks, '
      'saved for the account', (tester) async {
    await pumpUpcoming(tester);

    await toggleMenuItem(tester, en.upcomingShowWithoutDueDate);
    expect(sectionTitles(tester).last, en.sectionNoDueDate);
    expect(rowTitles(tester).last, 'Someday');
    final headers = tester.widgetList<ListSectionHeader>(
      find.byType(ListSectionHeader),
    );
    expect({
      for (final header in headers) header.title: header.countLabel,
    }, containsPair(en.sectionOverdue, en.sectionTaskCount(2)));
    expect(headers.last.countLabel, en.sectionTaskCount(1));
    expect(data.listPreferences.upcoming.showWithoutDueDate, isTrue);

    await toggleMenuItem(tester, en.upcomingShowOverdue);
    // From now on: the task due this morning is neither overdue nor in it.
    expect(sectionTitles(tester).first, en.sectionToday);
    expect(rowTitles(tester), isNot(contains('Earlier today')));
    expect(rowTitles(tester), isNot(contains('Pay the bill')));
    expect(data.listPreferences.upcoming.showOverdue, isFalse);
    expect(data.listPreferences.saves, ['upcoming', 'upcoming']);

    await tester.tap(find.byTooltip(en.moreActions));
    await tester.pumpAndSettle();
    final items = tester
        .widgetList<CheckedMenuItem<Object>>(
          find.byWidgetPredicate((widget) => widget is CheckedMenuItem),
        )
        .map((item) => item.checked);
    expect(items, [false, true]);
  });

  testWidgets('the overflow starts every label at one line, beside a check '
      'or not, in rows as tall as a touch target', (tester) async {
    await pumpUpcoming(tester);

    await tester.tap(find.byTooltip(en.moreActions));
    await tester.pumpAndSettle();

    expect(
      tester
          .widget<CheckedMenuItem<Object>>(
            find.ancestor(
              of: find.text(en.upcomingShowOverdue),
              matching: find.byWidgetPredicate((w) => w is CheckedMenuItem),
            ),
          )
          .checked,
      isTrue,
    );
    expectAlignedMenuItems(tester, [
      en.refresh,
      en.selectTasks,
      en.activityButton(0),
      en.upcomingShowOverdue,
      en.upcomingShowWithoutDueDate,
    ]);
  });

  testWidgets('the range sheet lists the web presets and picks one', (
    tester,
  ) async {
    await pumpUpcoming(tester);
    await openRangeSheet(tester);

    final sheet = find.byType(DraggableScrollableSheet);
    expect(find.text(en.upcomingSelectRange), findsOneWidget);
    for (final label in [
      en.rangeToday,
      en.rangeLastWeek,
      en.rangeRestOfThisWeek,
      en.rangeNext30Days,
    ]) {
      expect(
        find.descendant(of: sheet, matching: find.text(label)),
        findsOneWidget,
      );
    }
    await tester.scrollUntilVisible(
      find.text(en.upcomingRangeCustomEntry),
      100,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.text(en.upcomingRangeCustomEntry), findsOneWidget);

    await tester.scrollUntilVisible(
      find.text(en.rangeThisMonth),
      -100,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.tap(find.text(en.rangeThisMonth));
    await tester.pumpAndSettle();

    expect(data.listPreferences.upcoming.preset, DateRangePreset.thisMonth);
    expect(
      find.text(en.upcomingSubtitle(en.rangeThisMonth, 'Oct 1 – Oct 31', 4)),
      findsOneWidget,
    );
    expect(rowTitles(tester), contains('Plan trip'));
    // Overdue tasks stay pinned above and are not repeated in their day.
    expect(
      rowTitles(tester).where((title) => title == 'Pay the bill'),
      hasLength(1),
    );
    expect(sectionTitles(tester).first, en.sectionOverdue);
  });

  testWidgets('a stored range opens as it was left', (tester) async {
    data.listPreferences.setUpcoming(
      const UpcomingPreferences(preset: DateRangePreset.tomorrow),
    );
    await pumpUpcoming(tester);

    expect(
      find.text(en.upcomingSubtitle(en.rangeTomorrow, 'Oct 14', 1)),
      findsOneWidget,
    );
    expect(sectionTitles(tester), [en.sectionOverdue, en.sectionTomorrow]);
    expect(rowTitles(tester), [
      'Pay the bill',
      'Earlier today',
      'Water plants',
    ]);
  });

  testWidgets('a custom range shows a task due at midnight of its first day; '
      'Tomorrow leaves it out, as the web does', (tester) async {
    data.tasks.all = [
      ...data.tasks.all,
      sampleTask(id: 10, title: 'At midnight', due: DateTime(2026, 10, 14)),
    ];
    data.listPreferences.setUpcoming(
      UpcomingPreferences(
        preset: null,
        customFrom: DateTime(2026, 10, 14),
        customTo: DateTime(2026, 10, 16),
      ),
    );
    await pumpUpcoming(tester);

    expect(
      find.text(
        en.upcomingSubtitle(en.upcomingRangeCustom, 'Oct 14 – Oct 16', 3),
      ),
      findsOneWidget,
    );
    expect(sectionTitles(tester), [
      en.sectionOverdue,
      en.sectionTomorrow,
      'Fri, Oct 16',
    ]);
    expect(rowTitles(tester), [
      'Pay the bill',
      'Earlier today',
      'At midnight',
      'Water plants',
      'Write report',
    ]);

    data.listPreferences.setUpcoming(
      const UpcomingPreferences(preset: DateRangePreset.tomorrow),
    );
    await tester.pumpAndSettle();
    expect(rowTitles(tester), [
      'Pay the bill',
      'Earlier today',
      'Water plants',
    ]);
  });

  testWidgets('a custom range comes from the date pickers', (tester) async {
    await pumpUpcoming(tester);
    await openRangeSheet(tester);
    await tester.scrollUntilVisible(
      find.text(en.upcomingRangeCustomEntry),
      100,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.tap(find.text(en.upcomingRangeCustomEntry));
    await tester.pumpAndSettle();

    // The first day, then the last, each starting on the current range's.
    expect(find.text(en.upcomingRangeFrom), findsOneWidget);
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(find.text(en.upcomingRangeTo), findsOneWidget);
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();

    final saved = data.listPreferences.upcoming;
    expect(saved.preset, isNull);
    expect(saved.customFrom, DateTime(2026, 10, 13));
    expect(saved.customTo, DateTime(2026, 10, 20));
    expect(
      find.text(
        en.upcomingSubtitle(en.upcomingRangeCustom, 'Oct 13 – Oct 20', 3),
      ),
      findsOneWidget,
    );
    // Whole days now: the task due this morning is back in Today.
    expect(sectionTitles(tester).take(2), [en.sectionOverdue, en.sectionToday]);
  });

  testWidgets('on iOS the custom range comes from date wheels', (tester) async {
    await pumpUpcoming(tester);
    await openRangeSheet(tester);
    await tester.scrollUntilVisible(
      find.text(en.upcomingRangeCustomEntry),
      100,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.tap(find.text(en.upcomingRangeCustomEntry));
    await tester.pumpAndSettle();

    expect(find.byType(CupertinoDatePicker), findsOneWidget);
    // Each end shows its day, the one the wheel does not show included.
    expect(find.text('Oct 13'), findsOneWidget);
    expect(find.text('Oct 20'), findsOneWidget);
    await tester.tap(find.text(en.upcomingRangeTo));
    await tester.pumpAndSettle();
    expect(find.text('Oct 13'), findsOneWidget);
    await tester.tap(find.text(en.pickerDone));
    await tester.pumpAndSettle();

    final saved = data.listPreferences.upcoming;
    expect(saved.preset, isNull);
    expect(saved.customFrom, DateTime(2026, 10, 13));
    expect(saved.customTo, DateTime(2026, 10, 20));
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets("the day strip shows the range's days with their open tasks; "
      'a tap picks a day, another the whole range', (tester) async {
    final semantics = tester.ensureSemantics();
    await pumpUpcoming(tester);

    expect(find.byType(DayStrip), findsOneWidget);
    for (final label in [
      en.upcomingTodaySemantics('Tue, Oct 13', 2),
      en.upcomingDaySemantics('Wed, Oct 14', 1),
      en.upcomingDaySemantics('Thu, Oct 15', 0),
      en.upcomingDaySemantics('Tue, Oct 20', 0),
    ]) {
      expect(find.bySemanticsLabel(label), findsOneWidget);
    }
    expect(day('Wed, Oct 21'), findsNothing);
    final wednesday = tester.getSemantics(day('Wed, Oct 14'));
    expect(wednesday.flagsCollection.isSelected, isNot(Tristate.isTrue));
    expect(wednesday.hint, en.upcomingShowDayHint);
    expect(wednesday.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);

    await tester.tap(day('Wed, Oct 14'));
    await tester.pumpAndSettle();
    expect(sectionTitles(tester), [en.sectionTomorrow]);
    expect(rowTitles(tester), ['Water plants']);
    final picked = tester.getSemantics(day('Wed, Oct 14'));
    expect(picked.flagsCollection.isSelected, Tristate.isTrue);
    expect(picked.hint, en.upcomingShowRangeHint);

    await tester.tap(day('Wed, Oct 14'));
    await tester.pumpAndSettle();
    expect(sectionTitles(tester), [
      en.sectionOverdue,
      en.sectionToday,
      en.sectionTomorrow,
      'Fri, Oct 16',
    ]);
    semantics.dispose();
  });

  testWidgets('the day strip tells screen readers which day is today and '
      "that a past day's open tasks are overdue", (tester) async {
    data.listPreferences.setUpcoming(
      const UpcomingPreferences(preset: DateRangePreset.thisWeek),
    );
    final semantics = tester.ensureSemantics();
    await pumpUpcoming(tester);

    for (final label in [
      en.upcomingPastDaySemantics('Mon, Oct 12', 1),
      en.upcomingTodaySemantics('Tue, Oct 13', 2),
      en.upcomingDaySemantics('Wed, Oct 14', 1),
      en.upcomingDaySemantics('Thu, Oct 15', 0),
    ]) {
      expect(find.bySemanticsLabel(label), findsOneWidget);
    }
    semantics.dispose();
  });

  testWidgets('a picked day names itself and its open tasks in the subtitle, '
      'and All days shows the whole range again', (tester) async {
    await pumpUpcoming(tester);
    final range = en.upcomingSubtitle(en.rangeNext7Days, 'Oct 13 – Oct 20', 3);
    expect(find.text(en.upcomingAllDays), findsNothing);

    await tester.tap(day('Tue, Oct 13'));
    await tester.pumpAndSettle();
    expect(find.text(range), findsNothing);
    expect(find.text(en.upcomingDaySubtitle('Tue, Oct 13', 2)), findsOneWidget);

    await tester.tap(day('Thu, Oct 15'));
    await tester.pumpAndSettle();
    expect(find.text(en.upcomingDaySubtitle('Thu, Oct 15', 0)), findsOneWidget);

    await tester.tap(find.text(en.upcomingAllDays));
    await tester.pumpAndSettle();
    expect(find.text(range), findsOneWidget);
    expect(find.text(en.upcomingAllDays), findsNothing);
    expect(sectionTitles(tester), [
      en.sectionOverdue,
      en.sectionToday,
      en.sectionTomorrow,
      'Fri, Oct 16',
    ]);
  });

  group('the subtitle row', () {
    final range = find.text(
      en.upcomingSubtitle(en.rangeNext7Days, 'Oct 13 – Oct 20', 3),
    );
    final picked = find.text(en.upcomingDaySubtitle('Wed, Oct 14', 1));
    final strip = find.byType(DayStrip);
    final allDays = find.widgetWithText(TextButton, en.upcomingAllDays);

    double listTop(WidgetTester tester) => tester
        .getTopLeft(
          find.descendant(
            of: find.byType(UpcomingScreen),
            matching: find.byType(CustomScrollView),
          ),
        )
        .dy;

    double rowHeight(WidgetTester tester) =>
        tester.getTopLeft(strip).dy - listTop(tester);

    testWidgets('is 48 dp with and without a picked day, All days filling '
        'it', (tester) async {
      // Wide enough for either subtitle on one line in the test font.
      useWindow(tester, androidTabletLandscape);
      await pumpSignedInApp(tester, sync: data, now: now);
      await openTab(tester, en.tabUpcoming);
      expect(tester.getSize(range).height, 20);
      expect(rowHeight(tester), kMinInteractiveDimension);

      await tester.tap(day('Wed, Oct 14'));
      await tester.pumpAndSettle();
      expect(tester.getSize(picked).height, 20);
      expect(rowHeight(tester), kMinInteractiveDimension);
      expect(tester.getSize(allDays).height, kMinInteractiveDimension);
      expect(tester.getBottomLeft(allDays).dy, tester.getTopLeft(strip).dy);

      await tester.tap(allDays);
      await tester.pumpAndSettle();
      expect(rowHeight(tester), kMinInteractiveDimension);
    });

    testWidgets('keeps 4 dp above and below a subtitle that wraps, two '
        'lines within 48 dp, and picking a day and All days move neither it '
        'nor the strip', (tester) async {
      await pumpUpcoming(tester);
      expect(tester.getSize(range).height, 40);
      final top = tester.getTopLeft(strip).dy;
      final middle = tester.getCenter(range).dy;
      expect(tester.getTopLeft(range).dy - listTop(tester), 4);
      expect(top - tester.getBottomLeft(range).dy, 4);
      expect(top - listTop(tester), kMinInteractiveDimension);

      await tester.tap(day('Wed, Oct 14'));
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(strip).dy, top);
      expect(tester.getCenter(picked).dy, middle);
      expect(tester.getSize(allDays).height, kMinInteractiveDimension);
      expect(tester.getBottomLeft(allDays).dy, lessThanOrEqualTo(top));

      await tester.tap(allDays);
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(strip).dy, top);
      expect(tester.getCenter(range).dy, middle);
    });
  });

  testWidgets('a picked day shows its overdue tasks too; a day without '
      'tasks has nothing planned', (tester) async {
    await pumpUpcoming(tester);

    await tester.tap(day('Tue, Oct 13'));
    await tester.pumpAndSettle();
    expect(sectionTitles(tester), [en.sectionToday]);
    expect(rowTitles(tester), ['Earlier today', 'Call mum']);

    await tester.tap(day('Thu, Oct 15'));
    await tester.pumpAndSettle();
    expect(sectionTitles(tester), ['Thu, Oct 15']);
    expect(find.byType(TaskRow), findsNothing);
    expect(find.text(en.upcomingNothingPlanned), findsOneWidget);
  });

  testWidgets('another range shows all of its days again', (tester) async {
    await pumpUpcoming(tester);
    await tester.tap(day('Wed, Oct 14'));
    await tester.pumpAndSettle();

    await openRangeSheet(tester);
    await tester.tap(find.text(en.rangeThisWeek));
    await tester.pumpAndSettle();

    expect(sectionTitles(tester).first, en.sectionOverdue);
    expect(rowTitles(tester), contains('Write report'));
  });

  testWidgets('a range of more than 31 days has no day strip', (tester) async {
    data.listPreferences.setUpcoming(
      const UpcomingPreferences(preset: DateRangePreset.thisYear),
    );
    await pumpUpcoming(tester);

    expect(find.byType(DayStrip), findsNothing);
    expect(rowTitles(tester), contains('Plan trip'));
  });

  testWidgets('the inbox is in the menu, with the unread count', (
    tester,
  ) async {
    await pumpUpcoming(tester);
    expect(find.byType(InboxButton), findsNothing);

    await tester.tap(find.byTooltip(en.moreActions));
    await tester.pumpAndSettle();
    await tester.tap(find.text(en.activityButton(0)));
    await tester.pumpAndSettle();

    expect(find.byType(InboxScreen), findsOneWidget);
  });

  testWidgets('without tasks in the range says there is nothing to do; '
      'cheerfully only for today alone', (tester) async {
    data.tasks.all = [
      sampleTask(
        id: 6,
        title: 'Plan trip',
        due: now.add(const Duration(days: 30)),
      ),
    ];
    await pumpUpcoming(tester);

    expect(find.text(en.upcomingEmptyRangeTitle), findsOneWidget);
    expect(find.text(en.upcomingEmptyRangeBody), findsOneWidget);
    expect(find.text(en.upcomingEmptyTitle), findsNothing);
    expect(find.text(en.upcomingEmptyBody), findsNothing);
    expect(find.byType(TaskRow), findsNothing);

    await openRangeSheet(tester);
    await tester.tap(find.text(en.rangeToday));
    await tester.pumpAndSettle();
    expect(find.text(en.upcomingEmptyTitle), findsOneWidget);
    expect(find.text(en.upcomingEmptyBody), findsOneWidget);
    expect(find.text(en.upcomingEmptyRangeTitle), findsNothing);
    expect(find.text(en.upcomingEmptyRangeBody), findsNothing);
  });

  testWidgets('a task marked done stays until its snackbar hides', (
    tester,
  ) async {
    await pumpUpcoming(tester);

    await tester.tap(
      find.descendant(
        of: find.widgetWithText(TaskRow, 'Call mum'),
        matching: find.byTooltip(en.taskMarkDone),
      ),
    );
    await tester.pumpAndSettle();

    expect(data.tasks.writes, ['setDone 3 true']);
    expect(
      tester.widget<Text>(find.text('Call mum')).style?.decoration,
      TextDecoration.lineThrough,
    );
    expect(sectionTitles(tester), contains(en.sectionToday));

    await tester.pump(markedDoneSnackBarDuration);
    await tester.pumpAndSettle();
    expect(find.text('Call mum'), findsNothing);
    expect(sectionTitles(tester), isNot(contains(en.sectionToday)));
  });

  testWidgets('a task marked done stays struck through in its day while the '
      'device stores the done, until its snackbar hides', (tester) async {
    await pumpUpcoming(tester);
    final hold = Completer<void>();
    data.tasks.beforeWrite = () => hold.future;

    await tester.tap(
      find.descendant(
        of: find.widgetWithText(TaskRow, 'Call mum'),
        matching: find.byTooltip(en.taskMarkDone),
      ),
    );
    await tester.pump();
    expect(
      tester.widget<Text>(find.text('Call mum')).style?.decoration,
      TextDecoration.lineThrough,
    );
    expect(sectionTitles(tester), contains(en.sectionToday));

    hold.complete();
    await tester.pumpAndSettle();
    expect(
      tester.widget<Text>(find.text('Call mum')).style?.decoration,
      TextDecoration.lineThrough,
    );
    expect(sectionTitles(tester), contains(en.sectionToday));
    expect(find.text(en.taskMarkedDone), findsOneWidget);

    await tester.pump(markedDoneSnackBarDuration);
    await tester.pumpAndSettle();
    expect(find.text('Call mum'), findsNothing);
    expect(sectionTitles(tester), isNot(contains(en.sectionToday)));
  });

  testWidgets('a repeating task marked done stays struck through in its day '
      'when its next occurrence arrives, and moves on once its Undo has gone', (
    tester,
  ) async {
    final daily = sampleTask(
      id: 3,
      title: 'Call mum',
      due: DateTime(2026, 10, 13, 18),
      repeatAfter: const Duration(days: 1),
    );
    data.tasks.all = [
      for (final task in data.tasks.all)
        if (task.id == daily.id) daily else task,
    ];
    await pumpUpcoming(tester);
    final before = rowTitles(tester);

    await tester.tap(
      find.descendant(
        of: find.widgetWithText(TaskRow, 'Call mum'),
        matching: find.byTooltip(en.taskMarkDone),
      ),
    );
    await tester.pumpAndSettle();
    data.tasks.all = [
      for (final task in data.tasks.all)
        if (task.id == daily.id)
          daily.copyWith(dueDate: DateTime(2026, 10, 14, 18).toUtc())
        else
          task,
    ];
    await tester.pumpAndSettle();
    expect(rowTitles(tester), before);
    expect(
      tester.widget<Text>(find.text('Call mum')).style?.decoration,
      TextDecoration.lineThrough,
    );
    expect(sectionTitles(tester), contains(en.sectionToday));

    await tester.pump(markedDoneSnackBarDuration);
    await tester.pumpAndSettle();
    expect(sectionTitles(tester), isNot(contains(en.sectionToday)));
    expect(
      rowTitles(tester).indexOf('Call mum'),
      rowTitles(tester).indexOf('Water plants') + 1,
    );
  });

  testWidgets('pull to refresh syncs', (tester) async {
    await pumpUpcoming(tester);

    await pullToRefresh(tester, find.byType(CustomScrollView));

    expect(data.engine.refreshInNewRunCalls, 1);
  });

  testWidgets('Refresh in the menu syncs too', (tester) async {
    await pumpUpcoming(tester);
    expect(
      find.descendant(
        of: find.byType(AppBar),
        matching: find.byTooltip(en.refresh),
      ),
      findsNothing,
    );

    await tester.tap(find.byTooltip(en.moreActions));
    await tester.pumpAndSettle();
    await tester.tap(find.text(en.refresh));
    await tester.pumpAndSettle();

    expect(data.engine.refreshInNewRunCalls, 1);
  });

  testWidgets('in German', (tester) async {
    useLocale(tester, const Locale('de'));
    usePhoneSurface(tester, logicalSize: const Size(360, 2000));
    await pumpSignedInApp(tester, sync: data, now: now);
    await openTab(tester, de.tabUpcoming);

    expect(find.textContaining(de.rangeNext7Days), findsOneWidget);
    expect(find.textContaining('3 offen'), findsOneWidget);
    expect(
      find.bySemanticsLabel(de.upcomingTodaySemantics('Di., 13. Okt.', 2)),
      findsOneWidget,
    );
    expect(sectionTitles(tester).take(3), [
      de.sectionOverdue,
      de.sectionToday,
      de.sectionTomorrow,
    ]);
  });

  testWidgets('an account switch shows the other account with its own range', (
    tester,
  ) async {
    final accounts = ThreeAccounts();
    await accounts.seed(withCarol: false);
    final tomorrow = accounts.now.add(const Duration(days: 1));
    accounts.aliceData.tasks.all = [
      sampleTask(id: 1, title: 'Alice task', due: tomorrow),
    ];
    accounts.aliceData.listPreferences.setUpcoming(
      const UpcomingPreferences(preset: DateRangePreset.next30Days),
    );
    accounts.bobData.tasks.all = [
      sampleTask(id: 1, title: 'Bob task', due: tomorrow),
    ];
    await accounts.pump(tester);
    await openTab(tester, en.tabUpcoming);
    expect(find.text('Alice task'), findsOneWidget);
    expect(find.textContaining(en.rangeNext30Days), findsOneWidget);

    await containerOf(tester)
        .read(accountSwitcherProvider)
        .switchTo(accounts.bob.id);
    await tester.pumpAndSettle();
    expect(find.byType(OverviewScreen), findsOneWidget);
    expect(
      containerOf(tester)
          .read(appRouterProvider)
          .routerDelegate
          .currentConfiguration
          .uri
          .path,
      AppRoutes.overview,
    );

    await openTab(tester, en.tabUpcoming);
    expect(find.text('Bob task'), findsOneWidget);
    expect(find.text('Alice task'), findsNothing);
    expect(find.textContaining(en.rangeNext7Days), findsOneWidget);
  });

  testWidgets('Reschedule on the Overdue heading moves the overdue tasks to '
      'today, 23:59 where their time has passed '
      '(decision log: Tasks)', (tester) async {
    await pumpUpcoming(tester);

    await tester.tap(find.text(en.overdueReschedule));
    await tester.pumpAndSettle();
    expect(find.text(en.overdueRescheduleTitle(2)), findsOneWidget);
    await tester.tap(
      find.descendant(
        of: find.byType(BottomSheet),
        matching: find.text(en.shortcutToday),
      ),
    );
    await tester.pumpAndSettle();

    final lateToday = DateChange.set(DateTime(2026, 10, 13, 23, 59).toUtc());
    expect(data.tasks.updates, [
      (1, TaskChanges(dueDate: lateToday)),
      (2, TaskChanges(dueDate: lateToday)),
    ]);
    expect(sectionTitles(tester), isNot(contains(en.sectionOverdue)));
  });

  testWidgets("Reschedule's Tomorrow chosen past midnight sets the new day's "
      'tomorrow, each task at its own time', (tester) async {
    var clock = DateTime(2026, 10, 13, 23, 59, 30);
    usePhoneSurface(tester, logicalSize: const Size(360, 2000));
    await pumpSignedInApp(
      tester,
      sync: data,
      overrides: [clockProvider.overrideWithValue(() => clock)],
    );
    await openTab(tester, en.tabUpcoming);

    await tester.tap(find.text(en.overdueReschedule));
    await tester.pumpAndSettle();
    expect(find.text(en.overdueRescheduleTitle(3)), findsOneWidget);
    clock = DateTime(2026, 10, 14, 0, 0, 10);
    await tester.tap(
      find.descendant(
        of: find.byType(BottomSheet),
        matching: find.text(en.shortcutTomorrow),
      ),
    );
    await tester.pumpAndSettle();

    DateChange on15th(int hour) =>
        DateChange.set(DateTime(2026, 10, 15, hour).toUtc());
    expect(data.tasks.updates, [
      (1, TaskChanges(dueDate: on15th(10))),
      (2, TaskChanges(dueDate: on15th(9))),
      (3, TaskChanges(dueDate: on15th(18))),
    ]);
  });

  testWidgets('Select tasks in the menu selects among the tasks shown '
      '(decision log: Tasks)', (tester) async {
    await pumpUpcoming(tester);

    await tester.tap(find.byTooltip(en.moreActions));
    await tester.pumpAndSettle();
    await tester.tap(find.text(en.selectTasks));
    await tester.pumpAndSettle();
    expect(find.text(en.overdueReschedule), findsNothing);

    await tester.tap(find.text(en.selectionSelectAll));
    await tester.pumpAndSettle();
    expect(
      find.text(en.selectionCount(rowTitles(tester).length)),
      findsOneWidget,
    );
  });

  testWidgets('a long day builds only the rows near the screen', (
    tester,
  ) async {
    data.tasks.all = [
      for (var id = 1; id <= 200; id++)
        sampleTask(
          id: id,
          title: 'Task $id',
          due: DateTime(2026, 10, 14, 8).add(Duration(minutes: id)),
        ),
    ];
    usePhoneSurface(tester);
    await pumpSignedInApp(tester, sync: data, now: now);
    await openTab(tester, en.tabUpcoming);

    expect(
      find.byType(TaskRow, skipOffstage: false).evaluate().length,
      lessThan(40),
    );
    expect(
      tester
          .widget<ListSectionHeader>(
            find.widgetWithText(ListSectionHeader, en.sectionTomorrow),
          )
          .count,
      200,
    );
    await tester.scrollUntilVisible(
      find.text('Task 200'),
      500,
      scrollable: find
          .descendant(
            of: find.byType(UpcomingScreen),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    expect(find.text('Task 200'), findsOneWidget);
    expect(
      find.byType(TaskRow, skipOffstage: false).evaluate().length,
      lessThan(40),
    );
  });

  testWidgets("a day's row keeps its state when a row above it leaves", (
    tester,
  ) async {
    data.tasks.all = [
      for (var id = 1; id <= 5; id++)
        sampleTask(
          id: id,
          title: 'Task $id',
          due: DateTime(2026, 10, 14, 8).add(Duration(minutes: id)),
        ),
    ];
    await pumpUpcoming(tester);
    State<StatefulWidget> swipeOf(String title) => tester.state(
      find.descendant(
        of: find.widgetWithText(TaskRow, title),
        matching: find.byType(SwipeActions),
      ),
    );
    final state = swipeOf('Task 4');

    data.tasks.all = [
      for (final task in data.tasks.all)
        if (task.id != 2) task,
    ];
    await tester.pumpAndSettle();

    expect(rowTitles(tester), ['Task 1', 'Task 3', 'Task 4', 'Task 5']);
    expect(swipeOf('Task 4'), same(state));
  });

  group('large text', () {
    void useTextScale(WidgetTester tester, double scale) {
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    }

    Finder dayNumber(String number) => find.descendant(
      of: find.byType(TimelineDayHead),
      matching: find.text(number),
    );

    Rect rowRect(WidgetTester tester, String title) =>
        tester.getRect(find.widgetWithText(TaskRow, title));

    testWidgets('below 1.5 times the text the days keep the date column '
        'beside their rows', (tester) async {
      useTextScale(tester, 1.3);
      await pumpUpcoming(tester);

      expect(dayNumber('14'), findsOneWidget);
      expect(
        rowRect(tester, 'Water plants').left,
        greaterThan(rowRect(tester, 'Pay the bill').left),
      );
    });

    testWidgets('from 1.5 times the text the days lose the date column, '
        'their headings say the dates, and their rows get the whole width', (
      tester,
    ) async {
      useTextScale(tester, 1.5);
      await pumpUpcoming(tester);

      expect(dayNumber('14'), findsNothing);
      expect(find.text(en.sectionTomorrow), findsOneWidget);
      final overdue = rowRect(tester, 'Pay the bill');
      final tomorrow = rowRect(tester, 'Water plants');
      expect(tomorrow.left, overdue.left);
      expect(tomorrow.width, overdue.width);
    });
  });

  testWidgets("on a tablet the app bar's title and actions line up with "
      'the band of the list below it', (tester) async {
    useWindow(tester, androidTabletLandscape);
    await pumpSignedInApp(tester, sync: data, now: now);
    await openTab(tester, en.tabUpcoming);

    final screen = tester.getRect(find.byType(UpcomingScreen));
    final inset = (screen.width - 840) / 2;
    expect(inset, greaterThan(0));
    final title = find.descendant(
      of: find.byType(AppBar),
      matching: find.text(en.tabUpcoming),
    );
    // The title starts where the cards do.
    final row = tester.getRect(find.widgetWithText(TaskRow, 'Pay the bill'));
    expect(tester.getTopLeft(title).dx, screen.left + inset + 16);
    expect(row.left, screen.left + inset + 16);
    expect(
      tester.getRect(find.byTooltip(en.moreActions)).right,
      lessThanOrEqualTo(screen.right - inset),
    );
    expect(tester.getRect(find.byType(AppBar)).width, screen.width);
  });

  testWidgets('at midnight, within a minute while it is open, the range '
      "starts on the new day, last night's task is overdue and tomorrow's "
      'is today', (tester) async {
    var current = DateTime(2026, 10, 13, 23, 30);
    data.tasks.all = [
      sampleTask(id: 3, title: 'Call mum', due: DateTime(2026, 10, 13, 23, 45)),
      sampleTask(id: 4, title: 'Water plants', due: DateTime(2026, 10, 14, 9)),
      sampleTask(id: 5, title: 'Write report', due: DateTime(2026, 10, 20, 9)),
      sampleTask(id: 6, title: 'Plan trip', due: DateTime(2026, 10, 21, 0, 15)),
    ];
    usePhoneSurface(tester, logicalSize: const Size(360, 2000));
    await pumpSignedInApp(
      tester,
      sync: data,
      overrides: [clockProvider.overrideWithValue(() => current)],
    );
    await openTab(tester, en.tabUpcoming);
    expect(
      find.text(en.upcomingSubtitle(en.rangeNext7Days, 'Oct 13 – Oct 20', 3)),
      findsOneWidget,
    );
    expect(sectionTitles(tester), [
      en.sectionToday,
      en.sectionTomorrow,
      'Tue, Oct 20',
    ]);

    current = DateTime(2026, 10, 14, 0, 30);
    await tester.pump(const Duration(minutes: 1));
    await tester.pumpAndSettle();

    expect(
      find.text(en.upcomingSubtitle(en.rangeNext7Days, 'Oct 14 – Oct 21', 3)),
      findsOneWidget,
    );
    expect(sectionTitles(tester), [
      en.sectionOverdue,
      en.sectionToday,
      'Tue, Oct 20',
      'Wed, Oct 21',
    ]);
    expect(rowTitles(tester), [
      'Call mum',
      'Water plants',
      'Write report',
      'Plan trip',
    ]);
  });
}
