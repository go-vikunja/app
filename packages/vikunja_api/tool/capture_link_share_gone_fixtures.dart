// Records what a link share guest gets once its share is gone into
// test/fixtures/link_share, for the gone-share rule (decision log: Accounts
// and sign-in). Two runs against one server whose database survives a
// restart (test_servers/docker-compose.yaml keeps it in a tmpfs, so give the
// server a volume for this):
//   dart run tool/capture_link_share_gone_fixtures.dart deleted <root> <version> <state file>
//   (restart the server with VIKUNJA_SERVICE_ENABLELINKSHARING=false)
//   dart run tool/capture_link_share_gone_fixtures.dart off <root> <version> <state file>
// `deleted`: a throwaway owner shares a project by two read links, a guest
// signs in with each, and the owner deletes the first link. Recorded on
// every API version the server has, for the first guest: the project list,
// `GET /user` (the session check), the renewal and the sign-in with the
// deleted link. The state file, outside the repository, keeps the second
// guest's link and token and the owner's token for `off`, which records
// `/info` and the same four for the second guest with link sharing turned
// off, then deletes the project and the state file.
//
// No file may hold a secret: hashes become 40 `x`, every JWT the placeholder
// `eyJ_placeholder_not_a_jwt` (a token's claims are kept beside the body as
// `token_claims`, with the hash claim replaced), and the owner is renamed.
// The tool fails before writing a file that still holds one. Sign-in,
// registration and the link share sign-in share a limit of 10 requests per
// minute and IP, so those are spaced by 7 s and wait out a 429.
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:dio/dio.dart';

const _jwtPlaceholder = 'eyJ_placeholder_not_a_jwt';
const _unauthenticatedSpacing = Duration(seconds: 7);
final String _fakeHash = 'x' * 40;
final _jwtPattern = RegExp(
  r'eyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+',
);
const _keptHeaders = ['content-type', 'retry-after'];

Future<void> main(List<String> args) async {
  if (args.length != 4 || !const {'deleted', 'off'}.contains(args[0])) {
    stderr.writeln(
      'usage: capture_link_share_gone_fixtures.dart deleted|off <root> '
      '<version> <state file>',
    );
    exitCode = 64;
    return;
  }
  final [mode, root, serverVersion, statePath] = args;
  final dio = Dio(
    BaseOptions(
      baseUrl: root,
      headers: {'User-Agent': 'Vikunja app fixture capture'},
      responseType: ResponseType.plain,
      validateStatus: (_) => true,
    ),
  );
  try {
    final hasV2 = (await dio.get<String>('/api/v2/info')).statusCode == 200;
    final versions = ['v1', if (hasV2) 'v2'];
    if (mode == 'deleted') {
      await _deleted(dio, serverVersion, versions, File(statePath));
    } else {
      await _off(dio, serverVersion, versions, File(statePath));
    }
  } finally {
    dio.close(force: true);
  }
}

Future<void> _deleted(
  Dio dio,
  String serverVersion,
  List<String> versions,
  File state,
) async {
  final spacer = _Spacer();
  final owner = await _register(dio, spacer);
  final project = await _owned(
    dio,
    owner.jwt,
    'PUT',
    '/api/v1/projects',
    body: {'title': 'Fixture shared project'},
  );
  final projectId = project['id']! as int;
  Future<Map<String, Object?>> share() => _owned(
    dio,
    owner.jwt,
    'PUT',
    '/api/v1/projects/$projectId/shares',
    body: {'permission': 0},
  );
  final deleted = await share();
  final kept = await share();
  final deletedHash = deleted['hash']! as String;
  final keptHash = kept['hash']! as String;
  final deletedToken = await _signIn(dio, spacer, deletedHash);
  final keptToken = await _signIn(dio, spacer, keptHash);
  final capture = _Capture(
    dio,
    spacer,
    serverVersion,
    secrets: {
      owner.password,
      owner.jwt,
      deletedHash,
      keptHash,
      deletedToken,
      keptToken,
    },
    renames: {owner.username: 'fixtureowner'},
  );

  await _owned(
    dio,
    owner.jwt,
    'DELETE',
    '/api/v1/projects/$projectId/shares/${deleted['id']}',
  );
  for (final version in versions) {
    await capture.guest(version, 'share_gone', deletedHash, deletedToken);
  }
  await state.writeAsString(
    jsonEncode({
      'owner': owner.jwt,
      'owner_name': owner.username,
      'project': projectId,
      'hash': keptHash,
      'token': keptToken,
    }),
  );
  stdout.writeln(
    'Restart the server with VIKUNJA_SERVICE_ENABLELINKSHARING=false and '
    'run this again with `off`.',
  );
}

Future<void> _off(
  Dio dio,
  String serverVersion,
  List<String> versions,
  File state,
) async {
  final saved = jsonDecode(await state.readAsString()) as Map<String, Object?>;
  final ownerJwt = saved['owner']! as String;
  final hash = saved['hash']! as String;
  final token = saved['token']! as String;
  final info = _decode((await dio.get<String>('/api/v1/info')).data ?? '');
  if (info?['link_sharing_enabled'] != false) {
    throw StateError('the server still has link sharing on');
  }
  final capture = _Capture(
    dio,
    _Spacer(),
    serverVersion,
    secrets: {ownerJwt, hash, token},
    renames: {saved['owner_name']! as String: 'fixtureowner'},
  );
  try {
    for (final version in versions) {
      await capture.info(version, 'link_sharing_off');
      await capture.guest(version, 'link_sharing_off', hash, token);
    }
  } finally {
    await _owned(
      dio,
      ownerJwt,
      'DELETE',
      '/api/v1/projects/${saved['project']}',
    );
    await state.delete();
  }
}

final class _Capture {
  new(
    this._dio,
    this._spacer,
    this._serverVersion, {
    required this._secrets,
    required this._renames,
  });

  final Dio _dio;
  final _Spacer _spacer;
  final String _serverVersion;
  final Set<String> _secrets;
  final Map<String, String> _renames;

  Future<void> info(String version, String situation) =>
      _record('${version}_info_$situation', 'GET', '/api/$version/info');

  /// The guest's project list, `GET /user`, renewal and sign-in with its
  /// link, as `<version>_<request>_<situation>`.
  Future<void> guest(
    String version,
    String situation,
    String hash,
    String token,
  ) async {
    await _record(
      '${version}_projects_$situation',
      'GET',
      '/api/$version/projects',
      bearer: token,
    );
    await _record(
      '${version}_user_$situation',
      'GET',
      '/api/$version/user',
      bearer: token,
    );
    await _record(
      '${version}_renew_$situation',
      'POST',
      '/api/$version/user/token',
      bearer: token,
    );
    await _spacer.wait();
    await _record(
      '${version}_auth_$situation',
      'POST',
      '/api/$version/shares/$hash/auth',
      body: const {},
    );
  }

  Future<void> _record(
    String name,
    String method,
    String path, {
    Map<String, Object?>? body,
    String? bearer,
  }) async {
    final response = await _send(
      _dio,
      method,
      path,
      body: body,
      bearer: bearer,
      retryServerErrors: false,
    );
    final target = File(
      'test/fixtures/link_share/${name}_$_serverVersion.json',
    );
    await target.parent.create(recursive: true);
    final data = response.data ?? '';
    final record = {
      'server': _serverVersion,
      'request': _scrub('$method $path'),
      'sent': ?body,
      'status': response.statusCode,
      'headers': {
        for (final header in _keptHeaders)
          header: ?response.headers.value(header),
      },
      'body': _scrub(data),
      'token_claims': ?_claimsOf(data),
    };
    await target.writeAsString(
      '${const JsonEncoder.withIndent('  ').convert(record)}\n',
    );
    stdout.writeln('wrote ${target.path} (${response.statusCode})');
  }

  /// The claims of a token in [body], the hash claim replaced; the token
  /// itself becomes a secret.
  Map<String, Object?>? _claimsOf(String body) {
    final jwt = switch (_decode(body)) {
      {'token': final String jwt} => jwt,
      _ => null,
    };
    if (jwt == null) return null;
    _secrets.add(jwt);
    final payload = jsonDecode(
      utf8.decode(base64Url.decode(base64Url.normalize(jwt.split('.')[1]))),
    ) as Map<String, Object?>;
    return {
      for (final MapEntry(:key, :value) in payload.entries)
        key: key == 'hash' ? _fakeHash : value,
    };
  }

  String _scrub(String text) {
    var scrubbed = text;
    for (final MapEntry(:key, :value) in _renames.entries) {
      scrubbed = scrubbed
          .replaceAll('$key@example.com', '$value@example.invalid')
          .replaceAll(key, value);
    }
    for (final hash in _secrets.where((secret) => secret.length == 40)) {
      scrubbed = scrubbed.replaceAll(hash, _fakeHash);
    }
    scrubbed = scrubbed.replaceAll(_jwtPattern, _jwtPlaceholder);
    final leaks =
        scrubbed.contains('@example.com') ||
        _secrets.any(scrubbed.contains) ||
        scrubbed.replaceAll(_jwtPlaceholder, '').contains('eyJ');
    if (leaks) throw StateError('a capture leaks a secret or an email');
    return scrubbed;
  }
}

typedef _User = ({String username, String password, String jwt});

final class _Spacer {
  DateTime? _last;

  Future<void> wait() async {
    final last = _last;
    if (last != null) {
      final left = _unauthenticatedSpacing - DateTime.now().difference(last);
      if (left > Duration.zero) await Future<void>.delayed(left);
    }
    _last = DateTime.now();
  }
}

Future<_User> _register(Dio dio, _Spacer spacer) async {
  final suffix = Random.secure().nextInt(1 << 32).toRadixString(16);
  final username = 'lsowner$suffix';
  final password = 'password-$suffix-${_randomWord(10)}';
  await spacer.wait();
  await _unauthenticated(
    () => dio.post<String>(
      '/api/v1/register',
      data: {
        'username': username,
        'email': '$username@example.com',
        'password': password,
      },
    ),
  );
  await spacer.wait();
  final login = await _unauthenticated(
    () => dio.post<String>(
      '/api/v1/login',
      data: {'username': username, 'password': password},
    ),
  );
  return (
    username: username,
    password: password,
    jwt: _decode(login.data!)!['token']! as String,
  );
}

Future<String> _signIn(Dio dio, _Spacer spacer, String hash) async {
  await spacer.wait();
  final response = await _unauthenticated(
    () => dio.post<String>('/api/v1/shares/$hash/auth', data: const {}),
  );
  return _decode(response.data!)!['token']! as String;
}

Future<Map<String, Object?>> _owned(
  Dio dio,
  String jwt,
  String method,
  String path, {
  Map<String, Object?>? body,
}) async {
  final response = await _send(dio, method, path, body: body, bearer: jwt);
  if (response.statusCode! >= 300) {
    throw StateError('$method $path: ${response.statusCode}');
  }
  return _decode(response.data ?? '{}') ?? const {};
}

Future<Response<String>> _unauthenticated(
  Future<Response<String>> Function() call,
) async {
  for (var attempt = 1; ; attempt++) {
    final response = await call();
    if (response.statusCode == 429 && attempt < 8) {
      await _waitOut(response);
      continue;
    }
    if (response.statusCode! >= 300) {
      throw StateError('unauthenticated call: ${response.statusCode}');
    }
    return response;
  }
}

Future<Response<String>> _send(
  Dio dio,
  String method,
  String path, {
  Map<String, Object?>? body,
  String? bearer,
  bool retryServerErrors = true,
}) async {
  for (var attempt = 1; ; attempt++) {
    final response = await dio.request<String>(
      path,
      data: body,
      options: Options(
        method: method,
        contentType: body == null ? null : Headers.jsonContentType,
        headers: {if (bearer != null) 'Authorization': 'Bearer $bearer'},
      ),
    );
    if (method != 'GET') {
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
    // The SQLite server answers a write that collides with its own event
    // handlers with a 500 and changes nothing; a guest's 500 before 2.7 is
    // the answer being recorded.
    if (retryServerErrors && response.statusCode == 500 && attempt < 8) {
      await Future<void>.delayed(Duration(seconds: attempt));
      continue;
    }
    if (response.statusCode == 429 && attempt < 8) {
      await _waitOut(response);
      continue;
    }
    return response;
  }
}

Future<void> _waitOut(Response<String> response) async {
  final retryAfter = int.tryParse(response.headers.value('retry-after') ?? '');
  final jitter = Random().nextInt(3000);
  await Future<void>.delayed(
    Duration(seconds: (retryAfter ?? 10) + 1, milliseconds: jitter),
  );
}

Map<String, Object?>? _decode(String text) {
  try {
    final decoded = jsonDecode(text);
    return decoded is Map<String, Object?> ? decoded : null;
  } on FormatException {
    return null;
  }
}

String _randomWord(int length) {
  const alphabet =
      'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789';
  final random = Random.secure();
  return String.fromCharCodes([
    for (var i = 0; i < length; i++)
      alphabet.codeUnitAt(random.nextInt(alphabet.length)),
  ]);
}
