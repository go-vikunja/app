import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vikunja_domain/vikunja_domain.dart';
import 'package:vikunja_logic/vikunja_logic.dart';
import 'package:vikunja_mobile/core/auth/oauth_client.dart';
import 'package:vikunja_mobile/core/repositories/task_repository.dart';
import 'package:vikunja_mobile/features/accounts/application/account_switcher.dart';
import 'package:vikunja_mobile/features/tasks/presentation/open/task_opener.dart';
import 'package:vikunja_mobile/features/tasks/presentation/task_detail_sheet.dart';
import 'package:vikunja_mobile/features/trash/presentation/trash_feedback.dart';

import '../../helpers/auth_fakes.dart';
import '../../helpers/guest_app.dart';
import '../../helpers/pump_app.dart';
import '../../helpers/sample_data.dart';
import '../../helpers/server_connections.dart';
import '../../helpers/sync_fakes.dart';
import '../accounts/accounts_harness.dart' show seedUser;

const String _scheme = oauthCallbackScheme;

void main() {
  late SyncFakes data;

  NotFound inTrash({bool canRestore = true}) => NotFound(
    code: 4040,
    trash: TrashDetails(id: 7, canRestore: canRestore, projectId: 1),
  );

  setUp(() {
    data = SyncFakes();
    data.projects.all = [sampleProject(id: 1, title: 'Work')];
    data.tasks.all = [];
    data.tasks.restorable[7] = sampleTask(id: 7, title: 'Water the plants');
  });

  final sheet = find.byType(TaskDetailSheet);

  Future<void> open(WidgetTester tester) async {
    await tester.binding.handlePushRoute('$_scheme://task/7');
    await tester.pumpAndSettle();
  }

  Future<void> pumpUser(WidgetTester tester) =>
      pumpSignedInApp(tester, sync: data, connection: fullServer280());

  testWidgets('a task in the bin says so and offers Restore, which brings '
      'it back and opens it', (tester) async {
    data.resolver.failures[const TaskById(7)] = inTrash();
    await pumpUser(tester);

    await open(tester);

    expect(sheet, findsNothing);
    expect(find.text(en.taskOpenInTrash), findsOneWidget);
    expect(find.text(en.taskOpenNotFound), findsNothing);
    final snackBar = tester.widget<SnackBar>(find.byType(SnackBar));
    expect(snackBar.duration, deletedSnackBarDuration);
    expect(snackBar.persist, isFalse);

    await tester.tap(find.text(en.trashRestore));
    await tester.pumpAndSettle();

    expect(data.tasks.writes, ['restore 7']);
    expect(
      find.descendant(of: sheet, matching: find.text('Water the plants')),
      findsOneWidget,
    );
    expect(find.text(en.taskOpenInTrash), findsNothing);
  });

  testWidgets('under a screen reader the Restore waits for the user', (
    tester,
  ) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(
          accessibleNavigation: true,
          supportsAnnounce: true,
        );
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    data.resolver.failures[const TaskById(7)] = inTrash();
    await pumpUser(tester);

    await open(tester);
    await tester.pump(deletedSnackBarDuration * 3);
    await tester.pumpAndSettle();

    expect(find.text(en.trashRestore), findsOneWidget);
    expect(tester.widget<SnackBar>(find.byType(SnackBar)).persist, isTrue);
  });

  testWidgets('a Restore that fails says why and opens nothing', (
    tester,
  ) async {
    data.resolver.failures[const TaskById(7)] = inTrash();
    data.tasks.restoreFailure = const DomainError(412, code: 3008);
    await pumpUser(tester);
    await open(tester);

    await tester.tap(find.text(en.trashRestore));
    await tester.pumpAndSettle();

    expect(data.tasks.writes, ['restore 7']);
    expect(find.text(en.trashRestoreArchived), findsOneWidget);
    expect(find.text(en.trashRestore), findsNothing);
    expect(sheet, findsNothing);
  });

  testWidgets('a Restore that may work later offers Restore again', (
    tester,
  ) async {
    data.resolver.failures[const TaskById(7)] = inTrash();
    data.tasks.restoreFailure = const NetworkFailure(
      NetworkProblem.unreachable,
    );
    await pumpUser(tester);
    await open(tester);

    await tester.tap(find.text(en.trashRestore));
    await tester.pumpAndSettle();

    expect(find.text(en.trashRestoreNeedsConnection), findsOneWidget);
    final snackBar = tester.widget<SnackBar>(find.byType(SnackBar));
    expect(snackBar.duration, deletedSnackBarDuration);
    expect(sheet, findsNothing);

    data.tasks.restoreFailure = null;
    await tester.tap(find.text(en.trashRestore));
    await tester.pumpAndSettle();

    expect(data.tasks.writes, ['restore 7', 'restore 7']);
    expect(
      find.descendant(of: sheet, matching: find.text('Water the plants')),
      findsOneWidget,
    );
  });

  for (final failure in [
    const ServerFailure(503),
    const RateLimited(),
    const TaskDeleteInFlight(7),
  ]) {
    testWidgets('after ${failure.runtimeType} Restore is offered again', (
      tester,
    ) async {
      data.resolver.failures[const TaskById(7)] = inTrash();
      data.tasks.restoreFailure = failure;
      await pumpUser(tester);
      await open(tester);

      await tester.tap(find.text(en.trashRestore));
      await tester.pumpAndSettle();

      expect(find.text(en.trashRestore), findsOneWidget);
    });
  }

  testWidgets('a Restore that fails after a switch to another account only '
      'says why: no Restore for a task the active account cannot open', (
    tester,
  ) async {
    final auth = AuthFakes();
    final bob = await seedUser(
      auth,
      oauthServer230(),
      userId: 8,
      username: 'bob',
      displayName: 'Bob',
    );
    data.accounts[bob.id] = AccountDataFakes(now: DateTime.now());
    data.resolver.failures[const TaskById(7)] = inTrash();
    data.tasks.restoreFailure = const TaskDeleteInFlight(7);
    final held = Completer<void>();
    data.tasks.beforeRestore = (_) => held.future;
    await pumpSignedInApp(
      tester,
      auth: auth,
      sync: data,
      connection: fullServer280(),
    );
    await open(tester);
    await tester.tap(find.text(en.trashRestore));
    await tester.pumpAndSettle();

    await containerOf(tester).read(accountSwitcherProvider).switchTo(bob.id);
    await tester.pumpAndSettle();
    held.complete();
    await tester.pumpAndSettle();

    expect(find.text(en.trashDeleteStillSending), findsOneWidget);
    expect(find.text(en.trashRestore), findsNothing);
    expect(data.tasks.writes, ['restore 7']);
  });

  for (final (name, failure) in [
    ('that the user may not restore', inTrash(canRestore: false)),
    ('without details', const NotFound(code: 4040)),
  ]) {
    testWidgets('a task in the bin $name only says so', (tester) async {
      data.resolver.failures[const TaskById(7)] = failure;
      await pumpUser(tester);

      await open(tester);

      expect(find.text(en.taskOpenInTrash), findsOneWidget);
      expect(find.text(en.trashRestore), findsNothing);
      expect(tester.widget<SnackBar>(find.byType(SnackBar)).action, isNull);
    });
  }

  testWidgets('a link-share guest is not offered Restore, as on the web', (
    tester,
  ) async {
    data.projects.all = [];
    data.resolver.failures[const TaskById(7)] = inTrash();
    await pumpGuestApp(
      tester,
      auth: AuthFakes(),
      data: data,
      permission: Permission.write,
      connection: fullServer280(),
    );

    await open(tester);

    expect(find.text(en.taskOpenInTrash), findsOneWidget);
    expect(find.text(en.trashRestore), findsNothing);
    expect(data.tasks.writes, isEmpty);
  });

  testWidgets('a 2.8.0 server whose /api/v2 cannot be reached has no bin to '
      'restore from, so no Restore', (tester) async {
    final full = fullServer280();
    const v1Only = {ApiVersion.v1};
    data.resolver.failures[const TaskById(7)] = inTrash();
    await pumpSignedInApp(
      tester,
      sync: data,
      connection: ServerConnection(
        rootUri: full.rootUri,
        apiVersions: v1Only,
        info: full.info,
        capabilities: ServerCapabilities.derive(
          info: full.info,
          apiVersions: v1Only,
        ),
      ),
    );

    await open(tester);

    expect(find.text(en.taskOpenInTrash), findsOneWidget);
    expect(find.text(en.trashRestore), findsNothing);
    expect(data.tasks.writes, isEmpty);
  });

  testWidgets('a task whose project is in the bin says so, without Restore', (
    tester,
  ) async {
    data.resolver.failures[const TaskById(7)] = const NotFound(
      code: 3018,
      trash: TrashDetails(id: 1, canRestore: true),
    );
    await pumpUser(tester);

    await open(tester);

    expect(find.text(en.taskOpenProjectInTrash), findsOneWidget);
    expect(find.text(en.trashRestore), findsNothing);
    expect(sheet, findsNothing);
  });

  testWidgets('a task gone for good is still not found', (tester) async {
    await pumpUser(tester);

    await open(tester);

    expect(find.text(en.taskOpenNotFound), findsOneWidget);
    expect(find.text(en.trashRestore), findsNothing);
  });

  testWidgets('is in German', (tester) async {
    useLocale(tester, const Locale('de'));
    data.resolver.failures[const TaskById(7)] = inTrash();
    await pumpUser(tester);

    await open(tester);

    expect(find.text(de.taskOpenInTrash), findsOneWidget);
    expect(find.text(de.trashRestore), findsOneWidget);
  });

  test('the failure texts name the bin for the task and its project', () {
    for (final l10n in [en, de]) {
      expect(taskOpenFailureText(l10n, inTrash()), l10n.taskOpenInTrash);
      expect(
        taskOpenFailureText(l10n, const NotFound(code: 3018)),
        l10n.taskOpenProjectInTrash,
      );
      expect(
        taskOpenFailureText(l10n, const NotFound(code: 4002)),
        l10n.taskOpenNotFound,
      );
      expect(
        taskOpenFailureText(l10n, const NotFound(code: 3001)),
        l10n.taskOpenNotFound,
      );
    }
  });
}
