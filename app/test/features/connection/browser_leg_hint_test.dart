import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vikunja_mobile/core/network/origin_key.dart';
import 'package:vikunja_mobile/features/connection/presentation/browser_leg_hint.dart';

import '../../helpers/auth_fakes.dart';
import '../../helpers/connection_fakes.dart';
import '../../helpers/pump_app.dart';
import '../../helpers/server_connections.dart';
import '../../helpers/tls_fixtures.dart';

void main() {
  final selfSigned = tlsFixtureCertificate('selfsigned.pem');
  late AuthFakes auth;

  setUp(() => auth = AuthFakes());

  group('the hint', () {
    test(
      'is not needed without settings, nor for http consent alone',
      () async {
        final profiles = profilesOver(auth);
        final plain = insecureServer();
        await profiles.consentToCleartext(OriginKey.of(plain.rootUri));

        expect(await browserLegHint(en, profiles, oauthServer230()), isNull);
        expect(await browserLegHint(en, profiles, plain), isNull);
      },
    );

    test('shows the pinned fingerprint of the sign-in page', () async {
      final profiles = profilesOver(auth);
      final server = oauthServer230();
      await profiles.trustCertificate(OriginKey.of(server.rootUri), selfSigned);

      final hint = await browserLegHint(en, profiles, server);

      expect(hint?.pinnedFingerprint, selfSigned.sha256Pairs);
      expect(hint?.notes, isEmpty);
      expect(hint?.asText(en), contains(selfSigned.sha256Pairs.join(' ')));
    });

    test('words a trusted CA as a possible warning', () async {
      final profiles = profilesOver(auth);
      final server = oauthServer230();
      await profiles.trustCaCertificate(
        OriginKey.of(server.rootUri),
        fileName: 'ca.pem',
        pem: tlsFixtureText('ca.pem'),
      );

      final hint = await browserLegHint(en, profiles, server);

      expect(hint?.pinnedFingerprint, isNull);
      expect(hint?.notes, [en.connectionBrowserHintCa]);
    });

    test("names the API's client certificate and headers, and the sign-in "
        "page's own host", () async {
      final profiles = profilesOver(auth);
      final server = accountPagesServer270(
        root: 'https://api.example.org',
        frontendUrl: Uri.parse('https://tasks.example.org/'),
      );
      final api = OriginKey.of(server.rootUri);
      await profiles.setClientCertificate(
        api,
        fileName: 'client.p12',
        bytes: tlsFixture('client.p12'),
        password: tlsFixturePassword,
      );
      await profiles.setHeaders(api, {'X-Gate-Token': 'dummy'});

      final hint = await browserLegHint(en, profiles, server);

      expect(hint?.pinnedFingerprint, isNull);
      expect(hint?.notes, [
        en.connectionBrowserHintClientCertificate,
        en.connectionBrowserHintHeaders,
        en.connectionBrowserHintOtherHost('tasks.example.org'),
      ]);
    });

    test('an international sign-in page is looked up in punycode, as its '
        'settings are stored', () async {
      final profiles = profilesOver(auth);
      final server = accountPagesServer270(
        root: 'https://xn--bcher-kva.example',
        frontendUrl: Uri.parse('https://Bücher.example/'),
      );
      await profiles.trustCertificate(OriginKey.of(server.rootUri), selfSigned);
      final elsewhere = accountPagesServer270(
        root: 'https://api.example.org',
        frontendUrl: Uri.parse('https://anmeldung.müller.example/'),
      );
      await profiles.trustCertificate(
        OriginKey.of(Uri.parse('https://anmeldung.xn--mller-kva.example')),
        selfSigned,
      );

      final same = await browserLegHint(en, profiles, server);
      final other = await browserLegHint(en, profiles, elsewhere);

      expect(same?.pinnedFingerprint, selfSigned.sha256Pairs);
      expect(same?.notes, isEmpty);
      expect(other?.pinnedFingerprint, selfSigned.sha256Pairs);
      expect(other?.notes, [
        en.connectionBrowserHintOtherHost('anmeldung.xn--mller-kva.example'),
      ]);
    });

    test('a pinned API with its sign-in page elsewhere shows no fingerprint, '
        'only where sign-in opens', () async {
      final profiles = profilesOver(auth);
      final server = accountPagesServer270(
        root: 'https://api.example.org',
        frontendUrl: Uri.parse('https://tasks.example.org/'),
      );
      await profiles.trustCertificate(OriginKey.of(server.rootUri), selfSigned);

      final hint = await browserLegHint(en, profiles, server);

      expect(hint?.pinnedFingerprint, isNull);
      expect(hint?.notes, [
        en.connectionBrowserHintOtherHost('tasks.example.org'),
      ]);
    });
  });

  group('before the browser opens', () {
    final continueButton = find.widgetWithText(
      FilledButton,
      en.continueToSignIn,
    );

    testWidgets('without settings the browser opens at once', (tester) async {
      await pumpServerOverview(tester, oauthServer230(), auth: auth);

      await tester.tap(continueButton);
      await tester.pumpAndSettle();

      expect(find.text(en.connectionBrowserHintTitle), findsNothing);
      expect(auth.webAuthenticator.urls, hasLength(1));
    });

    testWidgets('a pinned server asks first with the fingerprint; Cancel '
        'opens nothing, Continue opens the browser', (tester) async {
      final server = oauthServer230();
      await pumpServerOverview(tester, server, auth: auth);
      await profilesOver(auth)
          .trustCertificate(OriginKey.of(server.rootUri), selfSigned);

      await tester.tap(continueButton);
      await tester.pumpAndSettle();
      expect(find.text(en.connectionBrowserHintTitle), findsOneWidget);
      expect(find.text(en.connectionBrowserHintPinned), findsOneWidget);
      await tester.tap(find.text(en.cancel));
      await tester.pumpAndSettle();
      expect(auth.webAuthenticator.urls, isEmpty);

      await tester.tap(continueButton);
      await tester.pumpAndSettle();
      await tester.tap(find.text(en.connectionBrowserHintContinue));
      await tester.pumpAndSettle();
      expect(auth.webAuthenticator.urls, hasLength(1));
    });

    testWidgets('creating an account says it in the question it asks '
        'anyway', (tester) async {
      final server = accountPagesServer270();
      await pumpServerOverview(tester, server, auth: auth);
      await profilesOver(auth)
          .setHeaders(OriginKey.of(server.rootUri), {'X-Gate-Token': 'dummy'});

      await tester.tap(find.text(en.overviewCreateAccount));
      await tester.pumpAndSettle();

      expect(
        find.text(
          '${en.overviewCreateAccountHint}\n\n'
          '${en.connectionBrowserHintHeaders}',
        ),
        findsOneWidget,
      );
      expect(find.text(en.connectionBrowserHintTitle), findsNothing);
    });

    testWidgets('an http server whose permission for unencrypted connections '
        'was revoked asks it again; Cancel opens nothing, Continue anyway '
        'grants it and opens the browser', (tester) async {
      final server = insecureServer();
      final origin = OriginKey.of(server.rootUri);
      await pumpServerOverview(tester, server, auth: auth);
      final profiles = profilesOver(auth);
      await profiles.consentToCleartext(origin);
      await profiles.revokeCleartext(origin);
      Future<bool> consented() async =>
          (await profilesOver(auth).metadataFor(origin))?.hasCleartextConsent ??
          false;

      await tester.tap(continueButton);
      await tester.pumpAndSettle();
      expect(find.text(en.insecureDialogTitle), findsOneWidget);
      await tester.tap(find.text(en.insecureDialogCancel));
      await tester.pumpAndSettle();
      expect(auth.webAuthenticator.urls, isEmpty);
      expect(await consented(), isFalse);

      await tester.tap(continueButton);
      await tester.pumpAndSettle();
      await tester.tap(find.text(en.insecureDialogContinue));
      await tester.pumpAndSettle();
      expect(find.text(en.connectionBrowserHintTitle), findsNothing);
      expect(auth.webAuthenticator.urls, hasLength(1));
      expect(await consented(), isTrue);
    });

    testWidgets('creating an account on an http server without the '
        'permission asks it before its own question', (tester) async {
      await pumpServerOverview(
        tester,
        accountPagesServer270(root: 'http://192.168.1.20:3456'),
        auth: auth,
      );

      await tester.tap(find.text(en.overviewCreateAccount));
      await tester.pumpAndSettle();
      expect(find.text(en.insecureDialogTitle), findsOneWidget);
      expect(find.text(en.overviewCreateAccountHint), findsNothing);

      await tester.tap(find.text(en.insecureDialogContinue));
      await tester.pumpAndSettle();
      expect(find.text(en.insecureDialogTitle), findsNothing);
      expect(find.text(en.overviewCreateAccountHint), findsOneWidget);
    });
  });
}
