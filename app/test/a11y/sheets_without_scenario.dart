import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vikunja_domain/vikunja_domain.dart';
import 'package:vikunja_logic/vikunja_logic.dart';
import 'package:vikunja_mobile/core/auth/auth_providers.dart';
import 'package:vikunja_mobile/core/share/share_intent_source.dart';
import 'package:vikunja_mobile/features/quick_add/presentation/quick_add_help_sheet.dart';
import 'package:vikunja_mobile/features/share/presentation/open_shared_link_sheet.dart';
import 'package:vikunja_mobile/features/share/presentation/share_sheet.dart';
import 'package:vikunja_mobile/features/tasks/presentation/open/account_picker.dart';

import 'sweep_data.dart';

/// The sheets the sweep has no scenario for.
final sheetsWithoutScenario =
    <({String name, Future<void> Function(BuildContext) show, Type type})>[
      (
        name: 'the share sheet',
        show: (context) => showShareSheet(
          context,
          share: const IncomingShare(subject: 'A page', text: 'A long read'),
        ),
        type: ShareSheet,
      ),
      (
        name: 'the Quick Add help',
        show: (context) => showQuickAddHelp(
          context,
          mode: QuickAddMagicMode.vikunja,
          prefixes: quickAddPrefixes(QuickAddMagicMode.vikunja)!,
          now: sweepNow,
        ),
        type: QuickAddHelpSheet,
      ),
      (
        name: "a link's account picker",
        show: (context) => pickAccount(
          context,
          ProviderScope.containerOf(context)
              .read(accountsProvider)
              .value!
              .accounts,
        ),
        type: AccountPickerSheet,
      ),
      (
        name: 'the question about a shared link',
        show: (context) => askToOpenSharedLink(
          context,
          link: ParsedLinkShareUrl(
            base: Uri.parse('https://vikunja.example'),
            hash: 'abc',
          ),
          offerNewTask: true,
        ),
        type: OpenSharedLinkSheet,
      ),
    ];

Future<void> openSheet(
  WidgetTester tester,
  ({String name, Future<void> Function(BuildContext) show, Type type}) sheet,
) async {
  await pumpSweepApp(tester);
  unawaited(sheet.show(tester.element(find.byType(Scaffold).first)));
  await tester.pumpAndSettle();
  expect(find.byType(sheet.type), findsOneWidget);
}
