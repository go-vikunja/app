import 'dart:async';
import 'dart:ui' show Tristate;

import 'package:flutter/rendering.dart' show SemanticsNode;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vikunja_domain/vikunja_domain.dart';
import 'package:vikunja_mobile/app/router/app_router.dart';
import 'package:vikunja_mobile/core/links/external_link_opener.dart';
import 'package:vikunja_mobile/core/repositories/repository_providers.dart';
import 'package:vikunja_mobile/core/repositories/task_lists.dart';
import 'package:vikunja_mobile/features/description_editor/presentation/description_editor_page.dart';
import 'package:vikunja_mobile/features/projects/presentation/projects_screen.dart';
import 'package:vikunja_mobile/features/smart_lists/presentation/saved_filter_form_page.dart';
import 'package:vikunja_mobile/features/smart_lists/presentation/smart_list_screen.dart';
import 'package:vikunja_mobile/features/tasks/presentation/rich_text/rich_html.dart';

import '../../helpers/editor_bridge_fakes.dart';
import '../../helpers/fakes.dart';
import '../../helpers/label_user_fakes.dart';
import '../../helpers/network_failures.dart';
import '../../helpers/pump_app.dart';
import '../../helpers/sample_data.dart';
import '../../helpers/sync_fakes.dart';

void main() {
  final now = DateTime(2026, 10, 10, 12);
  const urgent = SavedFilterRef(
    projectId: -2,
    title: 'Urgent',
    description: 'What burns',
    definition: SavedFilterDefinition(
      filter: ViewFilter(
        filter: 'done = false && priority >= 4',
        search: 'kept',
        sortBy: ['due_date'],
        orderBy: ['desc'],
      ),
    ),
  );
  late SyncFakes data;

  setUp(() {
    data = SyncFakes(now: now);
    data.projects.all = [sampleProject(id: 1, title: 'Work')];
    data.projects.savedFilters = [urgent];
    data.tasks.all = [
      sampleTask(id: 1, title: 'Fire', priority: TaskPriority.doNow),
      sampleTask(id: 2, title: 'Calm'),
    ];
    data.tasks.setSavedFilterMatches(urgent.projectId, {1});
  });

  Future<void> pumpAt(
    WidgetTester tester,
    String location, {
    bool settle = true,
    FakeEditorBridges? bridges,
  }) async {
    await pumpSignedInApp(
      tester,
      sync: data,
      now: now,
      overrides: [
        labelRepositoryProvider.overrideWithValue(FakeLabelRepository()),
        userRepositoryProvider.overrideWithValue(FakeUserRepository()),
        ?bridges?.override,
      ],
    );
    final router = containerOf(tester).read(appRouterProvider);
    if (location.startsWith('${AppRoutes.home}/filters')) {
      router.go(AppRoutes.projects);
      await tester.pumpAndSettle();
      unawaited(router.push(location));
    } else {
      router.go(location);
    }
    if (settle) {
      await tester.pumpAndSettle();
    } else {
      await pumpFrames(tester, 3);
    }
  }

  Finder formField(String label) => find.descendant(
    of: find.byType(SavedFilterFormPage),
    matching: find.widgetWithText(TextField, label),
  );

  String fieldText(WidgetTester tester, String label) =>
      tester.widget<TextField>(formField(label)).controller!.text;

  Finder appBarButton(String label) =>
      find.descendant(of: find.byType(AppBar), matching: find.text(label));

  bool enabled(WidgetTester tester, String label) =>
      tester
          .widget<TextButton>(
            find.ancestor(
              of: appBarButton(label),
              matching: find.byType(TextButton),
            ),
          )
          .onPressed !=
      null;

  Future<void> openMenu(WidgetTester tester) async {
    await tester.tap(
      find.descendant(
        of: find.byType(AppBar),
        matching: find.byTooltip(en.moreActions),
      ),
    );
    await tester.pumpAndSettle();
  }

  Finder star() => find.descendant(
    of: find.byType(AppBar),
    matching: find.byWidgetPredicate(
      (widget) => widget is IconButton && widget.isSelected != null,
    ),
  );

  Future<void> tapStar(WidgetTester tester) async {
    await tester.tap(star());
    await tester.pumpAndSettle();
  }

  Future<void> chooseItem(WidgetTester tester, String label) async {
    await tester.tap(
      find.ancestor(
        of: find.text(label),
        matching: find.byWidgetPredicate((widget) => widget is PopupMenuItem),
      ),
    );
    await tester.pumpAndSettle();
  }

  group('entry points', () {
    testWidgets('the Saved filters section ends with New saved filter', (
      tester,
    ) async {
      await pumpAt(tester, AppRoutes.projects);

      await tester.tap(find.text(en.savedFilterNew));
      await tester.pumpAndSettle();

      expect(find.byType(SavedFilterFormPage), findsOneWidget);
      expect(find.widgetWithText(AppBar, en.savedFilterNew), findsOneWidget);
    });

    testWidgets("the Projects tab's menu has it too, also without saved "
        'filters', (tester) async {
      data.projects.savedFilters = const [];
      await pumpAt(tester, AppRoutes.projects);
      expect(find.text(en.savedFilterNew), findsNothing);

      await tester.tap(find.byTooltip(en.moreActions));
      await tester.pumpAndSettle();
      await tester.tap(find.text(en.savedFilterNew));
      await tester.pumpAndSettle();

      expect(find.byType(SavedFilterFormPage), findsOneWidget);
    });

    testWidgets("a saved filter's star favourites it, and its menu offers "
        'Refresh and Select, then Edit, then Delete set apart; the Favorites '
        'list has no star and only Refresh and Select', (tester) async {
      await pumpAt(tester, AppRoutes.project(urgent.projectId));
      expect(
        tester.widget<IconButton>(star()).tooltip,
        en.projectAddToFavourites,
      );
      expect(
        find.descendant(
          of: find.byType(AppBar),
          matching: find.byTooltip(en.refresh),
        ),
        findsNothing,
      );
      await openMenu(tester);

      final labels = [
        en.refresh,
        en.selectTasks,
        en.projectEdit,
        en.projectDelete,
      ];
      double top(String label) => tester.getTopLeft(find.text(label)).dy;
      expect([...labels]..sort((a, b) => top(a).compareTo(top(b))), labels);
      expect(find.text(en.projectAddToFavourites), findsNothing);
      final dividers = [
        for (final divider in find.byType(PopupMenuDivider).evaluate())
          tester.getTopLeft(find.byWidget(divider.widget)).dy,
      ]..sort();
      expect(dividers, hasLength(2));
      expect(
        dividers[0],
        inExclusiveRange(top(en.selectTasks), top(en.projectEdit)),
      );
      expect(
        dividers[1],
        inExclusiveRange(top(en.projectEdit), top(en.projectDelete)),
      );

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      containerOf(tester)
          .read(appRouterProvider)
          .go(AppRoutes.project(Project.favoritesId));
      await tester.pumpAndSettle();
      expect(star(), findsNothing);
      await openMenu(tester);
      expect(find.text(en.refresh), findsOneWidget);
      expect(find.text(en.selectTasks), findsOneWidget);
      expect(find.text(en.projectEdit), findsNothing);
      expect(find.text(en.projectDelete), findsNothing);
      expect(find.byType(PopupMenuDivider), findsNothing);
    });
  });

  group('new saved filter', () {
    testWidgets("starts like the web's: open tasks, tasks without a value "
        'included', (tester) async {
      await pumpAt(tester, AppRoutes.savedFilterNew);

      expect(fieldText(tester, en.filterLabel), 'done = false');
      expect(
        tester
            .widget<SwitchListTile>(
              find.widgetWithText(SwitchListTile, en.savedFilterIncludeNulls),
            )
            .value,
        isTrue,
      );
      expect(enabled(tester, en.projectCreate), isFalse);
    });

    testWidgets('creates it with the web sort and opens it', (tester) async {
      await pumpAt(tester, AppRoutes.savedFilterNew);

      await tester.enterText(formField(en.projectTitleLabel), ' Big ones ');
      await tester.enterText(
        formField(en.savedFilterDescriptionLabel),
        'Only the large',
      );
      await tester.enterText(formField(en.filterLabel), 'priority >= 3');
      await tester.pump();
      await tester.tap(find.text(en.savedFilterFavourite));
      await tester.pumpAndSettle();
      await tester.tap(appBarButton(en.projectCreate));
      await tester.pumpAndSettle();

      expect(data.savedFilters.calls, ['create Big ones']);
      expect(
        data.savedFilters.drafts.single,
        const SavedFilterDraft(
          title: 'Big ones',
          description: '<p>Only the large</p>',
          filter: ViewFilter(
            filter: 'priority >= 3',
            sortBy: ['done', 'id'],
            orderBy: ['asc', 'desc'],
            includeNulls: true,
          ),
          isFavorite: true,
        ),
      );
      expect(find.byType(SavedFilterFormPage), findsNothing);
      expect(find.byType(SmartListScreen), findsOneWidget);
      expect(find.widgetWithText(AppBar, 'Big ones'), findsOneWidget);
      expect(find.text(en.savedFilterCreated), findsOneWidget);
    });

    testWidgets('needs a title and a filter', (tester) async {
      await pumpAt(tester, AppRoutes.savedFilterNew);

      await tester.enterText(formField(en.projectTitleLabel), 'Some');
      await tester.pump();
      expect(enabled(tester, en.projectCreate), isTrue);

      await tester.enterText(formField(en.filterLabel), '');
      await tester.pump();
      expect(find.text(en.savedFilterFilterRequired), findsOneWidget);
      expect(enabled(tester, en.projectCreate), isFalse);

      await tester.enterText(formField(en.filterLabel), 'done = true');
      await tester.enterText(formField(en.projectTitleLabel), '  ');
      await tester.pump();
      expect(find.text(en.projectTitleRequired), findsOneWidget);
      expect(enabled(tester, en.projectCreate), isFalse);
    });

    testWidgets('offline it stays open and says why', (tester) async {
      data.savedFilters.failure = offline;
      await pumpAt(tester, AppRoutes.savedFilterNew);

      await tester.enterText(formField(en.projectTitleLabel), 'Some');
      await tester.pump();
      await tester.tap(appBarButton(en.projectCreate));
      await tester.pumpAndSettle();

      expect(find.byType(SavedFilterFormPage), findsOneWidget);
      expect(find.text(en.savedFilterChangeNeedsConnection), findsOneWidget);
    });

    testWidgets('a filter the server refuses is explained at its field and '
        'announced', (tester) async {
      const message = "The task filter value 'x' for field 'labels' is invalid";
      data.savedFilters.failures['create'] = const DomainError(
        400,
        code: 4019,
        message: message,
      );
      await pumpAt(tester, AppRoutes.savedFilterNew);

      await tester.enterText(formField(en.projectTitleLabel), 'Some');
      await tester.pump();
      await tester.tap(appBarButton(en.projectCreate));
      await tester.pumpAndSettle();

      expect(find.text(en.projectViewFilterInvalid(message)), findsOneWidget);
      expect(
        tester.takeAnnouncements(),
        contains(
          isAccessibilityAnnouncement(en.projectViewFilterInvalid(message)),
        ),
      );
    });

    testWidgets('leaving with edits asks first', (tester) async {
      await pumpAt(tester, AppRoutes.savedFilterNew);
      await tester.enterText(formField(en.projectTitleLabel), 'Some');
      await tester.pump();

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text(en.savedFilterEditDiscardBody), findsOneWidget);
      await tester.tap(find.text(en.taskEditDiscard));
      await tester.pumpAndSettle();

      expect(find.byType(SavedFilterFormPage), findsNothing);
      expect(find.byType(ProjectsScreen), findsOneWidget);
      expect(data.savedFilters.calls, isEmpty);
    });
  });

  group('edit', () {
    testWidgets('from the menu, with what is stored; save sends only what '
        'the user changed, never the description, search or sort', (
      tester,
    ) async {
      await pumpAt(tester, AppRoutes.project(urgent.projectId));
      await openMenu(tester);
      await chooseItem(tester, en.projectEdit);

      expect(find.byType(SavedFilterFormPage), findsOneWidget);
      expect(fieldText(tester, en.projectTitleLabel), 'Urgent');
      expect(
        find.descendant(
          of: find.byType(SavedFilterFormPage),
          matching: find.textContaining('What burns'),
        ),
        findsOneWidget,
      );
      expect(
        fieldText(tester, en.filterLabel),
        'done = false && priority >= 4',
      );
      expect(enabled(tester, en.projectSave), isFalse);

      await tester.enterText(formField(en.projectTitleLabel), 'On fire');
      await tester.tap(find.text(en.savedFilterIncludeNulls));
      await tester.pumpAndSettle();
      await tester.tap(appBarButton(en.projectSave));
      await tester.pumpAndSettle();

      expect(data.savedFilters.calls, ['update -2 On fire']);
      final draft = data.savedFilters.drafts.single;
      expect(draft.title, 'On fire');
      expect(draft.filter.includeNulls, isTrue);
      expect(draft.unchanged, {
        SavedFilterDraftField.description,
        SavedFilterDraftField.filterText,
        SavedFilterDraftField.search,
        SavedFilterDraftField.sort,
        SavedFilterDraftField.isFavorite,
      });
      expect(find.byType(SavedFilterFormPage), findsNothing);
      expect(find.widgetWithText(AppBar, 'On fire'), findsOneWidget);
      expect(find.text(en.savedFilterSaved), findsOneWidget);
    });

    testWidgets('spaces around the title alone change nothing, so Save '
        'stays disabled', (tester) async {
      await pumpAt(tester, AppRoutes.savedFilterEdit(urgent.projectId));

      await tester.enterText(formField(en.projectTitleLabel), ' Urgent  ');
      await tester.pump();

      expect(enabled(tester, en.projectSave), isFalse);
    });

    group('without a filter text', () {
      const milk = SavedFilterRef(
        projectId: -3,
        title: 'Milk',
        definition: SavedFilterDefinition(
          filter: ViewFilter(search: 'milk', sortBy: ['id'], orderBy: ['asc']),
        ),
      );
      final untouchedButTitle = SavedFilterDraftField.values.toSet()
        ..remove(SavedFilterDraftField.title);

      Future<void> edit(WidgetTester tester, SavedFilterRef filter) async {
        data.projects.savedFilters = [filter];
        await pumpAt(tester, AppRoutes.savedFilterEdit(filter.projectId));
      }

      Future<void> save(WidgetTester tester) async {
        await tester.tap(appBarButton(en.projectSave));
        await tester.pumpAndSettle();
        expect(find.text(en.savedFilterSaved), findsOneWidget);
      }

      testWidgets('one of only a search, as the web saves plain words, shows '
          'the search and saves, which leaves it alone', (tester) async {
        await edit(tester, milk);

        expect(fieldText(tester, en.filterLabel), isEmpty);
        expect(find.text(en.savedFilterStoredSearch('milk')), findsOneWidget);
        expect(enabled(tester, en.projectSave), isFalse);

        await tester.enterText(formField(en.projectTitleLabel), 'Dairy');
        await tester.pump();
        await save(tester);

        expect(data.savedFilters.drafts.single.title, 'Dairy');
        expect(data.savedFilters.drafts.single.unchanged, untouchedButTitle);
      });

      testWidgets('a filter added to the search goes, and emptied again '
          'changes nothing', (tester) async {
        await edit(tester, milk);

        await tester.enterText(formField(en.filterLabel), 'done = false');
        await tester.pump();
        expect(enabled(tester, en.projectSave), isTrue);
        await tester.enterText(formField(en.filterLabel), '');
        await tester.pump();
        expect(find.text(en.savedFilterFilterRequired), findsNothing);
        expect(enabled(tester, en.projectSave), isFalse);

        await tester.enterText(formField(en.filterLabel), 'done = false');
        await tester.pump();
        await save(tester);
        final draft = data.savedFilters.drafts.single;
        expect(draft.filter.filter, 'done = false');
        expect(
          draft.unchanged,
          {...SavedFilterDraftField.values}
            ..remove(SavedFilterDraftField.filterText),
        );
      });

      testWidgets('one of neither saves too', (tester) async {
        await edit(
          tester,
          const SavedFilterRef(
            projectId: -3,
            title: 'Everything',
            definition: SavedFilterDefinition(filter: ViewFilter()),
          ),
        );

        await tester.enterText(formField(en.projectTitleLabel), 'All');
        await tester.pump();
        await save(tester);

        expect(data.savedFilters.drafts.single.unchanged, untouchedButTitle);
      });

      testWidgets('the text can be emptied only where a search is left', (
        tester,
      ) async {
        await edit(tester, urgent);
        await tester.enterText(formField(en.filterLabel), '');
        await tester.pump();
        expect(find.text(en.savedFilterFilterRequired), findsNothing);
        await save(tester);
        expect(data.savedFilters.drafts.single.filter.filter, isEmpty);
        expect(
          data.savedFilters.drafts.single.unchanged,
          isNot(contains(SavedFilterDraftField.filterText)),
        );
      });

      testWidgets('a filter without a search shows none and cannot be '
          'emptied', (tester) async {
        await edit(
          tester,
          const SavedFilterRef(
            projectId: -3,
            title: 'Open',
            definition: SavedFilterDefinition(
              filter: ViewFilter(filter: 'done = false', search: ' '),
            ),
          ),
        );
        expect(find.byIcon(Icons.search), findsNothing);

        await tester.enterText(formField(en.filterLabel), '');
        await tester.pump();
        expect(find.text(en.savedFilterFilterRequired), findsOneWidget);
        expect(enabled(tester, en.projectSave), isFalse);
      });
    });

    testWidgets("the web's rich-text description shows with its formatting "
        'and is never sent by the form', (tester) async {
      const rich = SavedFilterRef(
        projectId: -2,
        title: 'Urgent',
        description: '<p>What <strong>burns</strong> &amp; smokes</p>',
        definition: SavedFilterDefinition(
          filter: ViewFilter(filter: 'done = false'),
        ),
      );
      data.projects.savedFilters = [rich];
      await pumpAt(tester, AppRoutes.savedFilterEdit(rich.projectId));

      expect(formField(en.savedFilterDescriptionLabel), findsNothing);
      expect(find.byType(RichHtml), findsOneWidget);
      expect(find.text(en.savedFilterEditDescription), findsOneWidget);
      await tester.enterText(formField(en.projectTitleLabel), 'On fire');
      await tester.pump();
      await tester.tap(appBarButton(en.projectSave));
      await tester.pumpAndSettle();

      expect(
        data.savedFilters.drafts.last.unchanged,
        contains(SavedFilterDraftField.description),
      );
    });

    testWidgets('the description is edited in the description editor, which '
        "saves it with its formatting; the form's Save leaves it alone", (
      tester,
    ) async {
      const rich = SavedFilterRef(
        projectId: -2,
        title: 'Urgent',
        description: '<p>What <strong>burns</strong></p>',
        definition: SavedFilterDefinition(
          filter: ViewFilter(filter: 'done = false'),
        ),
      );
      data.projects.savedFilters = [rich];
      final bridges = FakeEditorBridges();
      await pumpAt(
        tester,
        AppRoutes.savedFilterEdit(rich.projectId),
        bridges: bridges,
      );
      await tester.enterText(formField(en.projectTitleLabel), 'On fire');
      await tester.pump();

      await tester.tap(find.text(en.savedFilterEditDescription));
      await tester.pumpAndSettle();
      expect(find.byType(DescriptionEditorPage), findsOneWidget);
      expect(bridges.last.init!.html, rich.description);
      bridges.last.edit('<p>What <strong>burns</strong> <em>now</em></p>');
      await tester.pump();
      await tester.tap(find.widgetWithText(TextButton, en.taskEditSave));
      await tester.pumpAndSettle();

      expect(data.savedFilters.calls, ['updateDescription -2']);
      expect(data.savedFilters.descriptions, [
        '<p>What <strong>burns</strong> <em>now</em></p>',
      ]);
      expect(find.byType(DescriptionEditorPage), findsNothing);
      expect(find.text(en.descriptionEditorSaved), findsOneWidget);
      expect(fieldText(tester, en.projectTitleLabel), 'On fire');

      await tester.tap(appBarButton(en.projectSave));
      await tester.pumpAndSettle();
      expect(data.savedFilters.calls.last, 'update -2 On fire');
      expect(
        data.savedFilters.drafts.last.unchanged,
        contains(SavedFilterDraftField.description),
      );
      expect(
        data.projects.savedFilters.single.description,
        '<p>What <strong>burns</strong> <em>now</em></p>',
      );
    });

    testWidgets("a link in the description opens in the system's browser", (
      tester,
    ) async {
      data.projects.savedFilters = const [
        SavedFilterRef(
          projectId: -2,
          title: 'Urgent',
          description:
              '<p>See <a href="https://example.com/plan">the plan</a></p>',
          definition: SavedFilterDefinition(
            filter: ViewFilter(filter: 'done = false'),
          ),
        ),
      ];
      await pumpAt(tester, AppRoutes.savedFilterEdit(-2));
      final opener = containerOf(
        tester,
      ).read(externalLinkOpenerProvider) as FakeExternalLinkOpener;

      await tester.tapOnText(find.textRange.ofSubstring('the plan'));
      await tester.pumpAndSettle();

      expect(opener.opened, [Uri.parse('https://example.com/plan')]);
      expect(find.byType(DescriptionEditorPage), findsNothing);
    });

    testWidgets('a description of only an image is shown and offers Edit', (
      tester,
    ) async {
      data.projects.savedFilters = const [
        SavedFilterRef(
          projectId: -2,
          title: 'Urgent',
          description: '<p><img src="https://images.example.com/plan.png"></p>',
          definition: SavedFilterDefinition(
            filter: ViewFilter(filter: 'done = false'),
          ),
        ),
      ];
      await pumpAt(tester, AppRoutes.savedFilterEdit(-2));

      expect(find.byType(RichHtml), findsOneWidget);
      expect(find.text(en.savedFilterEditDescription), findsOneWidget);
      expect(find.text(en.savedFilterAddDescription), findsNothing);
    });

    testWidgets('a saved filter without a description offers to add one', (
      tester,
    ) async {
      data.projects.savedFilters = const [
        SavedFilterRef(
          projectId: -2,
          title: 'Urgent',
          definition: SavedFilterDefinition(
            filter: ViewFilter(filter: 'done = false'),
          ),
        ),
      ];
      await pumpAt(tester, AppRoutes.savedFilterEdit(-2));

      expect(find.text(en.savedFilterAddDescription), findsOneWidget);
      expect(find.byType(RichHtml), findsNothing);
    });

    testWidgets('a definition this device does not know is read first', (
      tester,
    ) async {
      final read = Completer<void>();
      data.projects.savedFilters = const [
        SavedFilterRef(projectId: -2, title: 'Urgent'),
      ];
      data.savedFilters
        ..online[-2] = const SavedFilter(
          id: 1,
          title: 'Urgent',
          filter: ViewFilter(filter: 'priority = 5'),
        )
        ..beforeCall = (call) => read.future;
      await pumpAt(tester, AppRoutes.savedFilterEdit(-2), settle: false);

      expect(find.text(en.savedFilterLoading), findsOneWidget);
      read.complete();
      await tester.pumpAndSettle();

      expect(data.savedFilters.calls, ['read -2']);
      expect(fieldText(tester, en.filterLabel), 'priority = 5');
    });

    testWidgets('a stored definition older than the listed saved filter is '
        'read again first', (tester) async {
      final read = Completer<void>();
      final changedOnTheWeb = DateTime.utc(2026, 10, 10, 9);
      data.projects.savedFilters = [
        SavedFilterRef(
          projectId: -2,
          title: 'Urgent',
          updated: changedOnTheWeb,
          definition: SavedFilterDefinition(
            filter: const ViewFilter(filter: 'priority >= 4'),
            updated: DateTime.utc(2026, 10, 9, 9),
          ),
        ),
      ];
      data.savedFilters
        ..online[-2] = SavedFilter(
          id: 1,
          title: 'Urgent',
          filter: const ViewFilter(filter: 'priority = 5'),
          updated: changedOnTheWeb,
        )
        ..beforeCall = (call) => read.future;
      await pumpAt(tester, AppRoutes.savedFilterEdit(-2), settle: false);

      expect(find.text(en.savedFilterLoading), findsOneWidget);
      read.complete();
      await tester.pumpAndSettle();

      expect(data.savedFilters.calls, ['read -2']);
      expect(fieldText(tester, en.filterLabel), 'priority = 5');
    });

    testWidgets('a failed read says so, a broken connection as a missing '
        'one, as a read changes nothing, and can be tried again', (
      tester,
    ) async {
      data.projects.savedFilters = const [
        SavedFilterRef(projectId: -2, title: 'Urgent'),
      ];
      data.savedFilters
        ..online[-2] = const SavedFilter(
          id: 1,
          title: 'Urgent',
          filter: ViewFilter(filter: 'priority = 5'),
        )
        ..failure = connectionReset;
      await pumpAt(tester, AppRoutes.savedFilterEdit(-2));

      expect(find.text(en.savedFilterLoadFailed), findsOneWidget);
      expect(find.text(en.savedFilterChangeNeedsConnection), findsOneWidget);

      data.savedFilters.failure = null;
      await tester.tap(find.text(en.retry));
      await tester.pumpAndSettle();
      expect(fieldText(tester, en.filterLabel), 'priority = 5');
    });
  });

  group('menu', () {
    testWidgets('the star adds to and removes from the favourites', (
      tester,
    ) async {
      await pumpAt(tester, AppRoutes.project(urgent.projectId));

      await tapStar(tester);
      expect(data.savedFilters.calls, ['setFavorite -2 true']);
      expect(find.text(en.projectFavourited), findsOneWidget);
      expect(tester.widget<IconButton>(star()).isSelected, isTrue);
      expect(
        tester.widget<IconButton>(star()).tooltip,
        en.projectRemoveFromFavourites,
      );

      await tapStar(tester);
      expect(data.savedFilters.calls.last, 'setFavorite -2 false');
    });

    testWidgets('the star is a switch whose name stays the same as its '
        'state changes, never also selected', (tester) async {
      final semantics = tester.ensureSemantics();
      await pumpAt(tester, AppRoutes.project(urgent.projectId));
      SemanticsNode node() => tester.getSemantics(star());
      expect(
        node(),
        isSemantics(
          label: en.savedFilterFavouriteLabel,
          isButton: true,
          hasToggledState: true,
          isToggled: false,
          hasTapAction: true,
        ),
      );
      expect(node().flagsCollection.isSelected, isNot(Tristate.isTrue));
      expect(node().tooltip, isEmpty);

      await tapStar(tester);

      expect(
        node(),
        isSemantics(
          label: en.savedFilterFavouriteLabel,
          hasToggledState: true,
          isToggled: true,
        ),
      );
      expect(node().flagsCollection.isSelected, isNot(Tristate.isTrue));
      semantics.dispose();
    });

    testWidgets('delete asks first, then goes back to the Projects tab', (
      tester,
    ) async {
      await pumpAt(tester, AppRoutes.project(urgent.projectId));

      await openMenu(tester);
      await chooseItem(tester, en.projectDelete);
      expect(find.text(en.savedFilterDeleteTitle('Urgent')), findsOneWidget);
      expect(find.text(en.savedFilterDeleteBody), findsOneWidget);
      await tester.tap(find.text(en.cancel));
      await tester.pumpAndSettle();
      expect(data.savedFilters.calls, isEmpty);

      await openMenu(tester);
      await chooseItem(tester, en.projectDelete);
      await tester.tap(find.text(en.projectDelete).last);
      await tester.pumpAndSettle();

      expect(data.savedFilters.calls, ['delete -2']);
      expect(find.byType(ProjectsScreen), findsOneWidget);
      expect(find.text(en.savedFilterDeleted), findsOneWidget);
      expect(find.text('Urgent'), findsNothing);
    });

    testWidgets('offline nothing changes and a message says why', (
      tester,
    ) async {
      data.savedFilters.failure = offline;
      await pumpAt(tester, AppRoutes.project(urgent.projectId));

      await tapStar(tester);

      expect(find.text(en.savedFilterChangeNeedsConnection), findsOneWidget);
      expect(data.projects.savedFilters.single.isFavorite, isFalse);
    });

    testWidgets("another user's saved filter cannot be changed, which the "
        'refusal says', (tester) async {
      data.savedFilters.failure = const Forbidden();
      await pumpAt(tester, AppRoutes.project(urgent.projectId));

      await tapStar(tester);

      expect(find.text(en.savedFilterChangeForbidden), findsOneWidget);
    });
  });
}
