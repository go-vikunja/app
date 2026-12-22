import 'dart:async';

import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vikunja_domain/vikunja_domain.dart';
import 'package:vikunja_mobile/app/l10n/l10n.dart';
import 'package:vikunja_mobile/app/theme/app_theme.dart';
import 'package:vikunja_mobile/core/repositories/project_sharing_repository_providers.dart';
import 'package:vikunja_mobile/features/common/presentation/announce.dart';
import 'package:vikunja_mobile/features/common/presentation/form_parts.dart';
import 'package:vikunja_mobile/features/sharing/presentation/link_share_form_sheet.dart';

import '../../helpers/announcer_region.dart';
import '../../helpers/network_failures.dart';
import '../../helpers/pump_app.dart';
import '../../helpers/real_fonts.dart';
import '../../helpers/team_sharing_fakes.dart';

void main() {
  late FakeProjectSharingRepository sharing;
  late List<LinkShare> created;
  var robotoLoaded = false;
  setUpAll(() async => robotoLoaded = await loadRoboto());

  setUp(() {
    sharing = FakeProjectSharingRepository();
    created = [];
  });

  Future<void> openForm(
    WidgetTester tester, {
    Size logicalSize = phoneSize,
  }) async {
    usePhoneSurface(tester, logicalSize: logicalSize);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          projectSharingRepositoryProvider.overrideWithValue(sharing),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: appSupportedLocales,
          builder: (context, child) => AnnouncerHost(child: child!),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => unawaited(
                  createLinkShare(
                    context,
                    projectId: 1,
                    onCreated: created.add,
                    onListOutdated: () {},
                  ),
                ),
                child: const Text('Share'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Share'));
    await tester.pumpAndSettle();
    expect(find.byType(LinkShareFormSheet), findsOneWidget);
  }

  Finder passwordField() =>
      find.widgetWithText(TextField, en.linkShareFormPassword);

  bool passwordFocused(WidgetTester tester) => tester
      .widget<EditableText>(
        find.descendant(
          of: passwordField(),
          matching: find.byType(EditableText),
        ),
      )
      .focusNode
      .hasFocus;

  Future<void> typePassword(WidgetTester tester, String password) async {
    await tester.enterText(passwordField(), password);
    await tester.pumpAndSettle();
  }

  Future<void> create(WidgetTester tester) async {
    await tester.tap(find.text(en.linkShareFormSubmit));
    await tester.pumpAndSettle();
  }

  void unfocus(WidgetTester tester) =>
      tester.binding.focusManager.primaryFocus?.unfocus();

  testWidgets('the helper names the range; a password too short is named at '
      'Create or Done, not while it is typed, and is not sent', (tester) async {
    await openForm(tester);
    expect(find.text(en.linkShareFormPasswordHelper), findsOneWidget);

    await typePassword(tester, '1234567');
    expect(find.text(en.linkShareFormPasswordTooShort), findsNothing);
    unfocus(tester);
    await tester.pump();
    await create(tester);

    expect(find.text(en.linkShareFormPasswordTooShort), findsOneWidget);
    expect(passwordFocused(tester), isTrue);
    expect(sharing.createdLinks, isEmpty);
    expect(find.byType(LinkShareFormSheet), findsOneWidget);

    // Still too short, it stays; long enough, it goes, and it does not
    // come back while the password is typed.
    await typePassword(tester, '123456');
    expect(find.text(en.linkShareFormPasswordTooShort), findsOneWidget);
    await typePassword(tester, 'ääää');
    expect(find.text(en.linkShareFormPasswordTooShort), findsNothing);
    await typePassword(tester, 'äää');
    expect(find.text(en.linkShareFormPasswordTooShort), findsNothing);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.text(en.linkShareFormPasswordTooShort), findsOneWidget);
    expect(sharing.createdLinks, isEmpty);

    await typePassword(tester, 'ääää');
    await create(tester);

    expect(sharing.createdLinks.single.password, 'ääää');
    expect(created, hasLength(1));
    expect(find.byType(LinkShareFormSheet), findsNothing);
  });

  for (final locale in const [Locale('en'), Locale('de')]) {
    testWidgets("the password's helper and errors wrap instead of being cut "
        'on a 320 dp phone in ${locale.languageCode} at 200 %', (tester) async {
      if (!robotoLoaded) {
        markTestSkipped("the Flutter SDK's Roboto is needed to measure");
        return;
      }
      useLocale(tester, locale);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final l10n = locale.languageCode == 'de' ? de : en;
      await openForm(tester, logicalSize: const Size(320, 740));
      final field = find.widgetWithText(TextField, l10n.linkShareFormPassword);

      void expectWrapped(String text) {
        final paragraph = tester.renderObject<RenderParagraph>(find.text(text));
        expect(paragraph.didExceedMaxLines, isFalse, reason: text);
        expect(
          paragraph.getMaxIntrinsicWidth(double.infinity),
          greaterThan(paragraph.size.width),
          reason: 'longer than the field is wide: $text',
        );
      }

      expectWrapped(l10n.linkShareFormPasswordHelper);
      await tester.enterText(field, '1234567');
      await tester.tap(find.text(l10n.linkShareFormSubmit));
      await tester.pumpAndSettle();
      expect(
        tester
            .renderObject<RenderParagraph>(
              find.text(l10n.linkShareFormPasswordTooShort),
            )
            .didExceedMaxLines,
        isFalse,
      );
      await tester.enterText(field, '${'ä' * 36}a');
      await tester.pumpAndSettle();
      expectWrapped(l10n.linkShareFormPasswordTooLong);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('a password over 72 bytes is named as it is typed, also with '
      'fewer than 73 characters, and is not sent', (tester) async {
    await openForm(tester);

    await typePassword(tester, '${'ä' * 36}a');
    expect(find.text(en.linkShareFormPasswordTooLong), findsOneWidget);
    await create(tester);
    expect(find.text(en.linkShareFormPasswordTooLong), findsOneWidget);
    expect(sharing.createdLinks, isEmpty);

    await typePassword(tester, 'a' * 72);
    expect(find.text(en.linkShareFormPasswordTooLong), findsNothing);
    await create(tester);

    expect(sharing.createdLinks.single.password, 'a' * 72);
    expect(find.byType(LinkShareFormSheet), findsNothing);
  });

  testWidgets('an empty password makes a link without one', (tester) async {
    await openForm(tester);

    await typePassword(tester, '1');
    await typePassword(tester, '');
    await create(tester);

    expect(sharing.createdLinks.single.password, isNull);
    expect(find.byType(LinkShareFormSheet), findsNothing);
  });

  for (final platformAnnounces in [true, false]) {
    final how = platformAnnounces
        ? 'where the platform announces'
        : 'where it cannot, as on Android';
    testWidgets('$how, a password error is said once when it appears, once '
        'more at Create with it unchanged, and not with each key', (
      tester,
    ) async {
      if (!platformAnnounces) useLiveRegionAnnouncements(tester);
      await openForm(tester);

      Future<SpokenCount> createCounting(String error) async {
        final spoken = SpokenCount(tester, error);
        await tester.tap(find.text(en.linkShareFormSubmit));
        await spoken.frames();
        return spoken;
      }

      await typePassword(tester, '1234567');
      final short = await createCounting(en.linkShareFormPasswordTooShort);
      expect(short.times, 1);
      // The field's error, not the announcer, says an error that appears.
      expect(short.byOtherLiveRegions, platformAnnounces ? 0 : 1);
      final shortAgain = await createCounting(en.linkShareFormPasswordTooShort);
      expect(shortAgain.times, 1);
      expect(shortAgain.byAnnouncerRegion, platformAnnounces ? 0 : 1);

      final long = SpokenCount(tester, en.linkShareFormPasswordTooLong);
      await tester.enterText(passwordField(), 'a' * 73);
      await long.frames();
      await tester.enterText(passwordField(), 'a' * 74);
      await long.frames();
      expect(long.times, 1);
      expect(long.byOtherLiveRegions, platformAnnounces ? 0 : 1);
      final longAgain = await createCounting(en.linkShareFormPasswordTooLong);
      expect(longAgain.times, 1);
      expect(longAgain.byAnnouncerRegion, platformAnnounces ? 0 : 1);

      expect(sharing.createdLinks, isEmpty);
      await tester.pump(AnnouncerHost.clearAfter);
    });
  }

  testWidgets('the password field keeps the focus while Create waits; a '
      'refusal by the server is the form message, and a password too short '
      'replaces it', (tester) async {
    final answer = Completer<void>();
    sharing
      ..beforeCall = (call) async {
        if (call.startsWith('createLinkShare')) await answer.future;
      }
      ..failures['createLinkShare'] = const ValidationFailed(
        code: 2002,
        fieldErrors: {
          'password': ['Password must be between 8 and 72 bytes.'],
        },
      );
    await openForm(tester);

    await typePassword(tester, 'correct horse');
    await tester.tap(find.text(en.linkShareFormSubmit));
    await tester.pump();
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(passwordFocused(tester), isTrue);
    answer.complete();
    await tester.pumpAndSettle();

    expect(sharing.createdLinks.single.password, 'correct horse');
    expect(
      find.widgetWithText(FormErrorText, en.shareFailureInvalid),
      findsOne,
    );
    expect(find.text(en.linkShareFormPasswordTooShort), findsNothing);
    expect(find.text(en.linkShareFormPasswordTooLong), findsNothing);
    expect(passwordFocused(tester), isTrue);
    expect(find.byType(LinkShareFormSheet), findsOneWidget);

    sharing.failures['createLinkShare'] = offline;
    await create(tester);
    expect(find.text(en.shareFailureOffline), findsOneWidget);

    await typePassword(tester, 'short');
    await create(tester);

    expect(find.text(en.linkShareFormPasswordTooShort), findsOneWidget);
    expect(find.byType(FormErrorText), findsNothing);
    expect(sharing.createdLinks, hasLength(2));
  });
}
