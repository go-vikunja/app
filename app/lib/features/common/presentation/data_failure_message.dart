import 'package:flutter/foundation.dart';
import 'package:vikunja_domain/vikunja_domain.dart';
import 'package:vikunja_mobile/app/l10n/l10n.dart';
import 'package:vikunja_mobile/core/auth/session_manager.dart';
import 'package:vikunja_mobile/core/auth/token_store.dart';
import 'package:vikunja_mobile/core/text/server_address_display.dart';
import 'package:vikunja_mobile/features/connection/presentation/connection_failure_message.dart';
import 'package:vikunja_mobile/features/onboarding/presentation/connect/failure_message.dart';

/// Explains a failed read. [stale] is true when older data stays on screen.
/// A [guest] opens its link again instead of signing in. Where the reauth
/// banner shows above ([reauthBannerShown]), an ended session points to it
/// rather than to the Account tab the user is on.
FailureMessage describeDataFailure(
  AppLocalizations l10n,
  Object error, {
  required Uri serverRoot,
  required TargetPlatform platform,
  required bool stale,
  bool guest = false,
  bool reauthBannerShown = false,
}) {
  final host = displayHost(serverRoot);
  final title = stale
      ? l10n.dataFailureRefreshTitle
      : l10n.dataFailureLoadTitle;
  final staleNote = stale ? l10n.dataFailureStaleNote : null;
  FailureMessage message(String explanation, String? suggestion) =>
      FailureMessage(
        title: title,
        explanation: explanation,
        suggestion: [?suggestion, ?staleNote].join(' '),
      );
  if (error case NetworkFailure(:final problem)) {
    final settings = connectionSettingsFailureMessage(
      l10n,
      problem,
      host: host,
    );
    if (settings != null) {
      return message(settings.explanation, settings.suggestion);
    }
  }

  String sessionEnded() => switch ((guest, reauthBannerShown)) {
    (true, true) => l10n.guestDataFailureAccessEndedOnAccountTab(host),
    (true, false) => l10n.guestDataFailureAccessEnded(host),
    (false, true) => l10n.dataFailureSessionEndedOnAccountTab(host),
    (false, false) => l10n.dataFailureSessionEnded(host),
  };
  return switch (error) {
    NetworkFailure(cause: SecureStorageUnreadable()) => message(
      l10n.failureSignInUnreadableExplanation(host),
      l10n.failureSignInUnreadableSuggestion,
    ),
    NetworkFailure(cause: RefreshDeferred()) => message(
      l10n.failureRenewalDeferredExplanation(host),
      l10n.failureRenewalDeferredSuggestion,
    ),
    NetworkFailure(problem: NetworkProblem.unreachable) => message(
      l10n.failureUnreachableExplanation(host),
      l10n.failureUnreachableSuggestion,
    ),
    NetworkFailure(problem: NetworkProblem.timeout) => message(
      l10n.failureTimeoutExplanation(host),
      l10n.failureTimeoutSuggestion,
    ),
    NetworkFailure(problem: NetworkProblem.tls) => message(
      l10n.failureTlsExplanation(host),
      platform == TargetPlatform.iOS
          ? l10n.connectionTlsSuggestionIos
          : l10n.connectionTlsSuggestion,
    ),

    SessionEnded() ||
    TokenRejected() ||
    RefreshRaceLost() => message(sessionEnded(), null),
    // Only a guest reads with a request that loads another person, the
    // shared project's owner.
    DomainError(accountUnavailable: true) => message(
      guest ? l10n.actionFailureAccountUnavailable : sessionEnded(),
      null,
    ),
    Forbidden() => message(l10n.dataFailureForbidden(host), null),
    NotFound() => message(l10n.dataFailureNotFound(host), null),
    RateLimited() => message(
      l10n.dataFailureRateLimited(host),
      l10n.signInRateLimitedSuggestion,
    ),
    ServerFailure() => message(
      l10n.failureUnavailableExplanation(host),
      l10n.failureUnavailableSuggestion,
    ),
    _ => message(
      l10n.dataFailureUnexpected(host),
      l10n.failureUnexpectedSuggestion,
    ),
  };
}
