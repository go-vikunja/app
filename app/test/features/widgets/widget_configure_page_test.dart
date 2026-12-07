import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vikunja_mobile/app/router/app_router.dart';
import 'package:vikunja_mobile/core/platform/app_backgrounding.dart';
import 'package:vikunja_mobile/core/widgets/widget_config.dart';
import 'package:vikunja_mobile/features/common/presentation/project_icon.dart';
import 'package:vikunja_mobile/features/labels/presentation/label_color_dot.dart';
import 'package:vikunja_mobile/features/widgets/presentation/widget_configure_page.dart';

import '../../helpers/auth_fakes.dart';
import '../../helpers/guest_app.dart';
import '../../helpers/pump_app.dart';
import '../../helpers/sample_data.dart';
import '../accounts/accounts_harness.dart';
import 'widget_pages_harness.dart';

void main() {
  late WidgetPagesHarness harness;

  // Placed on the home screen, not set up yet.
  setUp(() {
    harness = WidgetPagesHarness();
    harness.host.placed.addAll({3: null, 12: null});
  });

  final page = find.byType(WidgetConfigurePage);

  Future<void> scrollTo(WidgetTester tester, Finder finder) async {
    await tester.scrollUntilVisible(
      finder,
      200,
      scrollable: find
          .descendant(of: page, matching: find.byType(Scrollable))
          .first,
    );
    await tester.pumpAndSettle();
  }

  Future<void> tapInPage(WidgetTester tester, String text) async {
    final finder = find.descendant(of: page, matching: find.text(text));
    await scrollTo(tester, finder);
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Future<void> pick(WidgetTester tester, String title) async {
    final row = find.descendant(
      of: find.byType(BottomSheet),
      matching: find.text(title),
    );
    await tester.tap(row);
    await tester.pumpAndSettle();
  }

  /// The configs the save published.
  Future<List<WidgetConfig>> save(WidgetTester tester) async {
    final before = harness.refresher.published.length;
    await tester.tap(find.text(en.widgetConfigureSave));
    await tester.pumpAndSettle();
    return harness.refresher.published.sublist(before);
  }

  testWidgets('a new widget shows Today of the active account, with its '
      'preview, until saved', (tester) async {
    await harness.pump(tester);
    final today = WidgetConfig(
      accountId: harness.activeAccountId(tester),
      kind: const TodayKind(),
    );
    harness.refresher.previews[today] = samplePreview(
      today,
      title: 'Today',
      total: 9,
    );
    unawaited(harness.routerOf(tester).push(AppRoutes.widgetConfigure(12)));
    await tester.pumpAndSettle();

    expect(page, findsOneWidget);
    expect(harness.refresher.previewed, [today]);
    // One account: nothing to choose.
    expect(find.text(en.widgetConfigureAccountHeading), findsNothing);
    await scrollTo(tester, find.text('+7 more'));
    expect(
      find.text('Preview task 1 with a title long enough to wrap'),
      findsOneWidget,
    );
    expect(find.text('Yesterday'), findsOneWidget);
    expect(harness.host.placed, {3: null, 12: null});

    final published = await save(tester);

    expect(harness.host.placed[12], today);
    expect(harness.host.calls, contains('saveConfig 12'));
    expect(published, [today]);
    expect(page, findsNothing);
    expect(find.text(en.widgetConfigureSaved), findsOneWidget);
  });

  testWidgets('set up from the home screen, Save returns there; from the '
      'widgets page, it stays in the app', (tester) async {
    final background = _RecordingBackgrounding();
    await harness.pump(
      tester,
      overrides: [appBackgroundingProvider.overrideWithValue(background)],
    );

    unawaited(harness.routerOf(tester).push(AppRoutes.widgetConfigure(12)));
    await tester.pumpAndSettle();
    await save(tester);
    expect(background.moves, 0);

    unawaited(
      harness
          .routerOf(tester)
          .push(AppRoutes.widgetConfigure(12, fromWidget: true)),
    );
    await tester.pumpAndSettle();
    await save(tester);
    expect(page, findsNothing);
    expect(background.moves, 1);
  });

  testWidgets('a saved setup comes back and its days change', (tester) async {
    await harness.pump(tester);
    final account = harness.activeAccountId(tester);
    harness.host.placed[12] = WidgetConfig(
      accountId: account,
      kind: const UpcomingKind(14),
    );
    unawaited(harness.routerOf(tester).push(AppRoutes.widgetConfigure(12)));
    await tester.pumpAndSettle();

    final fourteen = find.widgetWithText(ChoiceChip, en.widgetUpcomingDays(14));
    expect(tester.widget<ChoiceChip>(fourteen).selected, isTrue);
    await tapInPage(tester, en.widgetUpcomingDays(3));
    await save(tester);

    expect(
      harness.host.placed[12],
      WidgetConfig(accountId: account, kind: const UpcomingKind(3)),
    );
  });

  testWidgets('a project comes from the tree without archived ones, each '
      'with its coloured folder', (tester) async {
    harness.data.projects.all = [
      sampleProject(id: 1, title: 'Work', position: 1, hexColor: '1973ff'),
      ...harness.data.projects.all.skip(1),
    ];
    await harness.pump(tester, location: AppRoutes.widgetConfigure(3));

    await tapInPage(tester, en.widgetKindProject);
    expect(find.text('Old stuff'), findsNothing);
    expect(find.text('Work'), findsOneWidget);
    expect(
      tester
          .widgetList<ProjectIcon>(
            find.descendant(
              of: find.byType(BottomSheet),
              matching: find.byType(ProjectIcon),
            ),
          )
          .map((icon) => icon.hexColor),
      ['1973ff', '', ''],
    );
    await pick(tester, 'Garage Sale');

    expect(
      find.descendant(of: page, matching: find.text('Garage Sale')),
      findsOneWidget,
    );
    await save(tester);
    expect(harness.host.placed[3]?.kind, const ProjectTasksKind(3));
  });

  testWidgets("the pickers take the shared pickers' insets: 16 dp, and "
      '20 dp more for each level of subprojects', (tester) async {
    // A phone, whose sheets take the whole width.
    usePhoneSurface(tester);
    await harness.pump(tester, location: AppRoutes.widgetConfigure(3));

    await tapInPage(tester, en.widgetKindProject);
    final sheet = find.byType(BottomSheet);
    double inset(Finder finder) =>
        tester.getTopLeft(finder).dx - tester.getTopLeft(sheet).dx;
    Finder folderOf(String title) => find.descendant(
      of: find.ancestor(of: find.text(title), matching: find.byType(ListTile)),
      matching: find.byType(ProjectIcon),
    );
    expect(
      inset(
        find.descendant(of: sheet, matching: find.text(en.widgetKindProject)),
      ),
      16,
    );
    expect(inset(folderOf('Work')), 16);
    expect(inset(folderOf('Garage Sale')), 36);
  });

  testWidgets('the preview marks an overdue due label with the error icon, '
      'as the widget does, not by colour alone', (tester) async {
    await harness.pump(tester);
    final today = WidgetConfig(
      accountId: harness.activeAccountId(tester),
      kind: const TodayKind(),
    );
    harness.refresher.previews[today] = samplePreview(today, title: 'Today');
    unawaited(harness.routerOf(tester).push(AppRoutes.widgetConfigure(12)));
    await tester.pumpAndSettle();
    await scrollTo(tester, find.text('Today, 17:00'));

    Finder dueLine(String due) =>
        find.ancestor(of: find.text(due), matching: find.byType(Row)).first;
    final mark = find.descendant(
      of: dueLine('Yesterday'),
      matching: find.byIcon(Icons.error_outline),
    );
    expect(mark, findsOneWidget);
    expect(
      tester.widget<Icon>(mark).color,
      Theme.of(tester.element(page)).colorScheme.error,
    );
    expect(
      tester.getTopRight(mark).dx,
      lessThan(tester.getTopLeft(find.text('Yesterday')).dx),
    );
    expect(
      find.descendant(
        of: dueLine('Today, 17:00'),
        matching: find.byIcon(Icons.error_outline),
      ),
      findsNothing,
    );
  });

  testWidgets('a label and a saved filter are picked the same way', (
    tester,
  ) async {
    await harness.seedLabels();
    await harness.pump(tester, location: AppRoutes.widgetConfigure(3));

    await tapInPage(tester, en.widgetKindLabel);
    expect(
      tester
          .widgetList<LabelColorDot>(
            find.descendant(
              of: find.byType(BottomSheet),
              matching: find.byType(LabelColorDot),
            ),
          )
          .map((dot) => dot.hexColor),
      ['3a86ff', ''],
    );
    expect(find.byType(ProjectIcon), findsNothing);
    await pick(tester, 'Errands');
    expect(
      find.descendant(of: page, matching: find.text('Errands')),
      findsOneWidget,
    );

    await tapInPage(tester, en.widgetKindSavedFilter);
    await pick(tester, 'Urgent');
    await save(tester);

    expect(harness.host.placed[3]?.kind, const SavedFilterKind(2));
  });

  testWidgets('dismissing a picker keeps the choice', (tester) async {
    await harness.pump(tester, location: AppRoutes.widgetConfigure(3));

    await tapInPage(tester, en.widgetKindLabel);
    expect(find.text(en.widgetConfigureNoLabels), findsOneWidget);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    await save(tester);

    expect(harness.host.placed[3]?.kind, const TodayKind());
  });

  testWidgets('screen readers hear that the setup and then its preview '
      'are loading', (tester) async {
    final semantics = tester.ensureSemantics();
    final configs = Completer<void>();
    final preview = Completer<void>();
    harness.host.configsGate = configs.future;
    harness.refresher.previewGate = preview.future;
    // Tall enough for the preview to be on screen.
    usePhoneSurface(tester, logicalSize: const Size(400, 2400));
    await harness.pump(tester);
    unawaited(harness.routerOf(tester).push(AppRoutes.widgetConfigure(12)));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));

    expect(find.bySemanticsLabel(en.widgetConfigureLoading), findsOneWidget);
    expect(find.text(en.widgetConfigureLoading), findsOneWidget);

    configs.complete();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.bySemanticsLabel(en.widgetConfigureLoading), findsNothing);
    expect(
      find.bySemanticsLabel(en.widgetConfigurePreviewLoading),
      findsOneWidget,
    );

    preview.complete();
    await tester.pumpAndSettle();
    expect(
      find.bySemanticsLabel(en.widgetConfigurePreviewLoading),
      findsNothing,
    );
    expect(find.text(en.widgetConfigurePreviewNone), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('a failed save says so and stays', (tester) async {
    await harness.pump(tester, location: AppRoutes.widgetConfigure(3));
    harness.host.failure = Exception('disk full');

    final published = await save(tester);

    expect(page, findsOneWidget);
    expect(find.text(en.widgetConfigureSaveFailed), findsOneWidget);
    expect(published, isEmpty);
  });

  testWidgets('a guest has no saved filters', (tester) async {
    final auth = AuthFakes();
    await pumpGuestApp(
      tester,
      auth: auth,
      data: harness.data,
      overrides: harness.overrides,
    );
    unawaited(harness.routerOf(tester).push(AppRoutes.widgetConfigure(3)));
    await tester.pumpAndSettle();

    expect(page, findsOneWidget);
    expect(
      find.descendant(of: page, matching: find.text(en.widgetKindLabel)),
      findsOneWidget,
    );
    expect(find.text(en.widgetKindSavedFilter), findsNothing);
  });

  testWidgets('with several accounts the account is chosen first, and a '
      'project of the previous one goes', (tester) async {
    final accounts = ThreeAccounts();
    await accounts.seed();
    accounts.aliceData.projects.all = [sampleProject(id: 1, title: 'Work')];
    accounts.bobData.projects.all = [sampleProject(id: 3, title: 'Garden')];
    harness.host.placed[3] = WidgetConfig(
      accountId: accounts.alice.id,
      kind: const ProjectTasksKind(1),
    );
    await accounts.pump(tester, overrides: harness.overrides);
    unawaited(harness.routerOf(tester).push(AppRoutes.widgetConfigure(3)));
    await tester.pumpAndSettle();

    expect(find.text(en.widgetConfigureAccountHeading), findsOneWidget);
    expect(
      find.descendant(of: page, matching: find.text('Work')),
      findsOneWidget,
    );
    await tapInPage(tester, 'Bob');
    final published = await save(tester);

    final bobToday = WidgetConfig(
      accountId: accounts.bob.id,
      kind: const TodayKind(),
    );
    expect(harness.host.placed[3], bobToday);
    expect(published, [bobToday]);
  });

  group('refuses, without a form', () {
    Future<void> expectRefused(WidgetTester tester) async {
      expect(page, findsOneWidget);
      expect(find.text(en.widgetConfigureUnknownTitle), findsOneWidget);
      expect(find.text(en.widgetConfigureSave), findsNothing);
      expect(find.text(en.widgetConfigureListHeading), findsNothing);
      expect(harness.refresher.previewed, isEmpty);
    }

    testWidgets('a widget id that is not placed, as any app could send', (
      tester,
    ) async {
      await harness.pump(
        tester,
        location: AppRoutes.widgetConfigure(999, fromWidget: true),
      );

      await expectRefused(tester);
      expect(harness.host.calls, isNot(contains('saveConfig 999')));
    });

    testWidgets('when the placed widgets cannot be read', (tester) async {
      harness.host.configsFailure = Exception('no widget manager');
      await harness.pump(tester, location: AppRoutes.widgetConfigure(12));

      await expectRefused(tester);
    });
  });
}

final class _RecordingBackgrounding implements AppBackgrounding {
  int moves = 0;

  @override
  Future<void> moveToBack() async => moves++;

  @override
  Future<void> setBackMovesToBack({required bool enabled}) async {}
}
