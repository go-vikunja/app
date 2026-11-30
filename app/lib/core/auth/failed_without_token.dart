import 'package:vikunja_domain/vikunja_domain.dart';
import 'package:vikunja_mobile/core/auth/session_manager.dart';
import 'package:vikunja_mobile/core/auth/token_store.dart';
import 'package:vikunja_mobile/core/storage/process_lock.dart';

/// No token could be had for the request, so the server never processed it.
/// A deferred refresh, unreadable storage, or a token lock timing out is
/// local to the client, even though it arrives as a `NetworkFailure`.
bool failedWithoutToken(Object? error) =>
    error is NetworkFailure &&
    switch (error.cause) {
      RefreshDeferred() ||
      SecureStorageUnreadable() ||
      ProcessLockTimeout() => true,
      _ => false,
    };

/// A request that failed on its way to or from the server; not one that got
/// no token and so never left ([failedWithoutToken]).
bool failedOnTheNetwork(Object? error) =>
    error is NetworkFailure && !failedWithoutToken(error);

/// A request the stored connection settings stopped, which retrying at once
/// does not get through: no outage (decision log: Connections).
bool failedOnConnectionSettings(Object? error) =>
    error is NetworkFailure && error.problem.concernsConnectionSettings;

/// A request that failed for a reason that may pass, which shows as offline:
/// not one the stored connection settings stopped, nor one that got no
/// token (decision log: Connections).
bool failedAsOutage(Object? error) =>
    error is NetworkFailure &&
    !failedOnConnectionSettings(error) &&
    !failedWithoutToken(error);

/// A request the server refused for the account's session: one that ended,
/// a guest's gone link included, a rejected token or a lost refresh race;
/// our texts word each as a session to sign in to again.
bool failedAsSessionEnd(Object? error) => switch (error) {
  SessionEnded() || TokenRejected() || RefreshRaceLost() => true,
  _ => false,
};
