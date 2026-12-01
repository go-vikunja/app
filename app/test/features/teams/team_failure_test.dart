import 'package:flutter_test/flutter_test.dart';
import 'package:vikunja_domain/vikunja_domain.dart';
import 'package:vikunja_logic/vikunja_logic.dart';
import 'package:vikunja_mobile/core/repositories/team_repository.dart';
import 'package:vikunja_mobile/features/teams/presentation/team_failure.dart';

import '../../helpers/pump_app.dart';

void main() {
  for (final l10n in [en, de]) {
    group(l10n.localeName, () {
      test('an empty name (6001) asks for a valid name', () {
        expect(
          teamFailureText(
            l10n,
            const DomainError(
              400,
              code: 6001,
              message: 'The team name cannot be empty',
            ),
            TeamChange.create,
          ),
          l10n.teamInvalid,
        );
      });

      test('a server error in our words', () {
        expect(
          teamFailureText(
            l10n,
            const ServerFailure(500, message: 'Internal Server Error'),
            TeamChange.edit,
          ),
          l10n.actionFailureServerError,
        );
      });

      test('an unmapped refusal keeps the server detail', () {
        expect(
          teamFailureText(
            l10n,
            const DomainError(400, code: 9999, message: 'Odd'),
            TeamChange.edit,
          ),
          l10n.teamRefused('Odd'),
        );
      });

      test('a leave a fresh read refused says why, not to try again', () {
        String text(TeamLeaveRule rule, {bool member = true}) =>
            teamFailureText(
              l10n,
              TeamLeaveRefused(rule, member: member),
              TeamChange.leave,
            );

        expect(
          text(TeamLeaveRule.makeSomeoneAdminFirst),
          l10n.teamLeaveOnlyAdminRefused,
        );
        expect(text(TeamLeaveRule.deleteInstead), l10n.teamLastMemberRefused);
        expect(
          text(TeamLeaveRule.unavailable),
          l10n.teamLeaveLastMemberRefused,
        );
        expect(text(TeamLeaveRule.unavailable, member: false), l10n.teamGone);
      });

      test('a request the connection settings stopped points to them, in '
          'every change', () {
        for (final change in TeamChange.values) {
          expect(
            teamFailureText(
              l10n,
              const NetworkFailure(NetworkProblem.clientCertificate),
              change,
            ),
            l10n.actionFailureConnectionSettings,
            reason: '$change',
          );
        }
      });
    });
  }
}
