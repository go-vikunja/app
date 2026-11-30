import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vikunja_mobile/features/common/presentation/loading_placeholder.dart';

void main() {
  testWidgets(
    'screen readers hear what is loading, once, also on iOS, '
    'whose adaptive spinner has no semantics',
    (tester) async {
      final semantics = tester.ensureSemantics();
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(body: LoadingPlaceholder(label: 'Loading tasks…')),
        ),
      );

      expect(find.bySemanticsLabel('Loading tasks…'), findsOneWidget);
      semantics.dispose();
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );
}
