import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vikunja_api/vikunja_api.dart';
import 'package:vikunja_domain/vikunja_domain.dart';

import '../helpers/fake_http_adapter.dart';
import '../helpers/jwt.dart';
import '../helpers/link_share_fixtures.dart';
import '../helpers/server_connection.dart';

// The answers were captured by tool/capture_link_share_fixtures.dart: the
// owner (445) shared project 1384 by the read link 87 ("Fixture guest") and
// the write link 88 with a password and no name, then deleted link 87.
final String _hash = 'Ab3' * 13 + 'z';
const _password = 'correct horse';

FakeRoute _captured(String name) => linkShareFixture('${name}_2.7.0');

LinkShareAuthClient _client(Dio dio, String version) =>
    LinkShareAuthClient(dio, testConnection(hasV2: version == 'v2'));

String _api(String version) => '$testServerRoot/api/$version';

Matcher _gone(int? code) =>
    isA<LinkShareGone>().having((f) => f.code, 'code', code);

final Matcher _routeAbsent = isA<NotFound>().having(
  (f) => f.code,
  'code',
  isNull,
);
final Matcher _unexpected401 = isA<UnexpectedResponse>().having(
  (f) => f.statusCode,
  'status',
  401,
);

// A reverse proxy's own answers while the server is away, such as Traefik's
// 404 for a missing backend, a gateway's JSON or an access gate's sign-in
// page: only Vikunja's own answer means the link is gone (decision log:
// Accounts and sign-in).
final List<(String, FakeRoute, Matcher)> _proxyPages = [
  (
    'plain-text 404',
    plainText('404 page not found\n', status: 404),
    _routeAbsent,
  ),
  (
    'HTML 404',
    html('<html><title>404 Not Found</title></html>', status: 404),
    _routeAbsent,
  ),
  ('404 without a body', status(404), _routeAbsent),
  ('plain-text 401', plainText('Unauthorized\n', status: 401), _unexpected401),
  (
    'HTML 401',
    html('<html><title>Sign in</title></html>', status: 401),
    _unexpected401,
  ),
  ('401 without a body', status(401), _unexpected401),
  (
    'JSON 404',
    json({'message': 'no Route matched with those values'}, status: 404),
    _routeAbsent,
  ),
  ('JSON 401', json({'message': 'Unauthorized'}, status: 401), _unexpected401),
  (
    'problem+json 401',
    json({
      r'$schema': 'https://gate.example/schemas/ErrorModel.json',
      'title': 'Unauthorized',
      'status': 401,
      'detail': 'Sign in first',
    }, status: 401),
    _unexpected401,
  ),
];

// Echo's own 404 for a missing route, which Vikunja sends for the sign-in
// with link sharing off, and a proxy may send too.
final FakeRoute _routeNotFound = json({'message': 'Not Found'}, status: 404);

void main() {
  for (final version in ['v1', 'v2']) {
    group('$version authenticate', () {
      final url = '${_api(version)}/shares/$_hash/auth';

      test('an open link: its token, project, permission and name', () async {
        final dio = fakeDio({url: _captured('${version}_auth_open')});

        final auth = await _client(dio, version).authenticate(_hash);

        final request = adapterOf(dio).requests.single;
        expect(request.method, 'POST');
        expect(request.uri.toString(), url);
        expect(request.headers.containsKey('Authorization'), isFalse);
        expect(request.followRedirects, isFalse);
        expect(adapterOf(dio).decodedBodies, [<String, Object?>{}]);
        expect(auth.token.jwt, recordedToken('${version}_auth_open_2.7.0'));
        expect(auth.shareId, 87);
        expect(auth.projectId, 1384);
        expect(auth.permission, Permission.read);
        expect(auth.name, 'Fixture guest');
        expect(auth.token.claims.projectId, 1384);
      });

      test('a password link with its password; no name is null', () async {
        final dio = fakeDio({url: _captured('${version}_auth_password')});

        final auth = await _client(
          dio,
          version,
        ).authenticate(_hash, password: _password);

        expect(adapterOf(dio).decodedBodies, [
          {'password': _password},
        ]);
        expect(auth.shareId, 88);
        expect(auth.permission, Permission.write);
        expect(auth.name, isNull);
      });

      test('an empty password is not sent', () async {
        final dio = fakeDio({url: _captured('${version}_auth_open')});

        await _client(dio, version).authenticate(_hash, password: '');

        expect(adapterOf(dio).decodedBodies, [<String, Object?>{}]);
      });

      test('a password missing is 412 code 13001', () async {
        final dio = fakeDio({
          url: _captured('${version}_auth_password_missing'),
        });

        await expectLater(
          _client(dio, version).authenticate(_hash),
          throwsA(
            isA<DomainError>()
                .having((f) => f.statusCode, 'status', 412)
                .having((f) => f.code, 'code', 13001),
          ),
        );
      });

      test('a wrong password is a Forbidden code 13002', () async {
        final dio = fakeDio({url: _captured('${version}_auth_password_wrong')});

        await expectLater(
          _client(dio, version).authenticate(_hash, password: 'nope'),
          throwsA(isA<Forbidden>().having((f) => f.code, 'code', 13002)),
        );
      });

      test('an unknown or deleted link is gone (3006)', () async {
        final dio = fakeDio({url: _captured('${version}_auth_unknown')});

        await expectLater(
          _client(dio, version).authenticate(_hash),
          throwsA(_gone(3006)),
        );
      });

      test('without the route (link sharing off) it is gone too, once /info '
          'says link sharing is off', () async {
        final dio = fakeDio({
          url: linkShareFixture('${version}_auth_link_sharing_off_2.8.0'),
          '${_api(version)}/info': linkShareFixture(
            '${version}_info_link_sharing_off_2.8.0',
          ),
        });

        await expectLater(
          _client(dio, version).authenticate(_hash),
          throwsA(_gone(null)),
        );
        expect(adapterOf(dio).requestedUrls, [url, '${_api(version)}/info']);
      });

      test("Echo's 404 is no gone link while /info says link sharing is on "
          'or is not answered', () async {
        for (final info in <FakeRoute?>[
          fixture('info_${version}_2.8.0.json'),
          _routeNotFound,
          plainText('404 page not found\n', status: 404),
          null,
        ]) {
          final dio = fakeDio({
            url: _routeNotFound,
            '${_api(version)}/info': ?info,
          });

          await expectLater(
            _client(dio, version).authenticate(_hash),
            throwsA(_routeAbsent),
          );
          expect(adapterOf(dio).requestedUrls, [url, '${_api(version)}/info']);
        }
      });

      test("a 401, even v2's own, is no gone link", () async {
        final dio = fakeDio({
          url: linkShareFixture('v2_renew_share_gone_2.8.0'),
        });

        await expectLater(
          _client(dio, version).authenticate(_hash),
          throwsA(_unexpected401),
        );
      });

      for (final (what, page, failure) in _proxyPages) {
        test("a proxy's $what is no gone link", () async {
          final dio = fakeDio({url: page});

          await expectLater(
            _client(dio, version).authenticate(_hash),
            throwsA(failure),
          );
        });
      }

      test('the shared limit is RateLimited with its wait', () async {
        final dio = fakeDio({url: errorFixture('v1_429_oauth_token_2.7.0')});

        await expectLater(
          _client(dio, version).authenticate(_hash),
          throwsA(
            isA<RateLimited>().having(
              (f) => f.retryAfter,
              'retryAfter',
              const Duration(seconds: 60),
            ),
          ),
        );
      });
    });
  }

  group('authenticate answers', () {
    final url = '${_api('v2')}/shares/$_hash/auth';

    test('the hash is escaped as a path segment', () async {
      final dio = fakeDio({
        '${_api('v2')}/shares/a%2Fb/auth': _captured('v2_auth_open'),
      });

      await _client(dio, 'v2').authenticate('a/b');

      expect(adapterOf(dio).requests, hasLength(1));
    });

    test('a token that is not a link share token is unexpected', () async {
      final dio = fakeDio({
        url: json({'token': fakeJwt(), 'project_id': 3, 'permission': 0}),
      });

      await expectLater(
        _client(dio, 'v2').authenticate(_hash),
        throwsA(isA<UnexpectedResponse>()),
      );
    });

    test('project and permission fall back to the token', () async {
      final dio = fakeDio({
        url: json({
          'token': fakeLinkShareJwt(id: 4, projectId: 6, permission: 2),
        }),
      });

      final auth = await _client(dio, 'v2').authenticate(_hash);

      expect(auth.shareId, 4);
      expect(auth.projectId, 6);
      expect(auth.permission, Permission.admin);
      expect(auth.name, isNull);
    });

    test('no connection is a NetworkFailure', () async {
      final dio = fakeDio({});

      await expectLater(
        _client(dio, 'v2').authenticate(_hash),
        throwsA(isA<NetworkFailure>()),
      );
    });

    test('a cancelled request stays a DioException', () async {
      final dio = fakeDio({
        url: failsWith(
          (request) => DioException.requestCancelled(
            requestOptions: request,
            reason: 'gone',
          ),
        ),
      });

      await expectLater(
        _client(dio, 'v2').authenticate(_hash),
        throwsA(isA<DioException>()),
      );
    });

    test('toString names neither token nor name', () async {
      final dio = fakeDio({url: _captured('v2_auth_open')});

      final auth = await _client(dio, 'v2').authenticate(_hash);

      expect('$auth', 'LinkShareAuth(share: 87, project: 1384, read)');
      expect('${auth.token}', isNot(contains(auth.token.jwt)));
      expect('${auth.token}', startsWith('LinkShareToken(share: 87, '));
    });
  });

  for (final version in ['v1', 'v2']) {
    group('$version renew', () {
      final url = '${_api(version)}/user/token';
      final current = fakeLinkShareJwt(id: 87, projectId: 1384, permission: 0);

      test('a new token for the same link, with the old as bearer', () async {
        final dio = fakeDio({url: _captured('${version}_renew')});

        final renewed = await _client(dio, version).renew(current);

        final request = adapterOf(dio).requests.single;
        expect(request.method, 'POST');
        expect(request.headers['Authorization'], 'Bearer $current');
        expect(request.followRedirects, isFalse);
        expect(adapterOf(dio).requestBodies, [isNull]);
        expect(renewed.jwt, recordedToken('${version}_renew_2.7.0'));
        expect(renewed.claims.shareId, 87);
        expect(renewed.claims.projectId, 1384);
      });

      test('an expired token is rejected (401 code 11)', () async {
        final dio = fakeDio({url: _captured('${version}_renew_not_a_jwt')});

        await expectLater(
          _client(dio, version).renew(current),
          throwsA(isA<TokenRejected>()),
        );
      });

      test('a deleted link is gone', () async {
        final dio = fakeDio({url: _captured('${version}_renew_share_gone')});

        await expectLater(
          _client(dio, version).renew(current),
          throwsA(_gone(version == 'v1' ? 3006 : null)),
        );
      });

      for (final (what, page, failure) in _proxyPages) {
        test("a proxy's $what is no gone link", () async {
          final dio = fakeDio({url: page});

          await expectLater(
            _client(dio, version).renew(current),
            throwsA(failure),
          );
        });
      }

      test("Echo's 404 is no gone link: the renewal's route is always "
          'there', () async {
        final dio = fakeDio({url: _routeNotFound});

        await expectLater(
          _client(dio, version).renew(current),
          throwsA(_routeAbsent),
        );
        expect(adapterOf(dio).requests, hasLength(1));
      });

      test("a user's token is refused with a 400", () async {
        final dio = fakeDio({url: _captured('${version}_renew_user_token')});

        await expectLater(
          _client(dio, version).renew(fakeJwt()),
          throwsA(
            isA<UnexpectedResponse>().having(
              (f) => f.statusCode,
              'status',
              400,
            ),
          ),
        );
      });
    });
  }

  group('every release from 2.3.0, as captured', () {
    void expectAllReleases(List<LinkShareCapture> captures) =>
        expect(capturedOn(captures), containsAll(goneCaptures));

    test('a deleted link is gone (3006)', () async {
      final captures = linkShareCaptures('auth', 'share_gone');
      expectAllReleases(captures);
      for (final (:name, :api, release: _) in captures) {
        final dio = fakeDio({
          '${_api(api)}/shares/$_hash/auth': linkShareFixture(name),
        });

        await expectLater(
          _client(dio, api).authenticate(_hash),
          throwsA(_gone(3006)),
          reason: name,
        );
      }
    });

    test('with link sharing off the sign-in is gone, as /info says '
        'so', () async {
      final captures = linkShareCaptures('auth', 'link_sharing_off');
      expectAllReleases(captures);
      for (final (:name, :api, :release) in captures) {
        final dio = fakeDio({
          '${_api(api)}/shares/$_hash/auth': linkShareFixture(name),
          '${_api(api)}/info': linkShareFixture(
            '${api}_info_link_sharing_off_$release',
          ),
        });

        await expectLater(
          _client(dio, api).authenticate(_hash),
          throwsA(_gone(null)),
          reason: name,
        );
      }
    });

    test("a deleted link's token is gone at the renewal", () async {
      final captures = linkShareCaptures('renew', 'share_gone');
      expectAllReleases(captures);
      for (final (:name, :api, release: _) in captures) {
        final dio = fakeDio({
          '${_api(api)}/user/token': linkShareFixture(name),
        });

        await expectLater(
          _client(dio, api).renew(fakeLinkShareJwt()),
          throwsA(_gone(api == 'v1' ? 3006 : null)),
          reason: name,
        );
      }
    });

    test('with link sharing off v1 still renews, and v2 is gone', () async {
      final captures = linkShareCaptures('renew', 'link_sharing_off');
      expectAllReleases(captures);
      for (final (:name, :api, release: _) in captures) {
        final dio = fakeDio({
          '${_api(api)}/user/token': linkShareFixture(name),
        });
        final renewal = _client(dio, api).renew(fakeLinkShareJwt());

        if (api == 'v1') {
          expect((await renewal).jwt, recordedToken(name), reason: name);
        } else {
          await expectLater(renewal, throwsA(_gone(null)), reason: name);
        }
      }
    });
  });

  test("v1 from 2.9 answers a live link's renewal with 404 code 3006 too, "
      'so there it is no gone link', () async {
    final answer = json({
      'code': 3006,
      'message': 'The project share does not exist.',
    }, status: 404);
    Future<LinkShareToken> renewOn(ServerConnection connection) =>
        LinkShareAuthClient(
          fakeDio({'${_api('v1')}/user/token': answer}),
          connection,
        ).renew(fakeLinkShareJwt());

    await expectLater(
      renewOn(
        testConnection(hasV2: false, version: const ServerVersion(2, 9, 1)),
      ),
      throwsA(isA<NotFound>().having((f) => f.code, 'code', 3006)),
    );
    await expectLater(
      renewOn(
        testConnection(hasV2: false, version: const ServerVersion(2, 8, 0)),
      ),
      throwsA(_gone(3006)),
    );
  });

  test("a v1 renewal's 404 code 3006 on a server stored as older than 2.9 "
      'reads /info again, and is no gone link once it says 2.9', () async {
    Future<LinkShareToken> renewWithInfo(String version) => LinkShareAuthClient(
      fakeDio({
        '${_api('v1')}/user/token': json({
          'code': 3006,
          'message': 'The project share does not exist.',
        }, status: 404),
        '${_api('v1')}/info': json({'version': version}),
      }),
      testConnection(hasV2: false, version: const ServerVersion(2, 8, 0)),
    ).renew(fakeLinkShareJwt());

    await expectLater(
      renewWithInfo('v2.9.1'),
      throwsA(isA<NotFound>().having((f) => f.code, 'code', 3006)),
    );
    await expectLater(renewWithInfo('v2.8.0'), throwsA(_gone(3006)));
  });

  test('v1 renew answered 13003 is gone too', () async {
    final dio = fakeDio({
      '${_api('v1')}/user/token': _captured('v1_projects_share_gone'),
    });

    await expectLater(
      _client(dio, 'v1').renew(fakeLinkShareJwt()),
      throwsA(_gone(13003)),
    );
  });

  test('the request never follows a redirect', () async {
    final dio = fakeDio({
      '${_api('v2')}/user/token': redirect('https://elsewhere.example/'),
    });

    await expectLater(
      _client(dio, 'v2').renew(fakeLinkShareJwt()),
      throwsA(isA<VikunjaFailure>()),
    );
    expect(adapterOf(dio).requests, hasLength(1));
  });

  test('a timeout applies to sending and receiving', () async {
    final dio = fakeDio({
      '${_api('v2')}/user/token': failsWith(
        (request) => DioException.receiveTimeout(
          timeout: request.receiveTimeout!,
          requestOptions: request,
        ),
      ),
    });
    final client = LinkShareAuthClient(
      dio,
      testConnection(),
      timeout: const Duration(seconds: 3),
    );

    await expectLater(
      client.renew(fakeLinkShareJwt()),
      throwsA(
        isA<NetworkFailure>().having(
          (f) => f.problem,
          'problem',
          NetworkProblem.timeout,
        ),
      ),
    );
    final request = adapterOf(dio).requests.single;
    expect(request.sendTimeout, const Duration(seconds: 3));
    expect(request.receiveTimeout, const Duration(seconds: 3));
  });

  test('a SocketException is unreachable', () async {
    final dio = fakeDio({
      '${_api('v2')}/user/token': throwing(const SocketException('down')),
    });

    await expectLater(
      _client(dio, 'v2').renew(fakeLinkShareJwt()),
      throwsA(isA<NetworkFailure>()),
    );
  });
}
