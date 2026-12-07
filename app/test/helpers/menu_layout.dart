import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// The open menu's items with [labels] start their labels at one line and
/// are each at least as tall as a touch target.
void expectAlignedMenuItems(WidgetTester tester, List<String> labels) {
  expect({
    for (final label in labels) tester.getTopLeft(find.text(label)).dx,
  }, hasLength(1));
  for (final label in labels) {
    expect(
      tester
          .getSize(
            find.ancestor(
              of: find.text(label),
              matching: find.byWidgetPredicate((w) => w is PopupMenuItem),
            ),
          )
          .height,
      greaterThanOrEqualTo(kMinInteractiveDimension),
      reason: label,
    );
  }
}
