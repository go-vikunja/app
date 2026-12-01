import 'package:vikunja_api/vikunja_api.dart' show neverReachedServer;
import 'package:vikunja_domain/vikunja_domain.dart';
import 'package:vikunja_mobile/core/auth/failed_without_token.dart';

enum FailureRetry {
  /// Not the server's word on the request (the network, a rate limit, the
  /// session): it waits as long as that lasts.
  waits,

  /// An answer that is neither success nor the server's last word. The
  /// outbox lets a gateway failure ([isGatewayFailure]) wait instead while
  /// the server answers nothing else.
  counted,

  /// The server's last word, or a failure a retry would only repeat.
  never,
}

/// How the outbox retries a request that failed with [failure]. A token
/// the server rejects after the interceptor's own refresh means a session
/// that was replaced or a server that will accept the next token; the
/// session that ended for good arrives as `SessionEnded`, which is never
/// retried and left to the caller. A 2xx whose body is no JSON at all is a
/// captive portal's page on a cleartext network, which waits like being
/// offline. An answer without a Vikunja error code (a proxy's redirect, an
/// access gate's 401 or 407 such as for an expired access header, a
/// proxy's 408 for a request it gave up waiting for, a web server's 404
/// during a deploy) is not the server's last word. A 2xx
/// whose JSON cannot be read, or an exception without a status, is final
/// where [unreadableIsFinal] (a retry would only repeat it).
FailureRetry failureRetry(
  VikunjaFailure failure, {
  required bool unreadableIsFinal,
}) => switch (failure) {
  NetworkFailure() ||
  NotJsonResponse() ||
  RateLimited() ||
  RefreshRaceLost() ||
  TokenRejected() => FailureRetry.waits,
  ServerFailure() => FailureRetry.counted,
  NotFound(:final routeAbsent) =>
    routeAbsent ? FailureRetry.counted : FailureRetry.never,
  UnexpectedResponse(statusCode: 401 || 407 || 408) => FailureRetry.counted,
  UnexpectedResponse(:final statusCode?) when statusCode >= 400 =>
    FailureRetry.never,
  UnexpectedResponse(:final statusCode?) when statusCode >= 300 =>
    FailureRetry.counted,
  UnexpectedResponse() =>
    unreadableIsFinal ? FailureRetry.never : FailureRetry.counted,
  _ => FailureRetry.never,
};

/// A 502, 503 or 504 without a Vikunja error code: a reverse proxy's answer
/// for a server behind it that it could not reach.
bool isGatewayFailure(Object? failure) => switch (failure) {
  ServerFailure(code: null, statusCode: 502 || 503 || 504) => true,
  _ => false,
};

/// A request the server may have processed without this device seeing
/// the answer: the connection broke or timed out, a proxy answered for
/// an upstream that was still at work, or an answer came that could not
/// be read (a 2xx whose body is not what was asked for, or an exception
/// without a status). A 2xx that is not JSON is a captive portal's page
/// in the server's place, which stopped the request.
bool mayHaveReachedServer(VikunjaFailure failure) => switch (failure) {
  _ when failedWithoutToken(failure) => false,
  final NetworkFailure network => !neverReachedServer(network),
  ServerFailure() => true,
  NotJsonResponse() => false,
  UnexpectedResponse(:final statusCode) =>
    statusCode == null || statusCode < 300,
  _ => false,
};
