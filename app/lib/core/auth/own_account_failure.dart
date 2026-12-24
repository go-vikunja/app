import 'package:logging/logging.dart';
import 'package:vikunja_domain/vikunja_domain.dart';
import 'package:vikunja_mobile/core/auth/session_manager.dart';

final _log = Logger('OwnAccountFailure');

/// Whose account a refusal for a disabled or locked one
/// ([DomainError.accountUnavailable]) was about: null when `GET /user` shows
/// that the user's own works, so it was another person's. Otherwise the
/// failure that holds for the user's requests now. A refresh ends the
/// session of an own account that no longer works, as for a deleted one, so
/// the app asks for a new sign-in at once.
Future<VikunjaFailure?> ownAccountFailure(
  SessionManager session,
  Future<User> Function() readUser,
) async {
  try {
    await readUser();
    return null;
  } on SessionEnded catch (ended) {
    if (ended.reason != SessionEndReason.accountDisabled &&
        ended.reason != SessionEndReason.accountLocked) {
      return ended;
    }
  } on VikunjaFailure catch (failure) {
    return failure;
  }
  try {
    await session.refreshNow();
  } on VikunjaFailure catch (failure) {
    return failure;
  } on Object catch (error) {
    _log.info('No refresh for an unavailable account: ${error.runtimeType}');
  }
  // Works again by now, or this isolate leaves refreshes to the app: only
  // the session manager may say that the session ended.
  return const TokenRejected();
}
