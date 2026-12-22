import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vikunja_domain/vikunja_domain.dart';
import 'package:vikunja_mobile/app/router/app_router.dart';
import 'package:vikunja_mobile/app/router/pop_pages_over_shell.dart';
import 'package:vikunja_mobile/core/repositories/account_settings_repository.dart';
import 'package:vikunja_mobile/features/account_settings/presentation/account_settings_page.dart';
import 'package:vikunja_mobile/features/account_settings/presentation/api_tokens_page.dart';
import 'package:vikunja_mobile/features/account_settings/presentation/caldav_page.dart';
import 'package:vikunja_mobile/features/account_settings/presentation/one_time_secret_view.dart';
import 'package:vikunja_mobile/features/common/presentation/empty_state.dart';
import 'package:vikunja_mobile/features/common/presentation/section_card.dart';

import '../../helpers/account_security_fakes.dart';
import '../../helpers/account_settings_fakes.dart';
import '../../helpers/network_failures.dart';
import '../../helpers/pump_app.dart';
import 'security_harness.dart';

void main() {
  late SecurityHarness harness;
  late List<String> clipboardTexts;
  late bool clipboardFails;

  setUp(() {
    harness = SecurityHarness();
    clipboardTexts = [];
    clipboardFails = false;
  });

  Future<void> pumpPage(
    WidgetTester tester, {
    ServerConnection? connection,
    bool isLocalUser = true,
    bool profileRead = true,
  }) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          if (clipboardFails) throw PlatformException(code: 'clipboard');
          clipboardTexts.add((call.arguments as Map)['text'] as String);
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await harness.pump(
      tester,
      location: AppRoutes.accountCaldav,
      connection: connection,
      state: profileRead
          ? fakeAccountSettingsState(
              isLocalUser: isLocalUser,
              authProvider: isLocalUser ? 'local' : 'Keycloak',
            )
          : const AccountSettingsState(),
    );
  }

  Future<void> scrollTo(WidgetTester tester, Finder finder) =>
      scrollToIn(tester, CaldavPage, finder);

  const address = 'https://tasks.example.org/vikunja/dav/principals/alice/';

  testWidgets('shows the address and the username to copy', (tester) async {
    await pumpPage(tester);

    expect(find.text(address), findsOneWidget);
    expect(find.text('alice'), findsOneWidget);
    await tester.tap(find.byTooltip(en.caldavCopyAddress));
    await tester.tap(find.byTooltip(en.caldavCopyUsername));
    await tester.pumpAndSettle();

    expect(clipboardTexts, [address, 'alice']);
    // Neither is a secret, so the screen stays as it is.
    expect(harness.secureWindow.changes, isEmpty);
  });

  testWidgets('a copy shows a check for a moment, as not every system '
      'shows one', (tester) async {
    await pumpPage(tester);

    Icon copyIcon(String tooltip) => tester.widget<Icon>(
      find.descendant(of: find.byTooltip(tooltip), matching: find.byType(Icon)),
    );
    await tester.tap(find.byTooltip(en.caldavCopyAddress));
    await tester.pump();
    expect(copyIcon(en.caldavCopyAddress).icon, Icons.check);
    expect(copyIcon(en.caldavCopyUsername).icon, Icons.copy);

    await tester.pump(const Duration(seconds: 3));
    expect(copyIcon(en.caldavCopyAddress).icon, Icons.copy);
  });

  testWidgets('a copy that fails says so', (tester) async {
    clipboardFails = true;
    await pumpPage(tester);

    await tester.tap(find.byTooltip(en.caldavCopyAddress));
    await tester.pumpAndSettle();

    expect(find.text(en.copyToClipboardFailed), findsOneWidget);
    expect(find.byIcon(Icons.check), findsNothing);
  });

  testWidgets('the end of a long list in its card stays clear of the '
      'navigation bar and the floating button', (tester) async {
    harness.security.caldavTokenList = [
      for (var id = 1; id <= 12; id++)
        CaldavToken(id: id, created: harness.now),
    ];
    usePhoneSurface(tester);
    tester.view.padding = const FakeViewPadding(bottom: 48 * 3);
    tester.view.viewPadding = const FakeViewPadding(bottom: 48 * 3);
    await pumpPage(tester);

    final position = tester
        .state<ScrollableState>(find.byType(Scrollable).first)
        .position;
    position.jumpTo(position.maxScrollExtent);
    await tester.pumpAndSettle();

    final lastRow = find.widgetWithText(ListTile, en.caldavTokenName(12));
    final button = find.widgetWithText(FloatingActionButton, en.caldavNewToken);
    expect(
      find.ancestor(of: lastRow, matching: find.byType(SectionCard)),
      findsOneWidget,
    );
    expect(
      tester.getBottomLeft(button).dy,
      lessThanOrEqualTo(phoneSize.height - 48),
    );
    expect(
      tester.getBottomLeft(lastRow).dy,
      lessThanOrEqualTo(tester.getTopLeft(button).dy),
    );
  });

  testWidgets('without tokens it says so, and only the floating button '
      'offers a new one', (tester) async {
    await pumpPage(tester);
    await scrollTo(tester, find.text(en.caldavTokensEmptyTitle));

    expect(find.text(en.caldavTokensEmptyBody), findsOneWidget);
    expect(find.byType(EmptyState), findsOneWidget);
    expect(find.text(en.caldavNewToken), findsOneWidget);
    expect(
      find.widgetWithText(FloatingActionButton, en.caldavNewToken),
      findsOneWidget,
    );
  });

  testWidgets('offline the new token button is dimmed and says why', (
    tester,
  ) async {
    harness.security.failure = const NetworkFailure(NetworkProblem.unreachable);
    await pumpPage(tester);

    final button = tester.widget<FloatingActionButton>(
      find.byType(FloatingActionButton),
    );
    expect(button.onPressed, isNull);
    expect(button.tooltip, en.accountSecurityNeedsConnection);
  });

  testWidgets('while another token is deleted, a delete button greys out', (
    tester,
  ) async {
    harness.security.caldavTokenList = [
      CaldavToken(id: 7, created: harness.now),
      CaldavToken(id: 8, created: harness.now),
    ];
    await pumpPage(tester);
    await scrollTo(tester, find.byTooltip(en.caldavDeleteToken(8)));
    Color? iconColor() => tester
        .widget<RichText>(
          find.descendant(
            of: find.byTooltip(en.caldavDeleteToken(8)),
            matching: find.byType(RichText),
          ),
        )
        .text
        .style
        ?.color;
    final colors = Theme.of(tester.element(find.byType(CaldavPage)))
        .colorScheme;
    expect(iconColor(), colors.error);
    final held = harness.holdNext('deleteCaldavToken 7');

    await tester.tap(find.byTooltip(en.caldavDeleteToken(7)));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(Dialog),
        matching: find.text(en.caldavDelete),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    expect(iconColor(), isNot(colors.error));
    held.complete();
    await tester.pumpAndSettle();
    expect(iconColor(), colors.error);
  });

  testWidgets('the refresh button reads the tokens again without a pull', (
    tester,
  ) async {
    await pumpPage(tester);
    expect(find.text(en.caldavTokenName(1)), findsNothing);
    harness.security.caldavTokenList = [
      CaldavToken(id: 1, created: harness.now),
    ];

    await tester.tap(find.byTooltip(en.refresh));
    await tester.pumpAndSettle();

    await scrollTo(tester, find.text(en.caldavTokenName(1)));
    expect(find.text(en.caldavTokenName(1)), findsOneWidget);
  });

  group('which password works', () {
    testWidgets('a password account without two-factor: either', (
      tester,
    ) async {
      await pumpPage(tester);

      expect(find.text(en.caldavPasswordOrToken), findsOneWidget);
    });

    testWidgets('with two-factor on: only a token', (tester) async {
      harness.security.totp = TotpStatus.enabled;
      await pumpPage(tester);

      expect(find.text(en.caldavTokenTotp), findsOneWidget);
      expect(find.text(en.caldavPasswordOrToken), findsNothing);
    });

    testWidgets('a sign-in provider account: only a token', (tester) async {
      await pumpPage(tester, isLocalUser: false);

      expect(find.text(en.caldavTokenProvider('Keycloak')), findsOneWidget);
      expect(harness.security.calls, isNot(contains('totpStatus')));
    });

    testWidgets('a server without two-factor: either, without asking', (
      tester,
    ) async {
      await pumpPage(tester, connection: securityServer(totp: false));

      expect(find.text(en.caldavPasswordOrToken), findsOneWidget);
      expect(harness.security.calls, isNot(contains('totpStatus')));
    });

    testWidgets('a two-factor status that cannot be read: the cautious text', (
      tester,
    ) async {
      harness.security.failures['totpStatus'] = const NetworkFailure(
        NetworkProblem.unreachable,
      );
      await pumpPage(tester);

      expect(find.text(en.caldavTokenUnknown), findsOneWidget);
    });

    group('on 2.8.0, where ten wrong passwords lock the account', () {
      final server = securityServer(version: 'v2.8.0');

      testWidgets('a password account without two-factor is advised a token '
          'and told why', (tester) async {
        await pumpPage(tester, connection: server);

        expect(find.text(en.caldavTokenRecommended), findsOneWidget);
        expect(find.text(en.caldavPasswordOrToken), findsNothing);
      });

      testWidgets('so is one whose two-factor status cannot be read', (
        tester,
      ) async {
        harness.security.failures['totpStatus'] = const NetworkFailure(
          NetworkProblem.unreachable,
        );
        await pumpPage(tester, connection: server);

        expect(find.text(en.caldavTokenRecommended), findsOneWidget);
        expect(find.text(en.caldavTokenUnknown), findsNothing);
      });

      testWidgets('so is one whose profile is not read yet', (tester) async {
        await pumpPage(tester, connection: server, profileRead: false);

        expect(find.text(en.caldavTokenRecommended), findsOneWidget);
        expect(find.text(en.caldavTokenUnknown), findsNothing);
      });

      testWidgets('with two-factor on the text stays', (tester) async {
        harness.security.totp = TotpStatus.enabled;
        await pumpPage(tester, connection: server);

        expect(find.text(en.caldavTokenTotp), findsOneWidget);
        expect(find.text(en.caldavTokenRecommended), findsNothing);
      });

      testWidgets('for a sign-in provider account the text stays', (
        tester,
      ) async {
        await pumpPage(tester, connection: server, isLocalUser: false);

        expect(find.text(en.caldavTokenProvider('Keycloak')), findsOneWidget);
        expect(find.text(en.caldavTokenRecommended), findsNothing);
      });

      testWidgets('in German', (tester) async {
        useLocale(tester, const Locale('de'));
        await pumpPage(tester, connection: server);

        expect(find.text(de.caldavTokenRecommended), findsOneWidget);
      });
    });

    group('with password sign-in turned off', () {
      for (final version in ['v2.9.1', 'unstable', 'custom-2024']) {
        testWidgets('on $version: only a token', (tester) async {
          await pumpPage(
            tester,
            connection: securityServer(version: version, localAuth: false),
          );

          expect(find.text(en.caldavTokenPasswordOff), findsOneWidget);
          expect(find.text(en.caldavTokenRecommended), findsNothing);
        });
      }

      testWidgets('on 2.9.1 before the profile is read: only a token', (
        tester,
      ) async {
        await pumpPage(
          tester,
          connection: securityServer(version: 'v2.9.1', localAuth: false),
          profileRead: false,
        );

        expect(find.text(en.caldavTokenPasswordOff), findsOneWidget);
      });

      testWidgets('on 2.9.1 for a sign-in provider account the text stays', (
        tester,
      ) async {
        await pumpPage(
          tester,
          connection: securityServer(version: 'v2.9.1', localAuth: false),
          isLocalUser: false,
        );

        expect(find.text(en.caldavTokenProvider('Keycloak')), findsOneWidget);
      });

      testWidgets('on 2.8.0, which still takes the password, the text stays', (
        tester,
      ) async {
        await pumpPage(
          tester,
          connection: securityServer(version: 'v2.8.0', localAuth: false),
        );

        expect(find.text(en.caldavTokenRecommended), findsOneWidget);
        expect(find.text(en.caldavTokenPasswordOff), findsNothing);
      });
    });

    testWidgets('on 2.9.1 with password sign-in the text is that of 2.8.0', (
      tester,
    ) async {
      await pumpPage(tester, connection: securityServer(version: 'v2.9.1'));

      expect(find.text(en.caldavTokenRecommended), findsOneWidget);
    });
  });

  testWidgets('an API token works too, and its page is one tap away', (
    tester,
  ) async {
    await pumpPage(tester);

    expect(find.text(en.caldavApiTokenHint), findsOneWidget);
    await tester.tap(
      find.widgetWithText(TextButton, en.accountSettingsApiTokens),
    );
    await tester.pumpAndSettle();

    expect(find.byType(ApiTokensPage), findsOneWidget);
  });

  testWidgets("links to Vikunja's CalDAV documentation", (tester) async {
    await pumpPage(tester);

    await scrollTo(tester, find.text(en.caldavDocs));
    await tester.tap(find.text(en.caldavDocs));
    await tester.pumpAndSettle();

    expect(harness.links.opened, [
      Uri.parse('https://vikunja.io/docs/caldav/'),
    ]);
  });

  testWidgets('a new token is shown once with the username, then listed', (
    tester,
  ) async {
    await pumpPage(tester);
    await scrollTo(tester, find.text(en.caldavTokensEmptyBody));
    expect(find.text(en.caldavTokensEmptyBody), findsOneWidget);

    await scrollTo(tester, find.text(en.caldavNewToken));
    await tester.tap(find.text(en.caldavNewToken));
    await tester.pumpAndSettle();

    final secret = fakeCaldavTokenSecret(1);
    expect(find.byType(OneTimeSecretPage), findsOneWidget);
    expect(find.text(secret), findsOneWidget);
    expect(find.text(en.oneTimeSecretCaldavUsage('alice')), findsOneWidget);
    expect(clipboardTexts, isEmpty);
    expect(harness.secureWindow.secure, isTrue);
    await tester.tap(find.text(en.oneTimeSecretCopy));
    await tester.pumpAndSettle();
    expect(harness.clipboard.copied, [secret]);
    expect(clipboardTexts, isEmpty);

    await tester.tap(find.text(en.oneTimeSecretDone));
    await tester.pumpAndSettle();
    expect(find.byType(CaldavPage), findsOneWidget);
    expect(harness.secureWindow.secure, isFalse);
    expect(find.text(secret), findsNothing);
    await scrollTo(tester, find.text(en.caldavTokenName(1)));
    expect(find.text(en.caldavTokenName(1)), findsOneWidget);
  });

  group('while a new token is on its way', () {
    // The button's spinner turns until the held create answers, so only
    // pump, never pumpAndSettle, before that.
    Future<Completer<void>> askForToken(WidgetTester tester) async {
      await pumpPage(tester);
      final held = harness.holdNext('createCaldavToken');
      await scrollTo(tester, find.text(en.caldavNewToken));
      await tester.tap(find.text(en.caldavNewToken));
      await tester.pump();
      return held;
    }

    testWidgets('Back waits for the answer, and the token then shows once', (
      tester,
    ) async {
      final held = await askForToken(tester);

      await tester.binding.handlePopRoute();
      await tester.pump(const Duration(seconds: 1));
      await tester.pageBack();
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(CaldavPage), findsOneWidget);

      held.complete();
      await tester.pumpAndSettle();
      expect(find.byType(OneTimeSecretPage), findsOneWidget);
      expect(find.text(fakeCaldavTokenSecret(1)), findsOneWidget);

      await tester.tap(find.text(en.oneTimeSecretCopy));
      await tester.pumpAndSettle();
      await tester.tap(find.text(en.oneTimeSecretDone));
      await tester.pumpAndSettle();
      await scrollTo(tester, find.text(en.caldavTokenName(1)));
      expect(find.text(en.caldavTokenName(1)), findsOneWidget);
    });

    testWidgets(
      'so does the edge swipe on iOS',
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
      (tester) async {
        final held = await askForToken(tester);

        await tester.timedDragFrom(
          const Offset(5, 300),
          const Offset(500, 0),
          const Duration(milliseconds: 300),
        );
        await tester.pump(const Duration(seconds: 1));
        expect(find.byType(CaldavPage), findsOneWidget);

        held.complete();
        await tester.pumpAndSettle();
        expect(find.text(fakeCaldavTokenSecret(1)), findsOneWidget);
      },
    );

    testWidgets('a notification, widget or link tap from outside cannot close '
        'the page', (tester) async {
      final held = await askForToken(tester);

      final leaving = popPagesOverShell(
        containerOf(tester).read(appRouterProvider),
      );
      await tester.pump();
      expect(await leaving, LeaveOutcome.stayed);
      expect(find.byType(CaldavPage), findsOneWidget);

      held.complete();
      await tester.pumpAndSettle();
      expect(find.text(fakeCaldavTokenSecret(1)), findsOneWidget);
    });

    testWidgets('once the token shows, a tap from outside leaves as before', (
      tester,
    ) async {
      final held = await askForToken(tester);
      held.complete();
      await tester.pumpAndSettle();
      await tester.tap(find.text(en.oneTimeSecretCopy));
      await tester.pumpAndSettle();

      final leaving = popPagesOverShell(
        containerOf(tester).read(appRouterProvider),
      );
      await tester.pumpAndSettle();
      expect(await leaving, LeaveOutcome.left);
      expect(find.byType(OneTimeSecretPage), findsNothing);
      expect(find.byType(CaldavPage), findsNothing);
    });
  });

  group('the new value selected', () {
    Future<String> selectSecret(WidgetTester tester) async {
      await pumpPage(tester);
      await scrollTo(tester, find.text(en.caldavNewToken));
      await tester.tap(find.text(en.caldavNewToken));
      await tester.pumpAndSettle();
      final secret = fakeCaldavTokenSecret(1);
      await tester.longPress(find.text(secret));
      await tester.pumpAndSettle();
      return secret;
    }

    Finder menuItem(String label) => find.descendant(
      of: find.byType(AdaptiveTextSelectionToolbar),
      matching: find.text(label),
    );

    testWidgets("the menu's Copy uses the sensitive clipboard and there is "
        'no Share', (tester) async {
      final secret = await selectSecret(tester);
      expect(menuItem('Copy'), findsOneWidget);
      expect(menuItem('Share'), findsNothing);

      await tester.tap(menuItem('Copy'));
      await tester.pumpAndSettle();

      expect(harness.clipboard.copied, [secret]);
      expect(clipboardTexts, isEmpty);
      expect(find.text(en.copiedToClipboard), findsOneWidget);
      expect(find.byType(AdaptiveTextSelectionToolbar), findsNothing);
    });

    testWidgets('the keyboard shortcut uses the sensitive clipboard', (
      tester,
    ) async {
      final secret = await selectSecret(tester);

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();

      expect(harness.clipboard.copied, [secret]);
      expect(clipboardTexts, isEmpty);
    });
  });

  testWidgets('opened from the Account settings page it takes the two-factor '
      'status from there', (tester) async {
    harness.security.totp = TotpStatus.enabled;
    await harness.pump(tester);

    await scrollToIn(
      tester,
      AccountSettingsPage,
      find.text(en.accountSettingsCaldav),
    );
    await tester.tap(find.text(en.accountSettingsCaldav));
    await tester.pumpAndSettle();

    expect(find.byType(CaldavPage), findsOneWidget);
    expect(find.text(en.caldavTokenTotp), findsOneWidget);
    expect(
      harness.security.calls.where((call) => call == 'totpStatus'),
      hasLength(1),
    );
  });

  testWidgets('over http to a server before 2.7 the two-factor status is not '
      'read', (tester) async {
    await pumpPage(
      tester,
      connection: securityServer(insecure: true, version: 'v2.6.0'),
    );

    expect(find.text(en.caldavTokenUnknown), findsOneWidget);
    expect(harness.security.calls, isNot(contains('totpStatus')));
  });

  testWidgets('a token is deleted after asking', (tester) async {
    harness.security.caldavTokenList = [
      CaldavToken(
        id: 7,
        created: harness.now.subtract(const Duration(days: 2)),
      ),
    ];
    await pumpPage(tester);

    await scrollTo(tester, find.byTooltip(en.caldavDeleteToken(7)));
    await tester.tap(find.byTooltip(en.caldavDeleteToken(7)));
    await tester.pumpAndSettle();
    expect(find.text(en.caldavDeleteTitle(7)), findsOneWidget);
    expect(find.text(en.caldavDeleteBody), findsOneWidget);
    await tester.tap(
      find.descendant(
        of: find.byType(Dialog),
        matching: find.text(en.caldavDelete),
      ),
    );
    await tester.pumpAndSettle();

    expect(harness.security.calls, contains('deleteCaldavToken 7'));
    expect(find.text(en.caldavTokenName(7)), findsNothing);
  });

  testWidgets('while a delete is on its way, its spinner takes the place '
      'of the delete button', (tester) async {
    harness.security.caldavTokenList = [
      CaldavToken(id: 7, created: harness.now),
    ];
    await pumpPage(tester);
    await scrollTo(tester, find.byTooltip(en.caldavDeleteToken(7)));
    final button = tester.getCenter(find.byTooltip(en.caldavDeleteToken(7)));
    final title = tester.getRect(find.text(en.caldavTokenName(7)));
    final held = harness.holdNext('deleteCaldavToken 7');

    await tester.tap(find.byTooltip(en.caldavDeleteToken(7)));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(Dialog),
        matching: find.text(en.caldavDelete),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    expect(tester.getCenter(find.byType(CircularProgressIndicator)), button);
    expect(tester.getRect(find.text(en.caldavTokenName(7))), title);

    held.complete();
    await tester.pumpAndSettle();
    expect(find.text(en.caldavTokenName(7)), findsNothing);
  });

  group('the latest read wins', () {
    testWidgets('a read still on its way when a token is deleted does not '
        'bring it back', (tester) async {
      harness.security.caldavTokenList = [
        CaldavToken(id: 7, created: harness.now),
        CaldavToken(id: 8, created: harness.now),
      ];
      await pumpPage(tester);
      final before = harness.security.caldavTokenList;
      final held = harness.holdNext('caldavTokens');

      await tester.tap(find.byTooltip(en.refresh));
      await tester.pump();
      await scrollTo(tester, find.byTooltip(en.caldavDeleteToken(7)));
      await tester.tap(find.byTooltip(en.caldavDeleteToken(7)));
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byType(Dialog),
          matching: find.text(en.caldavDelete),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(en.caldavTokenName(7)), findsNothing);

      // The held read answers as the server did before the delete.
      harness.security.caldavTokenList = before;
      held.complete();
      await tester.pumpAndSettle();

      await scrollTo(tester, find.text(en.caldavTokenName(8)));
      expect(find.text(en.caldavTokenName(8)), findsOneWidget);
      expect(find.text(en.caldavTokenName(7)), findsNothing);
      expect(harness.callsOf('caldavTokens'), 3);
    });

    testWidgets('a token made while a read is on its way stays listed', (
      tester,
    ) async {
      await pumpPage(tester);
      final held = harness.holdNext('caldavTokens');

      await tester.tap(find.byTooltip(en.refresh));
      await tester.pump();
      await scrollTo(tester, find.text(en.caldavNewToken));
      await tester.tap(find.text(en.caldavNewToken));
      await tester.pumpAndSettle();
      await tester.tap(find.text(en.oneTimeSecretCopy));
      await tester.pumpAndSettle();
      await tester.tap(find.text(en.oneTimeSecretDone));
      await tester.pumpAndSettle();

      // The held read answers as the server did before the token.
      harness.security.caldavTokenList = [];
      held.complete();
      await tester.pumpAndSettle();

      await scrollTo(tester, find.text(en.caldavTokenName(1)));
      expect(find.text(en.caldavTokenName(1)), findsOneWidget);
      expect(find.text(en.caldavTokensEmptyBody), findsNothing);
      expect(harness.callsOf('caldavTokens'), 3);
    });
  });

  group('on 2.8.0 deleting a token', () {
    final server = securityServer(version: 'v2.8.0');

    Future<void> askToDelete(WidgetTester tester) async {
      await scrollTo(tester, find.byTooltip(en.caldavDeleteToken(7)));
      await tester.tap(find.byTooltip(en.caldavDeleteToken(7)));
      await tester.pumpAndSettle();
    }

    setUp(
      () => harness.security.caldavTokenList = [
        CaldavToken(id: 7, created: harness.now),
      ],
    );

    testWidgets('says to remove it from the apps first, as each further try '
        'counts as a wrong password', (tester) async {
      await pumpPage(tester, connection: server);
      await askToDelete(tester);

      expect(find.text(en.caldavDeleteBodyLockout), findsOneWidget);
      expect(find.text(en.caldavDeleteBody), findsNothing);
      await tester.tap(find.text(en.caldavDelete).last);
      await tester.pumpAndSettle();
      expect(harness.security.calls, contains('deleteCaldavToken 7'));
    });

    testWidgets('also with two-factor on, as the server checks a token it no '
        'longer knows as the password', (tester) async {
      harness.security.totp = TotpStatus.enabled;
      await pumpPage(tester, connection: server);
      await askToDelete(tester);

      expect(find.text(en.caldavDeleteBodyLockout), findsOneWidget);
    });

    testWidgets('also for an account whose profile is not read yet, which '
        'may have a password', (tester) async {
      await pumpPage(tester, connection: server, profileRead: false);
      await askToDelete(tester);

      expect(find.text(en.caldavDeleteBodyLockout), findsOneWidget);
      expect(find.text(en.caldavDeleteBody), findsNothing);
    });

    testWidgets('an account of a sign-in provider has no password to lock', (
      tester,
    ) async {
      await pumpPage(tester, connection: server, isLocalUser: false);
      await askToDelete(tester);

      expect(find.text(en.caldavDeleteBody), findsOneWidget);
      expect(find.text(en.caldavDeleteBodyLockout), findsNothing);
    });

    testWidgets('from 2.9 with password sign-in turned off no try counts as a '
        'wrong password', (tester) async {
      await pumpPage(
        tester,
        connection: securityServer(version: 'v2.9.1', localAuth: false),
      );
      await askToDelete(tester);

      expect(find.text(en.caldavDeleteBody), findsOneWidget);
      expect(find.text(en.caldavDeleteBodyLockout), findsNothing);
    });

    testWidgets('in German', (tester) async {
      useLocale(tester, const Locale('de'));
      await pumpPage(tester, connection: server);
      await scrollTo(tester, find.byTooltip(de.caldavDeleteToken(7)));
      await tester.tap(find.byTooltip(de.caldavDeleteToken(7)));
      await tester.pumpAndSettle();

      expect(find.text(de.caldavDeleteBodyLockout), findsOneWidget);
    });

    test('says what cannot be undone before the warning, and that the lock '
        'lasts until a password reset', () {
      expect(en.caldavDeleteBodyLockout, startsWith(en.caldavDeleteBody));
      expect(de.caldavDeleteBodyLockout, startsWith(de.caldavDeleteBody));
      expect(
        en.caldavDeleteBodyLockout,
        endsWith('lock your account until you reset your password.'),
      );
      expect(
        de.caldavDeleteBodyLockout,
        endsWith('sperren deinen Account, bis du dein Passwort zurücksetzt.'),
      );
    });
  });

  testWidgets('a token that cannot be made says why, and Back leaves again', (
    tester,
  ) async {
    harness.security.failures['createCaldavToken'] = offline;
    await pumpPage(tester);

    await scrollTo(tester, find.text(en.caldavNewToken));
    await tester.tap(find.text(en.caldavNewToken));
    await tester.pumpAndSettle();

    expect(find.text(en.accountSecurityNeedsConnection), findsOneWidget);
    expect(find.byType(OneTimeSecretPage), findsNothing);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(CaldavPage), findsNothing);
  });

  testWidgets('a token beyond the 20 of Vikunja 2.9 says to delete one', (
    tester,
  ) async {
    harness.security.failures['createCaldavToken'] = const DomainError(
      400,
      code: 1042,
      message: 'You can have at most 20 CalDAV tokens.',
    );
    await pumpPage(tester);

    await scrollTo(tester, find.text(en.caldavNewToken));
    await tester.tap(find.text(en.caldavNewToken));
    await tester.pumpAndSettle();

    expect(find.text(en.caldavTokenLimit), findsOneWidget);
    expect(find.byType(OneTimeSecretPage), findsNothing);
  });

  testWidgets('offline the address still shows, the tokens offer a retry', (
    tester,
  ) async {
    harness.security.failure = const NetworkFailure(NetworkProblem.unreachable);
    await pumpPage(tester);

    expect(find.text(address), findsOneWidget);
    await scrollTo(tester, find.text(en.retry));
    expect(find.text(en.dataFailureLoadTitle), findsOneWidget);
  });

  testWidgets('is in German', (tester) async {
    useLocale(tester, const Locale('de'));
    await pumpPage(tester);

    expect(find.text(de.caldavAddress), findsOneWidget);
    expect(find.text(de.caldavPasswordOrToken), findsOneWidget);
  });
}
