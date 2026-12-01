import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vikunja_domain/vikunja_domain.dart';
import 'package:vikunja_logic/vikunja_logic.dart' show TaskById;
import 'package:vikunja_mobile/core/repositories/repository_providers.dart';
import 'package:vikunja_mobile/core/repositories/task_lists.dart';
import 'package:vikunja_mobile/core/repositories/task_search.dart';
import 'package:vikunja_mobile/core/sync/sync_status.dart';
import 'package:vikunja_mobile/features/common/presentation/list_section_header.dart';
import 'package:vikunja_mobile/features/common/presentation/search_pill.dart';
import 'package:vikunja_mobile/features/common/presentation/section_card.dart';
import 'package:vikunja_mobile/features/labels/presentation/label_color_dot.dart';
import 'package:vikunja_mobile/features/projects/presentation/project_row.dart';
import 'package:vikunja_mobile/features/projects/presentation/project_tasks_screen.dart';
import 'package:vikunja_mobile/features/search/presentation/search_page.dart';
import 'package:vikunja_mobile/features/smart_lists/presentation/label_tasks_screen.dart';
import 'package:vikunja_mobile/features/smart_lists/presentation/smart_list_screen.dart';
import 'package:vikunja_mobile/features/tasks/presentation/task_detail_sheet.dart';
import 'package:vikunja_mobile/features/tasks/presentation/task_row.dart';
import 'package:vikunja_mobile/features/tasks/presentation/task_write_feedback.dart';

import '../../helpers/label_user_fakes.dart';
import '../../helpers/pump_app.dart';
import '../../helpers/sample_data.dart';
import '../../helpers/sync_fakes.dart';

void main() {
  final now = DateTime(2026, 10, 10, 12);
  final reporting = sampleLabel(id: 5, title: 'Reporting', hexColor: '1973ff');
  late SyncFakes data;

  SyncFakes sampleData({SyncStatus? status}) {
    final data = SyncFakes(now: now, status: status);
    data.projects.all = [
      sampleProject(id: 1, title: 'Office', identifier: 'OFF'),
      sampleProject(id: 2, title: 'Reports'),
      sampleProject(id: 3, title: 'Old', archived: true),
    ];
    data.projects.savedFilters = const [
      SavedFilterRef(projectId: -2, title: 'Reports due'),
    ];
    data.tasks.all = [
      sampleTask(id: 1, title: 'Report draft', done: true),
      sampleTask(
        id: 2,
        title: 'Quarterly report',
        due: now.add(const Duration(days: 1)),
        labels: [reporting],
      ),
      sampleTask(
        id: 3,
        title: 'Notes',
        description: '<p>The report is attached</p>',
        projectId: 2,
      ),
      sampleTask(id: 4, title: 'Old report', projectId: 3, labels: [reporting]),
      sampleTask(id: 12, title: 'Twelve'),
    ];
    data.tasks.archivedProjectIds = {3};
    data.search.labels = [reporting, sampleLabel(id: 6, title: 'Home')];
    return data;
  }

  setUp(() => data = sampleData());

  Future<void> pumpApp(WidgetTester tester) => pumpSignedInApp(
    tester,
    sync: data,
    now: now,
    overrides: [
      labelRepositoryProvider.overrideWithValue(
        FakeLabelRepository(labels: data.search.labels),
      ),
    ],
  );

  Future<void> openSearch(WidgetTester tester) async {
    await pumpApp(tester);
    await tester.tap(find.byType(SearchPill));
    await tester.pumpAndSettle();
  }

  Future<void> search(WidgetTester tester, String query) async {
    await tester.enterText(
      find.descendant(
        of: find.byType(SearchPage),
        matching: find.byType(TextField),
      ),
      query,
    );
    await tester.pumpAndSettle();
  }

  // The row's key marks its slot in the card too.
  Finder labelRow(int id) => find.descendant(
    of: find.byType(SectionCardItem),
    matching: find.byKey(ValueKey(('label', id))),
  );

  List<String> headings(WidgetTester tester) => [
    for (final header in tester.widgetList<ListSectionHeader>(
      find.byType(ListSectionHeader),
    ))
      header.title,
  ];

  List<String> taskTitles(WidgetTester tester) => [
    for (final row in tester.widgetList<TaskRow>(find.byType(TaskRow)))
      row.task.title,
  ];

  testWidgets('opens from the Overview, Upcoming and Projects, and says '
      'what it finds before anything is typed', (tester) async {
    await pumpApp(tester);

    for (final tab in [null, en.tabUpcoming, en.tabProjects]) {
      if (tab != null) await openTab(tester, tab);
      // The Overview's search bar, the others' app bar button.
      await tester.tap(
        tab == null ? find.byType(SearchPill) : find.byTooltip(en.search),
      );
      await tester.pumpAndSettle();
      expect(find.byType(SearchPage), findsOneWidget);
      expect(find.text(en.searchStartTitle), findsOneWidget);
      expect(find.text(en.searchStartBody), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(SearchPage), findsNothing);
    }
  });

  testWidgets('groups tasks, projects, saved filters and labels, open tasks '
      'first, then by due date; archived projects stay out', (tester) async {
    await openSearch(tester);

    await search(tester, 'REPORT');

    expect(headings(tester), [
      en.searchTasks,
      en.searchProjects,
      en.savedFiltersHeading,
      en.searchLabels,
    ]);
    expect(taskTitles(tester), ['Quarterly report', 'Notes', 'Report draft']);
    expect(
      tester
          .widget<ListSectionHeader>(
            find.widgetWithText(ListSectionHeader, en.searchTasks),
          )
          .count,
      3,
    );
    expect(
      find.descendant(
        of: find.byType(ProjectRow),
        matching: find.text('Reports'),
      ),
      findsOneWidget,
    );
    expect(find.text('Reports due'), findsOneWidget);
    expect(labelRow(5), findsOneWidget);
    expect(
      tester
          .widget<LabelColorDot>(
            find.descendant(
              of: labelRow(5),
              matching: find.byType(LabelColorDot),
            ),
          )
          .hexColor,
      '1973ff',
    );
    expect(find.text('Old report'), findsNothing);
  });

  testWidgets('a task marked done keeps its place among the open results, '
      'struck through, until its Undo has gone, then joins the done ones', (
    tester,
  ) async {
    await openSearch(tester);
    await search(tester, 'REPORT');
    expect(taskTitles(tester), ['Quarterly report', 'Notes', 'Report draft']);
    final hold = Completer<void>();
    data.tasks.beforeWrite = () => hold.future;

    await tester.tap(
      find.descendant(
        of: find.widgetWithText(TaskRow, 'Quarterly report'),
        matching: find.byTooltip(en.taskMarkDone),
      ),
    );
    await tester.pump();
    expect(taskTitles(tester), ['Quarterly report', 'Notes', 'Report draft']);
    expect(
      tester.widget<Text>(find.text('Quarterly report')).style?.decoration,
      TextDecoration.lineThrough,
    );

    hold.complete();
    await tester.pumpAndSettle();
    expect(taskTitles(tester), ['Quarterly report', 'Notes', 'Report draft']);
    expect(find.text(en.taskMarkedDone), findsOneWidget);

    await tester.pump(markedDoneSnackBarDuration);
    await tester.pumpAndSettle();
    expect(taskTitles(tester).first, 'Notes');
    expect(
      tester
          .widget<TaskRow>(find.widgetWithText(TaskRow, 'Quarterly report'))
          .task
          .done,
      isTrue,
    );
  });

  testWidgets("a result's star and due date change its task", (tester) async {
    await openSearch(tester);
    await search(tester, 'quarterly');
    final row = find.widgetWithText(TaskRow, 'Quarterly report');

    await tester.tap(
      find.descendant(of: row, matching: find.byTooltip(en.taskAddFavourite)),
    );
    await tester.pumpAndSettle();
    expect(data.tasks.writes, ['setFavorite 2 true']);

    await tester.drag(row, const Offset(-300, 0));
    await tester.pumpAndSettle();
    await tester.tap(find.text(en.shortcutToday));
    await tester.pumpAndSettle();

    expect(data.tasks.writes, ['setFavorite 2 true', 'update 2']);
    expect(data.tasks.find(2)!.dueDate!.toLocal(), DateTime(2026, 10, 10, 12));
  });

  testWidgets('a favourite task of an archived project is found, with its '
      'Done, star and due date off, as the server refuses changes to '
      'it', (tester) async {
    data.tasks.all = [
      sampleTask(
        id: 4,
        title: 'Old report',
        projectId: 3,
        due: now.add(const Duration(days: 1)),
        favorite: true,
      ),
    ];
    await openSearch(tester);
    await search(tester, 'old report');
    final row = find.widgetWithText(TaskRow, 'Old report');
    expect(row, findsOneWidget);

    expect(tester.widget<TaskRow>(row).onDoneChanged, isNull);
    expect(tester.widget<TaskRow>(row).onFavoriteChanged, isNull);
    await tester.tap(
      find.descendant(of: row, matching: find.byType(Checkbox)),
      warnIfMissed: false,
    );
    await tester.tap(
      find.descendant(
        of: row,
        matching: find.byTooltip(en.taskRemoveFavourite),
      ),
      warnIfMissed: false,
    );
    await tester.drag(row, const Offset(-300, 0));
    await tester.pumpAndSettle();

    expect(find.text(en.shortcutToday), findsNothing);
    expect(data.tasks.writes, isEmpty);
  });

  testWidgets('Undo keeps the row in its place among the open results while '
      'the device stores it', (tester) async {
    await openSearch(tester);
    await search(tester, 'REPORT');
    await tester.tap(
      find.descendant(
        of: find.widgetWithText(TaskRow, 'Quarterly report'),
        matching: find.byTooltip(en.taskMarkDone),
      ),
    );
    await tester.pumpAndSettle();
    final hold = Completer<void>();
    data.tasks.beforeWrite = () => hold.future;

    await tester.tap(find.text(en.undo));
    await tester.pump();
    expect(taskTitles(tester).first, 'Quarterly report');
    expect(
      tester.widget<Text>(find.text('Quarterly report')).style?.decoration,
      isNull,
    );

    hold.complete();
    await tester.pumpAndSettle();
    expect(taskTitles(tester).first, 'Quarterly report');
    expect(
      tester.widget<Text>(find.text('Quarterly report')).style?.decoration,
      isNull,
    );
    expect(data.tasks.writes.last, 'undoDone 2');
  });

  testWidgets('#12 finds index 12 in any project, OFF-12 the task with that '
      'identifier', (tester) async {
    await openSearch(tester);

    await search(tester, '#12');
    expect(taskTitles(tester), ['Twelve']);

    await search(tester, 'off-12');
    expect(taskTitles(tester), ['Twelve']);
  });

  testWidgets('nothing found says so', (tester) async {
    await openSearch(tester);

    await search(tester, 'zebra');

    expect(find.text(en.searchNoResultsTitle), findsOneWidget);
    expect(find.text(en.searchNoResultsBody('zebra')), findsOneWidget);
  });

  testWidgets('clearing the field starts over', (tester) async {
    await openSearch(tester);
    await search(tester, 'report');

    await tester.tap(find.byTooltip(en.clearSearch));
    await tester.pumpAndSettle();

    expect(find.text(en.searchStartTitle), findsOneWidget);
    expect(find.byType(TaskRow), findsNothing);
  });

  testWidgets('works offline, from this device alone', (tester) async {
    data = sampleData(
      status: SyncFailed(
        failure: const NetworkFailure(NetworkProblem.unreachable),
        lastSyncedAt: now,
      ),
    );
    await openSearch(tester);

    await search(tester, 'quarterly');

    expect(taskTitles(tester), ['Quarterly report']);
  });

  testWidgets('beyond the shown tasks it says how many more match', (
    tester,
  ) async {
    data.tasks.all = [
      for (var id = 1; id <= SearchResults.maxTasks + 5; id++)
        sampleTask(id: id, title: 'Step $id'),
    ];
    await openSearch(tester);

    await search(tester, 'step');
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -50000));
    await tester.pumpAndSettle();

    expect(find.text(en.searchMoreTasks(5)), findsOneWidget);
  });

  testWidgets('the number of results is announced once typing pauses', (
    tester,
  ) async {
    await openSearch(tester);
    tester.takeAnnouncements();

    await search(tester, 'report');
    await tester.pump(SearchPage.announceDelay);

    expect(
      tester.takeAnnouncements(),
      contains(isAccessibilityAnnouncement(en.searchResultCount(6))),
    );
  });

  testWidgets('gets ready as it opens and shows progress until then', (
    tester,
  ) async {
    final indexing = data.search.indexing = Completer<void>();
    await pumpApp(tester);
    // The progress bar runs until the search is ready, so nothing settles.
    await tester.tap(find.byType(SearchPill));
    await pumpFrames(tester, 10);

    expect(data.search.queries, ['']);
    expect(find.bySemanticsLabel(en.searchPreparing), findsOneWidget);
    await tester.enterText(
      find.descendant(
        of: find.byType(SearchPage),
        matching: find.byType(TextField),
      ),
      'quarterly',
    );
    await pumpFrames(tester, 3);
    expect(find.byType(TaskRow), findsNothing);

    indexing.complete();
    await tester.pumpAndSettle();

    expect(find.bySemanticsLabel(en.searchPreparing), findsNothing);
    expect(taskTitles(tester), ['Quarterly report']);
  });

  group('a pasted task link', () {
    const server = 'https://tasks.example.org/vikunja';

    testWidgets("of a task on this device shows that task's row alone, which "
        'opens it; one result is announced', (tester) async {
      await openSearch(tester);
      tester.takeAnnouncements();

      await search(tester, '  $server/tasks/12?view=4#comment-3 ');
      await tester.pump(SearchPage.announceDelay);

      expect(headings(tester), [en.searchLinkedTask]);
      expect(taskTitles(tester), ['Twelve']);
      expect(find.text(en.searchNoResultsTitle), findsNothing);
      expect(
        tester.takeAnnouncements(),
        contains(isAccessibilityAnnouncement(en.searchResultCount(1))),
      );

      await tester.tap(find.text('Twelve'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TaskDetailSheet>(find.byType(TaskDetailSheet)).task.id,
        12,
      );
      expect(find.byType(SearchPage), findsOneWidget);
    });

    testWidgets('of a task this device does not have offers to open it, '
        'which reads it from the server', (tester) async {
      data.resolver.online[const TaskById(99)] = sampleTask(
        id: 99,
        title: 'From the server',
      );
      await openSearch(tester);

      await search(tester, '$server/tasks/99');

      expect(headings(tester), [en.searchLinkedTask]);
      expect(find.byType(TaskRow), findsNothing);
      await tester.tap(find.text(en.searchOpenLinkedTask));
      await tester.pumpAndSettle();

      expect(data.resolver.onlineRequests, [const TaskById(99)]);
      expect(find.byType(TaskDetailSheet), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(TaskDetailSheet),
          matching: find.text('From the server'),
        ),
        findsOneWidget,
      );
    });

    testWidgets("another server's link, a relative path and another page of "
        'the server are searched as text', (tester) async {
      await openSearch(tester);

      for (final query in [
        'https://evil.example.org/vikunja/tasks/12',
        '/vikunja/tasks/12',
        'tasks/12',
        '$server/tasks/12/edit',
        '$server/projects/1',
      ]) {
        await search(tester, query);
        expect(find.text(en.searchLinkedTask), findsNothing, reason: query);
        expect(find.text(en.searchOpenLinkedTask), findsNothing, reason: query);
        expect(
          find.text(en.searchNoResultsTitle),
          findsOneWidget,
          reason: query,
        );
      }

      await search(tester, 'twelve');
      expect(taskTitles(tester), ['Twelve']);
    });
  });

  group('opens', () {
    testWidgets('a task in its sheet over the search', (tester) async {
      await openSearch(tester);
      await search(tester, 'quarterly');

      await tester.tap(find.text('Quarterly report'));
      await tester.pumpAndSettle();

      expect(find.byType(TaskDetailSheet), findsOneWidget);
      expect(find.byType(SearchPage), findsOneWidget);
    });

    testWidgets('a project in the Projects tab; the search opens again with '
        'the query', (tester) async {
      await openSearch(tester);
      await search(tester, 'office');

      await tester.tap(find.text('Office'));
      await tester.pumpAndSettle();

      expect(find.byType(SearchPage), findsNothing);
      expect(find.byType(ProjectTasksScreen), findsOneWidget);
      expect(find.widgetWithText(AppBar, 'Office'), findsOneWidget);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip(en.search));
      await tester.pumpAndSettle();
      final field = tester.widget<TextField>(
        find.descendant(
          of: find.byType(SearchPage),
          matching: find.byType(TextField),
        ),
      );
      expect(field.controller!.text, 'office');
      expect(
        field.controller!.selection,
        const TextSelection(baseOffset: 0, extentOffset: 6),
      );
      expect(find.byType(ProjectRow), findsOneWidget);
    });

    testWidgets('a saved filter as its list', (tester) async {
      await openSearch(tester);
      await search(tester, 'due');

      await tester.tap(find.text('Reports due'));
      await tester.pumpAndSettle();

      expect(find.byType(SmartListScreen), findsOneWidget);
      expect(find.widgetWithText(AppBar, 'Reports due'), findsOneWidget);
    });

    testWidgets("a label as its open tasks in a saved filter's scope: outside "
        'archived projects, and favourites anywhere; back returns to the '
        'search', (tester) async {
      data.tasks.all = [
        ...data.tasks.all,
        sampleTask(
          id: 13,
          title: 'Old favourite report',
          projectId: 3,
          labels: [reporting],
          favorite: true,
        ),
      ];
      await openSearch(tester);
      await search(tester, 'reporting');

      await tester.tap(labelRow(5));
      await tester.pumpAndSettle();

      expect(find.byType(LabelTasksScreen), findsOneWidget);
      expect(find.widgetWithText(AppBar, 'Reporting'), findsOneWidget);
      expect(taskTitles(tester), ['Quarterly report', 'Old favourite report']);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(SearchPage), findsOneWidget);
    });

    testWidgets('a label without open tasks says so', (tester) async {
      await openSearch(tester);
      await search(tester, 'home');

      await tester.tap(find.text('Home'));
      await tester.pumpAndSettle();

      expect(find.text(en.labelTasksEmptyTitle), findsOneWidget);
      expect(find.text(en.labelTasksEmptyBody('Home')), findsOneWidget);
    });
  });
}
