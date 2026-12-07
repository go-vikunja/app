import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vikunja_domain/vikunja_domain.dart';
import 'package:vikunja_mobile/app/l10n/l10n.dart';
import 'package:vikunja_mobile/app/theme/app_theme.dart';
import 'package:vikunja_mobile/features/common/presentation/centered_scroll_view.dart';
import 'package:vikunja_mobile/features/common/presentation/data_failure_card.dart';

import '../../helpers/auth_fakes.dart';

void main() {
  for (final (name, error, stale, icon) in [
    (
      'a refresh that found no connection',
      const NetworkFailure(NetworkProblem.unreachable),
      true,
      Icons.cloud_off_outlined,
    ),
    (
      'a refresh the server failed',
      const ServerFailure(502),
      true,
      Icons.error_outline,
    ),
    (
      'a refresh the server refused',
      const ServerFailure(403),
      true,
      Icons.error_outline,
    ),
    (
      'a refresh whose client certificate was refused',
      const NetworkFailure(NetworkProblem.clientCertificate),
      true,
      Icons.error_outline,
    ),
    (
      'a refresh after the session ended',
      const SessionEnded(SessionEndReason.expired),
      true,
      Icons.error_outline,
    ),
    (
      'a load that found no connection',
      const NetworkFailure(NetworkProblem.unreachable),
      false,
      Icons.cloud_off_outlined,
    ),
    (
      'a load the server failed',
      const ServerFailure(502),
      false,
      Icons.error_outline,
    ),
    (
      'a load the server refused',
      const ServerFailure(403),
      false,
      Icons.error_outline,
    ),
    (
      'a load whose client certificate was refused',
      const NetworkFailure(NetworkProblem.clientCertificate),
      false,
      Icons.error_outline,
    ),
    (
      'a load after the session ended',
      const SessionEnded(SessionEndReason.expired),
      false,
      Icons.error_outline,
    ),
  ]) {
    testWidgets(
      '$name shows ${icon == Icons.cloud_off_outlined ? 'the '
                'offline icon' : 'an error icon'}',
      (tester) async {
        await tester.pumpWidget(
          ProviderScope(
            overrides: AuthFakes().overrides,
            child: MaterialApp(
              theme: AppTheme.light(),
              localizationsDelegates: appLocalizationsDelegates,
              supportedLocales: appSupportedLocales,
              home: Scaffold(
                body: DataFailureCard(
                  error: error,
                  stale: stale,
                  onRetry: () {},
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byIcon(icon), findsOneWidget);
        expect(
          find.byIcon(
            icon == Icons.error_outline
                ? Icons.cloud_off_outlined
                : Icons.error_outline,
          ),
          findsNothing,
        );
      },
    );
  }

  testWidgets('a failed load on a centred page keeps the card to its texts, '
      'centred, rather than filling the page', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: AuthFakes().overrides,
        child: MaterialApp(
          theme: AppTheme.light(),
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: appSupportedLocales,
          home: Scaffold(
            body: CenteredScrollView(
              child: DataFailureCard(
                error: const SessionEnded(SessionEndReason.expired),
                stale: false,
                onRetry: () {},
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final page = tester.getRect(find.byType(Scaffold));
    final card = tester.getRect(find.byType(Card));
    expect(card.height, lessThan(page.height / 2));
    expect(card.center.dy, moreOrLessEquals(page.center.dy, epsilon: 1));
  });
}
