import 'dart:async';

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vikunja_domain/vikunja_domain.dart';
import 'package:vikunja_mobile/app/l10n/l10n.dart';
import 'package:vikunja_mobile/app/router/app_router.dart';
import 'package:vikunja_mobile/features/projects/presentation/manage/project_edit_page.dart';
import 'package:vikunja_mobile/features/projects/presentation/project_tasks_screen.dart';

import '../../helpers/announcer_region.dart';
import '../../helpers/pump_app.dart';
import '../../helpers/sample_data.dart';
import '../../helpers/server_connections.dart';
import '../../helpers/sync_fakes.dart';

void main() {
  final now = DateTime(2026, 10, 10, 12);
  late SyncFakes data;

  setUp(() {
    data = SyncFakes(now: now);
    data.projects.all = [
      sampleProject(
        id: 1,
        title: 'Work',
        identifier: 'WORK',
        hexColor: '1973ff',
        position: 1,
      ),
      sampleProject(id: 3, title: 'Reports', parent: 1),
      sampleProject(id: 4, title: 'Q1', parent: 3),
      sampleProject(id: 2, title: 'Home', position: 2),
      sampleProject(id: 5, title: 'Old', archived: true),
      sampleProject(id: 6, title: 'Inbox', position: 3),
    ];
  });

  /// Opens the page over the project's screen, as its menu does.
  Future<void> pumpEdit(
    WidgetTester tester,
    int projectId, {
    ServerConnection? connection,
  }) async {
    await pumpSignedInApp(tester, sync: data, now: now, connection: connection);
    final router = containerOf(tester).read(appRouterProvider)
      ..go(AppRoutes.project(projectId));
    await tester.pumpAndSettle();
    unawaited(router.push(AppRoutes.projectEdit(projectId)));
    await tester.pumpAndSettle();
  }

  Finder field(String label) => find.widgetWithText(TextField, label);

  TextEditingController controllerOf(WidgetTester tester, String label) =>
      tester.widget<TextField>(field(label)).controller!;

  TextButton saveButton(WidgetTester tester, AppLocalizations l10n) => tester
      .widget<TextButton>(find.widgetWithText(TextButton, l10n.projectSave));

  Future<void> save(WidgetTester tester) async {
    await tester.tap(find.text(en.projectSave));
    await tester.pumpAndSettle();
  }

  testWidgets('shows the stored title, identifier and colour, and saves '
      'nothing until something changes', (tester) async {
    useLocale(tester, const Locale('de'));
    final de = lookupAppLocalizations(const Locale('de'));
    await pumpEdit(tester, 6);

    expect(find.byType(ProjectEditPage), findsOneWidget);
    // The server's title, not its German display name.
    expect(controllerOf(tester, de.projectTitleLabel).text, 'Inbox');
    expect(saveButton(tester, de).onPressed, isNull);
    expect(find.text(de.projectParentTopLevel), findsOneWidget);
  });

  testWidgets('Save sends only what changed, then closes and says so', (
    tester,
  ) async {
    await pumpEdit(tester, 1);
    expect(controllerOf(tester, en.projectIdentifierLabel).text, 'WORK');

    await tester.enterText(field(en.projectTitleLabel), ' Work stuff ');
    await tester.enterText(field(en.projectIdentifierLabel), 'ws');
    await tester.pump();
    expect(controllerOf(tester, en.projectIdentifierLabel).text, 'WS');
    await save(tester);

    expect(data.projects.updates, [
      (1, const ProjectChanges(title: 'Work stuff', identifier: 'WS')),
    ]);
    expect(find.byType(ProjectEditPage), findsNothing);
    expect(find.byType(ProjectTasksScreen), findsOneWidget);
    expect(find.widgetWithText(AppBar, 'Work stuff'), findsOneWidget);
    expect(find.text(en.projectEditSaved), findsOneWidget);
  });

  testWidgets('the identifier takes at most 10 characters, upper-case, and '
      'can be cleared', (tester) async {
    await pumpEdit(tester, 1);

    await tester.enterText(field(en.projectIdentifierLabel), 'abcdefghijkl');
    await tester.pump();
    expect(controllerOf(tester, en.projectIdentifierLabel).text, 'ABCDEFGHIJ');

    await tester.enterText(field(en.projectIdentifierLabel), '');
    await tester.pump();
    // Seven characters on screen, but twelve code points for the server.
    await tester.enterText(field(en.projectIdentifierLabel), 'ab${'👍🏽' * 5}');
    await tester.pump();
    expect(
      controllerOf(tester, en.projectIdentifierLabel).text,
      'AB${'👍🏽' * 4}',
    );

    await tester.enterText(field(en.projectIdentifierLabel), '');
    await tester.pump();
    await save(tester);
    expect(data.projects.updates, [(1, const ProjectChanges(identifier: ''))]);
  });

  testWidgets('a stored title over the limit, as a duplicate can have, is '
      'explained at its field and blocks saving until shortened', (
    tester,
  ) async {
    final long = '${'a' * 245} - duplicate';
    data.projects.all = [
      ...data.projects.all,
      sampleProject(id: 9, title: long, position: 9),
    ];
    await pumpEdit(tester, 9);

    expect(find.text(en.projectTitleTooLong), findsOneWidget);
    await tester.tap(find.bySemanticsLabel(en.colorNameBlue));
    await tester.pump();
    expect(saveButton(tester, en).onPressed, isNull);

    await tester.enterText(field(en.projectTitleLabel), 'a' * 250);
    await tester.pump();
    expect(find.text(en.projectTitleTooLong), findsNothing);
    await save(tester);
    expect(data.projects.updates.single.$1, 9);
    expect(data.projects.updates.single.$2.title, 'a' * 250);
  });

  testWidgets('an identifier in use is explained at its field and the page '
      'stays', (tester) async {
    data.projects.failures['updateProject'] = const DomainError(
      400,
      code: 3007,
    );
    await pumpEdit(tester, 1);

    await tester.enterText(field(en.projectIdentifierLabel), 'HOME');
    await tester.pump();
    await save(tester);

    expect(find.byType(ProjectEditPage), findsOneWidget);
    expect(find.text(en.projectIdentifierTaken), findsOneWidget);
    expect(saveButton(tester, en).onPressed, isNotNull);

    await tester.enterText(field(en.projectIdentifierLabel), 'HOME2');
    await tester.pumpAndSettle();
    expect(find.text(en.projectIdentifierTaken), findsNothing);
  });

  testWidgets('an identifier in use is announced where the platform '
      'announces', (tester) async {
    data.projects.failures['updateProject'] = const DomainError(
      400,
      code: 3007,
    );
    await pumpEdit(tester, 1);
    await tester.enterText(field(en.projectIdentifierLabel), 'HOME');
    await tester.pump();
    await save(tester);

    expect(tester.takeAnnouncements(), [
      isAccessibilityAnnouncement(en.projectIdentifierTaken),
    ]);
  });

  testWidgets('without platform announcements, as on Android, the '
      "identifier error is said by the field's live region alone", (
    tester,
  ) async {
    useLiveRegionAnnouncements(tester);
    data.projects.failures['updateProject'] = const DomainError(
      400,
      code: 3007,
    );
    await pumpEdit(tester, 1);
    await tester.enterText(field(en.projectIdentifierLabel), 'HOME');
    await tester.pump();
    await save(tester);

    expect(tester.takeAnnouncements(), isEmpty);
    expect(announcerRegion(tester)?.label, '');
    final error = tester
        .getSemantics(find.text(en.projectIdentifierTaken))
        .getSemanticsData();
    expect(error.flagsCollection.isLiveRegion, isTrue);
    expect(error.label, contains(en.projectIdentifierTaken));
  });

  testWidgets('on a server with the bin an identifier in use also says that '
      'a project in the bin keeps its identifier, at the field and aloud', (
    tester,
  ) async {
    data.projects.failures['updateProject'] = const DomainError(
      400,
      code: 3007,
    );
    await pumpEdit(tester, 1, connection: fullServer280());
    await tester.enterText(field(en.projectIdentifierLabel), 'HOME');
    await tester.pump();
    await save(tester);

    expect(find.byType(ProjectEditPage), findsOneWidget);
    expect(find.text(en.projectIdentifierTakenTrash), findsOneWidget);
    expect(find.text(en.projectIdentifierTaken), findsNothing);
    expect(tester.takeAnnouncements(), [
      isAccessibilityAnnouncement(en.projectIdentifierTakenTrash),
    ]);

    await tester.enterText(field(en.projectIdentifierLabel), 'HOME2');
    await tester.pumpAndSettle();
    expect(find.text(en.projectIdentifierTakenTrash), findsNothing);
  });

  testWidgets('the parent picker leaves out the project, its subprojects and '
      'archived projects', (tester) async {
    await pumpEdit(tester, 1);

    await tester.tap(find.text(en.projectParentLabel));
    await tester.pumpAndSettle();
    final picker = find.ancestor(
      of: find.text(en.projectParentTopLevel).last,
      matching: find.byType(ListView),
    );
    List<String> titles() => [
      for (final tile in tester.widgetList<ListTile>(
        find.descendant(of: picker, matching: find.byType(ListTile)),
      ))
        (tile.title! as Text).data!,
    ];
    expect(titles(), [en.projectParentTopLevel, 'Home', 'Inbox']);

    await tester.tap(find.descendant(of: picker, matching: find.text('Home')));
    await tester.pumpAndSettle();
    await save(tester);

    expect(data.projects.updates, [
      (1, const ProjectChanges(parentProjectId: 2)),
    ]);
  });

  group('a new parent the server asks about first, because it costs people '
      'access', () {
    Finder inDialog(String text) =>
        find.descendant(of: find.byType(Dialog), matching: find.text(text));

    Future<void> moveUnderHome(WidgetTester tester) async {
      data.projects.asksAboutAccessLoss = const AccessLossNeedsConfirmation(
        webhooks: 1,
        linkShares: 3,
      );
      await pumpEdit(tester, 3);
      await tester.enterText(field(en.projectTitleLabel), 'Sums');
      await tester.tap(find.text(en.projectParentLabel));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Home').last);
      await tester.pumpAndSettle();
      // The page shows it saving behind the question, so it never settles.
      await tester.tap(find.text(en.projectSave));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text(en.projectMoveAccessLossTitle('Reports')), findsOne);
    }

    testWidgets('is saved with the choice once the user agrees', (
      tester,
    ) async {
      await moveUnderHome(tester);

      await tester.tap(inDialog(en.projectMoveAccessLossDeleteWebhooks));
      await tester.pump();
      await tester.tap(inDialog(en.projectMoveAccessLossConfirm));
      await tester.pumpAndSettle();

      const sent = ProjectChanges(title: 'Sums', parentProjectId: 2);
      expect(data.projects.updates, [(3, sent), (3, sent)]);
      expect(data.projects.accessLossChoices, [
        null,
        const AccessLossCleanup(deleteWebhooks: false),
      ]);
      expect(find.byType(ProjectEditPage), findsNothing);
      expect(find.text(en.projectEditSaved), findsOneWidget);
    });

    testWidgets('Cancel keeps the page open with every edit, nothing sent '
        'again', (tester) async {
      await moveUnderHome(tester);

      await tester.tap(inDialog(en.cancel));
      await tester.pumpAndSettle();

      expect(data.projects.updates, hasLength(1));
      expect(find.byType(ProjectEditPage), findsOneWidget);
      expect(controllerOf(tester, en.projectTitleLabel).text, 'Sums');
      expect(saveButton(tester, en).onPressed, isNotNull);
      expect(find.byType(SnackBar), findsNothing);
      expect(data.projects.byId(3)!.parentProjectId, 1);
    });
  });

  testWidgets('the parent picker leaves out projects the user may only '
      'write, as only their admins may move a project under them', (
    tester,
  ) async {
    data.projects.all = [
      for (final project in data.projects.all)
        if (project.id == 1)
          project.copyWith(maxPermission: Permission.write)
        else
          project,
    ];
    await pumpEdit(tester, 2);

    await tester.tap(find.text(en.projectParentLabel));
    await tester.pumpAndSettle();
    final picker = find.ancestor(
      of: find.text(en.projectParentTopLevel).last,
      matching: find.byType(ListView),
    );
    expect(
      [
        for (final tile in tester.widgetList<ListTile>(
          find.descendant(of: picker, matching: find.byType(ListTile)),
        ))
          (tile.title! as Text).data!,
      ],
      [en.projectParentTopLevel, 'Reports', 'Q1', 'Inbox'],
    );
  });

  testWidgets("the project's own parent stays in the picker, checked, when "
      'the user may only write it; picked again it is no change', (
    tester,
  ) async {
    data.projects.all = [
      for (final project in data.projects.all)
        if (project.id == 1)
          project.copyWith(maxPermission: Permission.write)
        else
          project,
    ];
    await pumpEdit(tester, 3);
    expect(find.text('Work'), findsOneWidget);

    await tester.tap(find.text(en.projectParentLabel));
    await tester.pumpAndSettle();
    final picker = find.ancestor(
      of: find.text(en.projectParentTopLevel).last,
      matching: find.byType(ListView),
    );
    final tiles = tester.widgetList<ListTile>(
      find.descendant(of: picker, matching: find.byType(ListTile)),
    );
    expect(
      [for (final tile in tiles) (tile.title! as Text).data!],
      [en.projectParentTopLevel, 'Work', 'Home', 'Inbox'],
    );
    expect(
      [
        for (final tile in tiles)
          if (tile.selected) (tile.title! as Text).data!,
      ],
      ['Work'],
    );

    await tester.tap(find.descendant(of: picker, matching: find.text('Work')));
    await tester.pumpAndSettle();
    expect(saveButton(tester, en).onPressed, isNull);
    await tester.enterText(field(en.projectTitleLabel), 'Monthly reports');
    await tester.pump();
    await save(tester);

    expect(data.projects.updates, [
      (3, const ProjectChanges(title: 'Monthly reports')),
    ]);
  });

  testWidgets('without admin on the project the parent is locked and says '
      'why; the rest still saves', (tester) async {
    data.projects.all = [
      for (final project in data.projects.all)
        if (project.id == 1)
          project.copyWith(maxPermission: Permission.write)
        else
          project,
    ];
    await pumpEdit(tester, 1);

    final tile = tester.widget<ListTile>(
      find.widgetWithText(ListTile, en.projectParentLabel),
    );
    expect(tile.enabled, isFalse);
    expect(tile.trailing, isNull);
    final note = find.text(en.projectParentAdminOnly);
    expect(note, findsOneWidget);
    expect(
      tester.renderObject<RenderParagraph>(note).text.style?.color,
      Theme.of(tester.element(note)).colorScheme.onSurfaceVariant,
    );
    await tester.tap(find.text(en.projectParentLabel));
    await tester.pumpAndSettle();
    expect(find.text(en.projectParentTopLevel), findsOneWidget);

    await tester.enterText(field(en.projectTitleLabel), 'Office');
    await tester.pump();
    await save(tester);
    expect(data.projects.updates, [(1, const ProjectChanges(title: 'Office'))]);
  });

  testWidgets('a colour from outside the palette stays chosen and can be '
      'cleared', (tester) async {
    await pumpEdit(tester, 1);

    expect(
      tester.getSemantics(
        find.bySemanticsLabel(en.taskEditColourSemantics('#1973ff')),
      ),
      isSemantics(isSelected: true),
    );
    await tester.tap(find.bySemanticsLabel(en.taskEditNoColour));
    await tester.pump();
    await save(tester);

    expect(data.projects.updates, [(1, const ProjectChanges(hexColor: ''))]);
  });

  testWidgets('a colour from outside the palette can be chosen again after '
      'trying another', (tester) async {
    await pumpEdit(tester, 1);

    await tester.tap(find.bySemanticsLabel(en.colorNameOrange));
    await tester.pump();
    expect(saveButton(tester, en).onPressed, isNotNull);
    await tester.tap(
      find.bySemanticsLabel(en.taskEditColourSemantics('#1973ff')),
    );
    await tester.pump();

    expect(
      tester.getSemantics(
        find.bySemanticsLabel(en.taskEditColourSemantics('#1973ff')),
      ),
      isSemantics(isSelected: true),
    );
    expect(saveButton(tester, en).onPressed, isNull);
  });

  testWidgets('a title of only spaces cannot be saved', (tester) async {
    await pumpEdit(tester, 1);

    await tester.enterText(field(en.projectTitleLabel), '  ');
    await tester.pump();

    expect(find.text(en.projectTitleRequired), findsOneWidget);
    expect(saveButton(tester, en).onPressed, isNull);
  });

  testWidgets('a refusal stays on the page and says why', (tester) async {
    data.projects.failure = const Forbidden();
    await pumpEdit(tester, 1);

    await tester.enterText(field(en.projectTitleLabel), 'Work stuff');
    await tester.pump();
    await save(tester);
    expect(find.byType(ProjectEditPage), findsOneWidget);
    expect(find.text(en.projectChangeForbidden), findsOneWidget);

    await tester.tap(find.text(en.projectParentLabel));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Home').last);
    await tester.pumpAndSettle();
    await save(tester);
    expect(find.text(en.projectMoveAdminOnly), findsOneWidget);
  });

  testWidgets('leaving with changes asks first', (tester) async {
    await pumpEdit(tester, 1);
    await tester.enterText(field(en.projectTitleLabel), 'Work stuff');
    await tester.pump();

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text(en.projectEditDiscardBody), findsOneWidget);
    await tester.tap(find.text(en.taskEditKeepEditing));
    await tester.pumpAndSettle();
    expect(find.byType(ProjectEditPage), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.tap(find.text(en.taskEditDiscard));
    await tester.pumpAndSettle();
    expect(find.byType(ProjectEditPage), findsNothing);
    expect(data.projects.calls, isEmpty);
  });

  testWidgets('a project that is gone says so', (tester) async {
    await pumpSignedInApp(tester, sync: data, now: now);
    containerOf(tester).read(appRouterProvider).go(AppRoutes.projectEdit(99));
    await tester.pumpAndSettle();

    expect(find.text(en.projectGoneTitle), findsOneWidget);
  });
}
