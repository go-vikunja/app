import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vikunja_mobile/app/theme/app_theme.dart';
import 'package:vikunja_mobile/features/labels/presentation/label_color_dot.dart';

void main() {
  Future<ColorScheme> pump(WidgetTester tester, Widget body) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(body: Center(child: body)),
      ),
    );
    return Theme.of(tester.element(find.byType(Scaffold))).colorScheme;
  }

  BoxDecoration decorationOf(WidgetTester tester) =>
      tester
              .widget<Container>(
                find.descendant(
                  of: find.byType(LabelColorDot),
                  matching: find.byType(Container),
                ),
              )
              .decoration!
          as BoxDecoration;

  group('dot', () {
    testWidgets('a colour, even a pale one, keeps a ring on light surfaces', (
      tester,
    ) async {
      final colors = await pump(
        tester,
        const LabelColorDot(hexColor: 'f0e442'),
      );

      final decoration = decorationOf(tester);
      expect(decoration.color, const Color(0xFFF0E442));
      expect(decoration.shape, BoxShape.circle);
      expect(decoration.border, Border.all(color: colors.outlineVariant));
      expect(tester.getSize(find.byType(LabelColorDot)), const Size.square(16));
    });

    testWidgets('without a colour, an outlined ring', (tester) async {
      final colors = await pump(tester, const LabelColorDot(hexColor: ''));

      final decoration = decorationOf(tester);
      expect(decoration.color, isNull);
      expect(decoration.border, Border.all(color: colors.outline));
    });

    testWidgets('takes its size', (tester) async {
      await pump(tester, const LabelColorDot(hexColor: '1973ff', size: 12));

      expect(tester.getSize(find.byType(LabelColorDot)), const Size.square(12));
    });
  });

  group('chip avatar', () {
    testWidgets('a colour as a 12 dp dot', (tester) async {
      await pump(tester, const LabelChipAvatar(hexColor: '1973ff'));

      final dot = tester.widget<LabelColorDot>(find.byType(LabelColorDot));
      expect(dot.hexColor, '1973ff');
      expect(dot.size, 12);
      expect(find.byIcon(Icons.label_outline), findsNothing);
    });

    testWidgets('without a colour, the label icon', (tester) async {
      await pump(tester, const LabelChipAvatar(hexColor: ''));

      expect(find.byIcon(Icons.label_outline), findsOne);
      expect(find.byType(LabelColorDot), findsNothing);
    });
  });
}
