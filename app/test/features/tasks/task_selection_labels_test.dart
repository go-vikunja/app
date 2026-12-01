import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vikunja_mobile/app/l10n/l10n.dart';
import 'package:vikunja_mobile/app/theme/app_theme.dart';
import 'package:vikunja_mobile/features/tasks/presentation/task_selection.dart';

import '../../helpers/pump_app.dart';
import '../../helpers/real_fonts.dart';
import '../../helpers/sample_data.dart';

void main() {
  var robotoLoaded = false;
  setUpAll(() async => robotoLoaded = await loadRoboto());

  Future<void> pumpBar(WidgetTester tester, {required bool allDone}) async {
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: AppTheme.light(),
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: appSupportedLocales,
          home: Scaffold(
            bottomNavigationBar: TaskSelectionActionBar(
              selected: [sampleTask(id: 1, title: 'Pay rent', done: allDone)],
              onAction: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// The words of [paragraph] that its lines break inside.
  List<String> brokenWords(RenderParagraph paragraph) {
    final text = paragraph.text.toPlainText();
    return [
      for (final word in RegExp(r'\S+').allMatches(text))
        if ({
              for (final box in paragraph.getBoxesForSelection(
                TextSelection(baseOffset: word.start, extentOffset: word.end),
              ))
                box.top,
            }.length >
            1)
          word[0]!,
    ];
  }

  for (final locale in const [Locale('en'), Locale('de')]) {
    for (final scale in const [1.0, 1.3, 2.0]) {
      for (final bold in const [false, true]) {
        testWidgets('on a 360 dp phone in ${locale.languageCode} at '
            '${(scale * 100).round()} %${bold ? ' with bold text' : ''} no '
            'label breaks inside a word', (tester) async {
          if (!robotoLoaded) {
            markTestSkipped("the Flutter SDK's Roboto is needed to measure");
            return;
          }
          usePhoneSurface(tester);
          useLocale(tester, locale);
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          if (bold) {
            tester.platformDispatcher.accessibilityFeaturesTestValue =
                const FakeAccessibilityFeatures(boldText: true);
            addTearDown(
              tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
            );
          }
          final l10n = locale.languageCode == 'de' ? de : en;

          for (final allDone in [false, true]) {
            await pumpBar(tester, allDone: allDone);
            for (final label in [
              if (allDone)
                l10n.selectionMarkNotDone
              else
                l10n.selectionMarkDone,
              l10n.selectionDueDate,
              l10n.taskDetailPriority,
              l10n.selectionMove,
              l10n.selectionDelete,
            ]) {
              final paragraph = tester.renderObject<RenderParagraph>(
                find.descendant(
                  of: find.byType(TaskSelectionActionBar),
                  matching: find.text(label),
                ),
              );
              expect(brokenWords(paragraph), isEmpty, reason: label);
            }
          }
          expect(tester.takeException(), isNull);
        });
      }
    }
  }

  testWidgets('a label whose words fit keeps the size of the text', (
    tester,
  ) async {
    if (!robotoLoaded) {
      markTestSkipped("the Flutter SDK's Roboto is needed to measure");
      return;
    }
    usePhoneSurface(tester);
    await pumpBar(tester, allDone: false);

    expect(
      find.descendant(
        of: find.byType(TaskSelectionActionBar),
        matching: find.byType(FittedBox),
      ),
      findsNothing,
    );
    expect(
      find.descendant(
        of: find.byType(TaskSelectionActionBar),
        matching: find.text(en.selectionDueDate),
      ),
      findsOne,
    );
  });
}
