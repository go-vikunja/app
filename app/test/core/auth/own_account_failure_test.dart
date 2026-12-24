import 'package:flutter_test/flutter_test.dart';
import 'package:vikunja_domain/vikunja_domain.dart';
import 'package:vikunja_mobile/core/auth/own_account_failure.dart';
import 'package:vikunja_mobile/core/auth/session_manager.dart';

import '../../helpers/auth_fakes.dart';
import '../../helpers/server_connections.dart';

void main() {
  final now = DateTime.utc(2026, 10, 21, 12);
  const alice = User(id: 7, username: 'alice');
  const disabled = SessionEnded(SessionEndReason.accountDisabled, code: 1020);
  const locked = SessionEnded(SessionEndReason.accountLocked, code: 1040);
  late AuthFakes auth;
  late SessionManager session;
  late String accountId;

  setUp(() async {
    auth = AuthFakes();
    accountId = (await auth.seedAccount(
      fullServer270(),
      tokens: issueTokens(issuedAt: now),
    )).id;
    session = SessionManagers(
      tokenStore: auth.tokenStore,
      clockOffsets: auth.clockOffsets,
      tokenGateway: auth.tokenGateway,
      connectionFor: (id) async => (await auth.registry.find(id))?.connection,
      markNeedsReauth: auth.registry.markNeedsReauth,
      clock: () => now,
      sleep: (_) async {},
    ).forAccount(accountId);
  });

  Future<bool> needsReauth() async =>
      (await auth.registry.find(accountId))!.account.needsReauth;

  test('an own account that works was not the one refused', () async {
    expect(await ownAccountFailure(session, () async => alice), isNull);
    expect(auth.tokenGateway.refreshedTokens, isEmpty);
  });

  for (final ended in [disabled, locked]) {
    test('${ended.reason.name}: the refresh ends the session', () async {
      auth.tokenGateway.onRefresh = (_) async => throw ended;

      expect(
        await ownAccountFailure(session, () async => throw ended),
        isA<SessionEnded>().having((f) => f.reason, 'reason', ended.reason),
      );
      expect(await needsReauth(), isTrue);
    });
  }

  test('a refresh that gets no answer leaves the session alone', () async {
    auth.tokenGateway.onRefresh = (_) async =>
        throw const NetworkFailure(NetworkProblem.unreachable);

    expect(
      await ownAccountFailure(session, () async => throw disabled),
      isA<NetworkFailure>(),
    );
    expect(await needsReauth(), isFalse);
  });

  test('an account that works again by the refresh waits for the next '
      'attempt', () async {
    auth.tokenGateway.onRefresh = (_) async => issueTokens(issuedAt: now);

    expect(
      await ownAccountFailure(session, () async => throw locked),
      isA<TokenRejected>(),
    );
    expect(await needsReauth(), isFalse);
  });

  test('a check without an answer says nothing about whose it was', () async {
    for (final failure in const <VikunjaFailure>[
      NetworkFailure(NetworkProblem.timeout),
      ServerFailure(502),
      SessionEnded(SessionEndReason.expired, code: 16003),
    ]) {
      expect(
        await ownAccountFailure(session, () async => throw failure),
        failure,
      );
    }
    expect(auth.tokenGateway.refreshedTokens, isEmpty);
  });
}
