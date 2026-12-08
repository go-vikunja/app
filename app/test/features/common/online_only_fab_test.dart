import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vikunja_mobile/app/layout/main_action.dart';
import 'package:vikunja_mobile/features/common/presentation/online_only_fab.dart';

void main() {
  late int presses;

  setUp(() => presses = 0);

  Future<void> pumpButton(
    WidgetTester tester, {
    double scale = 1,
    bool offline = false,
    bool busy = false,
  }) => tester.pumpWidget(
    MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: Scaffold(
        floatingActionButton: OnlineOnlyFab(
          icon: Icons.add,
          label: 'New team',
          offline: offline,
          offlineReason: 'Needs a connection',
          busy: busy,
          busyLabel: 'Working',
          onPressed: () => presses++,
        ),
      ),
    ),
  );

  FloatingActionButton button(WidgetTester tester) =>
      tester.widget(find.byType(FloatingActionButton));

  testWidgets('is extended with its label', (tester) async {
    await pumpButton(tester, scale: 1.3);

    expect(find.text('New team'), findsOneWidget);
    expect(button(tester).tooltip, isNull);
    await tester.tap(find.byType(FloatingActionButton));
    expect(presses, 1);
  });

  testWidgets('from 1.5 times the text only its icon, its label the '
      'tooltip, as the main action buttons', (tester) async {
    await pumpButton(tester, scale: 2);

    expect(find.text('New team'), findsNothing);
    expect(
      tester.getSize(find.byType(FloatingActionButton)),
      const Size.square(56),
    );
    await tester.tap(find.byTooltip('New team'));
    expect(presses, 1);
  });

  testWidgets('offline, dimmed with the reason, also as its icon alone, '
      'which keeps the name', (tester) async {
    final semantics = tester.ensureSemantics();
    await pumpButton(tester, offline: true);

    final dimmed = offlineFabColors(
      Theme.of(tester.element(find.byType(FloatingActionButton))).colorScheme,
    );
    expect(button(tester).onPressed, isNull);
    expect(button(tester).tooltip, 'Needs a connection');
    expect(button(tester).backgroundColor, dimmed.background);
    expect(button(tester).foregroundColor, dimmed.foreground);
    expect(find.text('New team'), findsOneWidget);

    await pumpButton(tester, scale: 2, offline: true);
    expect(find.text('New team'), findsNothing);
    expect(button(tester).onPressed, isNull);
    expect(
      tester.getSemantics(find.bySemanticsLabel('New team')),
      matchesSemantics(
        label: 'New team',
        isButton: true,
        hasEnabledState: true,
      ),
    );
    semantics.dispose();
  });

  testWidgets("offline, its dimmed label passes Flutter's text contrast "
      'check as an inactive control', (tester) async {
    final semantics = tester.ensureSemantics();
    await pumpButton(tester, offline: true);

    await expectLater(tester, meetsGuideline(textContrastGuideline));
    semantics.dispose();
  });

  testWidgets('busy, a named spinner in place of the icon, and no second '
      'press', (tester) async {
    await pumpButton(tester, busy: true);

    expect(find.byIcon(Icons.add), findsNothing);
    expect(
      tester
          .widget<CircularProgressIndicator>(
            find.byType(CircularProgressIndicator),
          )
          .semanticsLabel,
      'Working',
    );
    expect(button(tester).onPressed, isNull);
    expect(find.text('New team'), findsOneWidget);
  });
}
