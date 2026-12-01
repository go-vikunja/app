import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vikunja_mobile/app/widgets/adaptive_dialog_action.dart';

void main() {
  Future<void> pumpActions(WidgetTester tester) => tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Column(
          children: [
            AdaptiveDialogAction(onPressed: () {}, child: const Text('Plain')),
            AdaptiveDialogAction(
              onPressed: () {},
              isDefault: true,
              child: const Text('Default'),
            ),
            AdaptiveDialogAction(
              onPressed: () {},
              isDestructive: true,
              child: const Text('Destructive'),
            ),
          ],
        ),
      ),
    ),
  );

  testWidgets('iOS bolds only the action marked as the default, and a '
      'destructive one is not the default by itself', (tester) async {
    await pumpActions(tester);

    CupertinoDialogAction action(String label) =>
        tester.widget<CupertinoDialogAction>(
          find.widgetWithText(CupertinoDialogAction, label),
        );
    expect(
      [
        for (final label in ['Plain', 'Default', 'Destructive'])
          (action(label).isDefaultAction, action(label).isDestructiveAction),
      ],
      [(false, false), (true, false), (false, true)],
    );
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets('Android has text buttons, in the error color only when '
      'destructive', (tester) async {
    await pumpActions(tester);

    expect(find.byType(CupertinoDialogAction), findsNothing);
    TextButton button(String label) =>
        tester.widget<TextButton>(find.widgetWithText(TextButton, label));
    expect(button('Plain').style, isNull);
    expect(button('Default').style, isNull);
    expect(
      button('Destructive').style?.foregroundColor?.resolve({}),
      Theme.of(tester.element(find.text('Destructive'))).colorScheme.error,
    );
  });
}
