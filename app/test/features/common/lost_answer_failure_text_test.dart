import 'package:flutter_test/flutter_test.dart';
import 'package:vikunja_api/vikunja_api.dart' show ConnectTimedOut;
import 'package:vikunja_domain/vikunja_domain.dart';
import 'package:vikunja_mobile/app/l10n/l10n.dart';
import 'package:vikunja_mobile/core/auth/session_manager.dart';
import 'package:vikunja_mobile/core/storage/process_lock.dart';
import 'package:vikunja_mobile/features/account_settings/presentation/account_security_failure.dart';
import 'package:vikunja_mobile/features/account_settings/presentation/account_settings_failure.dart';
import 'package:vikunja_mobile/features/attachments/presentation/attachment_messages.dart';
import 'package:vikunja_mobile/features/common/presentation/action_failure_text.dart';
import 'package:vikunja_mobile/features/labels/presentation/label_change_failure.dart';
import 'package:vikunja_mobile/features/projects/presentation/board/column_changes.dart';
import 'package:vikunja_mobile/features/projects/presentation/manage/project_change_failure.dart';
import 'package:vikunja_mobile/features/projects/presentation/project_move_failure.dart';
import 'package:vikunja_mobile/features/sharing/presentation/share_texts.dart';
import 'package:vikunja_mobile/features/smart_lists/presentation/saved_filter_failure.dart';
import 'package:vikunja_mobile/features/tasks/presentation/details/comment_messages.dart';
import 'package:vikunja_mobile/features/teams/presentation/team_failure.dart';

import '../../helpers/network_failures.dart';
import '../../helpers/pump_app.dart';

typedef _Texts = ({
  String Function(AppLocalizations, Object) text,
  String Function(AppLocalizations) unconfirmed,
  String Function(AppLocalizations) needsConnection,
});

// An online write whose answer was lost may have been carried out, by the
// outbox's rule: its text says so, so that the user checks before sending
// it twice. One that never reached the server says it needs a connection.
void main() {
  const lostConnection = NetworkFailure(
    NetworkProblem.unreachable,
    cause:
        'Error Domain=NSURLErrorDomain Code=-1005 '
        '"The network connection was lost."',
  );
  const readTimeout = NetworkFailure(NetworkProblem.timeout);
  const notConnected = NetworkFailure(
    NetworkProblem.unreachable,
    cause:
        'Error Domain=NSURLErrorDomain Code=-1009 '
        '"The Internet connection appears to be offline."',
  );
  const connectTimeout = NetworkFailure(
    NetworkProblem.timeout,
    cause: ConnectTimedOut(),
  );

  final mayHaveArrived = {
    'a connection reset (Cronet)': connectionReset,
    'a lost connection (NSURLSession)': lostConnection,
    'a timeout after sending': readTimeout,
  };
  final neverSent = {
    'a refused connection': offline,
    'no internet (NSURLSession)': notConnected,
    'a connect timeout': connectTimeout,
  };

  final writes = <String, _Texts>{
    'a share change': (
      text: (l10n, error) =>
          shareFailureText(l10n, error, ShareChange.addPerson),
      unconfirmed: (l10n) => l10n.shareFailureUnconfirmed,
      needsConnection: (l10n) => l10n.shareFailureOffline,
    ),
    'a new link share': (
      text: (l10n, error) =>
          shareFailureText(l10n, error, ShareChange.createLink),
      unconfirmed: (l10n) => l10n.shareFailureUnconfirmed,
      needsConnection: (l10n) => l10n.shareFailureOffline,
    ),
    'a label change': (
      text: labelChangeFailureText,
      unconfirmed: (l10n) => l10n.labelsUnconfirmed,
      needsConnection: (l10n) => l10n.labelsNeedsConnection,
    ),
    'a new team': (
      text: (l10n, error) => teamFailureText(l10n, error, TeamChange.create),
      unconfirmed: (l10n) => l10n.teamUnconfirmed,
      needsConnection: (l10n) => l10n.teamsNewOffline,
    ),
    'a new member': (
      text: (l10n, error) => teamFailureText(l10n, error, TeamChange.addMember),
      unconfirmed: (l10n) => l10n.teamUnconfirmed,
      needsConnection: (l10n) => l10n.teamAddMemberOffline,
    ),
    'a team change': (
      text: (l10n, error) =>
          teamFailureText(l10n, error, TeamChange.toggleAdmin),
      unconfirmed: (l10n) => l10n.teamUnconfirmed,
      needsConnection: (l10n) => l10n.teamNeedsConnection,
    ),
    'a project change from its screen': (
      text: (l10n, error) =>
          projectChangeFailureText(l10n, error, ProjectChange.favourite),
      unconfirmed: (l10n) => l10n.projectChangeUnconfirmed,
      needsConnection: (l10n) => l10n.projectChangeNeedsConnection,
    ),
    'a new project': (
      text: (l10n, error) =>
          projectChangeFailureText(l10n, error, ProjectChange.create),
      unconfirmed: (l10n) => l10n.projectFormUnconfirmed,
      needsConnection: (l10n) => l10n.projectChangeNeedsConnection,
    ),
    'a duplicated project': (
      text: (l10n, error) =>
          projectChangeFailureText(l10n, error, ProjectChange.duplicate),
      unconfirmed: (l10n) => l10n.projectFormUnconfirmed,
      needsConnection: (l10n) => l10n.projectChangeNeedsConnection,
    ),
    'a view': (
      text: (l10n, error) =>
          projectChangeFailureText(l10n, error, ProjectChange.view),
      unconfirmed: (l10n) => l10n.projectFormUnconfirmed,
      needsConnection: (l10n) => l10n.projectChangeNeedsConnection,
    ),
    'a project move': (
      text: (l10n, error) =>
          projectMoveFailureText(l10n, error, parentChanged: false),
      unconfirmed: (l10n) => l10n.projectMoveUnconfirmed,
      needsConnection: (l10n) => l10n.projectMoveNeedsConnection,
    ),
    'a saved filter form': (
      text: (l10n, error) =>
          savedFilterFailureText(l10n, error, fromForm: true),
      unconfirmed: (l10n) => l10n.projectFormUnconfirmed,
      needsConnection: (l10n) => l10n.savedFilterChangeNeedsConnection,
    ),
    'a saved filter change': (
      text: (l10n, error) =>
          savedFilterFailureText(l10n, error, fromForm: false),
      unconfirmed: (l10n) => l10n.projectChangeUnconfirmed,
      needsConnection: (l10n) => l10n.savedFilterChangeNeedsConnection,
    ),
    'an API token or session change': (
      text: accountSecurityFailureText,
      unconfirmed: (l10n) => l10n.accountSecurityUnconfirmed,
      needsConnection: (l10n) => l10n.accountSecurityNeedsConnection,
    ),
    'an account settings change': (
      text: accountSettingsFailureText,
      unconfirmed: (l10n) => l10n.accountSettingsUnconfirmed,
      needsConnection: (l10n) => l10n.accountSettingsNeedsConnection,
    ),
    'an avatar upload': (
      text: avatarUploadFailureText,
      unconfirmed: (l10n) => l10n.accountSettingsUnconfirmed,
      needsConnection: (l10n) => l10n.accountSettingsNeedsConnection,
    ),
    'a comment sent': (
      text: (l10n, error) => commentFailureText(l10n, error, CommentWrite.send),
      unconfirmed: (l10n) => l10n.commentFailedUnconfirmed,
      needsConnection: (l10n) => l10n.commentFailedNeedsConnection,
    ),
    'a comment saved': (
      text: (l10n, error) => commentFailureText(l10n, error, CommentWrite.save),
      unconfirmed: (l10n) => l10n.commentFailedUnconfirmed,
      needsConnection: (l10n) => l10n.commentFailedNeedsConnection,
    ),
    'an attachment change': (
      text: attachmentFailureText,
      unconfirmed: (l10n) => l10n.attachmentUnconfirmed,
      needsConnection: (l10n) => l10n.attachmentNeedsConnection,
    ),
    'a column change': (
      text: (l10n, error) =>
          columnChangeFailureText(l10n, error, ColumnChange.create),
      unconfirmed: (l10n) => l10n.boardColumnUnconfirmed,
      needsConnection: (l10n) => l10n.boardColumnNeedsConnection,
    ),
  };

  for (final MapEntry(key: what, value: texts) in writes.entries) {
    group(what, () {
      for (final MapEntry(key: failed, value: failure)
          in mayHaveArrived.entries) {
        test('after $failed says it could not be confirmed', () {
          expect(texts.text(en, failure), texts.unconfirmed(en));
        });
      }
      for (final MapEntry(key: failed, value: failure) in neverSent.entries) {
        test('after $failed says it needs a connection', () {
          expect(texts.text(en, failure), texts.needsConnection(en));
        });
      }
    });
  }

  group('a write that can simply be tried again needs a connection after '
      'a reset too:', () {
    for (final (what, text, needsConnection) in [
      (
        'a reaction',
        (Object error) => commentFailureText(en, error, CommentWrite.react),
        en.commentFailedNeedsConnection,
      ),
      (
        'deleting a comment',
        (Object error) => commentFailureText(en, error, CommentWrite.delete),
        en.commentFailedNeedsConnection,
      ),
      (
        'a download',
        (Object error) => attachmentFailureText(en, error, download: true),
        en.attachmentNeedsConnection,
      ),
    ]) {
      test(what, () {
        expect(text(connectionReset), needsConnection);
        expect(text(readTimeout), needsConnection);
      });
    }
  });

  test('the share list is read again after a change that may have been '
      'made, not after one that never left', () {
    expect(shareListOutdatedBy(connectionReset), isTrue);
    expect(shareListOutdatedBy(readTimeout), isTrue);
    expect(shareListOutdatedBy(offline), isFalse);
    expect(shareListOutdatedBy(connectTimeout), isFalse);
  });

  test('only a network failure counts, and none that got no token', () {
    expect(mayHaveApplied(connectionReset), isTrue);
    expect(mayHaveApplied(const ServerFailure(502)), isFalse);
    expect(mayHaveApplied(const UnexpectedResponse(null)), isFalse);
    expect(
      mayHaveApplied(
        const NetworkFailure(
          NetworkProblem.timeout,
          cause: RefreshDeferred.race,
        ),
      ),
      isFalse,
    );
    expect(
      mayHaveApplied(
        const NetworkFailure(
          NetworkProblem.timeout,
          cause: ProcessLockTimeout('tokens'),
        ),
      ),
      isFalse,
    );
  });
}
