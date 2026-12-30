import 'dart:async';

import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vikunja_domain/vikunja_domain.dart';
import 'package:vikunja_mobile/core/repositories/list_preferences.dart';
import 'package:vikunja_mobile/core/repositories/task_lists.dart';
import 'package:vikunja_mobile/features/projects/presentation/project_row.dart';
import 'package:vikunja_mobile/features/projects/presentation/reorder_slot.dart';
import 'package:vikunja_mobile/features/smart_lists/presentation/smart_list_row.dart';

import '../../helpers/announcer_region.dart';
import '../../helpers/network_failures.dart';
import '../../helpers/pump_app.dart';
import '../../helpers/sample_data.dart';
import '../../helpers/sync_fakes.dart';

void main() {
  final now = DateTime(2026, 10, 10, 12);
  late SyncFakes data;

  List<Project> tree() => [
    sampleProject(id: 1, title: 'Work', position: 200),
    sampleProject(id: 2, title: 'Home', position: 100),
    sampleProject(id: 3, title: 'Reports', parent: 1, position: 20),
    sampleProject(id: 4, title: 'Admin', parent: 1, position: 10),
    sampleProject(id: 5, title: 'Q1', parent: 3, position: 5),
    sampleProject(id: 6, title: 'Old', position: 300, archived: true),
    sampleProject(id: 7, title: 'Garden', position: 400),
  ];

  setUp(() {
    data = SyncFakes(now: now);
    data.projects.all = tree();
  });

  Future<void> pumpProjects(WidgetTester tester, {String? tab}) async {
    usePhoneSurface(tester, logicalSize: const Size(400, 1200));
    await pumpSignedInApp(tester, sync: data, now: now);
    await openTab(tester, tab ?? en.tabProjects);
  }

  List<(String, int)> treeRows(WidgetTester tester) => [
    for (final row in tester.widgetList<ProjectRow>(find.byType(ProjectRow)))
      (row.project.title, row.depth),
  ];

  Finder rowOf(String title) =>
      find.ancestor(of: find.text(title), matching: find.byType(ProjectRow));

  Offset nearTop(WidgetTester tester, String title) {
    final rect = tester.getRect(rowOf(title));
    return Offset(rect.center.dx, rect.top + rect.height * 0.1);
  }

  Offset nearBottom(WidgetTester tester, String title) {
    final rect = tester.getRect(rowOf(title));
    return Offset(rect.center.dx, rect.bottom - rect.height * 0.1);
  }

  /// Long-presses [title]'s row and moves it to [to] in steps, then lets
  /// go. Positions are taken before: the held row also hangs under the
  /// finger.
  Future<void> dragProject(WidgetTester tester, String title, Offset to) async {
    final from = tester.getCenter(rowOf(title));
    final gesture = await tester.startGesture(from);
    await tester.pump(const Duration(milliseconds: 600));
    for (var step = 1; step <= 6; step++) {
      await gesture.moveTo(Offset.lerp(from, to, step / 6)!);
      await tester.pump(const Duration(milliseconds: 16));
    }
    await gesture.up();
    await tester.pumpAndSettle();
  }

  /// Measured inside the translation that lifts it.
  Rect liftedRect(WidgetTester tester) => tester.getRect(
    find
        .descendant(
          of: find.byType(LiftedRows),
          matching: find.byType(Material),
        )
        .first,
  );

  ReorderSlot<int> slotOf(WidgetTester tester, int projectId) => tester
      .widget<ReorderSlot<int>>(find.byKey(ValueKey(('tree', projectId))));

  List<String> actionsOf(WidgetTester tester, String title) => [
    for (final id
        in tester
                .getSemantics(find.text(title))
                .getSemanticsData()
                .customSemanticsActionIds ??
            const <int>[])
      CustomSemanticsAction.getAction(id)!.label!,
  ];

  Future<void> performAction(
    WidgetTester tester,
    String title,
    String label,
  ) async {
    final node = tester.getSemantics(find.text(title));
    node.owner!.performAction(
      node.id,
      SemanticsAction.customAction,
      CustomSemanticsAction.getIdentifier(CustomSemanticsAction(label: label)),
    );
    await tester.pumpAndSettle();
  }

  List<Object?> recordHaptics(WidgetTester tester) {
    final calls = <Object?>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'HapticFeedback.vibrate') calls.add(call.arguments);
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    return calls;
  }

  group('dragging', () {
    testWidgets('a project dropped near the top of a sibling goes before '
        'it, with a haptic and an announcement', (tester) async {
      final haptics = recordHaptics(tester);
      await pumpProjects(tester);
      expect(treeRows(tester), [
        ('Home', 0),
        ('Work', 0),
        ('Admin', 1),
        ('Reports', 1),
        ('Q1', 2),
        ('Garden', 0),
      ]);

      await dragProject(tester, 'Garden', nearTop(tester, 'Home'));

      expect(data.projects.moves, [
        (projectId: 7, position: 50.0, parentProjectId: 0),
      ]);
      expect(treeRows(tester).first, ('Garden', 0));
      // The lift's and the move's.
      expect(
        haptics.where((kind) => kind == 'HapticFeedbackType.selectionClick'),
        hasLength(2),
      );
      expect(tester.takeAnnouncements(), [
        isAccessibilityAnnouncement(en.movedUp),
      ]);
    });

    testWidgets('dropped onto a project it becomes its last subproject, '
        'which shows', (tester) async {
      data.listPreferences.projectTree = const ProjectTreePreferences(
        collapsed: {1},
      );
      await pumpProjects(tester);
      expect(treeRows(tester), [('Home', 0), ('Work', 0), ('Garden', 0)]);

      await dragProject(tester, 'Home', tester.getCenter(rowOf('Work')));

      expect(data.projects.moves, [
        (projectId: 2, position: 20.0 + 65536, parentProjectId: 1),
      ]);
      expect(data.listPreferences.projectTree.collapsed, isEmpty);
      expect(treeRows(tester), [
        ('Work', 0),
        ('Admin', 1),
        ('Reports', 1),
        ('Q1', 2),
        ('Home', 1),
        ('Garden', 0),
      ]);
      expect(tester.takeAnnouncements(), [
        isAccessibilityAnnouncement(en.projectMovedInto('Work')),
      ]);
    });

    testWidgets('below the last row of an open branch it lands on that '
        "row's level, above the next row on the next row's", (tester) async {
      await pumpProjects(tester);

      await dragProject(tester, 'Garden', nearBottom(tester, 'Q1'));
      expect(data.projects.moves.last, (
        projectId: 7,
        position: 5.0 + 65536,
        parentProjectId: 3,
      ));
      expect(tester.takeAnnouncements(), [
        isAccessibilityAnnouncement(en.projectMovedInto('Reports')),
      ]);

      data.projects.all = tree();
      await tester.pumpAndSettle();
      await dragProject(tester, 'Admin', nearTop(tester, 'Garden'));
      expect(data.projects.moves.last, (
        projectId: 4,
        position: 300.0,
        parentProjectId: 0,
      ));
      expect(tester.takeAnnouncements(), [
        isAccessibilityAnnouncement(en.projectMovedToTopLevel),
      ]);
    });

    testWidgets('below the last row it goes to the end of the top level', (
      tester,
    ) async {
      await pumpProjects(tester);
      final belowAll = tester.getRect(rowOf('Garden')).bottom + 20;

      await dragProject(
        tester,
        'Q1',
        Offset(tester.getCenter(rowOf('Garden')).dx, belowAll),
      );

      expect(data.projects.moves, [
        (projectId: 5, position: 400.0 + 65536, parentProjectId: 0),
      ]);
    });

    testWidgets('the saved filters below the tree take no drop', (
      tester,
    ) async {
      data.projects.savedFilters = const [
        SavedFilterRef(projectId: -2, title: 'Zeta'),
      ];
      await pumpProjects(tester);
      final filter = find.widgetWithText(SmartListRow, 'Zeta');
      expect(
        tester.getRect(filter).top,
        greaterThan(tester.getRect(rowOf('Garden')).bottom),
      );

      await dragProject(tester, 'Q1', tester.getCenter(filter));

      expect(data.projects.moves, isEmpty);
      expect(treeRows(tester), contains(('Q1', 2)));
    });

    testWidgets('while held, the line shows the level a drop lands on, an '
        'outline the project a drop goes into', (tester) async {
      await pumpProjects(tester);
      final afterQ1 = nearBottom(tester, 'Q1');
      final aboveGarden = nearTop(tester, 'Garden');
      final ontoAdmin = tester.getCenter(rowOf('Admin'));
      final gesture = await tester.startGesture(
        tester.getCenter(rowOf('Home')),
      );
      await tester.pump(const Duration(milliseconds: 600));

      await gesture.moveTo(afterQ1);
      await tester.pump();
      expect(
        tester.widget<DropLine>(find.byType(DropLine)).indent,
        ProjectRow.indentOf(2),
      );
      await gesture.moveTo(aboveGarden);
      await tester.pump();
      expect(
        tester.widget<DropLine>(find.byType(DropLine)).indent,
        ProjectRow.indentOf(0),
      );
      await gesture.moveTo(ontoAdmin);
      await tester.pump();
      expect(find.byType(DropLine), findsNothing);
      expect(
        tester
            .widgetList<ReorderSlot<int>>(find.byType(ReorderSlot<int>))
            .where((slot) => slot.dropsInto)
            .map((slot) => slot.id),
        [4],
      );

      await gesture.up();
      await tester.pumpAndSettle();
    });

    testWidgets('the held rows hang above the finger, clear of the drop '
        'line and of the outline of the project a drop goes into', (
      tester,
    ) async {
      await pumpProjects(tester);
      final ontoHome = tester.getCenter(rowOf('Home'));
      final aboveWork = nearTop(tester, 'Work');
      final gesture = await tester.startGesture(
        tester.getCenter(rowOf('Garden')),
      );
      await tester.pump(const Duration(milliseconds: 600));

      await gesture.moveTo(ontoHome);
      await tester.pump();
      expect(slotOf(tester, 2).dropsInto, isTrue);
      expect(liftedRect(tester).bottom, lessThan(ontoHome.dy));
      expect(
        liftedRect(tester).overlaps(tester.getRect(rowOf('Home'))),
        isFalse,
      );

      await gesture.moveTo(aboveWork);
      await tester.pump();
      expect(
        liftedRect(tester).overlaps(tester.getRect(find.byType(DropLine))),
        isFalse,
      );

      await gesture.up();
      await tester.pumpAndSettle();
    });

    testWidgets('beside a notch the held copy lies over its row', (
      tester,
    ) async {
      await pumpProjects(tester);
      usePhoneSurface(tester, logicalSize: const Size(844, 390));
      tester.view.padding = const FakeViewPadding(left: 47 * 3, right: 47 * 3);
      addTearDown(tester.view.resetPadding);
      await tester.pumpAndSettle();
      final title = tester.getRect(find.text('Home'));
      final gesture = await tester.startGesture(title.center);
      await tester.pump(const Duration(milliseconds: 600));

      final held = tester.getRect(
        find.descendant(
          of: find.byType(LiftedRows),
          matching: find.text('Home'),
        ),
      );
      expect((held.left, held.right), (title.left, title.right));

      await gesture.up();
      await tester.pumpAndSettle();
    });

    testWidgets('a long press on the expand button lifts the project too', (
      tester,
    ) async {
      await pumpProjects(tester);
      final toggle = find.byTooltip(en.projectCollapse('Work'));
      final aboveHome = nearTop(tester, 'Home');

      final gesture = await tester.startGesture(tester.getCenter(toggle));
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.byType(LiftedRows), findsOne);
      await gesture.moveTo(aboveHome);
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();

      expect(data.projects.moves.single.projectId, 1);
      expect(data.listPreferences.projectTree.collapsed, isEmpty);
    });

    testWidgets('let go on or right around its own row, a project stays '
        'without a refusal', (tester) async {
      final haptics = recordHaptics(tester);
      await pumpProjects(tester);
      final work = tester.getCenter(rowOf('Work'));
      final workBottom = nearBottom(tester, 'Work');
      final adminTop = nearTop(tester, 'Admin');

      for (final to in [work + const Offset(40, 0), workBottom, adminTop]) {
        final gesture = await tester.startGesture(work);
        await tester.pump(const Duration(milliseconds: 600));
        await gesture.moveTo(to);
        await tester.pump();
        expect(find.byType(DropLine), findsNothing);
        await gesture.up();
        await tester.pumpAndSettle();
      }

      expect(haptics, everyElement('HapticFeedbackType.selectionClick'));
      expect(data.projects.moves, isEmpty);
    });

    testWidgets('refused with a haptic and without a request: onto its own '
        'subproject without a word, into an archived project with the '
        'reason, and an archived project itself', (tester) async {
      final haptics = recordHaptics(tester);
      data.listPreferences.projectTree = const ProjectTreePreferences(
        showArchived: true,
      );
      await pumpProjects(tester);

      await dragProject(tester, 'Work', tester.getCenter(rowOf('Q1')));
      await dragProject(tester, 'Work', nearTop(tester, 'Q1'));
      expect(
        haptics.where((kind) => kind == 'HapticFeedbackType.heavyImpact'),
        hasLength(2),
      );
      expect(find.byType(SnackBar), findsNothing);

      await dragProject(tester, 'Home', tester.getCenter(rowOf('Old')));
      expect(
        haptics.where((kind) => kind == 'HapticFeedbackType.heavyImpact'),
        hasLength(3),
      );
      expect(find.text(en.projectMoveArchived), findsOne);

      haptics.clear();
      final gesture = await tester.startGesture(tester.getCenter(rowOf('Old')));
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.byType(LiftedRows), findsNothing);
      await gesture.up();
      await tester.pumpAndSettle();
      expect(haptics, ['HapticFeedbackType.heavyImpact']);

      expect(data.projects.moves, isEmpty);
      expect(tester.takeAnnouncements(), isEmpty);
    });

    testWidgets('by the stored permission: a read-only project is not '
        'lifted; one the user may write moves among its siblings, but '
        'dropped into another project it is refused as only admins may, '
        'without a request', (tester) async {
      final haptics = recordHaptics(tester);
      data.projects.all = [
        for (final project in tree())
          switch (project.id) {
            2 => project.copyWith(maxPermission: Permission.read),
            7 => project.copyWith(maxPermission: Permission.write),
            _ => project,
          },
      ];
      await pumpProjects(tester);

      final gesture = await tester.startGesture(
        tester.getCenter(rowOf('Home')),
      );
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.byType(LiftedRows), findsNothing);
      await gesture.up();
      await tester.pumpAndSettle();
      expect(haptics, ['HapticFeedbackType.heavyImpact']);

      haptics.clear();
      await dragProject(tester, 'Garden', tester.getCenter(rowOf('Work')));
      expect(data.projects.moves, isEmpty);
      expect(haptics, contains('HapticFeedbackType.heavyImpact'));
      expect(find.text(en.projectMoveAdminOnly), findsOneWidget);

      await dragProject(tester, 'Garden', nearTop(tester, 'Work'));
      expect(data.projects.moves, [
        (projectId: 7, position: 150.0, parentProjectId: 0),
      ]);
    });

    testWidgets('a project the user may only read takes none', (tester) async {
      final haptics = recordHaptics(tester);
      data.projects.all = [
        for (final project in tree())
          if (project.id == 1)
            project.copyWith(maxPermission: Permission.read)
          else
            project,
      ];
      await pumpProjects(tester);

      await dragProject(tester, 'Garden', tester.getCenter(rowOf('Work')));

      expect(data.projects.moves, isEmpty);
      expect(haptics, contains('HapticFeedbackType.heavyImpact'));
      expect(find.text(en.projectMoveParentReadOnly('Work')), findsOne);
      expect(find.text(en.projectMoveAdminOnly), findsNothing);
    });

    testWidgets('a project the user may only write takes another only from '
        'its admins: dropped into it, the move is refused with its title, '
        'without a request; its subprojects still move among themselves', (
      tester,
    ) async {
      final haptics = recordHaptics(tester);
      data.projects.all = [
        for (final project in tree())
          if (project.id == 1)
            project.copyWith(maxPermission: Permission.write)
          else
            project,
      ];
      await pumpProjects(tester);

      await dragProject(tester, 'Garden', tester.getCenter(rowOf('Work')));
      expect(data.projects.moves, isEmpty);
      expect(haptics, contains('HapticFeedbackType.heavyImpact'));
      expect(find.text(en.projectMoveParentAdminOnly('Work')), findsOneWidget);
      expect(find.text(en.projectMoveAdminOnly), findsNothing);

      await dragProject(tester, 'Reports', nearTop(tester, 'Admin'));
      expect(data.projects.moves, [
        (projectId: 3, position: 5.0, parentProjectId: 1),
      ]);
    });

    testWidgets('a place above the first project whose position would fall '
        'below 0.1 is not offered, and dropping there says how to make '
        'room', (tester) async {
      final haptics = recordHaptics(tester);
      data.projects.all = [
        sampleProject(id: 1, title: 'Tiny', position: 0.15),
        sampleProject(id: 2, title: 'Next', position: 10),
      ];
      await pumpProjects(tester);
      final aboveTiny = nearTop(tester, 'Tiny');
      final gesture = await tester.startGesture(
        tester.getCenter(rowOf('Next')),
      );
      await tester.pump(const Duration(milliseconds: 600));
      await gesture.moveTo(aboveTiny);
      await tester.pump();
      expect(find.byType(DropLine), findsNothing);

      await gesture.up();
      await tester.pumpAndSettle();
      expect(data.projects.moves, isEmpty);
      expect(haptics, contains('HapticFeedbackType.heavyImpact'));
      expect(find.text(en.projectMoveNoRoomAtTop), findsOneWidget);
    });

    testWidgets('the tree scrolls while a project is held near its end', (
      tester,
    ) async {
      data.projects.all = [
        for (var id = 1; id <= 30; id++)
          sampleProject(id: id, title: 'Project $id', position: id * 100.0),
      ];
      await pumpProjects(tester);
      tester.view.physicalSize = const Size(400, 700) * 3;
      await tester.pumpAndSettle();
      final list = find
          .ancestor(of: rowOf('Project 1'), matching: find.byType(Scrollable))
          .first;
      final position = tester.state<ScrollableState>(list).position;
      expect(position.pixels, 0);

      final from = tester.getCenter(rowOf('Project 2'));
      final gesture = await tester.startGesture(from);
      await tester.pump(const Duration(milliseconds: 600));
      await gesture.moveTo(Offset(from.dx, tester.getRect(list).bottom - 8));
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }

      expect(position.pixels, greaterThan(0));
      await gesture.up();
      await tester.pumpAndSettle();
      expect(data.projects.moves.single.projectId, 2);
    });

    testWidgets('over the New project button nothing shows and nothing '
        'drops; beside it the same row takes the project', (tester) async {
      data.projects.all = [
        for (var id = 1; id <= 20; id++)
          sampleProject(id: id, title: 'P$id', position: id * 10.0),
      ];
      usePhoneSurface(tester);
      await pumpSignedInApp(tester, sync: data, now: now);
      await openTab(tester, en.tabProjects);
      final button = tester.getRect(
        find.widgetWithText(FloatingActionButton, en.projectNew),
      );

      Future<void> holdP1Over(Offset to) async {
        final from = tester.getCenter(rowOf('P1'));
        final gesture = await tester.startGesture(from);
        await tester.pump(const Duration(milliseconds: 600));
        for (var step = 1; step <= 6; step++) {
          await gesture.moveTo(Offset.lerp(from, to, step / 6)!);
          await tester.pump(const Duration(milliseconds: 16));
        }
        final shown = tester
            .widgetList<ReorderSlot<int>>(find.byType(ReorderSlot<int>))
            .where(
              (slot) =>
                  slot.dropsInto ||
                  slot.lineAbove != null ||
                  slot.lineBelow != null,
            );
        if (to.dx >= button.left) {
          expect(shown, isEmpty);
          expect(find.byType(DropLine), findsNothing);
        } else {
          expect(shown.map((slot) => slot.id), [9]);
        }
        await gesture.up();
        await tester.pumpAndSettle();
      }

      await holdP1Over(Offset(button.center.dx, button.top + 6));
      expect(data.projects.moves, isEmpty);
      expect(find.byType(SnackBar), findsNothing);

      await holdP1Over(Offset(60, button.top + 6));
      expect(data.projects.moves, [
        (projectId: 1, position: 65536.0, parentProjectId: 9),
      ]);
    });

    testWidgets('the favourites stay as they are', (tester) async {
      data.projects.all = [
        sampleProject(id: 2, title: 'Home', position: 100, favorite: true),
        sampleProject(id: 7, title: 'Garden', position: 400),
      ];
      await pumpProjects(tester);
      // The section card's slot carries the row's key too.
      final favourite = find.byKey(const ValueKey(('favourite', 2))).last;
      final garden = tester.getCenter(rowOf('Garden'));

      final gesture = await tester.startGesture(tester.getCenter(favourite));
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.byType(LiftedRows), findsNothing);
      await gesture.moveTo(garden);
      await gesture.up();
      await tester.pumpAndSettle();

      expect(data.projects.moves, isEmpty);
      expect(
        tester
            .getSemantics(favourite)
            .getSemanticsData()
            .customSemanticsActionIds,
        anyOf(isNull, isEmpty),
      );
    });

    group('a project a sync changes while held', () {
      /// Holds Garden above [over], then a sync stores [projects].
      Future<TestGesture> holdThenSync(
        WidgetTester tester,
        List<Project> projects, {
        String over = 'Home',
      }) async {
        final from = tester.getCenter(rowOf('Garden'));
        final to = nearTop(tester, over);
        final gesture = await tester.startGesture(from);
        await tester.pump(const Duration(milliseconds: 600));
        for (var step = 1; step <= 6; step++) {
          await gesture.moveTo(Offset.lerp(from, to, step / 6)!);
          await tester.pump(const Duration(milliseconds: 16));
        }
        expect(find.byType(DropLine), findsOne);
        data.projects.all = projects;
        for (var i = 0; i < 3; i++) {
          await tester.pump(const Duration(milliseconds: 16));
        }
        return gesture;
      }

      testWidgets('is dropped on the tree as it is now', (tester) async {
        await pumpProjects(tester);

        final gesture = await holdThenSync(tester, [
          for (final project in tree())
            if (project.id == 2) project.copyWith(position: 40) else project,
        ]);
        await gesture.up();
        await tester.pumpAndSettle();

        expect(data.projects.moves, [
          (projectId: 7, position: 20.0, parentProjectId: 0),
        ]);
        expect(treeRows(tester).take(2), [('Garden', 0), ('Home', 0)]);
      });

      testWidgets('rows shifted under the finger move the line and the '
          'drop to the row now under it', (tester) async {
        await pumpProjects(tester);

        final gesture = await holdThenSync(tester, [
          for (final project in tree())
            if (project.id != 2) project,
        ], over: 'Reports');
        expect(treeRows(tester)[3], ('Q1', 2));
        expect(slotOf(tester, 5).lineAbove, ProjectRow.indentOf(2));
        await gesture.up();
        await tester.pumpAndSettle();

        expect(data.projects.moves.single.parentProjectId, 3);
        expect(treeRows(tester).skip(2).take(3), [
          ('Reports', 1),
          ('Garden', 2),
          ('Q1', 2),
        ]);
      });

      testWidgets('moved under another project is not dropped where the '
          'finger was', (tester) async {
        await pumpProjects(tester);

        final gesture = await holdThenSync(tester, [
          for (final project in tree())
            if (project.id == 7)
              project.copyWith(parentProjectId: 1)
            else
              project,
        ]);
        expect(find.byType(DropLine), findsNothing);
        await gesture.up();
        await tester.pumpAndSettle();

        expect(data.projects.moves, isEmpty);
        expect(treeRows(tester).last, ('Garden', 1));
      });

      testWidgets('removed ends the drag, also let go beside the tree', (
        tester,
      ) async {
        await pumpProjects(tester);

        final gesture = await holdThenSync(tester, [
          for (final project in tree())
            if (project.id != 7) project,
        ]);
        expect(find.byType(DropLine), findsNothing);
        await gesture.moveTo(const Offset(200, 10));
        await tester.pump(const Duration(milliseconds: 16));
        await gesture.up();
        await tester.pumpAndSettle();
        data.projects.all = tree();
        await tester.pumpAndSettle();

        expect(data.projects.moves, isEmpty);
        expect(slotOf(tester, 7).held, isFalse);
        expect(find.byType(DropLine), findsNothing);
      });
    });
  });

  group('while a move is on its way', () {
    // Made in the test's fake async zone, which it must complete in.
    Completer<void> holdServer() {
      final server = Completer<void>();
      data.projects.beforeMove = () => server.future;
      return server;
    }

    testWidgets('the project shows in its new place, faded; another lift is '
        'refused with a haptic, another action announced', (tester) async {
      final haptics = recordHaptics(tester);
      final server = holdServer();
      await pumpProjects(tester);

      await dragProject(tester, 'Garden', nearTop(tester, 'Home'));
      expect(treeRows(tester).first, ('Garden', 0));
      expect(slotOf(tester, 7).held, isTrue);
      expect(tester.takeAnnouncements(), isEmpty);

      haptics.clear();
      final gesture = await tester.startGesture(
        tester.getCenter(rowOf('Home')),
      );
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.byType(LiftedRows), findsNothing);
      await gesture.up();
      await tester.pumpAndSettle();
      expect(haptics, ['HapticFeedbackType.heavyImpact']);

      await performAction(tester, 'Home', en.moveDown);
      expect(tester.takeAnnouncements(), [
        isAccessibilityAnnouncement(en.projectMoveWait),
      ]);
      expect(data.projects.moves, hasLength(1));

      server.complete();
      await tester.pumpAndSettle();
      expect(treeRows(tester).first, ('Garden', 0));
      expect(slotOf(tester, 7).held, isFalse);
      expect(tester.takeAnnouncements(), [
        isAccessibilityAnnouncement(en.movedUp),
      ]);
    });

    testWidgets('a refusal puts it back', (tester) async {
      final server = holdServer();
      await pumpProjects(tester);
      final rowsBefore = treeRows(tester);
      data.projects.moveFailure = const DomainError(412, code: 3008);

      await dragProject(tester, 'Garden', nearTop(tester, 'Home'));
      expect(treeRows(tester).first, ('Garden', 0));

      server.complete();
      await tester.pumpAndSettle();
      expect(treeRows(tester), rowsBefore);
      expect(slotOf(tester, 7).held, isFalse);
      expect(find.text(en.projectMoveArchived), findsOne);
    });
  });

  group(
    'a move the server asks about first, because it costs people access',
    () {
      Finder inDialog(String text) =>
          find.descendant(of: find.byType(Dialog), matching: find.text(text));

      testWidgets('waits for the answer and sends the move again with the '
          'choice, then announces it', (tester) async {
        data.projects.asksAboutAccessLoss = const AccessLossNeedsConfirmation(
          webhooks: 2,
          linkShares: 1,
        );
        await pumpProjects(tester);

        await dragProject(tester, 'Home', tester.getCenter(rowOf('Work')));

        expect(find.text(en.projectMoveAccessLossTitle('Home')), findsOne);
        expect(inDialog(en.accessLossDeleteWebhooks), findsOne);
        expect(inDialog(en.accessLossRevokeLinks), findsOne);
        expect(slotOf(tester, 2).held, isTrue);
        expect(tester.takeAnnouncements(), isEmpty);

        await tester.tap(inDialog(en.accessLossRevokeLinks));
        await tester.pumpAndSettle();
        await tester.tap(inDialog(en.projectMoveAccessLossConfirm));
        await tester.pumpAndSettle();

        expect(data.projects.moves, hasLength(2));
        expect(data.projects.moves.toSet(), hasLength(1));
        expect(data.projects.accessLossChoices, [
          null,
          const AccessLossCleanup(revokeLinkShares: true),
        ]);
        expect(find.byType(Dialog), findsNothing);
        expect(treeRows(tester), contains(('Home', 1)));
        expect(slotOf(tester, 2).held, isFalse);
        expect(tester.takeAnnouncements(), [
          isAccessibilityAnnouncement(en.projectMovedInto('Work')),
        ]);
      });

      testWidgets('stays in its new place, faded, until its own write '
          'shows, also after a sync during the question', (tester) async {
        data.projects.asksAboutAccessLoss = const AccessLossNeedsConfirmation(
          webhooks: 1,
        );
        final shown = Completer<void>();
        data.projects.moveShown = shown.future;
        await pumpProjects(tester);

        await dragProject(tester, 'Home', tester.getCenter(rowOf('Work')));
        data.projects.all = [
          for (final project in tree())
            if (project.id == 7) project.copyWith(title: 'Yard') else project,
        ];
        await tester.pumpAndSettle();
        expect(treeRows(tester), contains(('Yard', 0)));
        await tester.tap(inDialog(en.projectMoveAccessLossConfirm));
        await tester.pumpAndSettle();

        expect(data.projects.moves, hasLength(2));
        expect(treeRows(tester), contains(('Home', 1)));
        expect(slotOf(tester, 2).held, isTrue);

        shown.complete();
        await tester.pumpAndSettle();
        expect(treeRows(tester), contains(('Home', 1)));
        expect(slotOf(tester, 2).held, isFalse);
      });

      testWidgets('Cancel puts the project back without a word: the server '
          'changed nothing', (tester) async {
        final haptics = recordHaptics(tester);
        data.projects.asksAboutAccessLoss = const AccessLossNeedsConfirmation(
          webhooks: 1,
        );
        await pumpProjects(tester);
        final rowsBefore = treeRows(tester);

        await dragProject(tester, 'Home', tester.getCenter(rowOf('Work')));
        haptics.clear();
        await tester.tap(inDialog(en.cancel));
        await tester.pumpAndSettle();

        expect(data.projects.moves, hasLength(1));
        expect(treeRows(tester), rowsBefore);
        expect(slotOf(tester, 2).held, isFalse);
        expect(find.byType(SnackBar), findsNothing);
        expect(haptics, isEmpty);
        expect(tester.takeAnnouncements(), isEmpty);

        data.projects.asksAboutAccessLoss = null;
        await performAction(tester, 'Home', en.moveDown);
        expect(data.projects.moves, hasLength(2));
      });

      testWidgets("a screen reader's Move into asks the same, the defaults "
          'deleting their webhooks and keeping their links', (tester) async {
        data.projects.asksAboutAccessLoss = const AccessLossNeedsConfirmation(
          webhooks: 1,
          linkShares: 1,
        );
        await pumpProjects(tester);

        await performAction(tester, 'Garden', en.projectMoveInto('Work'));
        expect(find.text(en.projectMoveAccessLossTitle('Garden')), findsOne);
        await tester.tap(inDialog(en.projectMoveAccessLossConfirm));
        await tester.pumpAndSettle();

        expect(data.projects.accessLossChoices, [
          null,
          const AccessLossCleanup(),
        ]);
        expect(treeRows(tester).last, ('Garden', 1));
        expect(tester.takeAnnouncements(), [
          isAccessibilityAnnouncement(en.projectMovedInto('Work')),
        ]);
      });

      testWidgets('a move among siblings is never asked about', (tester) async {
        data.projects.asksAboutAccessLoss = const AccessLossNeedsConfirmation();
        await pumpProjects(tester);

        await performAction(tester, 'Home', en.moveDown);

        expect(find.byType(Dialog), findsNothing);
        expect(data.projects.accessLossChoices, [null]);
      });
    },
  );

  group('screen readers', () {
    testWidgets('move a project among its siblings, out of its parent and '
        'into the sibling above, announced', (tester) async {
      await pumpProjects(tester);

      expect(actionsOf(tester, 'Home'), unorderedEquals([en.moveDown]));
      expect(
        actionsOf(tester, 'Work'),
        unorderedEquals([en.moveUp, en.moveDown, en.projectMoveInto('Home')]),
      );
      expect(
        actionsOf(tester, 'Admin'),
        unorderedEquals([en.moveDown, en.projectMoveOut('Work')]),
      );
      expect(
        actionsOf(tester, 'Reports'),
        unorderedEquals([
          en.moveUp,
          en.projectMoveOut('Work'),
          en.projectMoveInto('Admin'),
        ]),
      );

      await performAction(tester, 'Reports', en.projectMoveOut('Work'));
      expect(data.projects.moves.last, (
        projectId: 3,
        position: 300.0,
        parentProjectId: 0,
      ));
      expect(tester.takeAnnouncements(), [
        isAccessibilityAnnouncement(en.projectMovedOut('Work')),
      ]);

      await performAction(tester, 'Home', en.moveDown);
      expect(data.projects.moves.last, (
        projectId: 2,
        position: 250.0,
        parentProjectId: 0,
      ));
      expect(tester.takeAnnouncements(), [
        isAccessibilityAnnouncement(en.movedDown),
      ]);
    });

    testWidgets('without platform announcements, as on Android, a move is '
        'said by the live region', (tester) async {
      useLiveRegionAnnouncements(tester);
      await pumpProjects(tester);

      await performAction(tester, 'Reports', en.projectMoveOut('Work'));

      expect(data.projects.moves.last.projectId, 3);
      expect(tester.takeAnnouncements(), isEmpty);
      final region = announcerRegion(tester)!;
      expect(region.label, en.projectMovedOut('Work'));
      expect(region.getSemanticsData().flagsCollection.isLiveRegion, isTrue);
    });

    testWidgets('moving into a collapsed project shows its subprojects', (
      tester,
    ) async {
      data.listPreferences.projectTree = const ProjectTreePreferences(
        collapsed: {1},
      );
      await pumpProjects(tester);

      await performAction(tester, 'Garden', en.projectMoveInto('Work'));

      expect(data.projects.moves, [
        (projectId: 7, position: 20.0 + 65536, parentProjectId: 1),
      ]);
      expect(data.listPreferences.projectTree.collapsed, isEmpty);
      expect(treeRows(tester).last, ('Garden', 1));
      expect(tester.takeAnnouncements(), [
        isAccessibilityAnnouncement(en.projectMovedInto('Work')),
      ]);
    });

    testWidgets('Move up to the top without room says how to make room, the '
        'move refused', (tester) async {
      final haptics = recordHaptics(tester);
      data.projects.all = [
        sampleProject(id: 1, title: 'Tiny', position: 0.15),
        sampleProject(id: 2, title: 'Next', position: 10),
      ];
      await pumpProjects(tester);

      expect(
        actionsOf(tester, 'Next'),
        unorderedEquals([en.moveUp, en.projectMoveInto('Tiny')]),
      );
      await performAction(tester, 'Next', en.moveUp);

      expect(data.projects.moves, isEmpty);
      expect(haptics, contains('HapticFeedbackType.heavyImpact'));
      expect(find.text(en.projectMoveNoRoomAtTop), findsOneWidget);
      expect(treeRows(tester), [('Tiny', 0), ('Next', 0)]);
    });

    testWidgets('an archived project offers none', (tester) async {
      data.listPreferences.projectTree = const ProjectTreePreferences(
        showArchived: true,
      );
      await pumpProjects(tester);

      expect(actionsOf(tester, 'Old'), isEmpty);
      expect(actionsOf(tester, 'Garden'), unorderedEquals([en.moveUp]));
    });

    testWidgets('by the stored permission: a read-only project offers none, '
        'one the user may write only its place among its siblings', (
      tester,
    ) async {
      data.projects.all = [
        for (final project in tree())
          switch (project.id) {
            2 => project.copyWith(maxPermission: Permission.read),
            3 || 7 => project.copyWith(maxPermission: Permission.write),
            _ => project,
          },
      ];
      await pumpProjects(tester);

      expect(actionsOf(tester, 'Home'), isEmpty);
      expect(actionsOf(tester, 'Garden'), unorderedEquals([en.moveUp]));
      expect(actionsOf(tester, 'Reports'), unorderedEquals([en.moveUp]));
    });

    testWidgets('a project the user may only write is offered as no new '
        'parent; out of it is', (tester) async {
      data.projects.all = [
        for (final project in tree())
          if (project.id == 1)
            project.copyWith(maxPermission: Permission.write)
          else
            project,
      ];
      await pumpProjects(tester);

      expect(actionsOf(tester, 'Garden'), unorderedEquals([en.moveUp]));
      expect(
        actionsOf(tester, 'Reports'),
        unorderedEquals([
          en.moveUp,
          en.projectMoveOut('Work'),
          en.projectMoveInto('Admin'),
        ]),
      );
    });

    testWidgets('are in German', (tester) async {
      useLocale(tester, const Locale('de'));
      await pumpProjects(tester, tab: de.tabProjects);

      expect(
        actionsOf(tester, 'Reports'),
        unorderedEquals([
          de.moveUp,
          de.projectMoveOut('Work'),
          de.projectMoveInto('Admin'),
        ]),
      );
      await performAction(tester, 'Reports', de.projectMoveInto('Admin'));
      expect(tester.takeAnnouncements(), [
        isAccessibilityAnnouncement(de.projectMovedInto('Admin')),
      ]);
    });
  });

  group('a refused move changes nothing and says why', () {
    Future<String> failureOf(
      WidgetTester tester,
      Exception failure, {
      required String title,
      required String action,
    }) async {
      final haptics = recordHaptics(tester);
      data.projects.moveFailure = failure;
      await performAction(tester, title, action);
      expect(haptics, contains('HapticFeedbackType.heavyImpact'));
      expect(tester.takeAnnouncements(), isEmpty);
      final text = tester
          .widget<Text>(
            find.descendant(
              of: find.byType(SnackBar),
              matching: find.byType(Text),
            ),
          )
          .data!;
      ScaffoldMessenger.of(tester.element(find.byType(SnackBar)))
          .removeCurrentSnackBar();
      await tester.pumpAndSettle();
      return text;
    }

    testWidgets('in the words of each failure', (tester) async {
      await pumpProjects(tester);
      final rowsBefore = treeRows(tester);
      final out = en.projectMoveOut('Work');

      expect(
        await failureOf(
          tester,
          const Forbidden(code: 1),
          title: 'Reports',
          action: out,
        ),
        en.projectMoveAdminOnly,
      );
      expect(
        await failureOf(
          tester,
          const Forbidden(code: 0),
          title: 'Reports',
          action: en.moveUp,
        ),
        en.projectMoveForbidden,
      );
      expect(
        await failureOf(
          tester,
          const DomainError(412, code: 3008),
          title: 'Reports',
          action: out,
        ),
        en.projectMoveArchived,
      );
      for (final code in [3009, 3010, 3011]) {
        expect(
          await failureOf(
            tester,
            DomainError(412, code: code),
            title: 'Reports',
            action: out,
          ),
          en.projectMoveNotPossible,
        );
      }
      expect(
        await failureOf(
          tester,
          const NotFound(code: 3001),
          title: 'Reports',
          action: out,
        ),
        en.projectMoveGone,
      );
      expect(
        await failureOf(tester, offline, title: 'Reports', action: out),
        en.projectMoveNeedsConnection,
      );
      expect(
        await failureOf(
          tester,
          const NetworkFailure(NetworkProblem.timeout),
          title: 'Reports',
          action: out,
        ),
        en.projectMoveUnconfirmed,
      );
      expect(
        await failureOf(
          tester,
          const DomainError(412, code: 3016),
          title: 'Reports',
          action: out,
        ),
        en.projectMoveArchived,
      );
      expect(
        await failureOf(
          tester,
          const ServerFailure(500),
          title: 'Reports',
          action: out,
        ),
        en.actionFailureServerError,
      );
      expect(
        await failureOf(
          tester,
          const UnexpectedResponse(502),
          title: 'Reports',
          action: out,
        ),
        en.projectMoveFailed,
      );
      expect(treeRows(tester), rowsBefore);
    });

    testWidgets('in German', (tester) async {
      useLocale(tester, const Locale('de'));
      await pumpProjects(tester, tab: de.tabProjects);

      expect(
        await failureOf(
          tester,
          const Forbidden(code: 1),
          title: 'Admin',
          action: de.projectMoveOut('Work'),
        ),
        de.projectMoveAdminOnly,
      );
      expect(
        await failureOf(
          tester,
          const DomainError(412, code: 3016),
          title: 'Admin',
          action: de.projectMoveOut('Work'),
        ),
        de.projectMoveArchived,
      );
      expect(
        await failureOf(
          tester,
          const ServerFailure(500),
          title: 'Admin',
          action: de.projectMoveOut('Work'),
        ),
        de.actionFailureServerError,
      );
    });
  });
}
