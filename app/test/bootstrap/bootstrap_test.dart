import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vikunja_domain/vikunja_domain.dart';
import 'package:vikunja_mobile/app/router/app_router.dart';
import 'package:vikunja_mobile/app/router/splash_screen.dart';
import 'package:vikunja_mobile/app/vikunja_app.dart';
import 'package:vikunja_mobile/bootstrap/bootstrap.dart';
import 'package:vikunja_mobile/core/auth/account_registry.dart';
import 'package:vikunja_mobile/core/auth/auth_providers.dart';
import 'package:vikunja_mobile/core/auth/previous_install.dart';
import 'package:vikunja_mobile/core/crash_reports/crash_report_providers.dart';
import 'package:vikunja_mobile/core/platform/launch_theme.dart';
import 'package:vikunja_mobile/core/previous_app/previous_app_record.dart';
import 'package:vikunja_mobile/core/settings/appearance_settings.dart';
import 'package:vikunja_mobile/core/settings/user_settings_providers.dart';
import 'package:vikunja_mobile/core/sync/sync_status.dart';
import 'package:vikunja_mobile/features/common/presentation/loading_placeholder.dart';
import 'package:vikunja_mobile/features/onboarding/application/previous_app.dart';
import 'package:vikunja_mobile/features/onboarding/presentation/connect/connect_server_screen.dart';
import 'package:vikunja_mobile/features/sync/presentation/first_sync_screen.dart';

import '../helpers/auth_fakes.dart';
import '../helpers/crash_report_fakes.dart';
import '../helpers/fakes.dart';
import '../helpers/launch_theme_fakes.dart';
import '../helpers/previous_app_fakes.dart';
import '../helpers/pump_app.dart';
import '../helpers/server_connections.dart';
import '../helpers/sync_fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test("crash reports start only after the previous app's data was read, "
      'as their registry read wipes it', () async {
    final steps = <String>[];
    final auth = AuthFakes();
    auth.secureStore
      ..values.addAll(previousAppValues(refreshToken: null))
      ..beforeRead = (key) async => steps.add('read $key');
    final container = createAppContainer(
      overrides: [
        ...appOverrides(auth: auth),
        previousAppPlatformProvider.overrideWithValue(
          FakePreviousAppPlatform(log: steps),
        ),
        crashReportSdkProvider.overrideWithValue(FakeCrashReportSdk()),
        crashReportsDsnProvider.overrideWith((ref) {
          steps.add('crash reporter');
          return null;
        }),
      ],
    );
    addTearDown(container.dispose);

    await prepareFirstFrame(container);

    expect(
      steps,
      containsAllInOrder(['read server-address', 'clear', 'crash reporter']),
    );
    expect(container.read(previousAppProvider).value?.note, isNotNull);
    expect(auth.secureStore.values, isEmpty);
  });

  test("a later start loads the previous app's record before the first "
      'frame, so Connect can fill in its server', () async {
    final auth = AuthFakes();
    auth.preferences.values[installMarkerKey] = '1';
    final server = Uri.parse('https://old.example');
    await PreviousAppRecord(server: server).write(auth.preferences);
    final container = createAppContainer(
      overrides: [
        ...appOverrides(auth: auth),
        previousAppPlatformProvider.overrideWithValue(
          FakePreviousAppPlatform(),
        ),
      ],
    );
    addTearDown(container.dispose);

    await prepareFirstFrame(container);

    expect(container.read(previousAppProvider).value?.record?.server, server);
  });

  test("the device's theme reaches the launch screen at the start and with "
      'each change after it', () async {
    final auth = AuthFakes();
    auth.preferences.values
      ..[installMarkerKey] = '1'
      ..[themeModeKey] = 'dark';
    final launch = RecordingLaunchTheme();
    final container = createAppContainer(
      overrides: [
        ...appOverrides(auth: auth),
        previousAppPlatformProvider.overrideWithValue(
          FakePreviousAppPlatform(),
        ),
        launchThemeProvider.overrideWithValue(launch),
      ],
    );
    addTearDown(container.dispose);

    await prepareFirstFrame(container);
    await pumpEventQueue();

    expect(launch.followed, [ThemeMode.dark]);

    await container.read(themeChoiceProvider.notifier).set(ThemeMode.light);
    await pumpEventQueue();

    expect(launch.followed, [ThemeMode.dark, ThemeMode.light]);
  });

  testWidgets('a start whose account list cannot be read still reaches a '
      'screen: Connect, with the stored accounts left as they were', (
    tester,
  ) async {
    final auth = AuthFakes();
    await auth.seedAccount(
      fullServer270(),
      tokens: issueTokens(issuedAt: DateTime.now().toUtc()),
    );
    auth.preferences.values[installMarkerKey] = '1';
    final stored = auth.preferences.values[AccountRegistry.storageKey];
    // Every read fails: Riverpod retries a failed build, so a registry that
    // fails only once is read again and signs in.
    auth.preferences.failReads.add(AccountRegistry.storageKey);
    final container = createAppContainer(
      overrides: [
        ...appOverrides(auth: auth),
        previousAppPlatformProvider.overrideWithValue(
          FakePreviousAppPlatform(),
        ),
        ...crashReportOverrides(dsn: null),
      ],
    );

    var prepared = false;
    unawaited(prepareFirstFrame(container).then((_) => prepared = true));
    for (var waited = 0; !prepared && waited < 60; waited++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(prepared, isTrue);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const VikunjaApp(),
      ),
    );
    final connect = find.byType(ConnectServerScreen);
    // Releasing the first frame does not stop the registry's retries.
    for (var waited = 0; connect.evaluate().isEmpty && waited < 60; waited++) {
      await tester.pump(const Duration(seconds: 1));
    }
    await tester.pumpAndSettle();

    expect(connect, findsOneWidget);
    expect(
      container.read(appRouterProvider).state.matchedLocation,
      AppRoutes.connect,
    );
    expect(auth.preferences.values[AccountRegistry.storageKey], stored);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox());
    container.dispose();
  });

  testWidgets('a stalled account read does not hold the first frame; the '
      'splash shows a spinner with its line, which screen readers hear when '
      'it changes, and Retry once slow', (tester) async {
    final semantics = tester.ensureSemantics();
    final release = Completer<void>();
    final auth = AuthFakes();
    auth.preferences.values[installMarkerKey] = '1';
    auth.preferences.beforeRead = (key) async {
      if (key == AccountRegistry.storageKey) await release.future;
    };
    final container = createAppContainer(
      overrides: [
        ...appOverrides(auth: auth),
        previousAppPlatformProvider.overrideWithValue(
          FakePreviousAppPlatform(),
        ),
        ...crashReportOverrides(dsn: null),
      ],
    );
    var prepared = false;
    unawaited(prepareFirstFrame(container).then((_) => prepared = true));
    await tester.pump();
    expect(prepared, isFalse);
    await tester.pump(const Duration(seconds: 5));
    expect(prepared, isTrue);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const VikunjaApp(),
      ),
    );
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(
      tester.getSemantics(find.byType(LoadingPlaceholder)),
      isSemantics(label: en.startupAccountsLoading, isLiveRegion: true),
    );
    expect(find.text(en.retry), findsNothing);

    await tester.pump(const Duration(seconds: 5));
    expect(find.text(en.startupAccountsSlow), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(
      tester.getSemantics(find.byType(LoadingPlaceholder)),
      isSemantics(label: en.startupAccountsSlow, isLiveRegion: true),
    );
    expect(find.text(en.retry), findsOneWidget);
    expect(find.byType(ConnectServerScreen), findsNothing);

    release.complete();
    await tester.pumpAndSettle();
    expect(find.byType(ConnectServerScreen), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    container.dispose();
    semantics.dispose();
  });

  testWidgets('after a slow account read the settings stay kept, and an '
      'account synced before waits on the splash for its engine, never '
      'passing the first-sync screen', (tester) async {
    final release = Completer<void>();
    final auth = AuthFakes();
    final entry = await auth.seedAccount(
      fullServer270(),
      tokens: issueTokens(issuedAt: DateTime.now().toUtc()),
    );
    auth.preferences.values[installMarkerKey] = '1';
    auth.preferences.beforeRead = (key) async {
      if (key == AccountRegistry.storageKey) await release.future;
    };
    final now = DateTime.now();
    final sync = SyncFakes(now: now);
    final account = AccountDataFakes(now: now, restored: false)
      ..settings = const UserSettings(weekStart: 1);
    sync.accounts[entry.id] = account;
    final container = createAppContainer(
      overrides: [
        ...appOverrides(auth: auth, sync: sync),
        previousAppPlatformProvider.overrideWithValue(
          FakePreviousAppPlatform(),
        ),
        ...crashReportOverrides(dsn: null),
      ],
    );
    var prepared = false;
    unawaited(prepareFirstFrame(container).then((_) => prepared = true));
    await tester.pump(startupReadLimit);
    expect(prepared, isTrue);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const VikunjaApp(),
      ),
    );
    release.complete();
    for (var frame = 0; frame < 10; frame++) {
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byType(SplashScreen), findsOneWidget);
      expect(find.byType(FirstSyncScreen), findsNothing);
    }
    // Only bootstrap's listener keeps them while the splash shows.
    expect(container.read(userSettingsProvider).value?.weekStart, 1);

    account.engine.emit(SyncIdle(lastSyncedAt: now));
    for (var frame = 0; frame < 10; frame++) {
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byType(FirstSyncScreen), findsNothing);
    }
    await tester.pumpAndSettle();
    expect(
      container.read(appRouterProvider).state.matchedLocation,
      AppRoutes.overview,
    );
    await tester.pumpWidget(const SizedBox());
    container.dispose();
  });

  testWidgets('retry can recover after an account storage read never answers', (
    tester,
  ) async {
    final auth = AuthFakes();
    final stale = Completer<void>();
    auth.preferences.values[installMarkerKey] = '1';
    var reads = 0;
    auth.preferences.beforeRead = (key) async {
      if (key == AccountRegistry.storageKey && reads++ == 0) {
        await stale.future;
      }
    };
    final container = createAppContainer(
      overrides: [
        ...appOverrides(auth: auth),
        ...crashReportOverrides(dsn: null),
      ],
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const VikunjaApp(),
      ),
    );
    await tester.pump(const Duration(seconds: 5));
    expect(find.text(en.startupAccountsSlow), findsOneWidget);

    await tester.tap(find.text(en.retry));
    await tester.pump();
    await tester.pump(const Duration(seconds: 20));
    await tester.pumpAndSettle();

    expect(reads, greaterThan(1));
    expect(find.byType(ConnectServerScreen), findsOneWidget);
    expect(stale.isCompleted, isFalse);
    await tester.pumpWidget(const SizedBox());
    container.dispose();
  });

  testWidgets('legacy sign-in still runs when the first-frame wait expires', (
    tester,
  ) async {
    final auth = AuthFakes();
    final platform = FakePreviousAppPlatform();
    final release = Completer<void>();
    auth.secureStore.values.addAll(previousAppValues());
    auth.preferences.beforeRead = (key) async {
      if (key == AccountRegistry.storageKey && platform.log.contains('clear')) {
        await release.future;
      }
    };
    auth.tokenGateway.onRefresh = (_) async =>
        issueTokens(issuedAt: DateTime.now().toUtc());
    auth.accountGateway.onCurrentUser = (_) async =>
        const User(id: 7, username: 'alice');
    final container = createAppContainer(
      overrides: [
        ...appOverrides(
          auth: auth,
          connector: FakeServerConnector.succeeding(
            fullServer270(root: 'https://vikunja.example.com'),
          ),
        ),
        previousAppPlatformProvider.overrideWithValue(platform),
        ...crashReportOverrides(dsn: null),
      ],
    );
    var prepared = false;
    unawaited(prepareFirstFrame(container).then((_) => prepared = true));
    await tester.pump();
    await tester.pump(const Duration(seconds: 5));
    expect(prepared, isTrue);
    expect(auth.tokenGateway.refreshedTokens, isEmpty);

    release.complete();
    await tester.pump();
    expect(auth.tokenGateway.refreshedTokens, ['previous-refresh-token']);
    expect(
      container.read(previousAppProvider).value?.session,
      isA<PreviousAppSessionKept>(),
    );
    container.dispose();
  });

  group('after the first-frame wait, Connect never offers a sign-in the '
      "previous app's session try could race", () {
    late AuthFakes auth;
    late Completer<void> registryRead;
    late Completer<void> markerRead;
    late Completer<TokenSet> refresh;
    final keepingLine = find.text(
      en.previousAppSigningIn('vikunja.example.com'),
    );
    final connect = find.byType(ConnectServerScreen);

    bool demoEnabled(WidgetTester tester) =>
        tester
            .widget<TextButton>(
              find.widgetWithText(TextButton, en.connectTryDemo),
            )
            .onPressed !=
        null;

    /// A first start over the previous app, drawn after the first-frame
    /// wait, whose registry read waits for [registryRead] and whose check of
    /// the install marker after that read, the last step before the try, for
    /// [markerRead].
    Future<ProviderContainer> startOverThePreviousApp(
      WidgetTester tester,
    ) async {
      auth = AuthFakes();
      registryRead = Completer<void>();
      markerRead = Completer<void>();
      refresh = Completer<TokenSet>();
      final platform = FakePreviousAppPlatform();
      var registryReadDone = false;
      auth.secureStore.values.addAll(previousAppValues());
      auth.preferences.beforeRead = (key) async {
        if (key == AccountRegistry.storageKey &&
            platform.log.contains('clear')) {
          await registryRead.future;
          registryReadDone = true;
        } else if (key == installMarkerKey && registryReadDone) {
          await markerRead.future;
        }
      };
      auth.tokenGateway.onRefresh = (_) => refresh.future;
      auth.accountGateway.onCurrentUser = (_) async =>
          const User(id: 7, username: 'alice');
      final container = createAppContainer(
        overrides: [
          ...appOverrides(
            auth: auth,
            connector: FakeServerConnector.succeeding(
              fullServer270(root: 'https://vikunja.example.com'),
            ),
          ),
          previousAppPlatformProvider.overrideWithValue(platform),
          ...crashReportOverrides(dsn: null),
        ],
      );
      var prepared = false;
      unawaited(prepareFirstFrame(container).then((_) => prepared = true));
      await tester.pump();
      await tester.pump(const Duration(seconds: 5));
      expect(prepared, isTrue);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const VikunjaApp(),
        ),
      );
      return container;
    }

    Future<void> finishRead(
      WidgetTester tester,
      ProviderContainer container,
    ) async {
      registryRead.complete();
      await pumpFrames(tester, 10);
      expect(container.read(accountsProvider).value?.accounts, isEmpty);
    }

    Future<void> unmount(
      WidgetTester tester,
      ProviderContainer container,
    ) async {
      await tester.pumpWidget(const SizedBox());
      container.dispose();
    }

    testWidgets('a slow read holds the splash, with the loading line and no '
        'Retry once read, until the try has started, which Connect then shows '
        'as the one thing going on', (tester) async {
      final container = await startOverThePreviousApp(tester);
      await tester.pump(startupReadLimit);
      expect(find.text(en.retry), findsOneWidget);
      await finishRead(tester, container);

      expect(connect, findsNothing);
      expect(find.text(en.startupAccountsLoading), findsOneWidget);
      expect(find.text(en.retry), findsNothing);
      expect(auth.tokenGateway.refreshedTokens, isEmpty);

      markerRead.complete();
      await pumpFrames(tester, 10);

      expect(connect, findsOneWidget);
      expect(keepingLine, findsOneWidget);
      expect(demoEnabled(tester), isFalse);
      expect(auth.tokenGateway.refreshedTokens, ['previous-refresh-token']);

      refresh.completeError(const NetworkFailure(NetworkProblem.unreachable));
      await pumpFrames(tester, 10);
      expect(keepingLine, findsNothing);
      expect(demoEnabled(tester), isTrue);
      await unmount(tester, container);
    });

    testWidgets('a try not started within its limit after the read is given '
        'up once Connect shows, and never starts later', (tester) async {
      final container = await startOverThePreviousApp(tester);
      await finishRead(tester, container);

      expect(connect, findsNothing);
      await tester.pump(const Duration(seconds: 5));
      await pumpFrames(tester, 10);
      expect(connect, findsOneWidget);
      expect(demoEnabled(tester), isTrue);

      markerRead.complete();
      await pumpFrames(tester, 10);

      expect(auth.tokenGateway.refreshedTokens, isEmpty);
      expect(keepingLine, findsNothing);
      expect(demoEnabled(tester), isTrue);
      expect(
        container.read(previousAppProvider).value?.session,
        isA<PreviousAppSessionUntried>(),
      );
      await unmount(tester, container);
    });

    testWidgets('a read that keeps timing out keeps the splash with Retry, and '
        'a Retry that reads still starts the try before Connect shows', (
      tester,
    ) async {
      final container = await startOverThePreviousApp(tester);
      // Riverpod retries the read ten times, each one timing out after 20 s.
      for (
        var waited = 0;
        container.read(accountsProvider).isLoading && waited < 400;
        waited += 5
      ) {
        await tester.pump(const Duration(seconds: 5));
      }
      expect(container.read(accountsProvider).error, isA<TimeoutException>());
      expect(connect, findsNothing);
      expect(find.text(en.startupAccountsSlow), findsOneWidget);
      expect(auth.tokenGateway.refreshedTokens, isEmpty);

      registryRead = Completer<void>()..complete();
      await tester.tap(find.text(en.retry));
      await pumpFrames(tester, 10);

      expect(container.read(accountsProvider).value?.accounts, isEmpty);
      expect(connect, findsNothing);
      expect(find.text(en.startupAccountsLoading), findsOneWidget);

      markerRead.complete();
      await pumpFrames(tester, 10);

      expect(connect, findsOneWidget);
      expect(keepingLine, findsOneWidget);
      expect(auth.tokenGateway.refreshedTokens, ['previous-refresh-token']);

      refresh.completeError(const NetworkFailure(NetworkProblem.unreachable));
      await pumpFrames(tester, 10);
      await unmount(tester, container);
    });
  });

  testWidgets('a read that failed for good gives the try up: Connect shows, '
      'and a read that succeeds later tries nothing', (tester) async {
    final auth = AuthFakes();
    final platform = FakePreviousAppPlatform();
    var failing = true;
    auth.secureStore.values.addAll(previousAppValues());
    // After the import, which would find nothing to take over otherwise.
    auth.preferences.beforeRead = (key) async {
      if (failing &&
          key == AccountRegistry.storageKey &&
          platform.log.contains('clear')) {
        throw Exception('Preferences unreadable');
      }
    };
    auth.tokenGateway.onRefresh = (_) async =>
        issueTokens(issuedAt: DateTime.now().toUtc());
    auth.accountGateway.onCurrentUser = (_) async =>
        const User(id: 7, username: 'alice');
    final container = createAppContainer(
      overrides: [
        ...appOverrides(
          auth: auth,
          connector: FakeServerConnector.succeeding(
            fullServer270(root: 'https://vikunja.example.com'),
          ),
        ),
        previousAppPlatformProvider.overrideWithValue(platform),
        ...crashReportOverrides(dsn: null),
      ],
    );
    var prepared = false;
    unawaited(prepareFirstFrame(container).then((_) => prepared = true));
    for (var waited = 0; !prepared && waited < 60; waited++) {
      await tester.pump(const Duration(seconds: 1));
    }
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const VikunjaApp(),
      ),
    );
    final connect = find.byType(ConnectServerScreen);
    // Riverpod retries the read for about 40 s before it fails for good.
    for (var waited = 0; connect.evaluate().isEmpty && waited < 60; waited++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(connect, findsOneWidget);

    failing = false;
    container.invalidate(accountsProvider);
    await pumpFrames(tester, 10);

    expect(container.read(accountsProvider).value?.accounts, isEmpty);
    expect(auth.tokenGateway.refreshedTokens, isEmpty);
    expect(
      container.read(previousAppProvider).value?.session,
      isA<PreviousAppSessionUntried>(),
    );
    await tester.pumpWidget(const SizedBox());
    container.dispose();
  });
}
