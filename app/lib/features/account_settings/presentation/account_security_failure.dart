import 'package:vikunja_domain/vikunja_domain.dart';
import 'package:vikunja_mobile/app/l10n/l10n.dart';
import 'package:vikunja_mobile/features/common/presentation/action_failure_text.dart';

/// Why ending a session, or creating or deleting a token, failed.
String accountSecurityFailureText(AppLocalizations l10n, Object error) {
  final shared = actionFailureText(l10n, error);
  final noOutage = noOutageFailureText(l10n, error);
  return switch (error) {
    _ when noOutage != null => noOutage,
    // The server may have done it before the answer was lost.
    NetworkFailure() when mayHaveApplied(error) =>
      l10n.accountSecurityUnconfirmed,
    NetworkFailure() => l10n.accountSecurityNeedsConnection,
    SessionEnded() ||
    TokenRejected() ||
    RefreshRaceLost() ||
    DomainError(accountUnavailable: true) => l10n.accountSecuritySignInAgain,
    NotFound(routeAbsent: true) => l10n.accountSecurityNotOffered,
    RateLimited() => l10n.accountSecurityRateLimited,
    VikunjaFailure(code: 1042) => l10n.caldavTokenLimit,
    _ when shared != null => shared,
    VikunjaFailure(:final message) when message.trim().isNotEmpty =>
      l10n.accountSecurityRefused(message.trim()),
    _ => l10n.accountSecurityFailed,
  };
}
