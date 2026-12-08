import 'dart:async';

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vikunja_domain/vikunja_domain.dart';
import 'package:vikunja_mobile/core/auth/auth_providers.dart';
import 'package:vikunja_mobile/core/repositories/list_preferences.dart';
import 'package:vikunja_mobile/core/repositories/task_lists.dart';
import 'package:vikunja_mobile/core/sync/sync_status.dart';
import 'package:vikunja_mobile/features/common/presentation/data_failure_card.dart';
import 'package:vikunja_mobile/features/common/presentation/empty_state.dart';
import 'package:vikunja_mobile/features/common/presentation/list_section_header.dart';
import 'package:vikunja_mobile/features/common/presentation/menu_items.dart';
import 'package:vikunja_mobile/features/projects/presentation/manage/new_project_sheet.dart';
import 'package:vikunja_mobile/features/projects/presentation/project_row.dart';
import 'package:vikunja_mobile/features/projects/presentation/project_tasks_screen.dart';
import 'package:vikunja_mobile/features/projects/presentation/projects_screen.dart';
import 'package:vikunja_mobile/features/smart_lists/application/smart_list_providers.dart';
import 'package:vikunja_mobile/features/smart_lists/presentation/smart_list_row.dart';
import 'package:vikunja_mobile/features/smart_lists/presentation/smart_list_screen.dart';
import 'package:vikunja_mobile/features/tasks/presentation/favourite_button.dart';
import 'package:vikunja_mobile/features/tasks/presentation/task_row.dart';

import '../../helpers/auth_fakes.dart';
import '../../helpers/pump_app.dart';
import '../../helpers/sample_data.dart';
import '../../helpers/server_connections.dart';
import '../../helpers/sync_fakes.dart';

Future<void> refreshFromMenu(WidgetTester tester) async {
  await tester.tap(find.byTooltip(en.moreActions));
  await tester.pumpAndSettle();
  await tester.tap(find.text(en.refresh));
}

CheckedMenuItem<Object?> checkedItem(WidgetTester tester, String label) =>
    tester.widget<CheckedMenuItem<Object?>>(
      find.ancestor(
        of: find.text(label),
        matching: find.byWidgetPredicate((w) => w is CheckedMenuItem),
      ),
    );

void main() {
  final now = DateTime(2026, 10, 10, 12);
  late SyncFakes data;

  List<Project> tree() => [
    sampleProject(id: 1, title: 'Work', position: 200, hexColor: '1973ff'),
    sampleProject(id: 2, title: 'Home', position: 100, favorite: true),
    sampleProject(id: 3, title: 'Reports', parent: 1, position: 20),
    sampleProject(id: 4, title: 'Admin', parent: 1, position: 10),
    sampleProject(id: 5, title: 'Old', archived: true),
  ];

  setUp(() {
    data = SyncFakes(now: now);
    data.projects.all = tree();
  });

  List<String> rowTitles(WidgetTester tester) => [
    for (final row in tester.widgetList<ProjectRow>(find.byType(ProjectRow)))
      row.project.title,
  ];

  Future<void> pumpProjects(WidgetTester tester) async {
    await pumpSignedInApp(tester, sync: data, now: now);
    await openTab(tester, en.tabProjects);
  }

  testWidgets('shows favourites first, then the tree by position', (
    tester,
  ) async {
    await pumpProjects(tester);

    expect(find.text(en.projectsFavouritesHeading), findsOneWidget);
    expect(find.text(en.projectsAllHeading), findsOneWidget);
    expect(rowTitles(tester), ['Home', 'Home', 'Work', 'Admin', 'Reports']);
    expect(find.text('Old'), findsNothing);
    expect(
      find.text(ProjectRow.detailsLine([en.projectChildCount(2)])),
      findsOneWidget,
    );
    final stars = find.descendant(
      of: find.byType(ProjectRow),
      matching: find.byType(FilledStar),
    );
    expect(stars, findsNWidgets(2));
    expect(
      find.ancestor(
        of: stars,
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is Semantics &&
              widget.properties.label == en.favouriteLabel,
        ),
      ),
      findsNWidgets(2),
    );
  });

  testWidgets("a project's open tasks show beside its subprojects, done "
      "ones and its subprojects' not counted", (tester) async {
    data.tasks.all = [
      sampleTask(id: 1, title: 'Open'),
      sampleTask(id: 2, title: 'Also open'),
      sampleTask(id: 3, title: 'Done', done: true),
      sampleTask(id: 4, title: 'In a subproject', projectId: 3),
    ];
    await pumpProjects(tester);

    expect(
      find.text(
        ProjectRow.detailsLine([
          en.smartListOpenTaskCount(2),
          en.projectChildCount(2),
        ]),
      ),
      findsOneWidget,
    );
    expect(
      find.text(ProjectRow.detailsLine([en.smartListOpenTaskCount(1)])),
      findsOneWidget,
    );
  });

  test("a project's details break only between their parts, never between "
      'a count and its noun', () {
    final line = ProjectRow.detailsLine([
      de.smartListOpenTaskCount(2),
      de.projectChildCount(1),
    ]);

    expect(
      line.replaceAll('\u00A0', ' '),
      '${de.smartListOpenTaskCount(2)} · ${de.projectChildCount(1)}',
    );
    expect(line.split(' '), [
      '2\u00A0offene',
      'Aufgaben\u00A0·',
      '1\u00A0Unterprojekt',
    ]);
    expect(ProjectRow.detailsLine(['Aufgaben: 2']), 'Aufgaben:\u00A02');
  });

  testWidgets('in a narrow column the details wrap between their parts', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          // The test font's glyphs are 14 wide: room for the first part
          // and the next count, not for its noun.
          child: SizedBox(
            width: 300,
            child: Text(
              ProjectRow.detailsLine(['2 offene Aufgaben', '1 Unterprojekt']),
              style: const TextStyle(fontSize: 14),
            ),
          ),
        ),
      ),
    );

    final paragraph = tester.renderObject<RenderParagraph>(
      find.byType(RichText),
    );
    final line = ProjectRow.detailsLine([
      '2 offene Aufgaben',
      '1 Unterprojekt',
    ]);
    List<TextBox> boxes(String part) {
      final start = line.indexOf(part);
      return paragraph.getBoxesForSelection(
        TextSelection(baseOffset: start, extentOffset: start + part.length),
      );
    }

    final tasks = boxes('2\u00A0offene Aufgaben');
    final subprojects = boxes('1\u00A0Unterprojekt');
    expect(tasks.map((box) => box.top).toSet(), hasLength(1));
    expect(subprojects.map((box) => box.top).toSet(), hasLength(1));
    expect(subprojects.first.top, greaterThan(tasks.first.top));
    expect(subprojects.first.left, 0);
  });

  testWidgets('at twice the text size, a part longer than the line wraps '
      'between its words, never inside one', (tester) async {
    final line = ProjectRow.detailsLine([
      '12 offene Aufgaben',
      '1 Unterprojekt',
    ]);
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          // 14 glyphs of 28: the longest part, "1 Unterprojekt", fits, the
          // first does not.
          child: SizedBox(
            width: 392,
            child: Text(
              line,
              style: const TextStyle(fontSize: 14),
              textScaler: const TextScaler.linear(2),
            ),
          ),
        ),
      ),
    );

    final paragraph = tester.renderObject<RenderParagraph>(
      find.byType(RichText),
    );
    double topOf(int offset) => paragraph
        .getBoxesForSelection(
          TextSelection(baseOffset: offset, extentOffset: offset + 1),
        )
        .first
        .top;
    final starts = [
      0,
      for (var offset = 1; offset < line.length; offset++)
        if (line[offset] != ' ' && topOf(offset) > topOf(offset - 1)) offset,
    ];
    expect(starts.length, greaterThan(1));
    for (final start in starts.skip(1)) {
      expect(line[start - 1], ' ', reason: 'the line at $start');
    }
    expect(starts.map(line.substring).last, '1\u00A0Unterprojekt');
  });

  testWidgets('children are indented and can be collapsed', (tester) async {
    await pumpProjects(tester);
    final parentLeft = tester.getTopLeft(find.text('Work')).dx;
    final childLeft = tester.getTopLeft(find.text('Admin')).dx;
    expect(childLeft, greaterThan(parentLeft));
    expect(
      tester.getSemantics(find.byTooltip(en.projectCollapse('Work'))),
      isSemantics(
        tooltip: en.projectCollapse('Work'),
        isButton: true,
        hasExpandedState: true,
        isExpanded: true,
      ),
    );

    await tester.tap(find.byTooltip(en.projectCollapse('Work')));
    await tester.pumpAndSettle();
    expect(rowTitles(tester), ['Home', 'Home', 'Work']);
    expect(
      tester.getSemantics(find.byTooltip(en.projectExpand('Work'))),
      isSemantics(
        tooltip: en.projectExpand('Work'),
        isButton: true,
        hasExpandedState: true,
        isExpanded: false,
      ),
    );

    await tester.tap(find.byTooltip(en.projectExpand('Work')));
    await tester.pumpAndSettle();
    expect(rowTitles(tester), ['Home', 'Home', 'Work', 'Admin', 'Reports']);
  });

  testWidgets('tapping a project opens its tasks', (tester) async {
    await pumpProjects(tester);

    await tester.tap(find.text('Reports'));
    await tester.pumpAndSettle();

    expect(find.byType(ProjectTasksScreen), findsOneWidget);
    expect(find.widgetWithText(AppBar, 'Reports'), findsOneWidget);
  });

  group('New project', () {
    final button = find.widgetWithText(FloatingActionButton, en.projectNew);

    FloatingActionButton fab(WidgetTester tester) =>
        tester.widget(find.byType(FloatingActionButton));

    Future<void> scrollToEnd(WidgetTester tester) async {
      final list = tester.state<ScrollableState>(
        find
            .descendant(
              of: find.byType(ProjectsScreen),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      list.position.jumpTo(list.position.maxScrollExtent);
      await tester.pumpAndSettle();
    }

    testWidgets('is a labelled floating button, not in the app bar', (
      tester,
    ) async {
      usePhoneSurface(tester);
      await pumpProjects(tester);

      expect(button, findsOneWidget);
      expect(
        find.descendant(
          of: button,
          matching: find.byIcon(Icons.create_new_folder_outlined),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byType(AppBar),
          matching: find.byTooltip(en.projectNew),
        ),
        findsNothing,
      );

      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(find.byType(NewProjectSheet), findsOneWidget);
    });

    testWidgets('from 1.5 times the text only its icon, named New project', (
      tester,
    ) async {
      usePhoneSurface(tester);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await pumpProjects(tester);

      expect(button, findsNothing);
      expect(
        tester.getSize(find.byType(FloatingActionButton)),
        const Size.square(56),
      );
      await tester.tap(find.byTooltip(en.projectNew));
      await tester.pumpAndSettle();
      expect(find.byType(NewProjectSheet), findsOneWidget);
    });

    testWidgets('offline it stays, dimmed, with the reason; back online it '
        'opens the sheet', (tester) async {
      usePhoneSurface(tester);
      await pumpProjects(tester);

      data.engine.emit(
        SyncFailed(
          failure: const NetworkFailure(NetworkProblem.unreachable),
          lastSyncedAt: now,
        ),
      );
      await tester.pumpAndSettle();
      expect(button, findsOneWidget);
      expect(fab(tester).onPressed, isNull);
      expect(fab(tester).tooltip, en.projectChangeNeedsConnection);
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(find.byType(NewProjectSheet), findsNothing);

      data.engine.emit(SyncIdle(lastSyncedAt: now));
      await tester.pumpAndSettle();
      expect(fab(tester).tooltip, isNull);
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(find.byType(NewProjectSheet), findsOneWidget);
    });

    testWidgets('the end of the tree scrolls clear of it', (tester) async {
      usePhoneSurface(tester);
      data.projects.all = [
        for (var id = 1; id <= 20; id++)
          sampleProject(id: id, title: 'Project $id', position: id * 10.0),
      ];
      data.projects.savedFilters = const [
        SavedFilterRef(projectId: -2, title: 'Urgent'),
      ];
      await pumpProjects(tester);
      await scrollToEnd(tester);

      final lastRow = find.byKey(const ValueKey('new saved filter'));
      expect(lastRow, findsOneWidget);
      expect(
        tester.getRect(lastRow).bottom,
        lessThanOrEqualTo(tester.getRect(button).top),
      );
    });

    testWidgets('beside the rail the tree has no floating button of its own, '
        "and the rail's offers it", (tester) async {
      await pumpProjects(tester);

      final rail = find.descendant(
        of: find.byType(NavigationRail),
        matching: find.byType(FloatingActionButton),
      );
      expect(find.byType(FloatingActionButton), findsOneWidget);
      expect(rail, findsOneWidget);
      expect(
        find.descendant(of: rail, matching: find.byTooltip(en.projectNew)),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: rail,
          matching: find.byIcon(Icons.create_new_folder_outlined),
        ),
        findsOneWidget,
      );
    });

    testWidgets('without projects the empty state offers no button of its '
        'own and stays clear of the floating one', (tester) async {
      usePhoneSurface(tester);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      data.projects.all = [];
      await pumpProjects(tester);

      expect(find.text(en.projectsEmptyTitle), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(EmptyState),
          matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
        ),
        findsNothing,
      );
      expect(find.text(en.savedFilterNew), findsNothing);
      await scrollToEnd(tester);
      expect(
        tester.getRect(find.byType(EmptyState)).bottom,
        lessThanOrEqualTo(tester.getRect(find.byTooltip(en.projectNew)).top),
      );
    });
  });

  testWidgets("the menu's labels start at one line, the checked ones' too, "
      'in rows of one height', (tester) async {
    await pumpProjects(tester);
    await tester.tap(find.byTooltip(en.moreActions));
    await tester.pumpAndSettle();

    final labels = [
      en.refresh,
      en.savedFilterNew,
      en.projectsShowSavedFilters,
      en.projectsShowArchived,
    ];
    final starts = {
      for (final label in labels) tester.getTopLeft(find.text(label)).dx,
    };
    expect(starts, hasLength(1));
    final heights = {
      for (final label in labels)
        tester
            .getSize(
              find.ancestor(
                of: find.text(label),
                matching: find.byWidgetPredicate((w) => w is PopupMenuItem),
              ),
            )
            .height,
    };
    expect(heights, {kMinInteractiveDimension});
    expect(checkedItem(tester, en.projectsShowSavedFilters).checked, isTrue);
    expect(
      find.descendant(
        of: find.ancestor(
          of: find.text(en.projectsShowSavedFilters),
          matching: find.byWidgetPredicate((w) => w is CheckedMenuItem),
        ),
        matching: find.byIcon(Icons.done),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.ancestor(
          of: find.text(en.projectsShowArchived),
          matching: find.byWidgetPredicate((w) => w is CheckedMenuItem),
        ),
        matching: find.byIcon(Icons.done),
      ),
      findsNothing,
    );
  });

  testWidgets('a refresh the server fails is explained above the list', (
    tester,
  ) async {
    await pumpProjects(tester);
    data.engine.onRefresh = () async => throw const ServerFailure(502);

    await refreshFromMenu(tester);
    await tester.pumpAndSettle();

    expect(find.byType(DataFailureCard), findsOneWidget);
    expect(
      find.text(en.failureUnavailableExplanation('tasks.example.org')),
      findsOneWidget,
    );
    expect(find.text('Work'), findsOneWidget);

    data.engine.onRefresh = null;
    await tester.tap(find.text(en.retry));
    await tester.pumpAndSettle();

    expect(find.byType(DataFailureCard), findsNothing);
    expect(find.text('Work'), findsOneWidget);
  });

  testWidgets('pull to refresh runs a sync, whose result shows', (
    tester,
  ) async {
    await pumpProjects(tester);
    data.engine.onRefresh = () async =>
        data.projects.all = [sampleProject(id: 9, title: 'Fresh')];

    await pullToRefresh(tester, find.byType(CustomScrollView));

    expect(rowTitles(tester), ['Fresh']);
    expect(data.engine.refreshInNewRunCalls, 1);
  });

  testWidgets('Refresh in the menu runs a sync without a drag', (tester) async {
    await pumpProjects(tester);
    data.engine.onRefresh = () async =>
        data.projects.all = [sampleProject(id: 9, title: 'Fresh')];

    await refreshFromMenu(tester);
    await tester.pumpAndSettle();

    expect(rowTitles(tester), ['Fresh']);
    expect(data.engine.refreshInNewRunCalls, 1);
  });

  testWidgets('a failure notice and collapsed state do not outlive the '
      'account', (tester) async {
    final auth = AuthFakes();
    final bob = await auth.seedAccount(
      oauthServer230(),
      tokens: issueTokens(
        issuedAt: DateTime.now().toUtc(),
        userId: 8,
        username: 'bob',
      ),
      activate: false,
    );
    data.accounts[bob.id] = AccountDataFakes(now: now)
      ..projects.all = [sampleProject(id: 7, title: 'Bob project')];
    await pumpSignedInApp(tester, sync: data, auth: auth, now: now);
    await openTab(tester, en.tabProjects);
    await tester.tap(find.byTooltip(en.projectCollapse('Work')));
    await tester.pumpAndSettle();
    data.engine.onRefresh = () async => throw const ServerFailure(502);
    await refreshFromMenu(tester);
    await tester.pumpAndSettle();
    expect(find.byType(DataFailureCard), findsOneWidget);
    expect(rowTitles(tester), ['Home', 'Home', 'Work']);

    await containerOf(tester).read(accountRegistryProvider).setActive(bob.id);
    await tester.pumpAndSettle();
    await openTab(tester, en.tabProjects);

    expect(find.byType(DataFailureCard), findsNothing);
    expect(rowTitles(tester), ['Bob project']);
  });

  group('sections', () {
    final filters = [
      const SavedFilterRef(projectId: -2, title: 'Zeta', isFavorite: true),
      const SavedFilterRef(projectId: -3, title: 'alpha'),
      const SavedFilterRef(projectId: -4, title: 'My Open Tasks'),
    ];

    final favoritesRow = find.widgetWithText(
      SmartListRow,
      en.projectsFavouriteTasks,
    );

    List<String> headings(WidgetTester tester) => [
      for (final header in tester.widgetList<ListSectionHeader>(
        find.byType(ListSectionHeader),
      ))
        header.title,
    ];

    /// Every row's title in order, smart lists and projects alike.
    List<String> rows(WidgetTester tester) => [
      for (final element
          in find
              .byWidgetPredicate((w) => w is SmartListRow || w is ProjectRow)
              .evaluate())
        switch (element.widget) {
          final SmartListRow row => row.title,
          final ProjectRow row => row.project.title,
          _ => '',
        },
    ];

    testWidgets('the favourites first (the Favorites list, favourite saved '
        'filters and projects), then the tree, then every saved filter by '
        'title', (tester) async {
      usePhoneSurface(tester, logicalSize: const Size(360, 1600));
      data.projects.savedFilters = filters;
      data.tasks.all = [
        sampleTask(id: 1, title: 'Starred', favorite: true),
        sampleTask(id: 2, title: 'Also starred', favorite: true),
        sampleTask(id: 3, title: 'Plain'),
      ];
      await pumpProjects(tester);

      expect(headings(tester), [
        en.projectsFavouritesHeading,
        en.projectsAllHeading,
        en.savedFiltersHeading,
      ]);
      expect(rows(tester), [
        en.projectsFavouriteTasks,
        'Zeta',
        'Home',
        'Home',
        'Work',
        'Admin',
        'Reports',
        'alpha',
        en.savedFilterMyOpenTasks,
        'Zeta',
      ]);
      expect(find.text(en.smartListOpenTaskCount(2)), findsOneWidget);
      expect(find.byIcon(Icons.filter_list), findsNWidgets(4));
    });

    testWidgets('the Favorites row is not named like the heading above it, '
        'its list keeps the name', (tester) async {
      data.tasks.all = [sampleTask(id: 1, title: 'Starred', favorite: true)];
      await pumpProjects(tester);

      expect(find.text(en.projectsFavouritesHeading), findsOneWidget);
      expect(favoritesRow, findsOneWidget);

      await tester.tap(favoritesRow);
      await tester.pumpAndSettle();
      expect(
        find.widgetWithText(AppBar, en.projectFavouritesTitle),
        findsOneWidget,
      );
    });

    testWidgets('the tree waits for the saved filters too, so an account '
        'with saved filters only shows no empty state first', (tester) async {
      final filters = StreamController<List<SavedFilterRef>>();
      addTearDown(filters.close);
      await pumpSignedInApp(
        tester,
        sync: data,
        now: now,
        overrides: [savedFiltersProvider.overrideWith((ref) => filters.stream)],
      );
      await tester.tap(find.text(en.tabProjects));
      await pumpFrames(tester, 5);

      expect(find.byType(ProjectRow), findsNothing);
      expect(find.text(en.projectsLoading), findsOneWidget);

      filters.add(const [SavedFilterRef(projectId: -2, title: 'Zeta')]);
      await tester.pumpAndSettle();
      expect(headings(tester), [
        en.projectsFavouritesHeading,
        en.projectsAllHeading,
        en.savedFiltersHeading,
      ]);
    });

    testWidgets('the Favorites list shows only while a task is a favourite', (
      tester,
    ) async {
      data.tasks.all = [sampleTask(id: 1, title: 'Plain')];
      await pumpProjects(tester);
      expect(favoritesRow, findsNothing);

      data.tasks.all = [sampleTask(id: 1, title: 'Plain', favorite: true)];
      await tester.pumpAndSettle();
      expect(favoritesRow, findsOneWidget);
      expect(find.text(en.smartListOpenTaskCount(1)), findsOneWidget);

      data.tasks.all = [sampleTask(id: 1, title: 'Plain', done: true)];
      await tester.pumpAndSettle();
      expect(favoritesRow, findsNothing);
    });

    testWidgets('without saved filters there is no such section', (
      tester,
    ) async {
      await pumpProjects(tester);

      expect(headings(tester), [
        en.projectsFavouritesHeading,
        en.projectsAllHeading,
      ]);
    });

    testWidgets('only saved filters are no empty state', (tester) async {
      data.projects.all = [];
      data.projects.savedFilters = [filters[1]];
      await pumpProjects(tester);

      expect(find.text(en.projectsEmptyTitle), findsNothing);
      expect(headings(tester), [en.savedFiltersHeading]);
    });

    testWidgets('the Favorites list and a saved filter open as lists', (
      tester,
    ) async {
      // The saved filters are below the tree.
      usePhoneSurface(tester, logicalSize: const Size(360, 1600));
      data.projects.savedFilters = filters;
      data.tasks.all = [sampleTask(id: 1, title: 'Starred', favorite: true)];
      await pumpProjects(tester);

      await tester.tap(favoritesRow);
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<SmartListScreen>(find.byType(SmartListScreen))
            .pseudoProjectId,
        -1,
      );
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();

      await tester.tap(find.text('alpha'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<SmartListScreen>(find.byType(SmartListScreen))
            .pseudoProjectId,
        -3,
      );
      expect(find.byType(ProjectTasksScreen), findsNothing);
    });

    testWidgets('the menu hides the saved filters, favourite ones too, and '
        'shows them again; the choice is kept for the account', (tester) async {
      usePhoneSurface(tester, logicalSize: const Size(360, 1600));
      data.projects.savedFilters = filters;
      data.tasks.all = [sampleTask(id: 1, title: 'Starred', favorite: true)];
      await pumpProjects(tester);
      await tester.tap(find.byTooltip(en.moreActions));
      await tester.pumpAndSettle();
      expect(checkedItem(tester, en.projectsShowSavedFilters).checked, isTrue);

      await tester.tap(find.text(en.projectsShowSavedFilters));
      await tester.pumpAndSettle();

      expect(headings(tester), [
        en.projectsFavouritesHeading,
        en.projectsAllHeading,
      ]);
      expect(rows(tester), [
        en.projectsFavouriteTasks,
        'Home',
        'Home',
        'Work',
        'Admin',
        'Reports',
      ]);
      expect(find.byIcon(Icons.filter_list), findsNothing);
      expect(data.listPreferences.projectTree.showSavedFilters, isFalse);
      expect(data.listPreferences.saves, ['projectTree']);

      await tester.tap(find.byTooltip(en.moreActions));
      await tester.pumpAndSettle();
      expect(find.text(en.savedFilterNew), findsOneWidget);
      expect(checkedItem(tester, en.projectsShowSavedFilters).checked, isFalse);
      await tester.tap(find.text(en.projectsShowSavedFilters));
      await tester.pumpAndSettle();

      expect(headings(tester), [
        en.projectsFavouritesHeading,
        en.projectsAllHeading,
        en.savedFiltersHeading,
      ]);
      expect(data.listPreferences.projectTree.showSavedFilters, isTrue);
    });

    testWidgets('hidden, the tree does not wait for them', (tester) async {
      data.listPreferences.setProjectTree(
        const ProjectTreePreferences(showSavedFilters: false),
      );
      final filters = StreamController<List<SavedFilterRef>>();
      addTearDown(filters.close);
      await pumpSignedInApp(
        tester,
        sync: data,
        now: now,
        overrides: [savedFiltersProvider.overrideWith((ref) => filters.stream)],
      );
      await openTab(tester, en.tabProjects);

      expect(find.text(en.projectsLoading), findsNothing);
      expect(rowTitles(tester), ['Home', 'Home', 'Work', 'Admin', 'Reports']);
    });

    testWidgets('hidden, only saved filters are the empty state, which '
        'leaves a new saved filter to the menu', (tester) async {
      data.projects.all = [];
      data.projects.savedFilters = filters;
      data.listPreferences.setProjectTree(
        const ProjectTreePreferences(showSavedFilters: false),
      );
      await pumpProjects(tester);

      expect(find.text(en.projectsEmptyTitle), findsOneWidget);
      expect(find.byTooltip(en.projectNew), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(EmptyState),
          matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
        ),
        findsNothing,
      );
      expect(find.text(en.savedFilterNew), findsNothing);

      await tester.tap(find.byTooltip(en.moreActions));
      await tester.pumpAndSettle();
      expect(find.text(en.savedFilterNew), findsOneWidget);
    });

    testWidgets('are in German', (tester) async {
      usePhoneSurface(tester, logicalSize: const Size(360, 1600));
      useLocale(tester, const Locale('de'));
      data.projects.savedFilters = filters;
      data.tasks.all = [sampleTask(id: 1, title: 'Starred', favorite: true)];
      await pumpSignedInApp(tester, sync: data, now: now);
      await openTab(tester, de.tabProjects);

      expect(headings(tester), [
        de.projectsFavouritesHeading,
        de.projectsAllHeading,
        de.savedFiltersHeading,
      ]);
      expect(find.text(de.projectsFavouriteTasks), findsOneWidget);
      expect(find.text(de.savedFilterMyOpenTasks), findsOneWidget);
      expect(find.text(de.smartListOpenTaskCount(1)), findsOneWidget);

      await tester.tap(find.byTooltip(de.moreActions));
      await tester.pumpAndSettle();
      expect(find.text(de.projectsShowSavedFilters), findsOneWidget);
    });
  });

  group('archived projects', () {
    Future<void> toggleArchived(WidgetTester tester) async {
      await tester.tap(find.byTooltip(en.moreActions));
      await tester.pumpAndSettle();
      await tester.tap(
        find.ancestor(
          of: find.text(en.projectsShowArchived),
          matching: find.byWidgetPredicate(
            (widget) => widget is CheckedMenuItem,
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    setUp(() {
      data.projects.all = [
        ...tree(),
        sampleProject(id: 6, title: 'Old notes', parent: 5, archived: true),
      ];
    });

    testWidgets('the menu shows them in the tree, marked, and hides them '
        'again; the choice is kept for the account', (tester) async {
      await pumpProjects(tester);
      expect(find.text('Old'), findsNothing);

      await toggleArchived(tester);

      // By position; the archived ones come first here.
      expect(rowTitles(tester), [
        'Home',
        'Old',
        'Old notes',
        'Home',
        'Work',
        'Admin',
        'Reports',
      ]);
      expect(
        find.descendant(
          of: find.widgetWithText(ProjectRow, 'Old notes'),
          matching: find.byIcon(Icons.archive_outlined),
        ),
        findsOneWidget,
      );
      expect(
        tester
            .widgetList<Icon>(find.byIcon(Icons.archive_outlined))
            .map((icon) => icon.semanticLabel),
        [en.projectArchived, en.projectArchived],
      );
      expect(data.listPreferences.projectTree.showArchived, isTrue);
      expect(data.listPreferences.saves, ['projectTree']);

      await tester.tap(find.byTooltip(en.moreActions));
      await tester.pumpAndSettle();
      expect(checkedItem(tester, en.projectsShowArchived).checked, isTrue);
      await tester.tap(find.text(en.projectsShowArchived));
      await tester.pumpAndSettle();

      expect(find.text('Old'), findsNothing);
      expect(data.listPreferences.projectTree.showArchived, isFalse);
    });

    testWidgets('shown at start when the account chose so', (tester) async {
      data.listPreferences.setProjectTree(
        const ProjectTreePreferences(showArchived: true),
      );
      await pumpProjects(tester);

      expect(find.text('Old'), findsOneWidget);
    });

    testWidgets('an archived project says so and offers no new task; its '
        'rows show done and favourite without changing them', (tester) async {
      data.tasks.all = [
        sampleTask(id: 1, title: 'Old idea', projectId: 6),
        sampleTask(id: 2, title: 'Live task'),
      ];
      await pumpProjects(tester);
      await toggleArchived(tester);

      await tester.tap(find.text('Old notes'));
      await tester.pumpAndSettle();

      expect(find.byType(ProjectTasksScreen), findsOneWidget);
      expect(find.text(en.projectArchivedNote), findsOneWidget);
      expect(find.byType(FloatingActionButton), findsNothing);
      final archivedRow = tester.widget<TaskRow>(
        find.widgetWithText(TaskRow, 'Old idea'),
      );
      expect(archivedRow.onDoneChanged, isNull);
      expect(archivedRow.onFavoriteChanged, isNull);

      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Work'));
      await tester.pumpAndSettle();
      expect(find.text(en.projectArchivedNote), findsNothing);
      expect(find.byType(FloatingActionButton), findsOneWidget);
      final liveRow = tester.widget<TaskRow>(
        find.widgetWithText(TaskRow, 'Live task'),
      );
      expect(liveRow.onDoneChanged, isNotNull);
      expect(liveRow.onFavoriteChanged, isNotNull);
    });
  });

  testWidgets('the collapsed projects are kept for the account', (
    tester,
  ) async {
    data.listPreferences.setProjectTree(
      const ProjectTreePreferences(collapsed: {1}),
    );
    await pumpProjects(tester);
    expect(rowTitles(tester), ['Home', 'Home', 'Work']);

    await tester.tap(find.byTooltip(en.projectExpand('Work')));
    await tester.pumpAndSettle();

    expect(rowTitles(tester), ['Home', 'Home', 'Work', 'Admin', 'Reports']);
    expect(data.listPreferences.projectTree.collapsed, isEmpty);
    expect(data.listPreferences.saves, ['projectTree']);
  });
}
