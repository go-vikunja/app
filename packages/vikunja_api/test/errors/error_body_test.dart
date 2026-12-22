import 'package:flutter_test/flutter_test.dart';
import 'package:vikunja_api/src/errors/error_body.dart';

import '../helpers/fake_http_adapter.dart';

ErrorBody _captured(String name) =>
    ErrorBody.tryParse(fixtureJson('$name.json')['body'])!;

void main() {
  test("v2's own problem+json is told from v1's, Echo's and another "
      "app's", () {
    for (final name in [
      'link_share/v2_projects_share_gone_2.4.0',
      'link_share/v2_user_share_gone_2.8.0',
      'link_share/v2_auth_share_gone_2.8.0',
    ]) {
      expect(_captured(name).isV2ErrorModel, isTrue, reason: name);
    }
    for (final name in [
      'link_share/v1_projects_share_gone_2.8.0',
      'link_share/v2_renew_not_a_jwt_2.7.0',
      'errors/v2_404_route_2.7.0',
    ]) {
      expect(_captured(name).isV2ErrorModel, isFalse, reason: name);
    }
    for (final json in [
      {'title': 'Unauthorized', 'status': 401},
      {r'$schema': 'https://gate.example/schemas/ErrorModel.json'},
      {r'$schema': 'https://gate.example/VikunjaErrorModel.json.html'},
      {
        r'$schema': 'https://tasks.example.com/schemas/VikunjaErrorModel.json',
        'message': 'Unauthorized',
      },
    ]) {
      expect(
        ErrorBody.tryParse(json)!.isV2ErrorModel,
        isFalse,
        reason: '$json',
      );
    }
  });

  test("Echo's 404 for a missing route is only that body", () {
    for (final name in [
      'errors/v1_404_route_2.3.0',
      'errors/v2_404_route_2.4.0',
      'link_share/v1_auth_link_sharing_off_2.8.0',
      'link_share/v2_auth_link_sharing_off_2.8.0',
    ]) {
      expect(_captured(name).isRouteNotFound, isTrue, reason: name);
    }
    for (final json in [
      {'message': 'not found'},
      {'message': 'Not Found', 'code': 3006},
      {'message': 'no Route matched with those values'},
      {'error': 'Not Found'},
    ]) {
      expect(
        ErrorBody.tryParse(json)!.isRouteNotFound,
        isFalse,
        reason: '$json',
      );
    }
  });

  test('i18n_params: the values by name, a number as its text; absent or '
      'not an object is null', () {
    expect(_captured('write/v2_project_move_asking_2.9.1').i18nParams, {
      'link_shares': '1',
      'webhooks': '1',
    });
    expect(
      ErrorBody.tryParse({
        'code': 3022,
        'i18n_params': {'webhooks': 2, 'link_shares': 0.0, 'other': null},
      })!.i18nParams,
      {'webhooks': '2', 'link_shares': '0.0'},
    );
    for (final json in [
      {'code': 3022},
      {'code': 3022, 'i18n_params': 'webhooks: 1'},
      {
        'code': 3022,
        'i18n_params': [1, 1],
      },
    ]) {
      expect(ErrorBody.tryParse(json)!.i18nParams, isNull, reason: '$json');
    }
  });
}
