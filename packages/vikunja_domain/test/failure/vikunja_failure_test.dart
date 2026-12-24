import 'package:flutter_test/flutter_test.dart';
import 'package:vikunja_domain/vikunja_domain.dart';

void main() {
  test('a 404 without a code means the route is absent', () {
    expect(const NotFound().routeAbsent, isTrue);
    expect(const NotFound(code: 3001).routeAbsent, isFalse);
  });

  test('fixed codes', () {
    expect(const TokenRejected().code, 11);
    expect(const RefreshRaceLost().code, 16004);
    expect(const RateLimited().code, isNull);
    expect(const NetworkFailure(NetworkProblem.timeout).code, isNull);
  });

  test('an account is unavailable when disabled or locked', () {
    for (final code in [1020, 1040]) {
      expect(DomainError(412, code: code).accountUnavailable, isTrue);
      expect(DomainError(400, code: code).accountUnavailable, isFalse);
    }
    // A locked account before 2.7.0, a reserved username since.
    expect(const DomainError(412, code: 1026).accountUnavailable, isFalse);
  });

  test('a task or project is gone when deleted or in the trash', () {
    for (final code in [4002, 4040]) {
      expect(NotFound(code: code).taskGone, isTrue, reason: '$code');
      expect(NotFound(code: code).projectGone, isFalse, reason: '$code');
    }
    for (final code in [3001, 3018]) {
      expect(NotFound(code: code).projectGone, isTrue, reason: '$code');
      expect(NotFound(code: code).taskGone, isFalse, reason: '$code');
    }
    for (final failure in [
      const NotFound(),
      const NotFound(code: 4009),
      const NotFound(code: 3014),
      const TeamMemberMissing(),
    ]) {
      expect(failure.taskGone, isFalse, reason: '$failure');
      expect(failure.projectGone, isFalse, reason: '$failure');
    }
    expect(switch (const NotFound(code: 4040) as VikunjaFailure) {
      NotFound(projectGone: true) => 'project gone',
      NotFound(taskGone: true) => 'task gone',
      _ => 'other',
    }, 'task gone');
  });

  test('a 404 carries what the server tells about the trash only when '
      'given; it does not change what is gone', () {
    expect(const NotFound().trash, isNull);
    expect(const NotFound(code: 4040).trash, isNull);
    expect(const RelatedTaskMissing(5, code: 4040).trash, isNull);
    expect(const TeamMemberMissing().trash, isNull);

    final task = NotFound(
      code: 4040,
      trash: TrashDetails(
        id: 2,
        deletedAt: DateTime.utc(2026, 11, 9, 7, 16, 25),
        deletedBy: const User(id: 6, username: 'fixtureowner'),
        canRestore: true,
        projectId: 10,
      ),
    );
    expect(task.trash!.projectId, 10);
    expect(task.trash!.trashedRootId, isNull);
    expect(task.taskGone, isTrue);
    expect(task.projectGone, isFalse);
    expect(task.routeAbsent, isFalse);

    const project = NotFound(
      code: 3018,
      trash: TrashDetails(id: 11, trashedRootId: 6, canRestoreRoot: true),
    );
    expect(project.trash!.canRestore, isFalse);
    expect(project.trash!.deletedAt, isNull);
    expect(project.projectGone, isTrue);
    expect(project.taskGone, isFalse);
    expect('$project', 'NotFound(code: 3018)');
  });

  test('trash details are equal by value', () {
    TrashDetails details() => TrashDetails(
      id: 2,
      deletedAt: DateTime.utc(2026, 11, 9),
      deletedBy: const User(id: -3, username: 'link-share-3', name: 'Link'),
      canRestore: true,
      projectId: 10,
    );

    expect(details(), details());
    expect(details().hashCode, details().hashCode);
    expect(details(), isNot(const TrashDetails(id: 2)));
  });

  test('a missing related task is a 404 with the code the server sent for '
      'the other task, which is not the task itself gone', () {
    for (final code in [4040, 3018]) {
      final failure = RelatedTaskMissing(5, code: code);

      expect(failure.code, code);
      expect(failure.taskGone, isFalse);
      expect(failure.projectGone, isFalse);
    }
  });

  test('a missing related task is a 404 with code 4002 that names the '
      'other task', () {
    const failure = RelatedTaskMissing(5, message: 'This task does not exist');

    expect(failure, isA<NotFound>());
    expect(failure.code, 4002);
    expect(failure.taskGone, isFalse);
    expect(failure.routeAbsent, isFalse);
    expect(failure.otherTaskId, 5);
    expect(failure.message, 'This task does not exist');
    expect('$failure', 'RelatedTaskMissing(5)');
    expect(switch (failure as VikunjaFailure) {
      RelatedTaskMissing(:final otherTaskId) => 'related $otherTaskId',
      NotFound() => 'task gone',
      _ => 'other',
    }, 'related 5');
  });

  test('a file above the limit is a 413 domain error with its code', () {
    const failure = FileTooLarge(code: 4012, message: 'of 0 bytes');

    expect(failure, isA<DomainError>());
    expect(failure.statusCode, 413);
    expect(failure.code, 4012);
    expect('$failure', 'FileTooLarge(code: 4012)');
    expect(switch (failure as VikunjaFailure) {
      FileTooLarge(:final code) => 'too large $code',
      DomainError() => 'domain',
      _ => 'other',
    }, 'too large 4012');
  });

  test('a move asked first is a 409 domain error with code 3022 and the '
      'counts at stake', () {
    const failure = AccessLossNeedsConfirmation(
      webhooks: 2,
      linkShares: 0,
      message: 'confirm',
    );

    expect(failure, isA<DomainError>());
    expect(failure.statusCode, 409);
    expect(failure.code, 3022);
    expect(failure.webhooks, 2);
    expect(failure.linkShares, 0);
    expect(const AccessLossNeedsConfirmation().webhooks, isNull);
    expect(
      '$failure',
      'AccessLossNeedsConfirmation(webhooks: 2, linkShares: 0)',
    );
    expect(switch (failure as VikunjaFailure) {
      AccessLossNeedsConfirmation(:final webhooks) => 'asked $webhooks',
      DomainError() => 'domain',
      _ => 'other',
    }, 'asked 2');
  });

  test('a gone link share ends the session with its own reason', () {
    const failure = LinkShareGone(code: 13003, message: 'token invalid');

    expect(failure, isA<SessionEnded>());
    expect(failure.reason, SessionEndReason.linkShareGone);
    expect(failure.code, 13003);
    expect(const LinkShareGone().code, isNull);
    expect('$failure', 'LinkShareGone(code: 13003)');
    expect(switch (failure as VikunjaFailure) {
      LinkShareGone() => 'link gone',
      SessionEnded() => 'session',
      _ => 'other',
    }, 'link gone');
  });

  test('toString never includes the server message', () {
    const message = 'secret detail';
    final failures = <VikunjaFailure>[
      const TokenRejected(message: message),
      const SessionEnded(
        SessionEndReason.expired,
        code: 16003,
        message: message,
      ),
      const RefreshRaceLost(message: message),
      const OAuthFailure(
        OAuthProblem.pkceMismatch,
        code: 17006,
        message: message,
      ),
      const Forbidden(message: message),
      const NotFound(message: message),
      const RelatedTaskMissing(5, message: message),
      const ValidationFailed(
        fieldErrors: {
          'title': [message],
        },
        message: message,
      ),
      const RateLimited(message: message),
      const ServerFailure(500, message: message),
      const DomainError(400, code: 4029, message: message),
      const FileTooLarge(code: 4035, message: message),
      const AccessLossNeedsConfirmation(webhooks: 1, message: message),
      const LinkShareGone(code: 13003, message: message),
      const DescriptionConflict(),
      const UnexpectedResponse(418, message: message),
    ];

    for (final failure in failures) {
      expect('$failure', isNot(contains(message)), reason: '$failure');
    }
  });

  test('every failure is exhaustively matchable', () {
    String describe(VikunjaFailure failure) => switch (failure) {
      NetworkFailure() => 'network',
      TokenRejected() => 'token',
      SessionEnded() => 'session',
      RefreshRaceLost() => 'race',
      OAuthFailure() => 'oauth',
      Forbidden() => 'forbidden',
      NotFound() => 'not found',
      ValidationFailed() => 'validation',
      RateLimited() => 'rate',
      ServerFailure() => 'server',
      DomainError() => 'domain',
      DescriptionConflict() => 'description conflict',
      UnexpectedResponse() => 'unexpected',
    };

    expect(describe(const RateLimited()), 'rate');
  });

  test('only the problems the connection settings cause or fix concern '
      'them', () {
    expect(
      {
        for (final problem in NetworkProblem.values)
          if (problem.concernsConnectionSettings) problem,
      },
      {
        NetworkProblem.clientCertificate,
        NetworkProblem.cleartextBlocked,
        NetworkProblem.profileLocked,
        NetworkProblem.profileIncomplete,
        NetworkProblem.profileDamaged,
      },
    );
  });

  test('a missing team member is a not found of an existing route', () {
    const failure = TeamMemberMissing();

    expect(failure, isA<NotFound>());
    expect(failure.routeAbsent, isFalse);
    expect(failure.code, isNull);
    expect(failure.toString(), 'TeamMemberMissing');
  });
}
