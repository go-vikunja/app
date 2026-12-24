import 'package:vikunja_domain/vikunja_domain.dart';
import 'package:vikunja_mobile/app/l10n/l10n.dart';
import 'package:vikunja_mobile/core/auth/failed_without_token.dart';
import 'package:vikunja_mobile/core/auth/session_manager.dart';
import 'package:vikunja_mobile/core/auth/token_store.dart';
import 'package:vikunja_mobile/core/outbox/failure_retry.dart';
import 'package:vikunja_mobile/core/storage/process_lock.dart';

/// Our own text for failures any action can meet, whose server detail is
/// English or empty; null for the rest, which each action words itself.
String? actionFailureText(AppLocalizations l10n, Object error) =>
    sessionEndFailureText(l10n, error) ??
    switch (error) {
      RateLimited() => l10n.actionFailureRateLimited,
      ServerFailure() => l10n.actionFailureServerError,
      DomainError(accountUnavailable: true) =>
        l10n.actionFailureAccountUnavailable,
      _ => null,
    };

/// Our text for a request the server refused for the account's session,
/// which says to sign in again, or a [guest] to open the link again; null
/// for any other failure. A guest's session also ends without its link
/// being gone, such as when the share now asks for a password.
String? sessionEndFailureText(
  AppLocalizations l10n,
  Object? error, {
  bool guest = false,
}) => switch (error) {
  // A subtype of SessionEnded, so it must come first.
  LinkShareGone() => l10n.actionFailureGuestAccessEnded,
  _ when failedAsSessionEnd(error) =>
    guest ? l10n.actionFailureGuestAccessEnded : l10n.actionFailureSessionEnded,
  _ => null,
};

/// Our text for a request that got no token and so was never sent:
/// no connection was missing, and the server changed nothing. Null for any
/// other failure. An action words it before its own network failures.
String? notSentFailureText(AppLocalizations l10n, Object? error) =>
    switch (error) {
      NetworkFailure(cause: SecureStorageUnreadable()) =>
        '${l10n.actionFailureSignInUnreadable} '
            '${l10n.failureSignInUnreadableSuggestion}',
      // Another isolate held the token lock to store a renewed sign-in.
      NetworkFailure(cause: RefreshDeferred() || ProcessLockTimeout()) =>
        '${l10n.actionFailureRenewalDeferred} '
            '${l10n.failureRenewalDeferredSuggestion}',
      _ => null,
    };

/// Our text for a request the stored connection settings stopped (decision
/// log: Connections).
String? connectionSettingsFailureText(AppLocalizations l10n, Object? error) =>
    failedOnConnectionSettings(error)
    ? l10n.actionFailureConnectionSettings
    : null;

/// Our text for a network failure that is no outage: a request that got no
/// token, or one the connection settings stopped. An action words it before
/// its own network failures, which are then a missing connection or a lost
/// answer.
String? noOutageFailureText(AppLocalizations l10n, Object? error) =>
    notSentFailureText(l10n, error) ??
    connectionSettingsFailureText(l10n, error);

/// Whether an online write that failed with [error] may have been carried
/// out all the same: a network failure after which the request may have
/// reached the server, by the outbox's rule ([mayHaveReachedServer]), such
/// as a timeout after sending or a connection reset on the way. Its text
/// says the change could not be confirmed; any other network failure's
/// says it needs a connection.
bool mayHaveApplied(Object? error) =>
    error is NetworkFailure && mayHaveReachedServer(error);

/// What a notice says about a read that failed with [failure]: [offline]
/// after an outage, else [failed], followed on a line of its own by the
/// way past a failure a retry cannot get through: the connection settings
/// for a read they stopped (decision log: Connections), a new sign-in for
/// one the session refused, which a [guest] opens its link again for.
String readFailureText(
  AppLocalizations l10n,
  Object? failure, {
  required String offline,
  required String failed,
  bool guest = false,
}) {
  if (failedAsOutage(failure)) return offline;
  final note =
      connectionSettingsFailureText(l10n, failure) ??
      sessionEndFailureText(l10n, failure, guest: guest);
  return note == null ? failed : '$failed\n$note';
}
