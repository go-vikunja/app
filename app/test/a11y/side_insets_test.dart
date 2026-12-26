import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vikunja_mobile/app/l10n/l10n.dart';
import 'package:vikunja_mobile/app/router/app_router.dart';
import 'package:vikunja_mobile/features/projects/presentation/board/project_board.dart';
import 'package:vikunja_mobile/features/tasks/presentation/task_row.dart';
import 'package:vikunja_mobile/features/tasks/presentation/task_selection.dart';

import '../helpers/large_screens.dart';
import '../helpers/pump_app.dart';
import 'sheets_without_scenario.dart';
import 'sweep_data.dart';
import 'sweep_harness.dart';
import 'sweep_suites.dart';
import 'system_insets.dart';

/// An iPhone's notch in landscape, or about Android's bar with three
/// buttons, on both sides.
const _side = 47.0;

/// Nothing shows under the insets but a board's columns, which scroll
/// through them, and nothing leaves their room twice: a list tile adds what
/// its [MediaQuery] still holds, a list what its page added to its padding.
void _expectClearOfSides(WidgetTester tester) {
  final size = windowSize(tester);
  final left = Rect.fromLTRB(0, 0, _side, size.height);
  final right = Rect.fromLTRB(size.width - _side, 0, size.width, size.height);
  expect([
    for (final area in [left, right])
      ...contentIn(tester, area, except: ProjectBoard),
  ], isEmpty);

  final window = Offset.zero & size;
  expect(
    [
      for (final element in find.byType(ListTile).evaluate())
        if (shownIn(tester, element, window) case final part?)
          if (MediaQuery.paddingOf(element) case final insets
              when (part.left >= _side && insets.left > 0) ||
                  (part.right <= right.left && insets.right > 0))
            '${element.widget.toStringShort()} at $part',
      for (final element in find.byType(SliverPadding).evaluate())
        if (_roomBeside(element, size) case (final left, final right)
            when left >= 2 * _side || right >= 2 * _side)
          'a list with $left and $right beside its content',
    ],
    isEmpty,
    reason: 'the room of the insets left twice',
  );
}

/// The room at the window's sides that the list's padding [element], those
/// around it and what is around the list leave free, or 0 where the list
/// ends elsewhere, as beside the rail or in a sheet.
(double, double) _roomBeside(Element element, Size window) {
  final list = Scrollable.of(element).context;
  final box = list.findRenderObject()! as RenderBox;
  final rect = box.localToGlobal(Offset.zero) & box.size;
  var padding = _paddingOf(element.widget);
  element.visitAncestorElements((ancestor) {
    padding += _paddingOf(ancestor.widget);
    return ancestor != list;
  });
  double room(double beside, double inside) =>
      beside <= _side + layoutTolerance ? beside + inside : 0;
  return (
    room(rect.left, padding.left),
    room(window.width - rect.right, padding.right),
  );
}

EdgeInsets _paddingOf(Widget widget) => widget is SliverPadding
    ? widget.padding.resolve(TextDirection.ltr)
    : EdgeInsets.zero;

/// Turns the phone, and checks what still shows [screen] from top to end.
Future<void> _turnAndCheck(
  WidgetTester tester,
  Finder screen, {
  Future<void> Function()? settle,
}) async {
  usePhoneSurface(tester, logicalSize: iPhoneLandscape);
  useSystemInsets(tester, sides: _side, bottom: 21);
  await (settle ?? tester.pumpAndSettle)();
  expect(screen, findsOneWidget);
  _expectClearOfSides(tester);
  await scrollListsToEnd(
    tester,
    settle: settle ?? tester.pumpAndSettle,
    onStop: () => _expectClearOfSides(tester),
  );
}

void main() {
  const both = TargetPlatformVariant(bothPlatforms);

  // Opened upright: a low window leaves some steps no room.
  group('in landscape keeps clear of the sides:', () {
    for (final scenario in sweepSuites.values.expand((suite) => suite)) {
      if (!scenario.surfaces.contains(SweepSurface.phone)) continue;
      testWidgets(scenario.title, (tester) async {
        final l10n = lookupAppLocalizations(const Locale('en'));
        usePhoneSurface(tester);
        final settle = await openScenario(tester, scenario, l10n);
        await _turnAndCheck(
          tester,
          scenario.expectScreen(l10n),
          settle: settle,
        );
        await scenario.tearDown?.call(tester, l10n);
      }, variant: TargetPlatformVariant(scenario.platforms));
    }

    for (final sheet in sheetsWithoutScenario) {
      testWidgets(sheet.name, (tester) async {
        usePhoneSurface(tester);
        await openSheet(tester, sheet);
        await _turnAndCheck(tester, find.byType(sheet.type));
      }, variant: both);
    }

    testWidgets('the actions for selected tasks', (tester) async {
      usePhoneSurface(tester);
      await pumpSweepApp(tester);
      goTo(tester, AppRoutes.project(workProjectId, viewId: listViewId));
      await tester.pumpAndSettle();
      await tester.longPress(find.byType(TaskRow).first);
      await tester.pumpAndSettle();
      await _turnAndCheck(tester, find.byType(TaskSelectionActionBar));
    }, variant: both);
  });
}
