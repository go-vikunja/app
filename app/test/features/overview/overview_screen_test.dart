import 'dart:async';
import 'dart:ui' show CheckedState, Tristate;

import 'package:flutter/semantics.dart'
    show CustomSemanticsAction, SemanticsAction;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vikunja_domain/vikunja_domain.dart';
import 'package:vikunja_mobile/core/repositories/task_lists.dart';
import 'package:vikunja_mobile/core/sync/sync_status.dart';
import 'package:vikunja_mobile/core/time/clock_provider.dart';
import 'package:vikunja_mobile/features/accounts/presentation/account_switcher_button.dart';
import 'package:vikunja_mobile/features/common/presentation/data_failure_card.dart';
import 'package:vikunja_mobile/features/common/presentation/list_section_header.dart';
import 'package:vikunja_mobile/features/common/presentation/refreshable_list.dart';
import 'package:vikunja_mobile/features/common/presentation/search_pill.dart';
import 'package:vikunja_mobile/features/common/presentation/section_card.dart';
import 'package:vikunja_mobile/features/inbox/presentation/inbox_button.dart';
import 'package:vikunja_mobile/features/overview/presentation/overview_screen.dart';
import 'package:vikunja_mobile/features/search/presentation/search_page.dart';
import 'package:vikunja_mobile/features/sync/presentation/sync_progress_bar.dart';
import 'package:vikunja_mobile/features/tasks/presentation/task_detail_sheet.dart';
import 'package:vikunja_mobile/features/tasks/presentation/task_meta.dart';
import 'package:vikunja_mobile/features/tasks/presentation/task_row.dart';

import '../../helpers/pump_app.dart';
import '../../helpers/sample_data.dart';
import '../../helpers/sync_fakes.dart';

void main() {
  final now = DateTime(2026, 10, 10, 12);
  late SyncFakes data;
  final work = sampleProject(id: 1, title: 'Work', identifier: 'WORK');
  final home = sampleProject(id: 2, title: 'Home');
  final light = sampleLabel(id: 1, title: 'Sunny', hexColor: 'ffeb10');
  final dark = sampleLabel(id: 2, title: 'Night', hexColor: '1a1a1a');

  List<Task> openTasks() => [
    sampleTask(
      id: 1,
      title: 'Pay the bill',
      due: now.subtract(const Duration(days: 1)),
      identifier: 'WORK-1',
      priority: TaskPriority.urgent,
      labels: [light, dark],
    ),
    sampleTask(
      id: 2,
      title: 'Call mum',
      projectId: 2,
      due: now.add(const Duration(hours: 6)),
      favorite: true,
    ),
    sampleTask(
      id: 3,
      title: 'Write report',
      due: now.add(const Duration(days: 3)),
      identifier: 'WORK-3',
      priority: TaskPriority.high,
    ),
    sampleTask(
      id: 4,
      title: 'Plan trip',
      due: now.add(const Duration(days: 20)),
    ),
    sampleTask(id: 5, title: 'Someday', priority: TaskPriority.medium),
  ];

  setUp(() {
    data = SyncFakes(now: now);
    data.projects.all = [work, home];
    data.tasks.all = [
      ...openTasks(),
      sampleTask(id: 6, title: 'Already done', done: true),
    ];
  });

  Future<void> pumpOverview(WidgetTester tester) async {
    // Tall enough for every section, which the list builds lazily.
    usePhoneSurface(tester, logicalSize: const Size(360, 1800));
    await pumpSignedInApp(tester, sync: data, now: now);
  }

  SemanticsFinder greeting() => find.semantics.byLabel(
    RegExp(en.overviewGreetingAfternoon('Alice Example')),
  );

  List<String> sectionTitles(WidgetTester tester) => [
    for (final header in tester.widgetList<ListSectionHeader>(
      find.byType(ListSectionHeader),
    ))
      header.title,
  ];

  testWidgets('groups the open tasks by due date with project and due', (
    tester,
  ) async {
    await pumpOverview(tester);

    expect(sectionTitles(tester), [
      en.sectionOverdue,
      en.sectionToday,
      en.sectionNextSevenDays,
      en.sectionLater,
      en.sectionNoDueDate,
    ]);
    expect(find.byType(TaskRow), findsNWidgets(5));
    expect(find.text('Already done'), findsNothing);
    expect(
      find.descendant(
        of: find.ancestor(
          of: find.text('Pay the bill'),
          matching: find.byType(TaskRow),
        ),
        matching: find.text('Work'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.ancestor(
          of: find.text('Call mum'),
          matching: find.byType(TaskRow),
        ),
        matching: find.text('Home'),
      ),
      findsOneWidget,
    );
    expect(find.textContaining('WORK-'), findsNothing);
    expect(find.textContaining('#'), findsNothing);
    expect(find.text(en.relativeYesterday), findsOneWidget);
    expect(find.text('in 6 hours'), findsOneWidget);
    expect(find.text('in 3 days'), findsOneWidget);
    expect(find.text('in 20 days'), findsOneWidget);
    // Synced just now: no quiet sync at start.
    expect(data.engine.refreshCalls, 0);
  });

  testWidgets('a search bar and a greeting with the date, the tasks left '
      'for today and the bell take the place of the app bar', (tester) async {
    await pumpOverview(tester);

    final overview = find.byType(OverviewScreen);
    expect(
      find.descendant(of: overview, matching: find.byType(AppBar)),
      findsNothing,
    );
    expect(find.byTooltip(en.refresh), findsNothing);
    expect(
      find.descendant(
        of: find.byType(SearchPill),
        matching: find.byType(AccountSwitcherButton),
      ),
      findsOneWidget,
    );
    expect(find.text('Saturday, October 10'), findsOneWidget);
    expect(
      find.text(en.overviewGreetingAfternoon('Alice Example')),
      findsOneWidget,
    );
    // The overdue bill and the call due later today.
    expect(find.text(en.overviewTasksLeftToday(2)), findsOneWidget);
    expect(
      find.descendant(of: overview, matching: find.byType(InboxButton)),
      findsOneWidget,
    );

    await tester.tap(find.text(en.search));
    await tester.pumpAndSettle();
    expect(find.byType(SearchPage), findsOneWidget);
  });

  testWidgets('a task marked done no longer counts as left for today', (
    tester,
  ) async {
    await pumpOverview(tester);

    await tester.tap(
      find.descendant(
        of: find.widgetWithText(TaskRow, 'Call mum'),
        matching: find.byTooltip(en.taskMarkDone),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text(en.overviewTasksLeftToday(1)), findsOneWidget);
  });

  for (final (hour, greet) in [
    (5, en.overviewGreetingMorning),
    (11, en.overviewGreetingMorning),
    (17, en.overviewGreetingAfternoon),
    (18, en.overviewGreetingEvening),
    (2, en.overviewGreetingEvening),
  ]) {
    testWidgets('at $hour o’clock it says ${greet('…')}', (tester) async {
      usePhoneSurface(tester);
      data.tasks.all = [sampleTask(id: 4, title: 'Plan trip')];
      await pumpSignedInApp(
        tester,
        sync: data,
        now: DateTime(2026, 10, 10, hour),
      );

      expect(find.text(greet('Alice Example')), findsOneWidget);
      expect(find.text(en.overviewTasksLeftToday(0)), findsOneWidget);
    });
  }

  testWidgets('sections are cards with their count; the overdue title takes '
      'the error colour', (tester) async {
    await pumpOverview(tester);

    final headers = tester
        .widgetList<ListSectionHeader>(find.byType(ListSectionHeader))
        .map((header) => (header.title, header.count, header.countLabel));
    final oneTask = en.sectionTaskCount(1);
    expect(headers, [
      (en.sectionOverdue, 1, oneTask),
      (en.sectionToday, 1, oneTask),
      (en.sectionNextSevenDays, 1, oneTask),
      (en.sectionLater, 1, oneTask),
      (en.sectionNoDueDate, 1, oneTask),
    ]);
    expect(find.byType(SectionCardItem), findsNWidgets(5));
    final context = tester.element(find.byType(OverviewScreen));
    final colors = Theme.of(context).colorScheme;
    expect(
      tester.widget<Text>(find.text(en.sectionOverdue)).style?.color,
      colors.error,
    );
    expect(
      tester.widget<Text>(find.text(en.sectionToday)).style?.color,
      colors.primary,
    );
  });

  testWidgets('the header in German', (tester) async {
    useLocale(tester, const Locale('de'));
    await pumpOverview(tester);

    expect(find.text('Samstag, 10. Oktober'), findsOneWidget);
    expect(
      find.text(de.overviewGreetingAfternoon('Alice Example')),
      findsOneWidget,
    );
    expect(find.text(de.overviewTasksLeftToday(2)), findsOneWidget);
    expect(find.text(de.search), findsOneWidget);
  });

  testWidgets('overdue due dates use the error colour', (tester) async {
    await pumpOverview(tester);

    final overdue = tester.widget<Text>(find.text(en.relativeYesterday));
    final context = tester.element(find.text(en.relativeYesterday));
    expect(overdue.style?.color, Theme.of(context).colorScheme.error);
    final upcoming = tester.widget<Text>(find.text('in 3 days'));
    expect(upcoming.style?.color, isNot(Theme.of(context).colorScheme.error));
  });

  testWidgets('shows priority flags from medium up, labels in their colour', (
    tester,
  ) async {
    await pumpOverview(tester);

    expect(find.byType(PriorityFlag), findsNWidgets(3));
    expect(find.text(en.priorityUrgent), findsOneWidget);
    expect(find.text(en.priorityHigh), findsOneWidget);
    expect(find.text(en.priorityMedium), findsOneWidget);
    expect(find.byType(LabelPill), findsNWidgets(2));
    final sunny = tester.widget<Text>(find.text('Sunny'));
    expect(sunny.style?.color, const Color(0xFF000000));
    final night = tester.widget<Text>(find.text('Night'));
    expect(night.style?.color, const Color(0xFFFFFFFF));
    expect(find.byTooltip(en.taskRemoveFavourite), findsOneWidget);
    expect(find.byTooltip(en.taskAddFavourite), findsNWidgets(4));
  });

  testWidgets('a row is one semantics node with title, due and labels, next '
      'to the done and favourite controls', (tester) async {
    final semantics = tester.ensureSemantics();
    await pumpOverview(tester);

    final node = tester.getSemantics(find.text('Pay the bill'));
    expect(node.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
    expect(node.label, isNot(contains(en.taskMarkDone)));
    expect(node.label, contains('Pay the bill'));
    expect(node.label, contains(en.taskOverdueSemantics(en.relativeYesterday)));
    expect(node.label, contains(en.prioritySemantics(en.priorityUrgent)));
    expect(node.label, contains(en.labelSemantics('Sunny')));
    expect(
      tester.getSemantics(find.text('Write report')).label,
      contains(en.taskDueSemantics('in 3 days')),
    );
    final row = find.widgetWithText(TaskRow, 'Pay the bill');
    final done = tester.getSemantics(
      find.descendant(of: row, matching: find.byTooltip(en.taskMarkDone)),
    );
    expect(done.label, en.taskDone);
    expect(done.tooltip, isEmpty);
    expect(done.flagsCollection.isChecked, CheckedState.isFalse);
    expect(done.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
    expect(done.flagsCollection.isSelected, isNot(Tristate.isTrue));
    final star = tester.getSemantics(
      find.descendant(of: row, matching: find.byTooltip(en.taskAddFavourite)),
    );
    expect(star.flagsCollection.isToggled, Tristate.isFalse);
    expect(
      tester
          .getSemantics(find.byTooltip(en.taskRemoveFavourite))
          .flagsCollection
          .isToggled,
      Tristate.isTrue,
    );
    semantics.dispose();
  });

  testWidgets('the minimum priority setting decides which flags show', (
    tester,
  ) async {
    data.shared.settings = const UserSettings(minimumPriority: 4);
    await pumpOverview(tester);

    expect(find.byType(PriorityFlag), findsOneWidget);
    expect(find.text(en.priorityUrgent), findsOneWidget);
  });

  testWidgets('tasks of archived projects stay out', (tester) async {
    data.tasks.archivedProjectIds = {2};
    await pumpOverview(tester);

    expect(find.text('Call mum'), findsNothing);
    expect(find.byType(TaskRow), findsNWidgets(4));
  });

  group('with a saved filter picked for it on the web', () {
    const filter = SavedFilterRef(projectId: -14, title: 'My Open Tasks');

    testWidgets("shows the filter's open tasks under a note naming it and "
        'when they were downloaded', (tester) async {
      data.tasks
        ..overviewFilter = filter
        ..overviewSnapshot = ListSnapshot(
          positions: const {1: 0, 3: 0, 6: 0},
          loadedAt: now.subtract(const Duration(minutes: 5)),
        );
      await pumpOverview(tester);

      expect(
        find.text(en.overviewFilterNotice('My Open Tasks', '5 minutes ago')),
        findsOneWidget,
      );
      expect(sectionTitles(tester), [
        en.sectionOverdue,
        en.sectionNextSevenDays,
      ]);
      expect(find.byType(TaskRow), findsNWidgets(2));
      expect(find.text('Call mum'), findsNothing);
      expect(find.text('Already done'), findsNothing);
    });

    testWidgets('evaluated here, its open matches show under a note naming '
        'it, without a time or a download state', (tester) async {
      data.tasks
        ..overviewFilter = filter
        ..overviewMatches = {1, 3, 6};
      await pumpOverview(tester);

      expect(
        find.text(en.overviewFilterSubtitle('My Open Tasks')),
        findsOneWidget,
      );
      expect(find.byType(TaskRow), findsNWidgets(2));

      data.tasks.overviewMatches = {6};
      await tester.pumpAndSettle();
      expect(
        find.text(en.overviewFilterEmptyBody('My Open Tasks')),
        findsOneWidget,
      );
      expect(find.text(en.overviewFilterNotDownloadedTitle), findsNothing);
    });

    testWidgets('a task of an archived project it lists has its Done and '
        'star off, as the server refuses changes to it', (tester) async {
      data.projects.all = [
        work,
        sampleProject(id: 2, title: 'Home', archived: true),
      ];
      data.tasks
        ..overviewFilter = filter
        ..overviewMatches = {1, 2};
      await pumpOverview(tester);

      TaskRow row(String title) =>
          tester.widget<TaskRow>(find.widgetWithText(TaskRow, title));
      expect(row('Call mum').onDoneChanged, isNull);
      expect(row('Call mum').onFavoriteChanged, isNull);
      expect(row('Pay the bill').onDoneChanged, isNotNull);
      expect(row('Pay the bill').onFavoriteChanged, isNotNull);
    });

    testWidgets('a download that finished after the last tick reads as now', (
      tester,
    ) async {
      data.tasks
        ..overviewFilter = filter
        ..overviewSnapshot = ListSnapshot(
          positions: const {1: 0},
          loadedAt: now.add(const Duration(seconds: 50)),
        );
      await pumpOverview(tester);

      expect(
        find.text(en.overviewFilterNotice('My Open Tasks', en.relativeNow)),
        findsOneWidget,
      );
    });

    testWidgets('never downloaded, online it has not downloaded yet', (
      tester,
    ) async {
      data.tasks.overviewFilter = filter;
      await pumpOverview(tester);

      expect(find.text(en.overviewFilterNotDownloadedTitle), findsOneWidget);
      expect(find.text(en.overviewFilterNotLoadedTitle), findsNothing);
      expect(
        find.text(en.overviewFilterNotLoadedBody('My Open Tasks')),
        findsOneWidget,
      );
    });

    testWidgets('never downloaded, offline it says it loads once online', (
      tester,
    ) async {
      // The quiet sync at start finds no connection.
      data = SyncFakes(
        now: now,
        status: SyncIdle(lastSyncedAt: now.subtract(const Duration(hours: 2))),
      );
      data.engine.onRefresh = () async =>
          throw const NetworkFailure(NetworkProblem.unreachable);
      data.tasks.overviewFilter = filter;
      await pumpOverview(tester);

      expect(find.text(en.overviewFilterNotLoadedTitle), findsOneWidget);
      expect(
        find.text(en.overviewFilterNotLoadedBody('My Open Tasks')),
        findsOneWidget,
      );
      expect(
        find.text(en.overviewFilterSubtitle('My Open Tasks')),
        findsOneWidget,
      );
      expect(find.byType(TaskRow), findsNothing);
    });

    testWidgets('downloaded without open tasks, it is all done', (
      tester,
    ) async {
      data.tasks
        ..overviewFilter = filter
        ..overviewSnapshot = ListSnapshot(loadedAt: now);
      await pumpOverview(tester);

      expect(find.text(en.overviewEmptyTitle), findsOneWidget);
      expect(
        find.text(en.overviewFilterEmptyBody('My Open Tasks')),
        findsOneWidget,
      );
    });

    testWidgets('in German, the default filter by its German name', (
      tester,
    ) async {
      useLocale(tester, const Locale('de'));
      data.tasks.overviewFilter = filter;
      await pumpOverview(tester);

      expect(find.text(de.overviewFilterNotDownloadedTitle), findsOneWidget);
      expect(
        find.text(de.overviewFilterSubtitle('Meine offenen Aufgaben')),
        findsOneWidget,
      );
      expect(
        find.text(de.overviewFilterNotLoadedBody('Meine offenen Aufgaben')),
        findsOneWidget,
      );
      expect(find.textContaining('My Open Tasks'), findsNothing);
    });

    testWidgets('another saved filter keeps its own title', (tester) async {
      useLocale(tester, const Locale('de'));
      data.tasks
        ..overviewFilter = const SavedFilterRef(
          projectId: -15,
          title: 'Errands',
        )
        ..overviewSnapshot = ListSnapshot(loadedAt: now);
      await pumpOverview(tester);

      expect(find.text(de.overviewFilterEmptyBody('Errands')), findsOneWidget);
    });
  });

  testWidgets('tapping a row opens the detail sheet', (tester) async {
    await pumpOverview(tester);

    await tester.tap(find.text('Write report'));
    await tester.pumpAndSettle();

    final sheet = find.byType(TaskDetailSheet);
    expect(sheet, findsOneWidget);
    expect(
      find.descendant(of: sheet, matching: find.text('Write report')),
      findsOneWidget,
    );
  });

  testWidgets('without open tasks says all done', (tester) async {
    data.tasks.all = [sampleTask(id: 6, title: 'Already done', done: true)];
    await pumpOverview(tester);

    expect(find.text(en.overviewEmptyTitle), findsOneWidget);
    expect(find.text(en.overviewEmptyBody), findsOneWidget);
    expect(
      find.widgetWithText(FloatingActionButton, en.newTask),
      findsOneWidget,
    );
  });

  testWidgets('without a project that takes new tasks there is no New task '
      'button, and the empty state does not point to it', (tester) async {
    data.projects.all = [
      work.copyWith(maxPermission: Permission.read),
      home.copyWith(isArchived: true),
    ];
    data.tasks.all = [];
    await pumpOverview(tester);

    expect(find.byType(FloatingActionButton), findsNothing);
    expect(find.text(en.overviewEmptyQuietBody), findsOneWidget);
    expect(find.text(en.overviewEmptyBody), findsNothing);

    data.projects.all = [work, home];
    await tester.pumpAndSettle();

    expect(
      find.widgetWithText(FloatingActionButton, en.newTask),
      findsOneWidget,
    );
    expect(find.text(en.overviewEmptyBody), findsOneWidget);
  });

  testWidgets('a change in the local data shows without a refresh', (
    tester,
  ) async {
    await pumpOverview(tester);

    data.tasks.all = [sampleTask(id: 7, title: 'Just synced')];
    await tester.pumpAndSettle();

    expect(find.byType(TaskRow), findsOneWidget);
    expect(find.text('Just synced'), findsOneWidget);
  });

  testWidgets('a refresh the server fails keeps the rows and shows a notice', (
    tester,
  ) async {
    await pumpOverview(tester);
    data.engine.onRefresh = () async => throw const ServerFailure(502);

    await pullToRefresh(tester, find.byType(CustomScrollView));

    expect(find.byType(TaskRow), findsNWidgets(5));
    expect(find.text(en.dataFailureRefreshTitle), findsOneWidget);
    expect(find.textContaining(en.dataFailureStaleNote), findsOneWidget);
    expect(data.engine.refreshInNewRunCalls, 1);

    data.engine.onRefresh = () async =>
        data.tasks.all = openTasks().sublist(0, 2);
    await tester.tap(find.text(en.retry));
    await tester.pumpAndSettle();

    expect(find.byType(DataFailureCard), findsNothing);
    expect(find.byType(TaskRow), findsNWidgets(2));
    expect(data.engine.refreshInNewRunCalls, 2);
  });

  testWidgets('offline, a refresh shows the quiet notice over the saved data', (
    tester,
  ) async {
    await pumpOverview(tester);
    data.engine.onRefresh = () async =>
        throw const NetworkFailure(NetworkProblem.unreachable);

    await pullToRefresh(tester, find.byType(CustomScrollView));

    expect(find.byType(TaskRow), findsNWidgets(5));
    expect(find.textContaining(en.offlineNotice), findsOneWidget);
    expect(find.byType(DataFailureCard), findsNothing);

    // Back online, the next sync clears it.
    data.engine.onRefresh = null;
    await pullToRefresh(tester, find.byType(CustomScrollView));
    expect(find.textContaining(en.offlineNotice), findsNothing);
  });

  testWidgets('the quiet sync at start failing offline shows the notice too', (
    tester,
  ) async {
    data = SyncFakes(
      now: now,
      status: SyncIdle(lastSyncedAt: now.subtract(const Duration(hours: 2))),
    );
    data.projects.all = [work, home];
    data.tasks.all = openTasks();
    data.engine.onRefresh = () async =>
        throw const NetworkFailure(NetworkProblem.timeout);

    await pumpOverview(tester);

    expect(data.engine.refreshCalls, 1);
    expect(find.byType(TaskRow), findsNWidgets(5));
    expect(find.textContaining(en.offlineNotice), findsOneWidget);
    expect(find.byType(DataFailureCard), findsNothing);
  });

  testWidgets('a quiet sync at start that fails on the server shows nothing', (
    tester,
  ) async {
    data = SyncFakes(
      now: now,
      status: SyncIdle(lastSyncedAt: now.subtract(const Duration(hours: 2))),
    );
    data.tasks.all = openTasks();
    data.engine.onRefresh = () async => throw const ServerFailure(500);

    await pumpOverview(tester);

    expect(data.engine.refreshCalls, 1);
    expect(find.textContaining(en.offlineNotice), findsNothing);
    expect(find.byType(DataFailureCard), findsNothing);
    expect(find.byType(TaskRow), findsNWidgets(5));
  });

  testWidgets('the greeting is the heading and names the route, as the '
      "other tabs' app bar titles do", (tester) async {
    final semantics = tester.ensureSemantics();
    await pumpOverview(tester);

    final node = tester.getSemantics(
      find.text(en.overviewGreetingAfternoon('Alice Example')),
    );
    expect(node, isSemantics(isHeader: true, namesRoute: true));
    expect(node.label, startsWith(en.tabOverview));
    semantics.dispose();
  });

  testWidgets('screen readers refresh from the greeting, which cannot pull '
      'the list', (tester) async {
    final semantics = tester.ensureSemantics();
    await pumpOverview(tester);
    data.engine.onRefresh = () async =>
        data.tasks.all = openTasks().sublist(0, 1);

    tester.semantics.customAction(
      greeting(),
      CustomSemanticsAction(label: en.refresh),
    );
    await tester.pumpAndSettle();

    expect(data.engine.refreshInNewRunCalls, 1);
    expect(find.byType(TaskRow), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('the refresh action waits for a running sync', (tester) async {
    final semantics = tester.ensureSemantics();
    await pumpOverview(tester);
    final run = Completer<void>();
    data.engine.onRefresh = () => run.future;
    bool offersRefresh() => greeting()
        .evaluate()
        .single
        .getSemanticsData()
        .hasAction(SemanticsAction.customAction);

    tester.semantics.customAction(
      greeting(),
      CustomSemanticsAction(label: en.refresh),
    );
    await tester.pump();
    expect(offersRefresh(), isFalse);

    run.complete();
    await tester.pumpAndSettle();
    expect(offersRefresh(), isTrue);
    expect(data.engine.refreshInNewRunCalls, 1);
    semantics.dispose();
  });

  group('a server that does not answer', () {
    Future<void> startPull(WidgetTester tester) async {
      final list = find.byType(CustomScrollView);
      await tester.fling(
        list,
        Offset(0, tester.getSize(list).height / 2),
        1000,
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
    }

    // The quiet sync bar under way never settles.
    Future<void> outlastSpinner(WidgetTester tester) async {
      await tester.pump(RefreshableList.spinnerLimit);
      await tester.pump(const Duration(seconds: 1));
    }

    Finder note() => find.text(en.refreshWaitingNotice);

    testWidgets("the pull's spinner ends after a while, and the refresh goes "
        'on under the quiet sync bar, with a note above the saved data', (
      tester,
    ) async {
      await pumpOverview(tester);
      final run = Completer<void>();
      data.engine.onRefresh = () => run.future;

      await startPull(tester);
      expect(find.byType(RefreshProgressIndicator), findsOneWidget);
      expect(note(), findsNothing);

      await outlastSpinner(tester);
      expect(find.byType(RefreshProgressIndicator), findsNothing);
      expect(
        find.descendant(
          of: find.byType(SyncProgressBar),
          matching: find.byType(LinearProgressIndicator),
        ),
        findsOneWidget,
      );
      expect(note(), findsOneWidget);
      expect(find.byType(TaskRow), findsNWidgets(5));
      expect(data.engine.refreshInNewRunCalls, 1);

      // A pull meanwhile waits for the run under way and then starts one of
      // its own, with the spinner again for at most the limit
      // (decision log: Sync).
      await startPull(tester);
      expect(find.byType(RefreshProgressIndicator), findsOneWidget);
      expect(note(), findsNothing);
      await outlastSpinner(tester);
      expect(data.engine.refreshInNewRunCalls, 2);
      expect(find.byType(RefreshProgressIndicator), findsNothing);
      expect(note(), findsOneWidget);

      data.tasks.all = openTasks().sublist(0, 2);
      run.complete();
      await tester.pumpAndSettle();
      expect(note(), findsNothing);
      expect(find.byType(TaskRow), findsNWidgets(2));
    });

    testWidgets('screen readers hear the note when it appears', (tester) async {
      final semantics = tester.ensureSemantics();
      await pumpOverview(tester);
      final run = Completer<void>();
      data.engine.onRefresh = () => run.future;

      await startPull(tester);
      await outlastSpinner(tester);

      expect(
        tester.getSemantics(note()),
        isSemantics(label: en.refreshWaitingNotice, isLiveRegion: true),
      );
      run.complete();
      await tester.pumpAndSettle();
      semantics.dispose();
    });

    testWidgets('a refresh that then fails offline leaves it to the '
        'offline banner', (tester) async {
      await pumpOverview(tester);
      final run = Completer<void>();
      data.engine.onRefresh = () => run.future;

      await startPull(tester);
      await outlastSpinner(tester);
      expect(note(), findsOneWidget);

      run.completeError(const NetworkFailure(NetworkProblem.timeout));
      await tester.pumpAndSettle();
      expect(note(), findsNothing);
      expect(find.byType(DataFailureCard), findsNothing);
    });

    testWidgets('a refresh that answers in time shows no note', (tester) async {
      await pumpOverview(tester);
      data.engine.onRefresh = () => Future.delayed(const Duration(seconds: 3));

      await startPull(tester);
      await outlastSpinner(tester);
      await tester.pumpAndSettle();

      expect(note(), findsNothing);
      expect(find.byType(RefreshProgressIndicator), findsNothing);
      expect(data.engine.refreshInNewRunCalls, 1);
    });
  });

  group('"now" moves on', () {
    late DateTime current;

    void lifecycle(WidgetTester tester, List<AppLifecycleState> states) =>
        states.forEach(tester.binding.handleAppLifecycleStateChanged);

    Future<void> pumpLateEvening(WidgetTester tester) async {
      current = DateTime(2026, 10, 10, 22);
      data = SyncFakes(now: current);
      data.tasks.all = [
        sampleTask(id: 1, title: 'Late task', due: DateTime(2026, 10, 10, 23)),
      ];
      await pumpSignedInApp(
        tester,
        sync: data,
        overrides: [clockProvider.overrideWithValue(() => current)],
      );
      expect(sectionTitles(tester), [en.sectionToday]);
      expect(find.text('in 1 hour'), findsOneWidget);
    }

    testWidgets('coming back to the app re-evaluates sections and labels', (
      tester,
    ) async {
      await pumpLateEvening(tester);
      current = DateTime(2026, 10, 11, 8);

      lifecycle(tester, const [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]);
      await tester.pumpAndSettle();

      expect(sectionTitles(tester), [en.sectionOverdue]);
      expect(find.text('9 hours ago'), findsOneWidget);
    });

    testWidgets('every minute while in front, never in the background', (
      tester,
    ) async {
      await pumpLateEvening(tester);
      current = DateTime(2026, 10, 11, 8);

      await tester.pump(const Duration(minutes: 1));

      expect(sectionTitles(tester), [en.sectionOverdue]);
      expect(find.text('9 hours ago'), findsOneWidget);

      lifecycle(tester, const [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
      ]);
      current = DateTime(2026, 10, 11, 10);
      await tester.pump(const Duration(minutes: 1));
      expect(find.text('9 hours ago'), findsOneWidget);

      lifecycle(tester, const [
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]);
      await tester.pumpAndSettle();
      expect(find.text('11 hours ago'), findsOneWidget);
    });
  });

  testWidgets('a session the server ended points to the account tab', (
    tester,
  ) async {
    await pumpOverview(tester);
    data.engine.onRefresh = () async =>
        throw const SessionEnded(SessionEndReason.expired, code: 16003);

    await pullToRefresh(tester, find.byType(CustomScrollView));

    expect(
      find.text(en.dataFailureSessionEnded('tasks.example.org')),
      findsOneWidget,
    );
  });

  testWidgets('German sections, relative dates and the offline notice', (
    tester,
  ) async {
    useLocale(tester, const Locale('de'));
    await pumpOverview(tester);

    expect(sectionTitles(tester).first, de.sectionOverdue);
    expect(find.text(de.relativeYesterday), findsOneWidget);
    expect(find.text('in 3 Tagen'), findsOneWidget);

    data.engine.onRefresh = () async =>
        throw const NetworkFailure(NetworkProblem.unreachable);
    await pullToRefresh(tester, find.byType(CustomScrollView));
    expect(find.textContaining(de.offlineNotice), findsOneWidget);
  });
}
