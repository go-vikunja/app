import 'dart:io';

import 'package:dio/dio.dart';

import 'fake_http_adapter.dart';
import 'jwt.dart';

/// What the capture tool puts where a JWT was.
const jwtPlaceholder = 'eyJ_placeholder_not_a_jwt';

/// A capture under test/fixtures/link_share whose token placeholder is
/// replaced by [recordedToken].
FakeRoute linkShareFixture(String name) =>
    (_) => linkShareFixtureBody(name);

ResponseBody linkShareFixtureBody(String name) {
  final fixture = fixtureJson('link_share/$name.json');
  final headers = fixture['headers']! as Map<String, Object?>;
  final body = fixture['body']! as String;
  return ResponseBody.fromString(
    fixture['token_claims'] == null
        ? body
        : body.replaceAll(jwtPlaceholder, recordedToken(name)),
    fixture['status']! as int,
    headers: {
      for (final MapEntry(:key, :value) in headers.entries)
        key: [value! as String],
    },
  );
}

/// An unsigned JWT with the claims the server sent in capture [name].
String recordedToken(String name) => unsignedJwt(
  fixtureJson('link_share/$name.json')['token_claims']! as Map<String, Object?>,
);

const _goneCaptureReleases = [
  '2.3.0',
  '2.4.0',
  '2.5.0',
  '2.6.0',
  '2.7.1',
  '2.8.0',
];

/// The API versions and releases tool/capture_link_share_gone_fixtures.dart
/// recorded each request in each situation on: the newest release of each
/// supported line, on v2 from 2.4.0.
final Set<(String api, String release)> goneCaptures = {
  for (final release in _goneCaptureReleases) ('v1', release),
  for (final release in _goneCaptureReleases)
    if (release != '2.3.0') ('v2', release),
};

Set<(String api, String release)> capturedOn(List<LinkShareCapture> captures) =>
    {for (final (:api, :release, name: _) in captures) (api, release)};

typedef LinkShareCapture = ({String name, String api, String release});

/// Every capture `<api>_<request>_<situation>_<release>` under
/// test/fixtures/link_share, by release and API version.
List<LinkShareCapture> linkShareCaptures(String request, String situation) {
  final pattern = RegExp(
    '^(v1|v2)_${request}_${situation}_(\\d+\\.\\d+\\.\\d+)\\.json\$',
  );
  final captures = [
    for (final file in Directory('test/fixtures/link_share').listSync())
      if (pattern.firstMatch(file.uri.pathSegments.last) case final match?)
        (
          name: '${match[1]}_${request}_${situation}_${match[2]}',
          api: match[1]!,
          release: match[2]!,
        ),
  ]..sort((a, b) => '${a.release} ${a.api}'.compareTo('${b.release} ${b.api}'));
  return captures;
}
