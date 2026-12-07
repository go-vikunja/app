import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'sweep_guidelines.dart';

Future<void> _pump(WidgetTester tester, Widget body) => tester.pumpWidget(
  MaterialApp(
    home: Scaffold(
      body: Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [body]),
      ),
    ),
  ),
);

Future<Evaluation> _evaluate(
  WidgetTester tester,
  AccessibilityGuideline guideline,
) async => await guideline.evaluate(tester);

void main() {
  testWidgets('a header needs a heading level', (tester) async {
    await _pump(tester, Semantics(header: true, child: const Text('Today')));
    expect((await _evaluate(tester, headingLevelGuideline)).passed, isFalse);

    await _pump(
      tester,
      Semantics(header: true, headingLevel: 2, child: const Text('Today')),
    );
    expect((await _evaluate(tester, headingLevelGuideline)).passed, isTrue);
  });

  testWidgets('a heading is no button; custom actions do not count', (
    tester,
  ) async {
    await _pump(
      tester,
      Semantics(
        header: true,
        headingLevel: 2,
        button: true,
        onTap: () {},
        child: const Text('Accounts'),
      ),
    );
    final merged = await _evaluate(tester, headingNotControlGuideline);
    expect(merged.passed, isFalse);
    expect(merged.reason, contains('"Accounts"'));

    await _pump(
      tester,
      Column(
        children: [
          Semantics(header: true, headingLevel: 2, child: const Text('To do')),
          TextButton(onPressed: () {}, child: const Text('Add account')),
        ],
      ),
    );
    expect(
      (await _evaluate(tester, headingNotControlGuideline)).passed,
      isTrue,
    );

    await _pump(
      tester,
      Semantics(
        header: true,
        headingLevel: 2,
        customSemanticsActions: {
          const CustomSemanticsAction(label: 'Move column right'): () {},
        },
        child: const Text('To do'),
      ),
    );
    expect(
      (await _evaluate(tester, headingNotControlGuideline)).passed,
      isTrue,
    );
  });

  testWidgets('an image needs a label', (tester) async {
    await _pump(
      tester,
      Semantics(image: true, child: const SizedBox.square(dimension: 40)),
    );
    expect((await _evaluate(tester, imageLabelGuideline)).passed, isFalse);

    await _pump(
      tester,
      Semantics(
        image: true,
        label: 'Avatar of Kim',
        child: const SizedBox.square(dimension: 40),
      ),
    );
    expect((await _evaluate(tester, imageLabelGuideline)).passed, isTrue);
  });

  testWidgets('custom actions of one node read differently', (tester) async {
    await _pump(
      tester,
      Semantics(
        customSemanticsActions: {
          const CustomSemanticsAction(label: 'Move up'): () {},
          const CustomSemanticsAction(label: 'move  up'): () {},
        },
        child: const Text('Row'),
      ),
    );
    expect((await _evaluate(tester, actionLabelGuideline)).passed, isFalse);

    await _pump(
      tester,
      Semantics(
        customSemanticsActions: {
          const CustomSemanticsAction(label: 'Move up'): () {},
          const CustomSemanticsAction(label: 'Move down'): () {},
        },
        child: const Text('Row'),
      ),
    );
    expect((await _evaluate(tester, actionLabelGuideline)).passed, isTrue);
  });

  testWidgets('text that a floating button covers in part is checked once '
      'its list cannot scroll it clear', (tester) async {
    final dark = ThemeData(brightness: Brightness.dark);
    final button = FloatingActionButton.extended(
      onPressed: () {},
      label: const Text('New'),
    );
    Widget atButton(String text, {required double top}) => Padding(
      padding: EdgeInsets.only(top: top, right: 16),
      child: Align(
        alignment: Alignment.centerRight,
        child: Text(text, style: TextStyle(color: dark.colorScheme.primary)),
      ),
    );

    Future<Evaluation> evaluateList({required bool scrollsOn}) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: dark,
          home: Scaffold(
            floatingActionButton: button,
            body: ListView(
              children: [
                atButton('Docs', top: 575),
                if (scrollsOn) const SizedBox(height: 600),
              ],
            ),
          ),
        ),
      );
      final text = tester.getRect(find.text('Docs'));
      final fab = tester.getRect(find.byType(FloatingActionButton));
      expect(text.overlaps(fab), isTrue);
      expect(fab.contains(text.center), isFalse);
      return await _evaluate(tester, sweepTextContrastGuideline);
    }

    expect((await evaluateList(scrollsOn: false)).passed, isFalse);
    expect((await evaluateList(scrollsOn: true)).passed, isTrue);

    // Text drawn above the button is checked wherever it is.
    await tester.pumpWidget(
      MaterialApp(
        theme: dark,
        home: Stack(
          children: [
            Scaffold(floatingActionButton: button),
            Positioned.fill(
              child: ListView(
                children: const [
                  Padding(
                    padding: EdgeInsets.only(top: 540, right: 16),
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: Text(
                        'Above',
                        style: TextStyle(color: Color(0xFF555555)),
                      ),
                    ),
                  ),
                  SizedBox(height: 600),
                ],
              ),
            ),
          ],
        ),
      ),
    );
    expect(
      tester
          .getRect(find.text('Above'))
          .overlaps(tester.getRect(find.byType(FloatingActionButton))),
      isTrue,
    );
    expect(
      (await _evaluate(tester, sweepTextContrastGuideline)).passed,
      isFalse,
    );
  });

  testWidgets('two controls of one name need different labelled ancestors '
      'or headings', (tester) async {
    Widget delete() => IconButton(
      onPressed: () {},
      tooltip: 'Delete',
      icon: const Icon(Icons.delete),
    );
    await _pump(tester, Row(children: [delete(), delete()]));
    final repeated = await _evaluate(tester, distinctTapLabelGuideline);
    expect(repeated.passed, isFalse);
    expect(repeated.reason, contains('2 controls read as "Delete"'));

    await _pump(
      tester,
      Row(
        children: [
          for (final row in ['Call the plumber', 'Buy seeds'])
            Semantics(container: true, label: row, child: delete()),
        ],
      ),
    );
    expect((await _evaluate(tester, distinctTapLabelGuideline)).passed, isTrue);

    Widget section(String title) => Column(
      children: [
        Semantics(header: true, headingLevel: 2, child: Text(title)),
        delete(),
      ],
    );
    await _pump(
      tester,
      Column(children: [section('Certificate'), section('Headers')]),
    );
    expect((await _evaluate(tester, distinctTapLabelGuideline)).passed, isTrue);

    await _pump(tester, Column(children: [section('Certificate'), delete()]));
    final sameHeading = await _evaluate(tester, distinctTapLabelGuideline);
    expect(sameHeading.passed, isFalse);
    expect(sameHeading.reason, contains('under "Certificate"'));
  });

  testWidgets("a sheet's barrier may share its name with the drag handle, "
      'as both close the sheet', (tester) async {
    await _pump(
      tester,
      Builder(
        builder: (context) => TextButton(
          onPressed: () => showModalBottomSheet<void>(
            context: context,
            barrierLabel: 'Dismiss',
            showDragHandle: true,
            builder: (_) => const SizedBox(height: 120, child: Text('Sheet')),
          ),
          child: const Text('open'),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.bySemanticsLabel('Dismiss'), findsNWidgets(2));
    expect((await _evaluate(tester, distinctTapLabelGuideline)).passed, isTrue);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets('a barrier with a label of its own still needs a distinct '
      'name', (tester) async {
    await _pump(
      tester,
      Builder(
        builder: (context) => TextButton(
          onPressed: () => showModalBottomSheet<void>(
            context: context,
            barrierLabel: 'Close',
            builder: (_) => Semantics(
              label: 'Close',
              onTap: () {},
              child: const SizedBox(width: 48, height: 48),
            ),
          ),
          child: const Text('open'),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.bySemanticsLabel('Close'), findsNWidgets(2));
    expect(
      (await _evaluate(tester, distinctTapLabelGuideline)).passed,
      isFalse,
    );
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets("iOS keeps the segmented control's native height, and nothing "
      'else below 44 pt', (tester) async {
    await _pump(
      tester,
      SizedBox(
        width: 300,
        child: CupertinoSlidingSegmentedControl<int>(
          groupValue: 0,
          onValueChanged: (_) {},
          children: const {0: Text('Light'), 1: Text('Dark')},
        ),
      ),
    );
    expect((await _evaluate(tester, iOSTapTargetGuideline)).passed, isFalse);
    expect(
      (await _evaluate(tester, sweepIOSTapTargetGuideline)).passed,
      isTrue,
    );

    await _pump(
      tester,
      Semantics(
        button: true,
        label: 'Small',
        onTap: () {},
        child: const SizedBox(width: 120, height: 30),
      ),
    );
    expect(
      (await _evaluate(tester, sweepIOSTapTargetGuideline)).passed,
      isFalse,
    );
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  group('a pinned header', () {
    // Centred in a node of its own: Flutter's check skips a target at the
    // screen's edge.
    Widget target(String label, {double size = 48}) => Center(
      child: Semantics(
        container: true,
        button: true,
        label: label,
        onTap: () {},
        child: SizedBox(width: 120, height: size),
      ),
    );

    // A 60 dp header over 48 dp rows, scrolled by 24 dp: the first row is
    // cut to 24 dp at the header's lower edge, the fourth whole below it.
    Widget pinnedList({double fourthRow = 48}) {
      final controller = ScrollController(initialScrollOffset: 24);
      addTearDown(controller.dispose);
      return CustomScrollView(
        controller: controller,
        slivers: [
          PinnedHeaderSliver(
            child: ColoredBox(
              color: Colors.white,
              child: SizedBox(height: 60, child: target('Close')),
            ),
          ),
          SliverList.list(
            children: [
              for (var row = 0; row < 20; row++)
                target('Row $row', size: row == 3 ? fourthRow : 48),
            ],
          ),
        ],
      );
    }

    Future<void> pumpScaffold(WidgetTester tester, Widget body) async {
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: body)));
      await tester.pump();
    }

    testWidgets('cuts a row as the edge of its list would', (tester) async {
      await pumpScaffold(tester, pinnedList());

      final flutter = await _evaluate(tester, androidTapTargetGuideline);
      expect(flutter.passed, isFalse);
      expect(flutter.reason, contains('"Row 0"'));
      expect(
        (await _evaluate(tester, sweepAndroidTapTargetGuideline)).passed,
        isTrue,
      );
    });

    testWidgets('leaves a small row below its edge to the check', (
      tester,
    ) async {
      await pumpScaffold(tester, pinnedList(fourthRow: 30));

      final evaluation = await _evaluate(
        tester,
        sweepAndroidTapTargetGuideline,
      );
      expect(evaluation.passed, isFalse);
      expect(evaluation.reason, contains('"Row 3"'));
      expect(evaluation.reason, isNot(contains('"Row 0"')));
    });

    testWidgets('cuts nothing in another list beside it', (tester) async {
      await pumpScaffold(
        tester,
        Row(
          children: [
            Expanded(child: pinnedList()),
            Expanded(
              child: ListView(
                children: [
                  const SizedBox(height: 60),
                  target('Beside', size: 30),
                  for (var row = 0; row < 20; row++) target('Other $row'),
                ],
              ),
            ),
          ],
        ),
      );

      final evaluation = await _evaluate(
        tester,
        sweepAndroidTapTargetGuideline,
      );
      expect(evaluation.passed, isFalse);
      expect(evaluation.reason, contains('"Beside"'));
      expect(evaluation.reason, isNot(contains('"Row 0"')));
    });
  });

  testWidgets("Android keeps the date picker's day cells below 48 dp", (
    tester,
  ) async {
    tester.view
      ..devicePixelRatio = 3
      ..physicalSize = const Size(360, 740) * 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () => showDatePicker(
                  context: context,
                  initialDate: DateTime(2026, 10, 10),
                  firstDate: DateTime(2026),
                  lastDate: DateTime(2027),
                ),
                child: const Text('Pick'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Pick'));
    await tester.pumpAndSettle();
    expect(
      (await _evaluate(tester, androidTapTargetGuideline)).passed,
      isFalse,
    );
    expect(
      (await _evaluate(tester, sweepAndroidTapTargetGuideline)).passed,
      isTrue,
    );
  });
}
