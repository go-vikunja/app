import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:vikunja_api/vikunja_api.dart';
import 'package:vikunja_domain/vikunja_domain.dart';
import 'package:vikunja_logic/vikunja_logic.dart';
import 'package:vikunja_mobile/core/auth/link_share_account_id.dart';
import 'package:vikunja_mobile/core/auth/link_share_store.dart';
import 'package:vikunja_mobile/core/network/network_profile_providers.dart';
import 'package:vikunja_mobile/core/network/network_providers.dart';
import 'package:vikunja_mobile/core/network/origin_key.dart';
import 'package:vikunja_mobile/features/onboarding/application/connect_server_controller.dart';
import 'package:vikunja_mobile/features/onboarding/application/current_server.dart';
import 'package:vikunja_mobile/features/onboarding/application/guest_landing.dart';
import 'package:vikunja_mobile/features/onboarding/application/guest_sign_in.dart';

import '../../../helpers/auth_fakes.dart';
import '../../../helpers/fakes.dart';
import '../../../helpers/guest_entry_fakes.dart';
import '../../../helpers/guest_fakes.dart';
import '../../../helpers/server_connections.dart';
import '../../../helpers/sync_fakes.dart';

void main() {
  const base = 'https://tasks.example.org/vikunja/';
  late FakeServerConnector connector;
  late AuthFakes auth;
  late FakeInviteLinksPort invites;
  late ProviderContainer container;
  late List<ConnectServerState> states;
  late List<LogRecord> logs;
  final server = fullServer270();
  final accountId = linkShareAccountIdFor(server.rootUri, 84);

  setUp(() {
    connector = FakeServerConnector.succeeding(server);
    auth = AuthFakes();
    invites = FakeInviteLinksPort();
    container = ProviderContainer.test(
      overrides: [
        ...auth.overrides,
        ...SyncFakes().overrides,
        serverConnectorProvider.overrideWithValue(connector),
        ...guestEntryOverrides(invites: invites),
      ],
    );
    states = [];
    container.listen(
      connectServerControllerProvider,
      (_, next) => states.add(next),
      fireImmediately: true,
    );
    logs = [];
    final subscription = Logger.root.onRecord.listen(logs.add);
    addTearDown(subscription.cancel);
  });

  ConnectServerController controller() =>
      container.read(connectServerControllerProvider.notifier);
  ConnectServerState state() => container.read(connectServerControllerProvider);

  void expectNoSecretsLogged({String? password}) {
    for (final record in logs) {
      final text = '${record.message} ${record.error ?? ''}';
      expect(text, isNot(contains(fakeShareHash)));
      expect(text, isNot(contains(fakeInviteToken)));
      if (password != null) expect(text, isNot(contains(password)));
    }
  }

  test('shows what it opens without the secret of a link', () async {
    auth.linkShareGateway.serve(issueLinkShareToken(issuedAt: DateTime.now()));
    invites.onCheck = (_) async => InvitePreview(name: 'Autumn team');

    await controller().connect(shareLink());
    await controller().connect(inviteLink());

    expect(
      states.whereType<ConnectServerConnecting>().map(
        (s) => (s.input, s.target, s.cancellable),
      ),
      [
        ('${base}share/xxxx…/auth', ConnectTarget.sharedLink, true),
        ('${base}share/xxxx…/auth', ConnectTarget.sharedLink, false),
        (base, ConnectTarget.invite, true),
      ],
    );
  });

  group('an invite', () {
    test('is checked on the server its link names', () async {
      invites.onCheck = (_) async => InvitePreview(
        name: 'Autumn team',
        teams: const [InviteTeam(id: 3, name: 'Design')],
        skipsEmailConfirmation: true,
      );

      await controller().connect('  ${inviteLink()}  ');

      expect(connector.inputs, [base]);
      expect(invites.checkedTokens, [fakeInviteToken]);
      expect(
        state(),
        isA<ConnectServerInviteFound>()
            .having((s) => s.check, 'check', InviteCheck.passed)
            .having((s) => s.preview?.name, 'name', 'Autumn team')
            .having((s) => s.connection, 'connection', same(server)),
      );
      expect(container.read(currentServerProvider), isNull);
      expectNoSecretsLogged();
    });

    test('refused with 2005 says so', () async {
      invites.onCheck = (_) async => throw const NotFound(code: 2005);

      await controller().connect(inviteLink());

      expect(
        state(),
        isA<ConnectServerLinkFailed>()
            .having((s) => s.error, 'error', const NotFound(code: 2005))
            .having((s) => s.serverRoot, 'serverRoot', server.rootUri),
      );
    });

    test('on a server without the check can only be opened', () async {
      invites.onCheck = (_) async => throw const NotFound();

      await controller().connect(inviteLink());

      expect(
        state(),
        isA<ConnectServerInviteFound>()
            .having((s) => s.check, 'check', InviteCheck.unavailable)
            .having((s) => s.preview, 'preview', isNull),
      );
    });

    test('that could not be checked can still be opened', () async {
      invites.onCheck = (_) async =>
          throw const NetworkFailure(NetworkProblem.unreachable);

      await controller().connect(inviteLink());

      expect(
        state(),
        isA<ConnectServerInviteFound>().having(
          (s) => s.check,
          'check',
          InviteCheck.failed,
        ),
      );
    });

    test('on a plain http server goes there only after consent', () async {
      connector.handler = (_) async => insecureServer();
      invites.onCheck = (_) async => InvitePreview(name: 'Lab');

      await controller().connect(inviteLink(base: 'http://192.168.1.20:3456/'));
      expect(state(), isA<ConnectServerAwaitingInsecureConsent>());
      expect(invites.checkedTokens, isEmpty);

      await controller().acceptInsecureConnection();

      expect(invites.checkedTokens, [fakeInviteToken]);
      expect(state(), isA<ConnectServerInviteFound>());
    });

    test('on a plain http server, after the consent it still says it '
        'checks the invite', () async {
      connector.handler = (_) async => insecureServer();
      final checking = Completer<void>();
      invites.onCheck = (_) async {
        await checking.future;
        return InvitePreview(name: 'Lab');
      };
      await controller().connect(inviteLink(base: 'http://192.168.1.20:3456/'));

      final accepting = controller().acceptInsecureConnection();
      await pumpEventQueue();

      expect(
        state(),
        isA<ConnectServerConnecting>()
            .having((s) => s.target, 'target', ConnectTarget.invite)
            .having((s) => s.input, 'input', 'http://192.168.1.20:3456/'),
      );
      checking.complete();
      await accepting;
      expect(state(), isA<ConnectServerInviteFound>());
    });

    test('on a plain http server the user already accepted is checked at '
        'once', () async {
      final insecure = insecureServer();
      connector.handler = (_) async => insecure;
      invites.onCheck = (_) async => InvitePreview(name: 'Lab');
      await container
          .read(networkProfilesProvider)
          .consentToCleartext(OriginKey.of(insecure.rootUri));

      await controller().connect(inviteLink(base: 'http://192.168.1.20:3456/'));

      expect(states.whereType<ConnectServerAwaitingInsecureConsent>(), isEmpty);
      expect(invites.checkedTokens, [fakeInviteToken]);
      expect(state(), isA<ConnectServerInviteFound>());
    });

    test('declined on http is never checked', () async {
      connector.handler = (_) async => insecureServer();

      await controller().connect(inviteLink(base: 'http://192.168.1.20:3456/'));
      controller().declineInsecureConnection();
      await controller().connect('vikunja.example.com');

      expect(invites.checkedTokens, isEmpty);
    });

    test('continues to the server for the sign-in', () async {
      invites.onCheck = (_) async => InvitePreview(name: '');
      await controller().connect(inviteLink());

      controller().continueToSignIn();

      expect(state(), isA<ConnectServerConnected>());
      expect(container.read(currentServerProvider), same(server));
    });

    test('whose server cannot be reached names only the server', () async {
      connector.handler = (_) async => throw ServerUnreachable(Uri.parse(base));

      await controller().connect(inviteLink());

      expect(
        state(),
        isA<ConnectServerFailed>().having((s) => s.input, 'input', base),
      );
    });

    test('is opened in the browser at its own address', () {
      final link = Uri.parse(inviteLink());

      expect(inviteUrl(parseInviteLink(inviteLink())!), link);
    });
  });

  group('a shared link', () {
    late LinkShareToken token;

    setUp(() {
      token = issueLinkShareToken(issuedAt: DateTime.now().toUtc());
    });

    test("opens as a guest that becomes active and lands on the link's "
        'view', () async {
      auth.linkShareGateway.serve(token, name: 'Helper');

      await controller().connect(shareLink(viewId: 12));

      expect(connector.inputs, [base]);
      expect(auth.linkShareGateway.authentications, [(fakeShareHash, null)]);
      expect(
        state(),
        isA<ConnectServerGuestSignedIn>()
            .having((s) => s.account.id, 'account', accountId)
            .having((s) => s.isNewAccount, 'isNewAccount', isTrue),
      );
      final registry = await auth.registry.load();
      expect(registry.activeAccountId, accountId);
      expect(registry.find(accountId)?.account.isLinkShare, isTrue);
      expect(
        await LinkShareStore(auth.secureStore).read(accountId),
        isA<StoredLinkShare>().having((s) => s.hash, 'hash', fakeShareHash),
      );
      expect(
        container.read(guestLandingsProvider).take(accountId),
        const GuestLanding(projectId: 1378, viewId: 12),
      );
      expectNoSecretsLogged();
    });

    test('found in a longer text opens too', () async {
      auth.linkShareGateway.serve(token);

      await controller().connect('Our garden plan: ${shareLink()} – enjoy');

      expect(state(), isA<ConnectServerGuestSignedIn>());
    });

    test('with a password asks for it, keeps a wrong one in the sheet and '
        'opens with the right one', () async {
      auth.linkShareGateway.serve(token, password: 'tomato');

      await controller().connect(shareLink());
      expect(
        state(),
        isA<ConnectServerSharePasswordNeeded>().having(
          (s) => s.serverRoot,
          'serverRoot',
          server.rootUri,
        ),
      );

      expect(
        await controller().submitSharePassword('potato'),
        SharePasswordOutcome.wrong,
      );
      expect(state(), isA<ConnectServerSharePasswordNeeded>());

      expect(
        await controller().submitSharePassword('tomato'),
        SharePasswordOutcome.accepted,
      );
      expect(state(), isA<ConnectServerGuestSignedIn>());
      expect(auth.linkShareGateway.authentications, [
        (fakeShareHash, null),
        (fakeShareHash, 'potato'),
        (fakeShareHash, 'tomato'),
      ]);
      // The password went into the requests only.
      for (final value in auth.secureStore.values.values) {
        expect(value, isNot(contains('tomato')));
      }
      for (final value in auth.preferences.values.values) {
        expect(value, isNot(contains('tomato')));
      }
      expectNoSecretsLogged(password: 'tomato');
    });

    test('with a password, closed while the password is checked stores '
        'nothing and keeps the active account', () async {
      final other = await auth.seedAccount(
        fullServer270(root: 'https://other.example.org'),
        tokens: issueTokens(issuedAt: DateTime.now().toUtc()),
      );
      auth.linkShareGateway.serve(token, password: 'tomato');
      await controller().connect(shareLink());
      expect(state(), isA<ConnectServerSharePasswordNeeded>());
      final answer = auth.linkShareGateway.holdNextAuthentication();

      final trying = controller().submitSharePassword('tomato', remember: true);
      await pumpEventQueue();
      expect(auth.linkShareGateway.authentications, hasLength(2));
      controller().reset();
      answer.complete();

      expect(await trying, SharePasswordOutcome.failed);
      expect(state(), isA<ConnectServerIdle>());
      expect(states.whereType<ConnectServerGuestSignedIn>(), isEmpty);
      expect(
        auth.secureStore.values.keys,
        isNot(anyElement(contains(accountId))),
      );
      final registry = await auth.registry.load();
      expect(registry.find(accountId), isNull);
      expect(registry.activeAccountId, other.id);
      expect(container.read(guestLandingsProvider).take(accountId), isNull);
      expectNoSecretsLogged(password: 'tomato');
    });

    test('with a password, closed once the server has accepted the password '
        'refuses the reset and keeps the guest', () async {
      auth.linkShareGateway.serve(token, password: 'tomato');
      await controller().connect(shareLink());
      final storing = Completer<void>();
      auth.secureStore.beforeWrite = (key) async {
        if (key == LinkShareStore.hashKey(accountId)) await storing.future;
      };

      final trying = controller().submitSharePassword('tomato');
      await pumpEventQueue();
      expect(
        state(),
        isA<ConnectServerConnecting>()
            .having((s) => s.target, 'target', ConnectTarget.sharedLink)
            .having((s) => s.cancellable, 'cancellable', isFalse),
      );
      controller().reset();
      expect(
        state(),
        isA<ConnectServerConnecting>().having(
          (s) => s.cancellable,
          'cancellable',
          isFalse,
        ),
      );
      storing.complete();

      expect(await trying, SharePasswordOutcome.accepted);
      expect(state(), isA<ConnectServerGuestSignedIn>());
      expect((await auth.registry.load()).activeAccountId, accountId);
    });

    test('with a password, removed with its screen while the password is '
        'checked stores nothing', () async {
      auth.linkShareGateway.serve(token, password: 'tomato');
      await controller().connect(shareLink());
      final answer = auth.linkShareGateway.holdNextAuthentication();

      final trying = controller().submitSharePassword('tomato');
      await pumpEventQueue();
      expect(auth.linkShareGateway.authentications, hasLength(2));
      container.invalidate(connectServerControllerProvider);
      answer.complete();

      expect(await trying, SharePasswordOutcome.failed);
      expect(
        auth.secureStore.values.keys,
        isNot(anyElement(contains(accountId))),
      );
      expect((await auth.registry.load()).accounts, isEmpty);
      expect(container.read(guestLandingsProvider).take(accountId), isNull);
    });

    test('with a password, another address opened while the password is '
        'checked ends that try', () async {
      auth.linkShareGateway.serve(token, password: 'tomato');
      await controller().connect(shareLink());
      final answer = auth.linkShareGateway.holdNextAuthentication();

      final trying = controller().submitSharePassword('tomato');
      await pumpEventQueue();
      connector.handler = (_) async => oauthServer230();
      await controller().connect('vikunja.example.com');
      answer.complete();

      expect(await trying, SharePasswordOutcome.failed);
      expect(state(), isA<ConnectServerConnected>());
      expect(
        auth.secureStore.values.keys,
        isNot(anyElement(contains(accountId))),
      );
      expect((await auth.registry.load()).accounts, isEmpty);
    });

    test('with a password, a late answer to a try closed meanwhile leaves '
        'the next link alone', () async {
      auth.linkShareGateway.serve(token, password: 'tomato');
      await controller().connect(shareLink());
      auth.linkShareGateway.onAuthenticate = (_, _) async =>
          throw const RateLimited(retryAfter: Duration(seconds: 20));
      final answer = auth.linkShareGateway.holdNextAuthentication();
      final trying = controller().submitSharePassword('tomato');
      await pumpEventQueue();
      controller().reset();
      connector.handler = (_) async => insecureServer();
      auth.linkShareGateway.serve(token);
      await controller().connect(shareLink(base: 'http://192.168.1.20:3456/'));
      expect(state(), isA<ConnectServerAwaitingInsecureConsent>());

      answer.complete();
      expect(await trying, SharePasswordOutcome.failed);
      expect(state(), isA<ConnectServerAwaitingInsecureConsent>());
      await controller().acceptInsecureConnection();

      expect(state(), isA<ConnectServerGuestSignedIn>());
      expect(auth.linkShareGateway.authentications.last, (fakeShareHash, null));
    });

    test('on a server below the support floor says so before the link is '
        'sent', () async {
      auth.linkShareGateway.serve(token);
      final root = server.rootUri.toString();

      for (final (unsupported, version) in [
        (legacyServer200(root: root), '2.0.0'),
        (unknownVersionServer(root: root), null),
      ]) {
        connector.handler = (_) async => unsupported;

        await controller().connect(shareLink());

        expect(
          state(),
          isA<ConnectServerLinkFailed>()
              .having((s) => s.serverRoot, 'serverRoot', unsupported.rootUri)
              .having(
                (s) => s.error,
                'error',
                isA<GuestServerUnsupported>().having(
                  (error) => error.version?.display,
                  'version',
                  version,
                ),
              ),
        );
      }
      expect(auth.linkShareGateway.authentications, isEmpty);
      expect((await auth.registry.load()).accounts, isEmpty);
      expect(container.read(currentServerProvider), isNull);
      expectNoSecretsLogged();
    });

    test('on a plain http server below the support floor says so without '
        'asking to accept http', () async {
      final oldPlain = legacyServer200(root: 'http://192.168.1.20:3456');
      connector.handler = (_) async => oldPlain;
      auth.linkShareGateway.serve(token);

      await controller().connect(shareLink(base: 'http://192.168.1.20:3456/'));

      expect(states.whereType<ConnectServerAwaitingInsecureConsent>(), isEmpty);
      expect(
        state(),
        isA<ConnectServerLinkFailed>().having(
          (s) => s.error,
          'error',
          isA<GuestServerUnsupported>(),
        ),
      );
      final profile = await container
          .read(networkProfilesProvider)
          .metadataFor(OriginKey.of(oldPlain.rootUri));
      expect(profile?.hasCleartextConsent ?? false, isFalse);
      expect(auth.linkShareGateway.authentications, isEmpty);
    });

    test('a password the server then fails on ends in the failure', () async {
      auth.linkShareGateway.serve(token, password: 'tomato');
      await controller().connect(shareLink());
      auth.linkShareGateway.onAuthenticate = (_, _) async =>
          throw const RateLimited(retryAfter: Duration(seconds: 20));

      expect(
        await controller().submitSharePassword('tomato'),
        SharePasswordOutcome.failed,
      );
      expect(
        state(),
        isA<ConnectServerLinkFailed>().having(
          (s) => s.error,
          'error',
          isA<RateLimited>(),
        ),
      );
      expect(
        await controller().submitSharePassword('tomato'),
        SharePasswordOutcome.failed,
      );
      expect(auth.linkShareGateway.authentications, hasLength(2));
    });

    test('that is gone says so', () async {
      auth.linkShareGateway.onAuthenticate = (_, _) async =>
          throw const LinkShareGone(code: 3006);

      await controller().connect(shareLink());

      expect(
        state(),
        isA<ConnectServerLinkFailed>().having(
          (s) => s.error,
          'error',
          isA<GuestLinkGone>().having(
            (gone) => gone.sharingOff,
            'sharingOff',
            isFalse,
          ),
        ),
      );
      expect((await auth.registry.load()).accounts, isEmpty);
    });

    test('on a server without link sharing says so', () async {
      auth.linkShareGateway.onAuthenticate = (_, _) async =>
          throw const LinkShareGone();

      await controller().connect(shareLink());

      expect(
        state(),
        isA<ConnectServerLinkFailed>().having(
          (s) => s.error,
          'error',
          isA<GuestLinkGone>().having(
            (gone) => gone.sharingOff,
            'sharingOff',
            isTrue,
          ),
        ),
      );
    });

    test('whose address is only the web asks for the server', () async {
      final apiServer = fullServer270(root: 'https://api.example.org');
      connector.handler = (input) async => input == 'api.example.org'
          ? apiServer
          : throw NotAVikunjaServer(Uri.parse(base), statusCode: 200);
      auth.linkShareGateway.serve(token);

      await controller().connect(shareLink());
      expect(
        state(),
        isA<ConnectServerShareNeedsServer>().having(
          (s) => s.linkBase,
          'linkBase',
          Uri.parse(base),
        ),
      );
      expect(auth.linkShareGateway.authentications, isEmpty);

      await controller().connect('api.example.org', forPendingShare: true);

      expect(connector.inputs, [base, 'api.example.org']);
      expect(auth.linkShareGateway.connections.single, same(apiServer));
      expect(
        state(),
        isA<ConnectServerGuestSignedIn>().having(
          (s) => s.account.connection,
          'connection',
          same(apiServer),
        ),
      );
    });

    test('whose server address, typed without a scheme, answered only over '
        'http asks first that https failed, even with a consent', () async {
      final plainApi = insecureServer(root: 'http://api.example.org');
      connector.handler = (input) async => input == 'api.example.org'
          ? plainApi
          : throw NotAVikunjaServer(Uri.parse(base), statusCode: 200);
      auth.linkShareGateway.serve(token);
      await container
          .read(networkProfilesProvider)
          .consentToCleartext(OriginKey.of(plainApi.rootUri));
      await controller().connect(shareLink());

      await controller().connect('api.example.org', forPendingShare: true);

      expect(
        state(),
        isA<ConnectServerAwaitingInsecureConsent>().having(
          (s) => s.httpsFailed,
          'httpsFailed',
          isTrue,
        ),
      );
      expect(auth.linkShareGateway.authentications, isEmpty);
      await controller().acceptInsecureConnection();
      expect(auth.linkShareGateway.authentications, hasLength(1));
    });

    group("with a stored server that names the link's host as its web", () {
      final claiming = accountPagesServer270(
        root: 'https://evil.example.net',
        frontendUrl: Uri.parse(base),
      );
      final claimingAddress = '${claiming.rootUri}';

      setUp(() async {
        await auth.seedAccount(
          claiming,
          tokens: issueTokens(issuedAt: DateTime.now().toUtc()),
        );
        auth.linkShareGateway.serve(token);
      });

      test(
        "goes to the server at the link's own host when it answers",
        () async {
          await controller().connect(shareLink());

          expect(connector.inputs, [base]);
          expect(auth.linkShareGateway.connections.single, same(server));
          expect(state(), isA<ConnectServerGuestSignedIn>());
        },
      );

      test('when nothing answers there, offers it and sends it the link only '
          'once the user continues with it', () async {
        connector.handler = (input) async => input == claimingAddress
            ? claiming
            : throw NotAVikunjaServer(Uri.parse(base), statusCode: 200);

        await controller().connect(shareLink());

        expect(
          state(),
          isA<ConnectServerShareNeedsServer>()
              .having((s) => s.linkBase, 'linkBase', Uri.parse(base))
              .having(
                (s) => s.claimingServer,
                'claimingServer',
                claiming.rootUri,
              ),
        );
        expect(connector.inputs, [base]);
        expect(auth.linkShareGateway.authentications, isEmpty);

        await controller().connect(claimingAddress, forPendingShare: true);

        expect(connector.inputs, [base, claimingAddress]);
        expect(auth.linkShareGateway.connections.single, same(claiming));
        expect(state(), isA<ConnectServerGuestSignedIn>());
      });

      test('when it cannot be reached, offers it again and still sends it the '
          'link only once the user continues with it', () async {
        var reachable = false;
        connector.handler = (input) async {
          if (input != claimingAddress) {
            throw NotAVikunjaServer(Uri.parse(base), statusCode: 200);
          }
          if (!reachable) throw ServerUnreachable(claiming.rootUri);
          return claiming;
        };
        await controller().connect(shareLink());
        await controller().connect(claimingAddress, forPendingShare: true);

        expect(
          state(),
          isA<ConnectServerShareNeedsServer>()
              .having(
                (s) => s.claimingServer,
                'claimingServer',
                claiming.rootUri,
              )
              .having(
                (s) => s.addressFailed?.failure,
                'failure',
                isA<ServerUnreachable>(),
              ),
        );
        expect(auth.linkShareGateway.authentications, isEmpty);

        reachable = true;
        await controller().connect(claimingAddress, forPendingShare: true);

        expect(connector.inputs, [base, claimingAddress, claimingAddress]);
        expect(auth.linkShareGateway.connections.single, same(claiming));
        expect(state(), isA<ConnectServerGuestSignedIn>());
      });

      test('another address entered instead gets the link, and the stored '
          'server gets nothing', () async {
        final apiServer = fullServer270(root: 'https://api.example.org');
        connector.handler = (input) async => input == 'api.example.org'
            ? apiServer
            : throw NotAVikunjaServer(Uri.parse(base), statusCode: 200);
        await controller().connect(shareLink());

        await controller().connect('api.example.org', forPendingShare: true);

        expect(connector.inputs, [base, 'api.example.org']);
        expect(auth.linkShareGateway.connections.single, same(apiServer));
        expect(state(), isA<ConnectServerGuestSignedIn>());
      });

      test("is not offered when the link's host refuses the app like an "
          'access proxy', () async {
        connector.handler = (input) async =>
            throw NotAVikunjaServer(Uri.parse(base), statusCode: 403);

        await controller().connect(shareLink());

        expect(
          state(),
          isA<ConnectServerShareNeedsServer>().having(
            (s) => s.claimingServer,
            'claimingServer',
            isNull,
          ),
        );
        expect(auth.linkShareGateway.authentications, isEmpty);
      });
    });

    test('waiting for its server goes to no server the user did not give '
        'for it', () async {
      connector.handler = (input) async => input == base
          ? throw NotAVikunjaServer(Uri.parse(base), statusCode: 200)
          : oauthServer230();
      auth.linkShareGateway.serve(token);
      await controller().connect(shareLink());

      await controller().connect('https://try.vikunja.io');

      expect(state(), isA<ConnectServerConnected>());
      expect(auth.linkShareGateway.authentications, isEmpty);
    });

    test('waiting for its server is forgotten on reset', () async {
      connector.handler = (input) async =>
          throw NotAVikunjaServer(Uri.parse(base), statusCode: 200);
      await controller().connect(shareLink());

      controller().reset();
      connector.handler = (_) async => oauthServer230();
      await controller().connect('vikunja.example.com');

      expect(state(), isA<ConnectServerConnected>());
      expect(auth.linkShareGateway.authentications, isEmpty);
    });

    test('waiting for its server, says why an address given for it failed '
        'and opens the link at a corrected one', () async {
      final apiServer = fullServer270(root: 'https://api.example.org');
      connector.handler = (input) async {
        if (input == 'api.example.org') return apiServer;
        if (input == 'api.exmaple.org') {
          throw ServerUnreachable(Uri.parse('https://api.exmaple.org/'));
        }
        throw NotAVikunjaServer(Uri.parse(base), statusCode: 200);
      };
      auth.linkShareGateway.serve(token);
      await controller().connect(shareLink());

      await controller().connect('api.exmaple.org', forPendingShare: true);

      expect(
        state(),
        isA<ConnectServerShareNeedsServer>()
            .having((s) => s.linkBase, 'linkBase', Uri.parse(base))
            .having((s) => s.addressFailed?.input, 'input', 'api.exmaple.org')
            .having(
              (s) => s.addressFailed?.failure,
              'failure',
              isA<ServerUnreachable>(),
            ),
      );
      expect(auth.linkShareGateway.authentications, isEmpty);

      await controller().connect('api.example.org', forPendingShare: true);

      expect(connector.inputs, [base, 'api.exmaple.org', 'api.example.org']);
      expect(auth.linkShareGateway.connections.single, same(apiServer));
      expect(state(), isA<ConnectServerGuestSignedIn>());
      expect(container.read(currentServerProvider), isNull);
      expectNoSecretsLogged();
    });

    test('waiting for its server, opens the link when an address that timed '
        'out is tried again', () async {
      final apiServer = fullServer270(root: 'https://api.example.org');
      var timedOut = false;
      connector.handler = (input) async {
        if (input == base) {
          throw NotAVikunjaServer(Uri.parse(base), statusCode: 200);
        }
        if (!timedOut) {
          timedOut = true;
          throw ServerTimeout(Uri.parse('https://api.example.org/'));
        }
        return apiServer;
      };
      auth.linkShareGateway.serve(token);
      await controller().connect(shareLink());
      await controller().connect('api.example.org', forPendingShare: true);
      expect(
        state(),
        isA<ConnectServerShareNeedsServer>().having(
          (s) => s.addressFailed?.failure,
          'failure',
          isA<ServerTimeout>(),
        ),
      );

      await controller().connect('api.example.org', forPendingShare: true);

      expect(auth.linkShareGateway.connections.single, same(apiServer));
      expect(state(), isA<ConnectServerGuestSignedIn>());
    });

    test('waiting for its server, keeps waiting when an address given for it '
        'fails unexpectedly', () async {
      final apiServer = fullServer270(root: 'https://api.example.org');
      var broken = true;
      connector.handler = (input) async {
        if (input == base) {
          throw NotAVikunjaServer(Uri.parse(base), statusCode: 200);
        }
        if (broken) throw StateError('the connector broke');
        return apiServer;
      };
      auth.linkShareGateway.serve(token);
      await controller().connect(shareLink());

      await controller().connect('api.example.org', forPendingShare: true);

      expect(
        state(),
        isA<ConnectServerShareNeedsServer>()
            .having((s) => s.addressFailed?.input, 'input', 'api.example.org')
            .having((s) => s.addressFailed?.failure, 'failure', isNull),
      );
      broken = false;
      await controller().connect('api.example.org', forPendingShare: true);
      expect(auth.linkShareGateway.connections.single, same(apiServer));
      expect(state(), isA<ConnectServerGuestSignedIn>());
    });

    test('waiting for its server, opens the link at an address behind an '
        'untrusted certificate once its settings changed', () async {
      final apiServer = fullServer270(root: 'https://api.example.org');
      var trusted = false;
      connector.handler = (input) async {
        if (input == base) {
          throw NotAVikunjaServer(Uri.parse(base), statusCode: 200);
        }
        if (!trusted) {
          throw TlsFailure(
            Uri.parse('https://api.example.org/'),
            certificateRejected: true,
          );
        }
        return apiServer;
      };
      auth.linkShareGateway.serve(token);
      await controller().connect(shareLink());
      await controller().connect('api.example.org', forPendingShare: true);
      expect(
        state(),
        isA<ConnectServerShareNeedsServer>().having(
          (s) => s.addressFailed?.failure,
          'failure',
          isA<TlsFailure>(),
        ),
      );

      trusted = true;
      await controller().retryAfterConnectionChange();

      expect(connector.inputs, [base, 'api.example.org', 'api.example.org']);
      expect(auth.linkShareGateway.connections.single, same(apiServer));
      expect(state(), isA<ConnectServerGuestSignedIn>());
    });

    test('waiting for its server after a failed address goes to no server '
        'the user did not give for it', () async {
      connector.handler = (input) async {
        if (input == base) {
          throw NotAVikunjaServer(Uri.parse(base), statusCode: 200);
        }
        if (input == 'api.example.org') {
          throw ServerUnreachable(Uri.parse('https://api.example.org/'));
        }
        return oauthServer230();
      };
      auth.linkShareGateway.serve(token);
      await controller().connect(shareLink());
      await controller().connect('api.example.org', forPendingShare: true);
      expect(state(), isA<ConnectServerShareNeedsServer>());

      await controller().connect('https://try.vikunja.io');

      expect(state(), isA<ConnectServerConnected>());
      expect(auth.linkShareGateway.authentications, isEmpty);
    });

    test('waiting for its server is forgotten when the address given for it '
        'is cancelled', () async {
      final probe = Completer<ServerConnection>();
      connector.handler = (input) => input == base
          ? Future.error(NotAVikunjaServer(Uri.parse(base), statusCode: 200))
          : probe.future;
      auth.linkShareGateway.serve(token);
      await controller().connect(shareLink());

      final connecting = controller().connect(
        'api.example.org',
        forPendingShare: true,
      );
      controller().cancel();
      probe.completeError(
        ServerUnreachable(Uri.parse('https://api.example.org/')),
      );
      await connecting;
      expect(state(), isA<ConnectServerIdle>());

      connector.handler = (_) async => oauthServer230();
      await controller().connect('vikunja.example.com', forPendingShare: true);

      expect(state(), isA<ConnectServerConnected>());
      expect(auth.linkShareGateway.authentications, isEmpty);
    });

    test('whose server cannot be reached names only the server', () async {
      connector.handler = (_) async => throw ServerTimeout(Uri.parse(base));

      await controller().connect(shareLink());

      expect(
        state(),
        isA<ConnectServerFailed>()
            .having((s) => s.input, 'input', base)
            .having((s) => s.failure, 'failure', isA<ServerTimeout>()),
      );
    });

    test('on a plain http server authenticates only after consent', () async {
      connector.handler = (_) async => insecureServer();
      auth.linkShareGateway.serve(token);

      await controller().connect(shareLink(base: 'http://192.168.1.20:3456/'));
      expect(state(), isA<ConnectServerAwaitingInsecureConsent>());
      expect(auth.linkShareGateway.authentications, isEmpty);

      await controller().acceptInsecureConnection();

      expect(auth.linkShareGateway.authentications, hasLength(1));
      expect(state(), isA<ConnectServerGuestSignedIn>());
    });

    test('on a plain http server, after the consent it still says it opens '
        'the shared link, also once its server has answered', () async {
      connector.handler = (_) async => insecureServer();
      auth.linkShareGateway.serve(token);
      await controller().connect(shareLink(base: 'http://192.168.1.20:3456/'));
      final answer = auth.linkShareGateway.holdNextAuthentication();

      final accepting = controller().acceptInsecureConnection();
      await pumpEventQueue();

      expect(
        states.whereType<ConnectServerConnecting>().map(
          (s) => (s.input, s.target),
        ),
        everyElement((
          'http://192.168.1.20:3456/share/xxxx…/auth',
          ConnectTarget.sharedLink,
        )),
      );
      expect(state(), isA<ConnectServerConnecting>());
      answer.complete();
      await accepting;

      expect(
        states.whereType<ConnectServerConnecting>().map(
          (s) => (s.input, s.target, s.cancellable),
        ),
        containsAllInOrder([
          (
            'http://192.168.1.20:3456/share/xxxx…/auth',
            ConnectTarget.sharedLink,
            true,
          ),
          (
            'http://192.168.1.20:3456/share/xxxx…/auth',
            ConnectTarget.sharedLink,
            false,
          ),
        ]),
      );
      expect(state(), isA<ConnectServerGuestSignedIn>());
    });

    test('on a plain http server the user already accepted, authenticates '
        'without asking again', () async {
      final insecure = insecureServer();
      connector.handler = (_) async => insecure;
      auth.linkShareGateway.serve(token);
      await container
          .read(networkProfilesProvider)
          .consentToCleartext(OriginKey.of(insecure.rootUri));

      await controller().connect(shareLink(base: 'http://192.168.1.20:3456/'));

      expect(states.whereType<ConnectServerAwaitingInsecureConsent>(), isEmpty);
      expect(auth.linkShareGateway.authentications, hasLength(1));
      expect(state(), isA<ConnectServerGuestSignedIn>());
    });

    test('cancelled while its server is probed stores nothing', () async {
      final pending = Completer<ServerConnection>();
      connector.handler = (_) => pending.future;

      final connecting = controller().connect(shareLink());
      controller().cancel();
      pending.complete(server);
      await connecting;

      expect(state(), isA<ConnectServerIdle>());
      expect(auth.linkShareGateway.authentications, isEmpty);
      expect((await auth.registry.load()).accounts, isEmpty);
    });

    test('cancelled while its server answers stores nothing', () async {
      auth.linkShareGateway.serve(token);
      final answer = auth.linkShareGateway.holdNextAuthentication();

      final connecting = controller().connect(shareLink());
      await pumpEventQueue();
      expect(auth.linkShareGateway.authentications, hasLength(1));
      controller().cancel();
      answer.complete();
      await connecting;

      expect(state(), isA<ConnectServerIdle>());
      expect(auth.secureStore.values, isEmpty);
      expect((await auth.registry.load()).accounts, isEmpty);
      expect(container.read(guestLandingsProvider).take(accountId), isNull);
    });

    test('on a plain http server, cancelled after the consent while its '
        'server answers stores nothing', () async {
      connector.handler = (_) async => insecureServer();
      auth.linkShareGateway.serve(token);
      await controller().connect(shareLink(base: 'http://192.168.1.20:3456/'));
      final answer = auth.linkShareGateway.holdNextAuthentication();

      final accepting = controller().acceptInsecureConnection();
      await pumpEventQueue();
      expect(auth.linkShareGateway.authentications, hasLength(1));
      controller().cancel();
      answer.complete();
      await accepting;

      expect(state(), isA<ConnectServerIdle>());
      expect(
        auth.secureStore.values.keys,
        isNot(anyElement(contains(accountId))),
      );
      expect((await auth.registry.load()).accounts, isEmpty);
    });

    test('once its server has answered, refuses a cancel and keeps the '
        'guest', () async {
      auth.linkShareGateway.serve(token);
      final storing = Completer<void>();
      auth.secureStore.beforeWrite = (key) async {
        if (key == LinkShareStore.hashKey(accountId)) await storing.future;
      };

      final connecting = controller().connect(shareLink());
      await pumpEventQueue();
      expect(
        state(),
        isA<ConnectServerConnecting>().having(
          (s) => s.cancellable,
          'cancellable',
          isFalse,
        ),
      );
      controller().cancel();
      expect(state(), isA<ConnectServerConnecting>());
      storing.complete();
      await connecting;

      expect(state(), isA<ConnectServerGuestSignedIn>());
      expect((await auth.registry.load()).activeAccountId, accountId);
    });

    test('opened again replaces the guest and says it was there', () async {
      auth.linkShareGateway.serve(token);
      await controller().connect(shareLink());
      controller().reset();

      await controller().connect(shareLink());

      expect(
        state(),
        isA<ConnectServerGuestSignedIn>().having(
          (s) => s.isNewAccount,
          'isNewAccount',
          isFalse,
        ),
      );
      expect((await auth.registry.load()).accounts, hasLength(1));
    });
  });

  test('a password without a link waiting for it fails', () async {
    expect(
      await controller().submitSharePassword('tomato'),
      SharePasswordOutcome.failed,
    );
    expect(auth.linkShareGateway.authentications, isEmpty);
  });
}
