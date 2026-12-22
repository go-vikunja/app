import 'package:flutter_test/flutter_test.dart';
import 'package:vikunja_domain/vikunja_domain.dart';

void main() {
  test('the defaults delete the webhooks and keep the share links, as the '
      "server's and the web's do", () {
    const cleanup = AccessLossCleanup();

    expect(cleanup.deleteWebhooks, isTrue);
    expect(cleanup.revokeLinkShares, isFalse);
  });

  test('equal by value', () {
    AccessLossCleanup built({required bool revoke}) =>
        AccessLossCleanup(deleteWebhooks: false, revokeLinkShares: revoke);

    expect(built(revoke: true), built(revoke: true));
    expect(built(revoke: true).hashCode, built(revoke: true).hashCode);
    expect(built(revoke: true), isNot(built(revoke: false)));
    expect(const AccessLossCleanup(), isNot(built(revoke: false)));
    expect(
      '${const AccessLossCleanup()}',
      'AccessLossCleanup(deleteWebhooks: true, revokeLinkShares: false)',
    );
  });
}
