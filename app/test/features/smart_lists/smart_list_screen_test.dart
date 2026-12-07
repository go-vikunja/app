import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vikunja_domain/vikunja_domain.dart';
import 'package:vikunja_mobile/app/router/app_router.dart';
import 'package:vikunja_mobile/core/auth/token_store.dart';
import 'package:vikunja_mobile/core/repositories/task_lists.dart';
import 'package:vikunja_mobile/core/sync/sync_status.dart';
import 'package:vikunja_mobile/core/time/clock_provider.dart';
import 'package:vikunja_mobile/features/common/presentation/data_failure_card.dart';
import 'package:vikunja_mobile/features/common/presentation/list_section_header.dart';
import 'package:vikunja_mobile/features/quick_add/application/quick_add_service_provider.dart';
import 'package:vikunja_mobile/features/smart_lists/presentation/smart_list_screen.dart';
import 'package:vikunja_mobile/features/tasks/presentation/create/new_task_sheet.dart';
import 'package:vikunja_mobile/features/tasks/presentation/task_row.dart';
import 'package:vikunja_mobile/features/tasks/presentation/task_selection.dart';
import 'package:vikunja_mobile/features/tasks/presentation/task_write_feedback.dart';

import '../../helpers/fake_quick_add_service.dart';
import '../../helpers/pump_app.dart';
import '../../helpers/sample_data.dart';
import '../../helpers/sync_fakes.dart';

void main() {
  final now = DateTime(2026, 10, 10, 12);
  const unreachable = NetworkFailure(NetworkProblem.unreachable);
  const filter = SavedFilterRef(projectId: -2, title: 'Due this week');
  late SyncFakes data;

  setUp(() {
    data = SyncFakes(now: now);
    data.projects.all = [
      sampleProject(id: 1, title: 'Work'),
      sampleProject(id: 2, title: 'Inbox', hexColor: 'e8445a'),
      sampleProject(id: 3, title: 'Old', archived: true),
    ];
    data.projects.savedFilters = [
      filter,
      const SavedFilterRef(projectId: -3, title: 'My Open Tasks'),
    ];
    data.tasks.all = [
      sampleTask(
        id: 1,
        title: 'Overdue star',
        due: now.subtract(const Duration(days: 1)),
        favorite: true,
      ),
      sampleTask(
        id: 2,
        title: 'Inbox star',
        projectId: 2,
        due: now.add(const Duration(hours: 2)),
        favorite: true,
      ),
      sampleTask(id: 3, title: 'Undated star', favorite: true),
      sampleTask(id: 4, title: 'Plain'),
      sampleTask(id: 5, title: 'Done star', done: true, favorite: true),
      sampleTask(id: 6, title: 'Archived star', projectId: 3, favorite: true),
    ];
    data.tasks.archivedProjectIds = {3};
  });

  List<String> headings(WidgetTester tester) => [
    for (final header in tester.widgetList<ListSectionHeader>(
      find.byType(ListSectionHeader),
    ))
      header.title,
  ];

  List<String> rowTitles(WidgetTester tester) => [
    for (final row in tester.widgetList<TaskRow>(find.byType(TaskRow)))
      row.task.title,
  ];

  Future<void> openList(
    WidgetTester tester,
    int pseudoProjectId, {
    bool settle = true,
  }) async {
    await pumpSignedInApp(
      tester,
      sync: data,
      now: now,
      overrides: [
        quickAddServiceProvider.overrideWithValue(FakeQuickAddService()),
      ],
    );
    containerOf(tester)
        .read(appRouterProvider)
        .go(AppRoutes.project(pseudoProjectId));
    if (settle) {
      await tester.pumpAndSettle();
    } else {
      await pumpFrames(tester, 3);
    }
  }

  group('Favorites', () {
    testWidgets('the open favourite tasks outside archived projects, grouped '
        'like the Overview, with their projects', (tester) async {
      await openList(tester, Project.favoritesId);

      expect(find.byType(SmartListScreen), findsOneWidget);
      expect(
        find.widgetWithText(AppBar, en.projectFavouritesTitle),
        findsOneWidget,
      );
      expect(headings(tester), [
        en.sectionOverdue,
        en.sectionToday,
        en.sectionNoDueDate,
      ]);
      expect(rowTitles(tester), ['Overdue star', 'Inbox star', 'Undated star']);
      expect(
        tester
            .widget<TaskRow>(find.widgetWithText(TaskRow, 'Inbox star'))
            .projectTitle,
        en.projectInboxTitle,
      );
      expect(data.tasks.savedFilterRefreshes, isEmpty);
    });

    testWidgets('work offline: nothing is downloaded for them', (tester) async {
      data = SyncFakes(
        now: now,
        status: SyncFailed(failure: unreachable, lastSyncedAt: now),
      )..projects.all = [sampleProject(id: 1, title: 'Work')];
      data.tasks.all = [sampleTask(id: 1, title: 'Star', favorite: true)];
      data.engine.onRefresh = () async => throw unreachable;
      await openList(tester, Project.favoritesId);

      expect(rowTitles(tester), ['Star']);
      expect(
        find.textContaining(en.offlineNotice, findRichText: true),
        findsOneWidget,
      );
    });

    testWidgets('a task no longer a favourite leaves; one marked done stays '
        'while its Undo is offered', (tester) async {
      await openList(tester, Project.favoritesId);

      await tester.tap(
        find.descendant(
          of: find.widgetWithText(TaskRow, 'Undated star'),
          matching: find.byTooltip(en.taskRemoveFavourite),
        ),
      );
      await tester.pumpAndSettle();
      expect(data.tasks.writes, ['setFavorite 3 false']);
      expect(rowTitles(tester), ['Overdue star', 'Inbox star']);

      await tester.tap(
        find.descendant(
          of: find.widgetWithText(TaskRow, 'Overdue star'),
          matching: find.byTooltip(en.taskMarkDone),
        ),
      );
      await tester.pumpAndSettle();
      expect(data.tasks.writes.last, 'setDone 1 true');
      expect(rowTitles(tester), ['Overdue star', 'Inbox star']);
      await tester.pump(markedDoneSnackBarDuration);
      await tester.pumpAndSettle();
      expect(rowTitles(tester), ['Inbox star']);
    });

    testWidgets('at midnight, within a minute while it is open, last '
        "night's task is overdue and tomorrow's is today", (tester) async {
      var current = DateTime(2026, 10, 10, 22);
      data.tasks.all = [
        sampleTask(
          id: 1,
          title: 'Late star',
          due: DateTime(2026, 10, 10, 23),
          favorite: true,
        ),
        sampleTask(
          id: 2,
          title: 'Morning star',
          due: DateTime(2026, 10, 11, 10),
          favorite: true,
        ),
      ];
      await pumpSignedInApp(
        tester,
        sync: data,
        overrides: [
          quickAddServiceProvider.overrideWithValue(FakeQuickAddService()),
          clockProvider.overrideWithValue(() => current),
        ],
      );
      containerOf(tester)
          .read(appRouterProvider)
          .go(AppRoutes.project(Project.favoritesId));
      await tester.pumpAndSettle();
      expect(headings(tester), [en.sectionToday, en.sectionNextSevenDays]);

      current = DateTime(2026, 10, 11, 8);
      await tester.pump(const Duration(minutes: 1));
      await tester.pumpAndSettle();

      expect(headings(tester), [en.sectionOverdue, en.sectionToday]);
      expect(rowTitles(tester), ['Late star', 'Morning star']);
    });

    testWidgets('without favourites says how to get some', (tester) async {
      data.tasks.all = [sampleTask(id: 4, title: 'Plain')];
      await openList(tester, Project.favoritesId);

      expect(find.text(en.favoritesEmptyTitle), findsOneWidget);
      expect(find.text(en.favoritesEmptyBody), findsOneWidget);
    });

    testWidgets('pull to refresh runs a sync', (tester) async {
      await openList(tester, Project.favoritesId);

      await pullToRefresh(tester, find.byType(CustomScrollView));

      expect(data.engine.refreshInNewRunCalls, 1);
      expect(data.tasks.savedFilterRefreshes, isEmpty);
    });

    testWidgets("the menu's Refresh runs a sync and its Select tasks starts "
        'a selection with none selected', (tester) async {
      await openList(tester, Project.favoritesId);
      Future<void> choose(String label) async {
        await tester.tap(find.byTooltip(en.moreActions));
        await tester.pumpAndSettle();
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
      }

      await choose(en.refresh);
      expect(data.engine.refreshInNewRunCalls, 1);

      await choose(en.selectTasks);
      expect(find.byType(TaskSelectionBar), findsOneWidget);
      expect(find.text(en.selectionCount(0)), findsOneWidget);
    });
  });

  group('saved filter evaluated here', () {
    testWidgets('shows its open matches at once, grouped, without a note or '
        'a download', (tester) async {
      data.tasks.setSavedFilterMatches(filter.projectId, {2, 4, 5});
      await openList(tester, filter.projectId);

      expect(rowTitles(tester), ['Inbox star', 'Plain']);
      expect(headings(tester), [en.sectionToday, en.sectionNoDueDate]);
      expect(find.byIcon(Icons.filter_list), findsNothing);
      expect(data.tasks.savedFilterRefreshes, isEmpty);
    });

    testWidgets('a change made here shows without a download', (tester) async {
      data.tasks.setSavedFilterMatches(filter.projectId, {4});
      await openList(tester, filter.projectId);

      data.tasks.setSavedFilterMatches(filter.projectId, {4, 1});
      await tester.pumpAndSettle();

      expect(rowTitles(tester), ['Overdue star', 'Plain']);
      expect(data.tasks.savedFilterRefreshes, isEmpty);
    });

    testWidgets('pulling down runs a sync, which brings its changes', (
      tester,
    ) async {
      data.tasks.setSavedFilterMatches(filter.projectId, {4});
      await openList(tester, filter.projectId);

      await pullToRefresh(tester, find.byType(CustomScrollView));

      expect(data.engine.refreshInNewRunCalls, 1);
      expect(data.tasks.savedFilterRefreshes, isEmpty);
    });

    testWidgets('nothing open matching says so', (tester) async {
      data.tasks.setSavedFilterMatches(filter.projectId, {5});
      await openList(tester, filter.projectId);

      expect(find.text(en.overviewEmptyTitle), findsOneWidget);
      expect(
        find.text(en.overviewFilterEmptyBody('Due this week')),
        findsOneWidget,
      );
      expect(find.text(en.smartListFilterDownloadingTitle), findsNothing);
    });

    group('that lists done tasks too', () {
      setUp(() {
        data.tasks.savedFiltersWithDone.add(filter.projectId);
        data.tasks.all = [
          ...data.tasks.all,
          sampleTask(
            id: 7,
            title: 'Done today',
            done: true,
            // Before the fake's done time, 12:00 UTC, in every zone.
            doneAt: DateTime.utc(2026, 10, 10, 11),
          ),
          sampleTask(
            id: 8,
            title: 'Done on Monday',
            projectId: 2,
            done: true,
            doneAt: now.subtract(const Duration(days: 4)),
          ),
        ];
      });

      testWidgets('shows them below the open ones in a Done section, most '
          'recently done first', (tester) async {
        data.tasks.setSavedFilterMatches(filter.projectId, {2, 4, 7, 8});
        await openList(tester, filter.projectId);

        expect(headings(tester), [
          en.sectionToday,
          en.sectionNoDueDate,
          en.projectTasksDoneSection,
        ]);
        expect(rowTitles(tester), [
          'Inbox star',
          'Plain',
          'Done today',
          'Done on Monday',
        ]);
      });

      testWidgets('only done ones show without an empty state', (tester) async {
        data.tasks.setSavedFilterMatches(filter.projectId, {7, 8});
        await openList(tester, filter.projectId);

        expect(headings(tester), [en.projectTasksDoneSection]);
        expect(rowTitles(tester), ['Done today', 'Done on Monday']);
        expect(find.text(en.overviewEmptyTitle), findsNothing);
        expect(
          find.text(en.savedFilterDoneLimited(SavedFilterTasks.doneLimit)),
          findsNothing,
        );
      });

      for (final (extra, noted) in [(0, false), (1, true)]) {
        testWidgets('${noted ? 'more' : 'no more'} than the most recently '
            'done ones it lists ${noted ? 'says so' : 'needs no note'} at the '
            'end of the Done section', (tester) async {
          const doneLimit = SavedFilterTasks.doneLimit;
          final done = [
            for (var id = 100; id < 100 + doneLimit + extra; id++)
              sampleTask(
                id: id,
                title: 'Done $id',
                done: true,
                doneAt: now.subtract(Duration(minutes: id)),
              ),
          ];
          data.tasks.all = [...data.tasks.all, ...done];
          data.tasks.setSavedFilterMatches(filter.projectId, {
            4,
            for (final task in done) task.id,
          });
          await openList(tester, filter.projectId);
          final note = find.text(en.savedFilterDoneLimited(doneLimit));
          final lastShown = find.widgetWithText(TaskRow, 'Done 199');

          await tester.scrollUntilVisible(
            lastShown,
            400,
            scrollable: find.byType(Scrollable).last,
          );
          await tester.pumpAndSettle();

          expect(find.widgetWithText(TaskRow, 'Done 200'), findsNothing);
          if (!noted) {
            expect(note, findsNothing);
            return;
          }
          await tester.scrollUntilVisible(
            note,
            400,
            scrollable: find.byType(Scrollable).last,
          );
          expect(
            tester.getTopLeft(note).dy,
            greaterThan(tester.getBottomLeft(lastShown).dy),
          );
        });
      }

      testWidgets('a task marked done here keeps its place while its Undo is '
          'offered, then joins the done ones', (tester) async {
        data.tasks.setSavedFilterMatches(filter.projectId, {2, 4, 7});
        await openList(tester, filter.projectId);

        await tester.tap(
          find.descendant(
            of: find.widgetWithText(TaskRow, 'Plain'),
            matching: find.byTooltip(en.taskMarkDone),
          ),
        );
        await tester.pumpAndSettle();
        expect(data.tasks.writes, ['setDone 4 true']);
        expect(headings(tester), [
          en.sectionToday,
          en.sectionNoDueDate,
          en.projectTasksDoneSection,
        ]);
        expect(rowTitles(tester), ['Inbox star', 'Plain', 'Done today']);

        await tester.pump(markedDoneSnackBarDuration);
        await tester.pumpAndSettle();
        expect(headings(tester), [en.sectionToday, en.projectTasksDoneSection]);
        expect(rowTitles(tester), ['Inbox star', 'Plain', 'Done today']);
        expect(
          tester.widget<TaskRow>(find.widgetWithText(TaskRow, 'Plain')).task,
          isA<Task>().having((task) => task.done, 'done', isTrue),
        );
      });

      testWidgets('a task marked done keeps its place among the open ones '
          'while the device stores the done', (tester) async {
        data.tasks.setSavedFilterMatches(filter.projectId, {2, 4, 7});
        await openList(tester, filter.projectId);
        final hold = Completer<void>();
        data.tasks.beforeWrite = () => hold.future;

        await tester.tap(
          find.descendant(
            of: find.widgetWithText(TaskRow, 'Plain'),
            matching: find.byTooltip(en.taskMarkDone),
          ),
        );
        await tester.pump();
        expect(headings(tester), [
          en.sectionToday,
          en.sectionNoDueDate,
          en.projectTasksDoneSection,
        ]);
        expect(
          tester.widget<Text>(find.text('Plain')).style?.decoration,
          TextDecoration.lineThrough,
        );

        hold.complete();
        await tester.pumpAndSettle();
        expect(headings(tester), [
          en.sectionToday,
          en.sectionNoDueDate,
          en.projectTasksDoneSection,
        ]);
        expect(find.text(en.taskMarkedDone), findsOneWidget);

        await tester.pump(markedDoneSnackBarDuration);
        await tester.pumpAndSettle();
        expect(headings(tester), [en.sectionToday, en.projectTasksDoneSection]);
      });

      testWidgets('nothing matching says so, not that all is done', (
        tester,
      ) async {
        data.tasks.setSavedFilterMatches(filter.projectId, {});
        await openList(tester, filter.projectId);

        expect(find.text(en.savedFilterNoMatchesTitle), findsOneWidget);
        expect(
          find.text(en.savedFilterNoMatchesBody('Due this week')),
          findsOneWidget,
        );
        expect(find.text(en.overviewEmptyTitle), findsNothing);
        expect(
          find.text(en.overviewFilterEmptyBody('Due this week')),
          findsNothing,
        );
      });
    });
  });

  group('saved filter', () {
    void serveFilter(List<int> taskIds) =>
        data.tasks.onRefreshSavedFilter = (pseudoProjectId) async =>
            data.tasks.setSavedFilterSnapshot(
              pseudoProjectId,
              ListSnapshot(
                positions: {for (final id in taskIds) id: 0},
                loadedAt: now,
              ),
            );

    testWidgets('never downloaded, it downloads on open and shows the '
        "server's answer with when it came", (tester) async {
      serveFilter([2, 4]);
      await openList(tester, filter.projectId);

      expect(find.widgetWithText(AppBar, 'Due this week'), findsOneWidget);
      expect(data.tasks.savedFilterRefreshes, [filter.projectId]);
      expect(rowTitles(tester), ['Inbox star', 'Plain']);
      expect(
        find.text(en.smartListFilterNotice(en.relativeNow)),
        findsOneWidget,
      );
    });

    testWidgets('says it is downloading while the first download runs', (
      tester,
    ) async {
      final download = Completer<void>();
      data.tasks.onRefreshSavedFilter = (_) => download.future;
      await openList(tester, filter.projectId, settle: false);

      expect(find.text(en.smartListFilterDownloadingTitle), findsOneWidget);
      expect(
        find.text(en.smartListFilterDownloadingBody('Due this week')),
        findsOneWidget,
      );

      download.complete();
      await tester.pumpAndSettle();
    });

    testWidgets('offline and never downloaded, it loads once online', (
      tester,
    ) async {
      data.engine.onRefresh = () async => throw unreachable;
      await openList(tester, filter.projectId);

      expect(find.text(en.overviewFilterNotLoadedTitle), findsOneWidget);
      expect(
        find.text(en.smartListFilterNotLoadedBody('Due this week')),
        findsOneWidget,
      );
    });

    testWidgets('offline and never downloaded, it downloads once back '
        'online', (tester) async {
      data.engine.onRefresh = () async => throw unreachable;
      await openList(tester, filter.projectId);
      expect(find.text(en.overviewFilterNotLoadedTitle), findsOneWidget);

      data.engine.onRefresh = null;
      serveFilter([2, 4]);
      data.engine.emit(SyncIdle(lastSyncedAt: now));
      await tester.pumpAndSettle();

      expect(data.tasks.savedFilterRefreshes, [
        filter.projectId,
        filter.projectId,
      ]);
      expect(rowTitles(tester), ['Inbox star', 'Plain']);
      expect(find.text(en.overviewFilterNotLoadedTitle), findsNothing);
    });

    testWidgets('a filter deleted on the web says it is gone once the sync '
        'drops it and its tasks, and downloads nothing', (tester) async {
      data.tasks.setSavedFilterSnapshot(
        filter.projectId,
        ListSnapshot(positions: const {4: 0}, loadedAt: now),
      );
      await openList(tester, filter.projectId);
      expect(rowTitles(tester), ['Plain']);

      data.projects.savedFilters = [
        const SavedFilterRef(projectId: -3, title: 'My Open Tasks'),
      ];
      data.tasks.removeSavedFilterSnapshot(filter.projectId);
      await tester.pumpAndSettle();

      expect(find.text(en.smartListFilterGoneTitle), findsOneWidget);
      expect(find.text(en.smartListFilterGoneBody), findsOneWidget);
      expect(find.text(en.smartListFilterDownloadingTitle), findsNothing);
      expect(
        find.widgetWithText(AppBar, en.savedFilterUnknownTitle),
        findsOneWidget,
      );
      expect(data.tasks.savedFilterRefreshes, isEmpty);

      await tester.tap(find.byTooltip(en.moreActions));
      await tester.pumpAndSettle();
      expect(find.text(en.refresh), findsOneWidget);
      expect(find.text(en.selectTasks), findsNothing);
      expect(find.text(en.projectEdit), findsNothing);
      expect(find.text(en.projectDelete), findsNothing);
    });

    testWidgets('tasks that go while the filter is still listed download '
        'again, saying so only while that runs', (tester) async {
      data.tasks.setSavedFilterSnapshot(
        filter.projectId,
        ListSnapshot(positions: const {4: 0}, loadedAt: now),
      );
      await openList(tester, filter.projectId);
      final download = Completer<void>();
      data.tasks.onRefreshSavedFilter = (_) => download.future;

      data.tasks.removeSavedFilterSnapshot(filter.projectId);
      await pumpFrames(tester, 3);
      expect(data.tasks.savedFilterRefreshes, [filter.projectId]);
      expect(find.text(en.smartListFilterDownloadingTitle), findsOneWidget);

      data.tasks.refreshSavedFilterFailure = const NotFound();
      download.complete();
      await tester.pumpAndSettle();
      expect(find.text(en.smartListFilterDownloadingTitle), findsNothing);
      expect(find.text(en.smartListFilterDownloadFailedTitle), findsOneWidget);
      expect(data.tasks.savedFilterRefreshes, hasLength(1));
    });

    testWidgets('tasks that go while another page covers the list download '
        'once the list shows again', (tester) async {
      data.tasks.setSavedFilterSnapshot(
        filter.projectId,
        ListSnapshot(positions: const {4: 0}, loadedAt: now),
      );
      await openList(tester, filter.projectId);
      final router = containerOf(tester).read(appRouterProvider);
      unawaited(router.push(AppRoutes.about));
      await tester.pumpAndSettle();

      data.tasks.removeSavedFilterSnapshot(filter.projectId);
      await tester.pumpAndSettle();
      expect(data.tasks.savedFilterRefreshes, isEmpty);

      router.pop();
      await tester.pumpAndSettle();
      expect(data.tasks.savedFilterRefreshes, [filter.projectId]);
    });

    testWidgets('a download that got no token says it failed, not that it '
        'loads once online', (tester) async {
      data.tasks.refreshSavedFilterFailure = const NetworkFailure(
        NetworkProblem.unreachable,
        cause: SecureStorageUnreadable(PlatformException),
      );
      await openList(tester, filter.projectId);

      expect(find.text(en.smartListFilterDownloadFailedTitle), findsOneWidget);
      expect(find.text(en.overviewFilterNotLoadedTitle), findsNothing);
      expect(find.byType(DataFailureCard), findsNothing);
    });

    testWidgets('a download the connection settings stopped says it failed, '
        'under a notice that offers the settings, not that it loads once '
        'online', (tester) async {
      data.tasks.refreshSavedFilterFailure = const NetworkFailure(
        NetworkProblem.cleartextBlocked,
      );
      await openList(tester, filter.projectId);

      expect(find.text(en.smartListFilterDownloadFailedTitle), findsOneWidget);
      expect(find.text(en.overviewFilterNotLoadedTitle), findsNothing);
      expect(find.byType(DataFailureCard), findsOneWidget);
      expect(find.text(en.connectionOpenSettings), findsOneWidget);
    });

    testWidgets('the notice of the connection settings goes once its Retry '
        'gets through', (tester) async {
      data.tasks.refreshSavedFilterFailure = const NetworkFailure(
        NetworkProblem.cleartextBlocked,
      );
      await openList(tester, filter.projectId);
      expect(find.byType(DataFailureCard), findsOneWidget);

      data.tasks.refreshSavedFilterFailure = null;
      serveFilter([4]);
      await tester.tap(
        find.descendant(
          of: find.byType(DataFailureCard),
          matching: find.text(en.retry),
        ),
      );
      await tester.pumpAndSettle();

      expect(rowTitles(tester), ['Plain']);
      expect(find.byType(DataFailureCard), findsNothing);
    });

    testWidgets('over stale tasks, the notice of the connection settings goes '
        'once pulling down gets through', (tester) async {
      data.tasks.setSavedFilterSnapshot(
        filter.projectId,
        ListSnapshot(
          positions: const {2: 0},
          loadedAt: now.subtract(const Duration(minutes: 6)),
        ),
      );
      data.tasks.refreshSavedFilterFailure = const NetworkFailure(
        NetworkProblem.clientCertificate,
      );
      await openList(tester, filter.projectId);
      expect(rowTitles(tester), ['Inbox star']);
      expect(find.byType(DataFailureCard), findsOneWidget);

      data.tasks.refreshSavedFilterFailure = null;
      serveFilter([4]);
      await pullToRefresh(tester, find.byType(CustomScrollView));

      expect(rowTitles(tester), ['Plain']);
      expect(find.byType(DataFailureCard), findsNothing);
    });

    testWidgets('a download the server fails says so; pulling down tries '
        'again', (tester) async {
      data.tasks.refreshSavedFilterFailure = const ServerFailure(500);
      await openList(tester, filter.projectId);

      expect(find.text(en.smartListFilterDownloadFailedTitle), findsOneWidget);

      data.tasks.refreshSavedFilterFailure = null;
      serveFilter([4]);
      await pullToRefresh(tester, find.byType(CustomScrollView));

      expect(data.tasks.savedFilterRefreshes, hasLength(2));
      expect(rowTitles(tester), ['Plain']);
    });

    testWidgets('a download from the last five minutes is not repeated on '
        'open; an older one is', (tester) async {
      data.tasks.setSavedFilterSnapshot(
        filter.projectId,
        ListSnapshot(
          positions: const {4: 0},
          loadedAt: now.subtract(const Duration(minutes: 4)),
        ),
      );
      data.tasks.setSavedFilterSnapshot(
        -3,
        ListSnapshot(
          positions: const {4: 0},
          loadedAt: now.subtract(const Duration(minutes: 6)),
        ),
      );
      await openList(tester, filter.projectId);
      expect(rowTitles(tester), ['Plain']);
      expect(data.tasks.savedFilterRefreshes, isEmpty);

      containerOf(tester).read(appRouterProvider).go(AppRoutes.project(-3));
      await tester.pumpAndSettle();
      expect(data.tasks.savedFilterRefreshes, [-3]);
      // Opening is no refresh the user started: it joins a sync under way.
      expect(data.engine.refreshCalls, 1);
      expect(data.engine.refreshInNewRunCalls, 0);
    });

    testWidgets('a download stamped ahead of the clock, which was set back '
        'since, is repeated on open', (tester) async {
      data.tasks.setSavedFilterSnapshot(
        filter.projectId,
        ListSnapshot(
          positions: const {4: 0},
          loadedAt: now.add(const Duration(hours: 2)),
        ),
      );
      await openList(tester, filter.projectId);

      expect(data.tasks.savedFilterRefreshes, [filter.projectId]);
    });

    testWidgets('pull to refresh downloads it again', (tester) async {
      data.tasks.setSavedFilterSnapshot(
        filter.projectId,
        ListSnapshot(positions: const {4: 0}, loadedAt: now),
      );
      await openList(tester, filter.projectId);
      serveFilter([2, 4]);

      await pullToRefresh(tester, find.byType(CustomScrollView));

      expect(data.tasks.savedFilterRefreshes, [filter.projectId]);
      expect(rowTitles(tester), ['Inbox star', 'Plain']);
      expect(data.engine.refreshInNewRunCalls, 1);
      expect(data.engine.refreshCalls, 0);
    });

    testWidgets('a task done here leaves the list after its Undo', (
      tester,
    ) async {
      data.tasks.setSavedFilterSnapshot(
        filter.projectId,
        ListSnapshot(positions: const {2: 0, 4: 0}, loadedAt: now),
      );
      await openList(tester, filter.projectId);

      await tester.tap(
        find.descendant(
          of: find.widgetWithText(TaskRow, 'Plain'),
          matching: find.byTooltip(en.taskMarkDone),
        ),
      );
      await tester.pumpAndSettle();
      await tester.pump(markedDoneSnackBarDuration);
      await tester.pumpAndSettle();

      expect(data.tasks.writes, ['setDone 4 true']);
      expect(rowTitles(tester), ['Inbox star']);
    });

    testWidgets('a task of an archived project shows done and favourite '
        'without changing them, as the server refuses that', (tester) async {
      data.tasks.setSavedFilterSnapshot(
        filter.projectId,
        ListSnapshot(positions: const {4: 0, 6: 0}, loadedAt: now),
      );
      await openList(tester, filter.projectId);

      final archivedRow = tester.widget<TaskRow>(
        find.widgetWithText(TaskRow, 'Archived star'),
      );
      expect(archivedRow.onDoneChanged, isNull);
      expect(archivedRow.onFavoriteChanged, isNull);
      final plainRow = tester.widget<TaskRow>(
        find.widgetWithText(TaskRow, 'Plain'),
      );
      expect(plainRow.onDoneChanged, isNotNull);
      expect(plainRow.onFavoriteChanged, isNotNull);
    });

    testWidgets('so does a task of a project below an archived one', (
      tester,
    ) async {
      data.projects.all = [
        ...data.projects.all,
        sampleProject(id: 4, title: 'Old child', parent: 3),
      ];
      data.tasks.all = [
        ...data.tasks.all,
        sampleTask(id: 7, title: 'Inherited', projectId: 4),
      ];
      data.tasks.setSavedFilterSnapshot(
        filter.projectId,
        ListSnapshot(positions: const {4: 0, 7: 0}, loadedAt: now),
      );
      await openList(tester, filter.projectId);

      final row = tester.widget<TaskRow>(
        find.widgetWithText(TaskRow, 'Inherited'),
      );
      expect(row.onDoneChanged, isNull);
      expect(row.onFavoriteChanged, isNull);
    });

    testWidgets('downloaded and empty says nothing matches', (tester) async {
      data.tasks.setSavedFilterSnapshot(
        filter.projectId,
        ListSnapshot(loadedAt: now),
      );
      await openList(tester, filter.projectId);

      expect(find.text(en.overviewEmptyTitle), findsOneWidget);
      expect(
        find.text(en.overviewFilterEmptyBody('Due this week')),
        findsOneWidget,
      );
    });

    testWidgets('downloaded, listing done tasks too, shows them in a Done '
        'section, and empty says that no task matches', (tester) async {
      data.tasks.savedFiltersWithDone.add(filter.projectId);
      data.tasks.setSavedFilterSnapshot(
        filter.projectId,
        ListSnapshot(positions: const {4: 0, 5: 1}, loadedAt: now),
      );
      await openList(tester, filter.projectId);

      expect(headings(tester), [
        en.sectionNoDueDate,
        en.projectTasksDoneSection,
      ]);
      expect(rowTitles(tester), ['Plain', 'Done star']);

      data.tasks.setSavedFilterSnapshot(
        filter.projectId,
        ListSnapshot(loadedAt: now),
      );
      await tester.pumpAndSettle();

      expect(find.text(en.savedFilterNoMatchesTitle), findsOneWidget);
      expect(
        find.text(en.savedFilterNoMatchesBody('Due this week')),
        findsOneWidget,
      );
      expect(find.text(en.overviewEmptyTitle), findsNothing);
    });

    testWidgets('the default filter has its name in the user language; one '
        'the sync no longer sees a generic one', (tester) async {
      useLocale(tester, const Locale('de'));
      data.tasks.setSavedFilterSnapshot(-3, ListSnapshot(loadedAt: now));
      data.tasks.setSavedFilterSnapshot(-9, ListSnapshot(loadedAt: now));
      await openList(tester, -3);
      expect(
        find.widgetWithText(AppBar, de.savedFilterMyOpenTasks),
        findsOneWidget,
      );

      containerOf(tester).read(appRouterProvider).go(AppRoutes.project(-9));
      await tester.pumpAndSettle();
      expect(
        find.widgetWithText(AppBar, de.savedFilterUnknownTitle),
        findsOneWidget,
      );
    });

    testWidgets('New task opens the sheet without a project picked', (
      tester,
    ) async {
      data.tasks.setSavedFilterSnapshot(
        filter.projectId,
        ListSnapshot(loadedAt: now),
      );
      await openList(tester, filter.projectId);

      // At 800 dp the rail's button, which names it in its tooltip.
      await tester.tap(find.byTooltip(en.newTask));
      await tester.pumpAndSettle();

      expect(find.byType(NewTaskSheet), findsOneWidget);
      expect(
        tester.widget<NewTaskSheet>(find.byType(NewTaskSheet)).projectId,
        isNull,
      );
    });

    testWidgets('no New task without a project that takes new tasks', (
      tester,
    ) async {
      data.projects.all = [
        for (final project in data.projects.all)
          project.copyWith(maxPermission: Permission.read),
      ];
      data.tasks.setSavedFilterSnapshot(
        filter.projectId,
        ListSnapshot(loadedAt: now),
      );
      await openList(tester, filter.projectId);

      expect(find.byType(SmartListScreen), findsOneWidget);
      expect(find.byTooltip(en.newTask), findsNothing);
    });
  });
}
