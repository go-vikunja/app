import 'package:flutter_test/flutter_test.dart';
import 'package:vikunja_domain/vikunja_domain.dart';
import 'package:vikunja_mobile/core/auth/failed_without_token.dart';
import 'package:vikunja_mobile/features/account_settings/presentation/account_security_failure.dart';
import 'package:vikunja_mobile/features/account_settings/presentation/account_settings_failure.dart';
import 'package:vikunja_mobile/features/attachments/presentation/attachment_messages.dart';
import 'package:vikunja_mobile/features/common/presentation/action_failure_text.dart';
import 'package:vikunja_mobile/features/labels/presentation/label_change_failure.dart';
import 'package:vikunja_mobile/features/projects/presentation/board/column_changes.dart';
import 'package:vikunja_mobile/features/projects/presentation/manage/project_change_failure.dart';
import 'package:vikunja_mobile/features/sharing/presentation/share_texts.dart';
import 'package:vikunja_mobile/features/smart_lists/presentation/saved_filter_failure.dart';
import 'package:vikunja_mobile/features/tasks/presentation/details/comments_section.dart';
import 'package:vikunja_mobile/features/tasks/presentation/details/details_notice.dart';
import 'package:vikunja_mobile/features/tasks/presentation/rich_text/attachment_image_view.dart';
import 'package:vikunja_mobile/features/teams/presentation/team_failure.dart';

import '../../helpers/pump_app.dart';

void main() {
  test('our own texts, not the English ones', () {
    expect(
      en.actionFailureServerError,
      'The server answered with an error. Try again in a few minutes.',
    );
    expect(
      de.actionFailureServerError,
      'Der Server hat mit einem Fehler geantwortet. Versuche es in ein paar '
      'Minuten noch einmal.',
    );
    expect(
      en.actionFailureSessionEnded,
      'Your session has ended. Sign in again on the Account tab.',
    );
    expect(
      de.actionFailureSessionEnded,
      'Deine Sitzung ist beendet. Melde dich im Tab „Account“ erneut an.',
    );
    expect(
      en.actionFailureRateLimited,
      'The server is limiting requests for now. Wait a minute, then try '
      'again.',
    );
    expect(
      de.actionFailureRateLimited,
      'Der Server begrenzt Anfragen gerade. Warte eine Minute und versuche es '
      'dann noch einmal.',
    );
    expect(
      en.actionFailureGuestAccessEnded,
      'Your guest access has ended. Open the link again on the Account tab.',
    );
    expect(
      de.actionFailureGuestAccessEnded,
      'Dein Gastzugang ist beendet. Öffne den Link im Tab „Account“ erneut.',
    );
  });

  for (final l10n in [en, de]) {
    group(l10n.localeName, () {
      String? text(Object error) => actionFailureText(l10n, error);

      test('a server error, with or without a body or code', () {
        for (final error in const [
          ServerFailure(500, message: 'Internal Server Error'),
          ServerFailure(500, code: 4028, message: 'Could not save.'),
          ServerFailure(503, code: 4037, message: 'Service unavailable'),
          ServerFailure(502),
        ]) {
          expect(text(error), l10n.actionFailureServerError);
        }
      });

      test('a session that ended, however the server said so', () {
        for (final error in const [
          SessionEnded(
            SessionEndReason.invalidRefreshToken,
            code: 16002,
            message: 'The refresh token is invalid.',
          ),
          SessionEnded(SessionEndReason.expired, code: 16003),
          TokenRejected(message: 'missing, malformed, expired or otherwise '),
          RefreshRaceLost(message: 'Refresh already used.'),
        ]) {
          expect(text(error), l10n.actionFailureSessionEnded);
        }
      });

      test('a disabled or locked account, whose the server does not say, is '
          "no ended session, except where only the user's own is "
          'concerned', () {
        for (final code in [1020, 1040]) {
          final error = DomainError(
            412,
            code: code,
            message: 'This account is disabled.',
          );
          expect(failedAsSessionEnd(error), isFalse);
          expect(text(error), l10n.actionFailureAccountUnavailable);
          expect(
            shareFailureText(l10n, error, ShareChange.addPerson),
            l10n.actionFailureAccountUnavailable,
          );
          expect(
            projectChangeFailureText(l10n, error, ProjectChange.edit),
            l10n.actionFailureAccountUnavailable,
          );
          expect(
            teamFailureText(l10n, error, TeamChange.addMember),
            l10n.actionFailureAccountUnavailable,
          );
          expect(
            accountSettingsFailureText(l10n, error),
            l10n.accountSettingsSignInAgain,
          );
          expect(
            accountSecurityFailureText(l10n, error),
            l10n.accountSecuritySignInAgain,
          );
          for (final own in [
            labelChangeFailureText(l10n, error),
            columnChangeFailureText(l10n, error, ColumnChange.create),
            savedFilterFailureText(l10n, error, fromForm: true),
          ]) {
            expect(own, l10n.actionFailureSessionEnded);
          }
        }
      });

      test('a guest link that is gone, before the session that ended', () {
        for (final error in const [
          LinkShareGone(code: 13003, message: 'The link share is gone.'),
          LinkShareGone(code: 3006),
          LinkShareGone(),
        ]) {
          expect(text(error), l10n.actionFailureGuestAccessEnded);
        }
      });

      test('a read that failed because the session ended adds the line that '
          'says to sign in again', () {
        final at = DateTime.utc(2026, 11, 20, 9);
        final now = at.add(const Duration(hours: 2));
        final storedFailed = l10n.commentsStoredFailed(
          storedWhen(l10n, at, now: now),
        );
        for (final (error, line) in [
          (
            const SessionEnded(SessionEndReason.expired, code: 16003),
            l10n.actionFailureSessionEnded,
          ),
          (const TokenRejected(), l10n.actionFailureSessionEnded),
          (const RefreshRaceLost(), l10n.actionFailureSessionEnded),
          (const LinkShareGone(code: 3006), l10n.actionFailureGuestAccessEnded),
        ]) {
          expect(failedAsSessionEnd(error), isTrue, reason: '$error');
          expect(
            commentsFailureText(l10n, error),
            '${l10n.commentsFailed}\n$line',
          );
          expect(
            commentsStoredText(l10n, at, error, now: now),
            '$storedFailed\n$line',
          );
          expect(
            attachmentImageFailureText(l10n, error),
            '${l10n.richTextImageFailed}\n$line',
          );
        }
        expect(failedAsSessionEnd(const ServerFailure(500)), isFalse);
        expect(
          readFailureText(
            l10n,
            const ServerFailure(500),
            offline: 'offline',
            failed: 'failed',
          ),
          'failed',
        );
      });

      test("a guest's read that failed because its session ended says to "
          'open the link again, also when the link itself is not gone', () {
        final at = DateTime.utc(2026, 11, 20, 9);
        final now = at.add(const Duration(hours: 2));
        final storedFailed = l10n.commentsStoredFailed(
          storedWhen(l10n, at, now: now),
        );
        final line = l10n.actionFailureGuestAccessEnded;
        for (final error in const [
          SessionEnded(SessionEndReason.expired),
          SessionEnded(SessionEndReason.expired, code: 13001),
          TokenRejected(),
          LinkShareGone(code: 3006),
        ]) {
          expect(
            commentsFailureText(l10n, error, guest: true),
            '${l10n.commentsFailed}\n$line',
            reason: '$error',
          );
          expect(
            commentsStoredText(l10n, at, error, now: now, guest: true),
            '$storedFailed\n$line',
          );
          expect(
            attachmentImageFailureText(l10n, error, guest: true),
            '${l10n.richTextImageFailed}\n$line',
          );
        }
      });

      test('a rate limit', () {
        expect(
          text(
            const RateLimited(
              retryAfter: Duration(seconds: 30),
              message: 'Too Many Requests',
            ),
          ),
          l10n.actionFailureRateLimited,
        );
      });

      test('everything else is left to the action', () {
        for (final error in <Object>[
          const NetworkFailure(NetworkProblem.unreachable),
          const Forbidden(message: 'Forbidden'),
          const NotFound(code: 4002),
          const ValidationFailed(),
          const DomainError(400, code: 4020, message: 'Odd'),
          const FileTooLarge(code: 4035),
          const UnexpectedResponse(502, message: 'Bad Gateway'),
          StateError('x'),
        ]) {
          expect(text(error), isNull, reason: '$error');
        }
      });

      test("the actions' own words still win", () {
        const sessionEnded = SessionEnded(SessionEndReason.expired);
        expect(
          accountSettingsFailureText(l10n, sessionEnded),
          l10n.accountSettingsSignInAgain,
        );
        expect(
          accountSecurityFailureText(l10n, sessionEnded),
          l10n.accountSecuritySignInAgain,
        );
        expect(
          accountSecurityFailureText(l10n, const RateLimited()),
          l10n.accountSecurityRateLimited,
        );
        expect(
          attachmentFailureText(l10n, const FileTooLarge(code: 4035)),
          l10n.attachmentFileTooLarge,
        );
      });

      test('and reach the actions that had only the server detail', () {
        const busy = ServerFailure(500, message: 'Internal Server Error');
        expect(
          accountSettingsFailureText(l10n, busy),
          l10n.actionFailureServerError,
        );
        expect(
          accountSettingsFailureText(l10n, const RateLimited()),
          l10n.actionFailureRateLimited,
        );
        expect(
          accountSecurityFailureText(l10n, busy),
          l10n.actionFailureServerError,
        );
        expect(
          labelChangeFailureText(l10n, busy),
          l10n.actionFailureServerError,
        );
        expect(
          labelChangeFailureText(l10n, const LinkShareGone(code: 13003)),
          l10n.actionFailureGuestAccessEnded,
        );
      });
    });
  }
}
