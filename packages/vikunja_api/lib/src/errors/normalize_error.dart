import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:vikunja_api/src/auth/link_share_codes.dart';
import 'package:vikunja_api/src/dto/trash_codec.dart';
import 'package:vikunja_api/src/errors/error_body.dart';
import 'package:vikunja_api/src/negotiation/transport_failure.dart';
import 'package:vikunja_api/src/transport/retry_after.dart';
import 'package:vikunja_domain/vikunja_domain.dart';

/// Maps a `DioException` (or anything else thrown by a request) to a
/// [VikunjaFailure]. Cancellations are not failures: they are rethrown by
/// callers, so this must not be called for them.
VikunjaFailure normalizeError(Object error) => switch (error) {
  final VikunjaFailure failure => failure,
  DioException(error: final VikunjaFailure failure) => failure,
  final DioException exception => _fromDioException(exception),
  _ => switch (connectionSettingsProblemOf(error)) {
    final problem? => NetworkFailure(problem, cause: error),
    // Never the error's text: a FormatException quotes its input, which can
    // be a token.
    null => UnexpectedResponse(null, message: '${error.runtimeType}'),
  },
};

VikunjaFailure _fromDioException(DioException exception) {
  final response = exception.response;
  switch (exception.type) {
    case DioExceptionType.cancel:
      throw ArgumentError.value(
        exception,
        'error',
        'A cancelled request is not a failure',
      );
    case DioExceptionType.badResponse when response?.statusCode != null:
      return failureFromResponse(response!);
    case DioExceptionType.badResponse:
      return const UnexpectedResponse(null);
    case DioExceptionType.connectionTimeout:
      // Nothing of the request left the device.
      return NetworkFailure(
        NetworkProblem.timeout,
        cause: ConnectTimedOut(exception.error),
      );
    case DioExceptionType.sendTimeout || DioExceptionType.receiveTimeout:
      return NetworkFailure(NetworkProblem.timeout, cause: exception.error);
    case DioExceptionType.transformTimeout:
      return UnexpectedResponse(response?.statusCode);
    case DioExceptionType.badCertificate:
      return NetworkFailure(NetworkProblem.tls, cause: exception.error);
    case DioExceptionType.unknown
        when exception.error is FormatException || exception.error is Error:
      return UnexpectedResponse(
        response?.statusCode,
        message: '${exception.error.runtimeType}',
      );
    case DioExceptionType.connectionError when _refusedAsClosed(exception):
      return const NetworkFailure(
        NetworkProblem.unreachable,
        cause: ClientClosed(),
      );
    case DioExceptionType.connectionError || DioExceptionType.unknown:
      return NetworkFailure(
        networkProblemOf(exception),
        cause: exception.error,
      );
  }
}

/// The refusal of a request after its Dio's `close`, by Dio itself or by the
/// app's transport: it carries no error of its own, only its text.
bool _refusedAsClosed(DioException exception) =>
    exception.error == null &&
    (exception.message?.contains('after it was closed') ?? false);

/// Throws [NotJsonResponse] for a success answer to a JSON request whose
/// body is no JSON at all: a captive portal's page, never Vikunja's
/// answer. dio hands over a body of another media type as text, which
/// Vikunja uses for some JSON too (v2's `null` for no data export).
void rejectNotJson(Response<Object?> response) {
  final status = response.statusCode;
  final body = response.data;
  if (status == null ||
      status < 200 ||
      status >= 300 ||
      response.requestOptions.responseType != ResponseType.json ||
      body is! String ||
      body.trim().isEmpty) {
    return;
  }
  try {
    jsonDecode(body);
  } on FormatException {
    final contentType = response.headers.value(Headers.contentTypeHeader);
    throw NotJsonResponse(
      status,
      message: (contentType ?? '').split(';').first.trim().toLowerCase(),
    );
  }
}

/// Maps an HTTP error response of any API version to a [VikunjaFailure].
VikunjaFailure failureFromResponse(Response<Object?> response) {
  final status = response.statusCode!;
  final body = ErrorBody.tryParse(response.data);
  final code = body?.code;
  final message = body?.message ?? '';

  if (status == 429) {
    return RateLimited(
      retryAfter: retryAfterOf(response.headers),
      message: message,
    );
  }
  if (code != null) {
    if (_oauthProblems[code] case final problem?) {
      return OAuthFailure(problem, code: code, message: message);
    }
    if (_sessionEndReasons[code] case final reason?) {
      return SessionEnded(reason, code: code, message: message);
    }
    if (code == _refreshRaceLost) return RefreshRaceLost(message: message);
    if (code == LinkShareCodes.tokenInvalid) {
      return LinkShareGone(code: code, message: message);
    }
    if (status == 401 && code == _invalidToken) {
      return TokenRejected(message: message);
    }
  }

  if (code == null && isClientCertificateAnswer(status, response.data)) {
    return const NetworkFailure(NetworkProblem.clientCertificate);
  }

  final fieldErrors = body?.fieldErrors;
  return switch (status) {
    403 => Forbidden(code: code, message: message),
    404 => NotFound(
      code: code,
      message: message,
      trash: _trashCodes.contains(code)
          ? parseTrashDetails(body?.details)
          : null,
    ),
    412 || 422 when fieldErrors != null => ValidationFailed(
      fieldErrors: fieldErrors,
      code: code,
      message: message,
    ),
    >= 500 => ServerFailure(status, code: code, message: message),
    409 when code == _accessLossNeedsConfirmation =>
      AccessLossNeedsConfirmation(
        webhooks: _count(body?.i18nParams?['webhooks']),
        linkShares: _count(body?.i18nParams?['link_shares']),
        message: message,
      ),
    _ when code != null => DomainError(status, code: code, message: message),
    _ => UnexpectedResponse(status, message: message),
  };
}

int? _count(String? value) => value == null ? null : int.tryParse(value.trim());

const _invalidToken = 11;
const _accessLossNeedsConfirmation = 3022;
const _refreshRaceLost = 16004;
const _trashCodes = {4040, 3018};

const Map<int, OAuthProblem> _oauthProblems = {
  17001: OAuthProblem.clientMismatch,
  17002: OAuthProblem.invalidRedirectUri,
  17003: OAuthProblem.pkceMissing,
  17004: OAuthProblem.codeInvalid,
  17005: OAuthProblem.codeExpired,
  17006: OAuthProblem.pkceMismatch,
  17007: OAuthProblem.unsupportedGrant,
};

const Map<int, SessionEndReason> _sessionEndReasons = {
  16002: SessionEndReason.invalidRefreshToken,
  16003: SessionEndReason.expired,
  // No refresh cookie: only the cookie refresh endpoint sends it.
  16005: SessionEndReason.invalidRefreshToken,
};

/// [failure] of a request that loads no account but the caller's own (the
/// token endpoint, `GET /user`): a disabled or locked account there ends the
/// session. Anywhere else it may be another person's
/// ([DomainError.accountUnavailable]).
VikunjaFailure ofOwnAccount(VikunjaFailure failure) => switch (failure) {
  DomainError(accountUnavailable: true, :final code, :final message) =>
    SessionEnded(
      code == 1020
          ? SessionEndReason.accountDisabled
          : SessionEndReason.accountLocked,
      code: code,
      message: message,
    ),
  _ => failure,
};
