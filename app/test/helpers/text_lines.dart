import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

/// Where each line of [finder]'s text starts on the screen: the left edge
/// of its first word left to right, the right edge right to left. Measured
/// on the words, as a line's box can be wider than its text, and through
/// any scaling between the text and the screen.
List<double> lineStarts(WidgetTester tester, Finder finder) {
  final paragraph = tester.renderObject<RenderParagraph>(finder);
  final text = paragraph.text.toPlainText();
  final rtl = paragraph.textDirection == TextDirection.rtl;
  final starts = <double, double>{};
  for (final word in RegExp(r'\S+').allMatches(text)) {
    for (final box in paragraph.getBoxesForSelection(
      TextSelection(baseOffset: word.start, extentOffset: word.end),
      boxHeightStyle: ui.BoxHeightStyle.max,
    )) {
      final edge = paragraph
          .localToGlobal(Offset(rtl ? box.right : box.left, box.top))
          .dx;
      starts.update(
        box.top,
        (start) => rtl ? math.max(start, edge) : math.min(start, edge),
        ifAbsent: () => edge,
      );
    }
  }
  return starts.values.toList();
}
