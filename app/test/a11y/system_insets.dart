import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vikunja_mobile/app/l10n/l10n.dart';
import 'package:vikunja_mobile/features/sync/presentation/offline_banner.dart';

import '../helpers/editor_bridge_fakes.dart';
import '../helpers/large_screens.dart';
import '../helpers/pump_app.dart';
import 'sweep_harness.dart';

/// Lets the system take room at the edges of the window, in logical pixels.
void useSystemInsets(
  WidgetTester tester, {
  double sides = 0,
  double bottom = 0,
}) {
  final ratio = tester.view.devicePixelRatio;
  final insets = FakeViewPadding(
    left: sides * ratio,
    right: sides * ratio,
    bottom: bottom * ratio,
  );
  tester.view
    ..padding = insets
    ..viewPadding = insets;
}

/// Opens [scenario] in English, and gives how to let it settle.
Future<Future<void> Function()> openScenario(
  WidgetTester tester,
  SweepScenario scenario,
  AppLocalizations l10n,
) async {
  Future<void> settle() async {
    if (scenario.settle) {
      await tester.pumpAndSettle();
    } else {
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
    }
  }

  await scenario.setUp(tester, l10n);
  await scenario.navigate?.call(tester, l10n);
  await settle();
  if (!scenario.settle) {
    await pumpUntil(tester, scenario.expectScreen(l10n));
  }
  expect(scenario.expectScreen(l10n), findsOneWidget);
  return settle;
}

/// The part of [element] in [area] that a tap would reach, or null.
Rect? shownIn(WidgetTester tester, Element element, Rect area) {
  final box = element.renderObject! as RenderBox;
  final part = MatrixUtils.transformRect(
    box.getTransformTo(null),
    Offset.zero & box.size,
  ).intersect(area);
  if (part.width <= layoutTolerance || part.height <= layoutTolerance) {
    return null;
  }
  final hit = tester.hitTestOnBinding(part.center);
  return hit.path.any((entry) => entry.target == box) ? part : null;
}

/// Scrolls every vertical list in front to its end, with [onStop] after
/// each page.
Future<void> scrollListsToEnd(
  WidgetTester tester, {
  required Future<void> Function() settle,
  void Function()? onStop,
}) async {
  final window = Offset.zero & windowSize(tester);
  final lists = [
    for (final element in find.byType(Scrollable).evaluate())
      if (shownIn(tester, element, window) != null)
        (element as StatefulElement).state as ScrollableState,
  ];
  for (final list in lists) {
    if (!list.mounted || list.position.axis != Axis.vertical) continue;
    for (var page = 0; page < 80 && list.position.extentAfter > 0; page++) {
      final position = list.position;
      position.jumpTo(
        math.min(
          position.maxScrollExtent,
          position.pixels + position.viewportDimension * 0.8,
        ),
      );
      await settle();
      onStop?.call();
    }
    expect(list.position.extentAfter, 0);
  }
}

/// Every text, field, control and image and the description editor's view
/// that show in [area], but for what is inside an [except].
List<String> contentIn(WidgetTester tester, Rect area, {Type? except}) {
  final content = find.byWidgetPredicate(
    (widget) =>
        widget is RichText ||
        widget is EditableText ||
        widget is InkResponse ||
        widget is RawImage ||
        widget.key == FakeEditorBridge.viewKey,
  );
  return [
    for (final element in content.evaluate())
      if (shownIn(tester, element, area) case final part?)
        if (!_isInside(element, except))
          switch (element.widget) {
            RichText(:final text) => '"${text.toPlainText()}" at $part',
            // Its colour fills the system's room on purpose.
            InkResponse() when _isInside(element, ShellStrip) => null,
            final widget => '${widget.toStringShort()} at $part',
          },
  ].nonNulls.toList();
}

bool _isInside(Element element, Type? type) {
  var inside = false;
  if (type != null) {
    element.visitAncestorElements((ancestor) {
      inside = ancestor.widget.runtimeType == type;
      return !inside;
    });
  }
  return inside;
}
