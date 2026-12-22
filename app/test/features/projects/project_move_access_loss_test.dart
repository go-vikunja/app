import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vikunja_domain/vikunja_domain.dart';
import 'package:vikunja_mobile/app/l10n/l10n.dart';
import 'package:vikunja_mobile/app/theme/app_theme.dart';
import 'package:vikunja_mobile/features/common/presentation/dialog_checkbox_row.dart';
import 'package:vikunja_mobile/features/projects/presentation/project_move_access_loss.dart';

import '../../helpers/pump_app.dart';

void main() {
  Future<void> pumpButton(
    WidgetTester tester,
    Future<void> Function(BuildContext context) onPressed, {
    Locale locale = const Locale('en'),
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        locale: locale,
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: appSupportedLocales,
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => onPressed(context),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  Future<List<AccessLossCleanup?>> ask(
    WidgetTester tester, {
    int? webhooks,
    int? linkShares,
  }) async {
    final answers = <AccessLossCleanup?>[];
    await pumpButton(
      tester,
      (context) async => answers.add(
        await confirmMoveAccessLoss(
          context,
          project: 'Garden',
          webhooks: webhooks,
          linkShares: linkShares,
        ),
      ),
    );
    return answers;
  }

  Finder inDialog(String text) =>
      find.descendant(of: find.byType(Dialog), matching: find.text(text));

  String? detailOf(WidgetTester tester, String label) => tester
      .widget<DialogCheckboxRow>(
        find.ancestor(
          of: find.text(label),
          matching: find.byType(DialogCheckboxRow),
        ),
      )
      .detail;

  bool checkedOf(WidgetTester tester, String label) => tester
      .widget<DialogCheckboxRow>(
        find.ancestor(
          of: find.text(label),
          matching: find.byType(DialogCheckboxRow),
        ),
      )
      .value;

  group('the question before a move that costs people access', () {
    testWidgets('says what the server deletes for them and offers their '
        'webhooks checked and their links unchecked, with how many', (
      tester,
    ) async {
      final answers = await ask(tester, webhooks: 2, linkShares: 1);

      expect(find.text(en.projectMoveAccessLossTitle('Garden')), findsOne);
      expect(
        find.text(
          [
            en.projectMoveAccessLossBody,
            '',
            en.shareCleanupOthersIntro,
            '• ${en.shareCleanupOthersAssignments}',
            '• ${en.shareCleanupOthersSubscriptions}',
          ].join('\n'),
        ),
        findsOne,
      );
      expect(checkedOf(tester, en.projectMoveAccessLossDeleteWebhooks), isTrue);
      expect(checkedOf(tester, en.projectMoveAccessLossRevokeLinks), isFalse);
      expect(
        detailOf(tester, en.projectMoveAccessLossDeleteWebhooks),
        '${en.projectMoveAccessLossWebhookCount(2)}\n'
        '${en.projectMoveAccessLossKeptWebhooks}',
      );
      expect(
        detailOf(tester, en.projectMoveAccessLossRevokeLinks),
        '${en.projectMoveAccessLossLinkCount(1)}\n'
        '${en.projectMoveAccessLossKeptLinks}',
      );

      await tester.tap(inDialog(en.projectMoveAccessLossConfirm));
      await tester.pumpAndSettle();

      expect(answers, [const AccessLossCleanup()]);
    });

    testWidgets('the whole row toggles a choice', (tester) async {
      final answers = await ask(tester, webhooks: 1, linkShares: 1);

      await tester.tap(inDialog(en.projectMoveAccessLossDeleteWebhooks));
      await tester.pump();
      await tester.tap(
        inDialog(
          '${en.projectMoveAccessLossLinkCount(1)}\n'
          '${en.projectMoveAccessLossKeptLinks}',
        ),
      );
      await tester.pump();
      expect(
        checkedOf(tester, en.projectMoveAccessLossDeleteWebhooks),
        isFalse,
      );
      expect(checkedOf(tester, en.projectMoveAccessLossRevokeLinks), isTrue);
      await tester.tap(inDialog(en.projectMoveAccessLossConfirm));
      await tester.pumpAndSettle();

      expect(answers, [
        const AccessLossCleanup(deleteWebhooks: false, revokeLinkShares: true),
      ]);
    });

    testWidgets('Cancel is the answer null', (tester) async {
      final answers = await ask(tester, webhooks: 1, linkShares: 1);

      await tester.tap(inDialog(en.cancel));
      await tester.pumpAndSettle();

      expect(answers, [null]);
      expect(find.byType(Dialog), findsNothing);
    });

    testWidgets('an option the server named none of is left out; one it named '
        'no count the app could read shows without one', (tester) async {
      await ask(tester, webhooks: 0);

      expect(inDialog(en.projectMoveAccessLossDeleteWebhooks), findsNothing);
      expect(
        detailOf(tester, en.projectMoveAccessLossRevokeLinks),
        en.projectMoveAccessLossKeptLinks,
      );
    });
  });

  group('sending a move that may be asked about', () {
    /// What was sent, and what the call returned or threw.
    Future<(List<AccessLossCleanup?>, List<Object>)> sendWith(
      WidgetTester tester,
      Exception? Function(AccessLossCleanup? accessLoss) answer,
    ) async {
      final sent = <AccessLossCleanup?>[];
      final results = <Object>[];
      await pumpButton(tester, (context) async {
        try {
          results.add(
            await sendAskingAboutAccessLoss(
              context,
              project: 'Garden',
              send: (accessLoss) async {
                sent.add(accessLoss);
                if (answer(accessLoss) case final failure?) throw failure;
              },
            ),
          );
        } on Exception catch (error) {
          results.add(error);
        }
      });
      return (sent, results);
    }

    testWidgets('one the server takes is sent once, without a question', (
      tester,
    ) async {
      final (sent, results) = await sendWith(tester, (_) => null);

      expect(sent, [null]);
      expect(results, [true]);
      expect(find.byType(Dialog), findsNothing);
    });

    testWidgets('one the server asks about is sent again with the answer', (
      tester,
    ) async {
      final (sent, results) = await sendWith(
        tester,
        (accessLoss) => accessLoss == null
            ? const AccessLossNeedsConfirmation(webhooks: 1)
            : null,
      );
      expect(results, isEmpty);
      expect(find.text(en.projectMoveAccessLossTitle('Garden')), findsOne);

      await tester.tap(inDialog(en.projectMoveAccessLossConfirm));
      await tester.pumpAndSettle();

      expect(sent, [null, const AccessLossCleanup()]);
      expect(results, [true]);
    });

    testWidgets('cancelled, it is not sent again', (tester) async {
      final (sent, results) = await sendWith(
        tester,
        (_) => const AccessLossNeedsConfirmation(linkShares: 1),
      );

      await tester.tap(inDialog(en.cancel));
      await tester.pumpAndSettle();

      expect(sent, [null]);
      expect(results, [false]);
    });

    testWidgets('another failure passes through', (tester) async {
      final (sent, results) = await sendWith(tester, (_) => const Forbidden());

      expect(find.byType(Dialog), findsNothing);
      expect(sent, [null]);
      expect(results, [const Forbidden()]);
    });
  });
}
