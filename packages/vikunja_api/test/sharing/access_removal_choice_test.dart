import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vikunja_api/vikunja_api.dart';
import 'package:vikunja_domain/vikunja_domain.dart';

import '../helpers/fake_http_adapter.dart';
import '../helpers/server_connection.dart';

const _keepAndRevoke = AccessLossCleanup(
  deleteWebhooks: false,
  revokeLinkShares: true,
);

typedef _Removal = Future<void> Function(
  Dio dio,
  ServerConnection connection,
  AccessLossCleanup? accessLoss,
);

ProjectSharingPort _sharing(Dio dio, ServerConnection connection) =>
    createProjectSharingPort(dio: dio, connection: connection);

TeamsPort _teams(Dio dio, ServerConnection connection) =>
    createTeamsPort(dio: dio, connection: connection);

final Map<String, _Removal> _removals = {
  '/projects/7/users/ben': (dio, connection, accessLoss) => accessLoss == null
      ? _sharing(dio, connection).removeUser(7, 'ben')
      : _sharing(dio, connection).removeUser(7, 'ben', accessLoss: accessLoss),
  '/projects/7/teams/9': (dio, connection, accessLoss) => accessLoss == null
      ? _sharing(dio, connection).removeTeam(7, 9)
      : _sharing(dio, connection).removeTeam(7, 9, accessLoss: accessLoss),
  '/teams/9/members/ben': (dio, connection, accessLoss) => accessLoss == null
      ? _teams(dio, connection).removeMember(9, 'ben')
      : _teams(dio, connection).removeMember(9, 'ben', accessLoss: accessLoss),
  '/teams/9': (dio, connection, accessLoss) => accessLoss == null
      ? _teams(dio, connection).delete(9)
      : _teams(dio, connection).delete(9, accessLoss: accessLoss),
};

ServerConnection _restrictedToV1(ServerConnection connection) =>
    ServerConnection(
      rootUri: connection.rootUri,
      apiVersions: const {ApiVersion.v1},
      info: connection.info,
      capabilities: connection.capabilities,
    );

void main() {
  const v291 = ServerVersion(2, 9, 1);

  Future<List<Uri>> sent(
    _Removal removal,
    String url,
    ServerConnection connection,
    AccessLossCleanup? accessLoss,
  ) async {
    final dio = fakeDio({url: json(null, status: 204)});
    await removal(dio, connection, accessLoss);
    return [for (final request in adapterOf(dio).requests) request.uri];
  }

  for (final MapEntry(key: path, value: removal) in _removals.entries) {
    group('DELETE $path', () {
      test('names the choice on v2 from 2.9, the defaults included', () async {
        final connection = testConnection(version: v291);
        for (final (accessLoss, query) in [
          (null, 'delete_webhooks=true&revoke_link_shares=false'),
          (_keepAndRevoke, 'delete_webhooks=false&revoke_link_shares=true'),
        ]) {
          final url = '$testServerRoot/api/v2$path?$query';
          expect(await sent(removal, url, connection, accessLoss), [
            Uri.parse(url),
          ]);
        }
      });

      test('is sent bare where the server does not take the choice', () async {
        for (final (connection, api) in [
          (testConnection(version: const ServerVersion(2, 8, 0)), 'v2'),
          (testConnection(version: null), 'v2'),
          (testConnection(version: v291, hasV2: false), 'v1'),
          (_restrictedToV1(testConnection(version: v291)), 'v1'),
        ]) {
          final url = '$testServerRoot/api/$api$path';
          expect(await sent(removal, url, connection, _keepAndRevoke), [
            Uri.parse(url),
          ]);
        }
      });
    });
  }
}
