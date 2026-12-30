import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vikunja_mobile/app/layout/readable_sheet.dart';

import '../../helpers/large_screens.dart';

void main() {
  testWidgets('the iOS sheet hands on the insets of notch, home indicator '
      'and keyboard', (tester) async {
    useWindow(tester, iPhoneLandscape);
    tester.view.viewPadding = tester.view.padding;
    late EdgeInsets padding;
    await tester.pumpWidget(const MaterialApp(home: Scaffold()));
    unawaited(
      showReadableCupertinoSheet<void>(
        context: tester.element(find.byType(Scaffold)),
        showDragHandle: true,
        scrollableBuilder: (context, _) {
          padding = MediaQuery.paddingOf(context);
          return const SizedBox.expand();
        },
      ),
    );
    await tester.pumpAndSettle();
    final handle = padding.top;
    expect(handle, greaterThan(0), reason: 'the room of the drag handle');
    expect(padding, EdgeInsets.fromLTRB(47, handle, 47, 21));

    tester.view.viewInsets = const FakeViewPadding(bottom: 200 * 3);
    await tester.pump();
    expect(padding, EdgeInsets.fromLTRB(47, handle, 47, 0));
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
}
