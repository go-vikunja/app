import 'dart:async';

import 'package:dio/dio.dart';
import 'package:meta/meta.dart';
import 'package:vikunja_api/src/auth/link_share_claims.dart';
import 'package:vikunja_api/src/auth/link_share_codes.dart';
import 'package:vikunja_api/src/errors/error_body.dart';
import 'package:vikunja_api/src/errors/normalize_error.dart';
import 'package:vikunja_api/src/negotiation/info_probe.dart';
import 'package:vikunja_domain/vikunja_domain.dart';

/// A link share JWT with its claims.
@immutable
final class LinkShareToken {
  const new(this.jwt, this.claims);

  /// The bearer token: never logged or put in a route.
  final String jwt;
  final LinkShareClaims claims;

  @override
  String toString() =>
      'LinkShareToken(share: ${claims.shareId}, '
      'expires: ${claims.expiresAt.toIso8601String()})';
}

/// What `POST /shares/{hash}/auth` grants.
@immutable
final class LinkShareAuth {
  const new({
    required this.token,
    required this.projectId,
    required this.permission,
    this.name,
  });

  final LinkShareToken token;
  final int projectId;
  final Permission permission;

  /// The name the share's creator gave it; null when it has none.
  final String? name;

  int get shareId => token.claims.shareId;

  /// Never with the token or the name.
  @override
  String toString() =>
      'LinkShareAuth(share: $shareId, project: $projectId, '
      '${permission.name})';
}

/// A guest's way in through a link share, on `/api/v2` when the server has
/// it (2.4.0) and `/api/v1` before. Its Dio must not carry an auth
/// interceptor or log bodies: the requests carry the hash, the token and
/// maybe the share's password, and the answers echo the hash.
///
/// Failures are `VikunjaFailure`s; a cancelled request rethrows its
/// `DioException`. Authentication shares the limit of 10 requests per
/// minute and IP with sign-in and registration (`RateLimited` with
/// `Retry-After`); renewal does not.
final class LinkShareAuthClient {
  /// [timeout] bounds sending and receiving each request.
  new(
    Dio dio,
    ServerConnection connection, {
    this.timeout = const Duration(seconds: 60),
  }) : _dio = dio,
       _connection = connection;

  final Dio _dio;
  final ServerConnection _connection;
  final Duration timeout;

  /// `POST /shares/{hash}/auth`. A password sent to a share without one is
  /// ignored. Throws a `DomainError` 412 code 13001 when the share needs a
  /// [password] and none was given, a `Forbidden` code 13002 for a wrong
  /// one, and [LinkShareGone] for an unknown or deleted share (404 code
  /// 3006) or with link sharing turned off (Echo's 404 for the missing
  /// route, once `/info` says link sharing is off). Another 404, such as a
  /// proxy's page, stays a `NotFound`.
  Future<LinkShareAuth> authenticate(String hash, {String? password}) async {
    final response = await _post(
      'shares/${Uri.encodeComponent(hash)}/auth',
      body: {if (password != null && password.isNotEmpty) 'password': password},
      isGone: _signInGone,
    );
    final json = response.data;
    if (json is! Map<String, Object?>) {
      throw UnexpectedResponse(response.statusCode, message: 'not JSON');
    }
    final token = _tokenOf(response);
    final permission =
        Permission.fromValue(json['permission']) ?? token.claims.permission;
    if (permission == null) {
      throw UnexpectedResponse(response.statusCode, message: 'no permission');
    }
    return LinkShareAuth(
      token: token,
      projectId: switch (json['project_id']) {
        final int id when id > 0 => id,
        _ => token.claims.projectId,
      },
      permission: permission,
      name: switch (json['name']) {
        final String name when name.trim().isNotEmpty => name,
        _ => null,
      },
    );
  }

  /// `POST /user/token` with [token]: a new token for the same share with a
  /// fresh lifetime; [token] stays valid until it expires. An expired
  /// [token] is a `TokenRejected`, a deleted share a [LinkShareGone] (v1
  /// 404 code 3006, v2 401 without a code as v2's own problem+json). v1
  /// from 2.9 gives a live share that 404 too, so there it stays a
  /// `NotFound`.
  Future<LinkShareToken> renew(String token) async {
    final response = await _post(
      'user/token',
      bearer: token,
      isGone: _renewalGone,
    );
    return _tokenOf(response);
  }

  // A deleted share is 404 code 3006. With link sharing off the route is
  // missing, and Echo's 404 for it is a body a proxy may send too, so only
  // `/info` saying so counts (decision log: Accounts and sign-in).
  Future<bool> _signInGone(VikunjaFailure failure, ErrorBody? body) async =>
      switch (failure) {
        NotFound(code: LinkShareCodes.shareDoesNotExist) => true,
        NotFound(code: null) when body?.isRouteNotFound ?? false =>
          await _linkSharingOff(),
        _ => false,
      };

  // v1 answers a deleted share's renewal with 404 code 3006 and v2 with its
  // codeless 401; a proxy's own 404 or 401, JSON or not, says nothing about
  // the share (decision log: Accounts and sign-in).
  Future<bool> _renewalGone(VikunjaFailure failure, ErrorBody? body) async =>
      switch (failure) {
        NotFound(code: LinkShareCodes.shareDoesNotExist) =>
          !await _v1RenewalFindsNoShare(),
        UnexpectedResponse(statusCode: 401) => body?.isV2ErrorModel ?? false,
        _ => false,
      };

  // 2.9's v1 renewal looks the share up without its project. The stored
  // version may predate an upgrade, so below 2.9 `/info` is read again, and
  // only an answer from 2.9 on keeps the share.
  Future<bool> _v1RenewalFindsNoShare() async {
    if (_connection.preferredApiVersion != ApiVersion.v1) return false;
    if (_runsV1RenewalOf29(_connection.info.version)) return true;
    final info = await probeInfo(
      _dio,
      _connection.rootUri,
      ApiVersion.v1,
      timeout: timeout,
    );
    return switch (info) {
      InfoAnswer(vikunjaInfo: {'version': final String version}) =>
        _runsV1RenewalOf29(ServerVersion.tryParse(version)),
      _ => false,
    };
  }

  static bool _runsV1RenewalOf29(ServerVersion? version) =>
      version?.isAtLeast(2, 9) ?? true;

  Future<bool> _linkSharingOff() async {
    final info = await probeInfo(
      _dio,
      _connection.rootUri,
      _connection.preferredApiVersion,
      timeout: timeout,
    );
    return switch (info) {
      InfoAnswer(vikunjaInfo: {'link_sharing_enabled': false}) => true,
      _ => false,
    };
  }

  Future<Response<Object?>> _post(
    String path, {
    required FutureOr<bool> Function(VikunjaFailure failure, ErrorBody? body)
    isGone,
    Map<String, Object?>? body,
    String? bearer,
  }) async {
    final base = _connection.apiBaseUri(_connection.preferredApiVersion);
    try {
      return await _dio.postUri<Object?>(
        base.replace(path: '${base.path}/$path'),
        data: body,
        options: Options(
          contentType: Headers.jsonContentType,
          responseType: ResponseType.json,
          headers: {
            'Accept': 'application/json',
            if (bearer != null) 'Authorization': 'Bearer $bearer',
          },
          sendTimeout: timeout,
          receiveTimeout: timeout,
          // The platform clients would re-send the body or the token to
          // wherever a 307 or 308 points.
          followRedirects: false,
          validateStatus: _isSuccess,
        ),
      );
    } on DioException catch (error) {
      if (error.type == DioExceptionType.cancel) rethrow;
      final failure = normalizeError(error);
      if (await isGone(failure, ErrorBody.tryParse(error.response?.data))) {
        throw LinkShareGone(code: failure.code, message: failure.message);
      }
      throw failure;
    }
  }

  static LinkShareToken _tokenOf(Response<Object?> response) {
    final jwt = switch (response.data) {
      {'token': final String jwt} => jwt,
      _ => null,
    };
    final claims = jwt == null ? null : LinkShareClaims.tryParse(jwt);
    if (jwt == null || claims == null) {
      throw UnexpectedResponse(
        response.statusCode,
        message: 'not a link share token',
      );
    }
    return LinkShareToken(jwt, claims);
  }
}

bool _isSuccess(int? status) => status != null && status >= 200 && status < 300;
