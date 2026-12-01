import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:vikunja_mobile/app/router/app_router.dart';
import 'package:vikunja_mobile/core/auth/auth_providers.dart';
import 'package:vikunja_mobile/core/auth/oauth_client.dart';
import 'package:vikunja_mobile/core/sync/sync_status.dart';
import 'package:vikunja_mobile/features/home/presentation/reauth_banner.dart';
import 'package:vikunja_mobile/features/onboarding/application/previous_app.dart';
import 'package:vikunja_mobile/features/onboarding/presentation/previous_app_note.dart';
import 'package:vikunja_mobile/features/sync/presentation/first_sync_screen.dart';

import '../../helpers/auth_fakes.dart';
import '../../helpers/pump_app.dart';
import '../../helpers/server_connections.dart';
import '../../helpers/sync_fakes.dart';

final class _Fixed extends PreviousApp {
  new(this._state);

  final PreviousAppState _state;

  @override
  Future<PreviousAppState> build() async => _state;
}

void main() {
  final now = DateTime(2026, 11, 13, 9);
  // pumpSignedInApp's account.
  final activeId = accountIdFor(fullServer270().rootUri, 7);
  const note = PreviousAppNote(serverFilledIn: true, placedWidgets: 0);

  /// On the first-sync screen, with the run held open until [run]
  /// completes; a completer is created here, in the test's zone.
  Future<void> pumpFirstSync(
    WidgetTester tester,
    PreviousAppState previous, {
    Completer<void>? run,
    bool onboarded = true,
  }) async {
    final data = SyncFakes(now: now, status: const SyncNeverRun());
    final held = run ?? Completer<void>();
    data.engine.onEnsureInitialSync = () => held.future;
    await pumpSignedInApp(
      tester,
      sync: data,
      auth: AuthFakes(notificationsOnboarded: onboarded),
      now: now,
      settle: false,
      overrides: [previousAppProvider.overrideWith(() => _Fixed(previous))],
    );
    await pumpUntil(tester, find.text(en.syncPhaseAccount));
  }

  String location(WidgetTester tester) =>
      containerOf(tester).read(appRouterProvider).state.matchedLocation;

  testWidgets('a kept session of the previous app shows the note, that the '
      'user is still signed in', (tester) async {
    await pumpFirstSync(
      tester,
      PreviousAppState(note: note, session: PreviousAppSessionKept(activeId)),
    );

    expect(find.byType(PreviousAppNoteCard), findsOneWidget);
    expect(find.text(en.previousAppNoteTitle), findsOneWidget);
    expect(find.text(en.previousAppNoteSignedIn), findsOneWidget);
    expect(find.text(en.previousAppNoteSignInAgain), findsNothing);
    expect(find.text(en.previousAppNoteWidgets), findsNothing);
  });

  testWidgets('with widgets of the previous app placed, says how to set them '
      'up', (tester) async {
    await pumpFirstSync(
      tester,
      PreviousAppState(
        note: const PreviousAppNote(serverFilledIn: true, placedWidgets: 1),
        session: PreviousAppSessionKept(activeId),
      ),
    );

    expect(find.text(en.previousAppNoteWidgets), findsOneWidget);
    expect(find.text(en.previousAppNoteWidgetsAfterSignIn), findsNothing);
  });

  for (final (onboarded, next) in [
    (false, AppRoutes.notificationsSetup),
    (true, AppRoutes.overview),
  ]) {
    testWidgets('with a kept session the note stays after the sync, with '
        'Continue, which goes on to $next', (tester) async {
      final run = Completer<void>();
      await pumpFirstSync(
        tester,
        PreviousAppState(note: note, session: PreviousAppSessionKept(activeId)),
        run: run,
        onboarded: onboarded,
      );

      run.complete();
      await tester.pumpAndSettle();
      expect(location(tester), AppRoutes.firstSync);
      expect(find.byType(PreviousAppNoteCard), findsOneWidget);
      expect(find.text(en.firstSyncDone), findsOneWidget);
      expect(find.text(en.syncPhaseAccount), findsNothing);
      expect(find.text(en.firstSyncCancel), findsNothing);

      await tester.ensureVisible(find.text(en.firstSyncContinue));
      await tester.tap(find.text(en.firstSyncContinue));
      await tester.pumpAndSettle();
      expect(location(tester), next);
      expect(find.byType(FirstSyncScreen), findsNothing);
      expect(containerOf(tester).read(previousAppProvider).value?.note, isNull);
    });
  }

  testWidgets('a session that ends while the note waits keeps Continue, '
      'below the banner, and Continue goes on to the shell', (tester) async {
    final run = Completer<void>();
    await pumpFirstSync(
      tester,
      PreviousAppState(note: note, session: PreviousAppSessionKept(activeId)),
      run: run,
    );
    run.complete();
    await tester.pumpAndSettle();

    await containerOf(tester)
        .read(accountRegistryProvider)
        .markNeedsReauth(activeId);
    await tester.pumpAndSettle();
    expect(location(tester), AppRoutes.firstSync);
    expect(find.byType(AccountReauthBanner), findsOneWidget);
    expect(find.byType(PreviousAppNoteCard), findsOneWidget);
    expect(find.text(en.firstSyncCancel), findsNothing);

    await tester.ensureVisible(find.text(en.firstSyncContinue));
    await tester.tap(find.text(en.firstSyncContinue));
    await tester.pumpAndSettle();
    expect(location(tester), AppRoutes.overview);
    expect(find.byType(FirstSyncScreen), findsNothing);
  });

  for (final (name, previous) in [
    (
      'without a note',
      PreviousAppState(session: PreviousAppSessionKept(activeId)),
    ),
    (
      'with a note for another account',
      const PreviousAppState(
        note: note,
        session: PreviousAppSessionKept('another'),
      ),
    ),
  ]) {
    testWidgets('a finished sync $name leaves at once', (tester) async {
      final run = Completer<void>();
      await pumpFirstSync(tester, previous, run: run);

      run.complete();
      await tester.pumpAndSettle();
      expect(location(tester), AppRoutes.overview);
      expect(find.byType(FirstSyncScreen), findsNothing);
    });
  }

  for (final (name, previous) in [
    (
      'for another account',
      const PreviousAppState(
        note: note,
        session: PreviousAppSessionKept('another'),
      ),
    ),
    (
      'without a note',
      PreviousAppState(session: PreviousAppSessionKept(activeId)),
    ),
    (
      'for a lost session',
      const PreviousAppState(note: note, session: PreviousAppSessionLost()),
    ),
    ('for an untried session', const PreviousAppState(note: note)),
  ]) {
    testWidgets('no note $name', (tester) async {
      await pumpFirstSync(tester, previous);

      expect(find.byType(PreviousAppNoteCard), findsNothing);
    });
  }
}
