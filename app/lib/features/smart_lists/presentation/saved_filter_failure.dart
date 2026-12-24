import 'package:vikunja_domain/vikunja_domain.dart';
import 'package:vikunja_mobile/app/l10n/l10n.dart';
import 'package:vikunja_mobile/features/common/presentation/action_failure_text.dart';

/// Why a change of a saved filter did not go through. [fromForm]: a
/// change whose answer was lost there may still have been saved, so the
/// form says to check first; the list's menu can be pulled down instead.
String savedFilterFailureText(
  AppLocalizations l10n,
  Object error, {
  required bool fromForm,
}) {
  final shared = actionFailureText(l10n, error);
  final noOutage = noOutageFailureText(l10n, error);
  return switch (error) {
    _ when noOutage != null => noOutage,
    NetworkFailure() when mayHaveApplied(error) && fromForm =>
      l10n.projectFormUnconfirmed,
    NetworkFailure() when mayHaveApplied(error) =>
      l10n.projectChangeUnconfirmed,
    NetworkFailure() => l10n.savedFilterChangeNeedsConnection,
    Forbidden() => l10n.savedFilterChangeForbidden,
    VikunjaFailure(code: 4033) => l10n.filterErrorTooComplex,
    VikunjaFailure(code: 4024 || 4019 || 4017 || 4016, :final message) =>
      l10n.projectViewFilterInvalid(message.trim()),
    NotFound() => l10n.savedFilterGone,
    ValidationFailed() ||
    VikunjaFailure(code: 2002) => l10n.savedFilterChangeInvalid,
    // These requests load no other person.
    DomainError(accountUnavailable: true) => l10n.actionFailureSessionEnded,
    _ when shared != null => shared,
    VikunjaFailure(:final message) when message.trim().isNotEmpty =>
      l10n.projectChangeRefused(message.trim()),
    _ => l10n.projectChangeFailed,
  };
}

/// Whether [error] is the server refusing the filter text, which the form
/// shows at the filter field.
bool isInvalidSavedFilter(Object error) =>
    error is VikunjaFailure &&
    const {4033, 4024, 4019, 4017, 4016}.contains(error.code);
