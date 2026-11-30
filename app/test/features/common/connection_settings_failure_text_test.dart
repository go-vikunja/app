import 'package:flutter_test/flutter_test.dart';
import 'package:vikunja_domain/vikunja_domain.dart';
import 'package:vikunja_mobile/app/l10n/l10n.dart';
import 'package:vikunja_mobile/core/auth/failed_without_token.dart';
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
import 'package:vikunja_mobile/features/tasks/presentation/details/comments_section.dart';
import 'package:vikunja_mobile/features/tasks/presentation/details/task_detail_actions.dart';
import 'package:vikunja_mobile/features/tasks/presentation/follow/follow_controller.dart';
import 'package:vikunja_mobile/features/tasks/presentation/open/task_opener.dart';
import 'package:vikunja_mobile/features/tasks/presentation/rich_text/attachment_image_view.dart';
import 'package:vikunja_mobile/features/teams/presentation/team_failure.dart';
import 'package:vikunja_mobile/features/trash/presentation/trash_failure_text.dart';

import '../../helpers/pump_app.dart';

// A request the connection settings stopped is no outage: no text may call
// it a missing connection or an unconfirmed change, and each points to the
// settings (decision log: Connections).
void main() {
  final settingsProblems = [
    for (final problem in NetworkProblem.values)
      if (problem.concernsConnectionSettings) problem,
  ];

  final actions = <String, String Function(AppLocalizations, Object)>{
    'a share change': (l10n, error) =>
        shareFailureText(l10n, error, ShareChange.addPerson),
    'a label change': labelChangeFailureText,
    'a team change': (l10n, error) =>
        teamFailureText(l10n, error, TeamChange.toggleAdmin),
    'a project change from its screen': (l10n, error) =>
        projectChangeFailureText(l10n, error, ProjectChange.favourite),
    'a project form': (l10n, error) =>
        projectChangeFailureText(l10n, error, ProjectChange.edit),
    'a project move': (l10n, error) =>
        projectMoveFailureText(l10n, error, parentChanged: false),
    'a saved filter form': (l10n, error) =>
        savedFilterFailureText(l10n, error, fromForm: true),
    'a saved filter change': (l10n, error) =>
        savedFilterFailureText(l10n, error, fromForm: false),
    'an account security change': accountSecurityFailureText,
    'an account settings change': accountSettingsFailureText,
    'an avatar upload': avatarUploadFailureText,
    'a comment': (l10n, error) =>
        commentFailureText(l10n, error, CommentWrite.send),
    'a reaction': (l10n, error) =>
        commentFailureText(l10n, error, CommentWrite.react),
    'an attachment change': attachmentFailureText,
    'an attachment download': (l10n, error) =>
        attachmentFailureText(l10n, error, download: true),
    'a column change': (l10n, error) =>
        columnChangeFailureText(l10n, error, ColumnChange.rename),
    'opening a task': taskOpenFailureText,
    'following': followFailureText,
    'a restore': (l10n, error) =>
        trashFailureText(l10n, error, TrashAction.restoreTask),
    'duplicating a task': taskDuplicateFailureText,
  };

  for (final problem in settingsProblems) {
    group('$problem', () {
      final failure = NetworkFailure(problem);

      test('is no outage', () {
        expect(failedOnConnectionSettings(failure), isTrue);
        expect(failedAsOutage(failure), isFalse);
      });

      for (final MapEntry(key: what, value: text) in actions.entries) {
        test('$what points to the connection settings', () {
          expect(text(en, failure), en.actionFailureConnectionSettings);
        });
      }

      test('a notice of a failed read says it failed, and points to the '
          'settings', () {
        final at = DateTime.utc(2026, 11, 20, 9);
        final settings = en.actionFailureConnectionSettings;
        expect(
          commentsFailureText(en, failure),
          '${en.commentsFailed}\n'
          '$settings',
        );
        expect(
          commentsStoredText(en, at, failure, now: at),
          '${commentsStoredText(en, at, const ServerFailure(502), now: at)}\n'
          '$settings',
        );
        expect(
          attachmentImageFailureText(en, failure),
          '${en.richTextImageFailed}\n$settings',
        );
      });
    });
  }

  test('a failure that may pass keeps its words', () {
    const offline = NetworkFailure(NetworkProblem.unreachable);
    const timeout = NetworkFailure(NetworkProblem.timeout);
    expect(failedOnConnectionSettings(offline), isFalse);
    expect(noOutageFailureText(en, offline), isNull);
    expect(noOutageFailureText(en, timeout), isNull);
    expect(labelChangeFailureText(en, offline), en.labelsNeedsConnection);
    expect(labelChangeFailureText(en, timeout), en.labelsUnconfirmed);
    expect(taskOpenFailureText(en, offline), en.taskOpenOffline);
    expect(commentsFailureText(en, offline), en.commentsNeedConnection);
    expect(attachmentImageFailureText(en, offline), en.richTextImageOffline);
    expect(
      readFailureText(
        en,
        const ServerFailure(500),
        offline: 'offline',
        failed: 'failed',
      ),
      'failed',
    );
  });

  test('in German too', () {
    const failure = NetworkFailure(NetworkProblem.clientCertificate);
    expect(
      labelChangeFailureText(de, failure),
      de.actionFailureConnectionSettings,
    );
    expect(
      commentsFailureText(de, failure),
      '${de.commentsFailed}\n${de.actionFailureConnectionSettings}',
    );
  });
}
