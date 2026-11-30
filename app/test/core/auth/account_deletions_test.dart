import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:vikunja_mobile/core/attachments/attachment_downloads.dart';
import 'package:vikunja_mobile/core/auth/account_registry.dart';
import 'package:vikunja_mobile/core/auth/auth_providers.dart';
import 'package:vikunja_mobile/core/auth/sign_out.dart';
import 'package:vikunja_mobile/core/db/app_database.dart';
import 'package:vikunja_mobile/core/notifications/local_notification_gateway_provider.dart';
import 'package:vikunja_mobile/core/notifications/notification_actions.dart';
import 'package:vikunja_mobile/core/notifications/notification_gateway.dart';
import 'package:vikunja_mobile/core/notifications/session_reminders.dart';
import 'package:vikunja_mobile/core/repositories/repository_providers.dart';
import 'package:vikunja_mobile/core/widgets/widget_providers.dart';
import 'package:vikunja_mobile/features/session/application/sign_out_providers.dart';

import '../../helpers/auth_fakes.dart';
import '../../helpers/notification_fakes.dart';
import '../../helpers/server_connections.dart';
import '../../helpers/sync_fakes.dart';
import '../../helpers/widget_fakes.dart';

// The start after a sign-out that the app did not live to finish: the
// registry has forgotten the account and lists it to delete, its database
// and the notifications it scheduled are still there, and this process
// has built no scheduler for it.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final now = DateTime.utc(2026, 11, 18, 9);
  late AuthFakes auth;
  late FakeAccountDatabaseFiles files;
  late FakeNotificationGateway gateway;
  late ProviderContainer container;
  late Map<String, AppDatabase> left;

  setUp(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    addTearDown(
      () => driftRuntimeOptions.dontWarnAboutMultipleDatabases = false,
    );
    auth = AuthFakes();
    files = FakeAccountDatabaseFiles();
    gateway = FakeNotificationGateway();
    left = {};
    container = ProviderContainer(
      overrides: [
        ...auth.overrides,
        accountDatabaseFilesProvider.overrideWithValue(files),
        openDatabasesProvider.overrideWithValue(
          OpenDatabases(
            files,
            open: (accountId, _) =>
                left[accountId] ??= AppDatabase(NativeDatabase.memory()),
          ),
        ),
        notificationGatewayProvider.overrideWithValue(gateway),
        widgetHostProvider.overrideWithValue(FakeWidgetHost()),
        attachmentDownloadsProvider.overrideWithValue(
          AttachmentDownloads(() async => Directory('/no-cache')),
        ),
      ],
    );
    addTearDown(container.dispose);
  });

  ScheduledNotificationRow row(String key, int osId, {bool parked = false}) =>
      ScheduledNotificationRow(
        key: key,
        osId: osId,
        taskId: 1,
        kind: 'reminder',
        fireAt: now.add(const Duration(hours: 1)),
        title: 'Water the plants',
        body: 'Reminder · Home',
        exact: true,
        hiddenOnLockScreen: false,
        doneNeedsUnlock: false,
        snoozeOnly: false,
        parked: parked,
      );

  test('deletes the files and cancels the notifications its table '
      'names, then takes it off the list', () async {
    final alice = await auth.seedAccount(
      fullServer270(),
      tokens: issueTokens(issuedAt: now),
    );
    final database = left[alice.id] = AppDatabase(NativeDatabase.memory());
    await database.scheduledNotificationsDao.upsert(row('1:reminder:0', 101));
    await database.scheduledNotificationsDao.upsert(row('1:due', 102));
    await auth.registry.remove(alice.id);
    await container.read(accountsProvider.future);

    expect(await container.read(accountDeletionsProvider).finishAll(), isTrue);

    expect(files.deleted, [alice.id]);
    expect(gateway.cancelled, containsAll([101, 102]));
    expect(gateway.cancelled, contains(sessionReminderOsId(alice.id)));
    expect(await auth.registry.accountsToDelete(), isEmpty);
  });

  test("leaves a parked snooze's id alone, which the OS was not given and "
      'another account may hold', () async {
    final alice = await auth.seedAccount(
      fullServer270(),
      tokens: issueTokens(issuedAt: now),
    );
    final database = left[alice.id] = AppDatabase(NativeDatabase.memory());
    await database.scheduledNotificationsDao.upsert(row('1:due', 102));
    await database.scheduledNotificationsDao.upsert(
      row('2:due', 103, parked: true),
    );
    await auth.registry.remove(alice.id);
    await container.read(accountsProvider.future);

    expect(await container.read(accountDeletionsProvider).finishAll(), isTrue);

    expect(files.deleted, [alice.id]);
    expect(gateway.cancelled, contains(102));
    expect(gateway.cancelled, isNot(contains(103)));
  });

  test('nothing to do without accounts to delete', () async {
    await auth.seedAccount(fullServer270(), tokens: issueTokens(issuedAt: now));

    expect(await container.read(accountDeletionsProvider).finishAll(), isTrue);

    expect(files.deleted, isEmpty);
    expect(gateway.cancelled, isEmpty);
    expect(left, isEmpty);
  });

  test('then hands every account the registry knows to the wipe of what '
      'others left, one whose wipe failed too; nothing when the registry '
      'cannot be read', () async {
    final alice = await auth.seedAccount(
      fullServer270(),
      tokens: issueTokens(issuedAt: now),
    );
    final bob = await auth.seedAccount(
      oauthServer230(),
      tokens: issueTokens(issuedAt: now, userId: 8, username: 'bob'),
      activate: false,
    );
    await auth.registry.remove(bob.id);
    final known = <Set<String>>[];
    final deletions = AccountDeletions(
      registry: auth.registry,
      wipe: (_) async => throw const FileSystemException('busy'),
      wipeUnknown: (accountIds) async => known.add(accountIds),
    );

    expect(await deletions.finishAll(), isFalse);
    expect(known, [
      {alice.id, bob.id},
    ]);

    auth.preferences.values[AccountRegistry.storageKey] = '{not json';
    await deletions.finishAll();
    expect(known, hasLength(1));
  });

  group('then cancels what the OS holds pending or shows for accounts the '
      'registry does not know, left by a background run that scheduled after '
      'the wipe (decision log: Notifications and widgets)', () {
    String payloadOf(String accountId) => NotificationPayload(
      accountId: accountId,
      taskId: 1,
      key: '1:due',
    ).toJson();

    ScheduledNotification pending(int osId, String payload) =>
        ScheduledNotification(
          osId: osId,
          fireAt: now.add(const Duration(hours: 1)),
          title: 'Water the plants',
          body: 'Due now · Home',
          payload: payload,
          exact: true,
        );

    test("and nothing of a known account's or what is none of the "
        "app's", () async {
      final alice = await auth.seedAccount(
        fullServer270(),
        tokens: issueTokens(issuedAt: now),
      );
      gateway.pending.addAll({
        101: pending(101, payloadOf(alice.id)),
        102: pending(102, payloadOf('removed')),
        103: pending(103, '{"id": 3}'),
      });
      gateway.tray.addAll({
        201: payloadOf(alice.id),
        202: payloadOf('removed'),
        203: null,
      });

      expect(
        await container.read(accountDeletionsProvider).finishAll(),
        isTrue,
      );

      expect(gateway.cancelled, unorderedEquals([102, 202]));
    });

    test('an account signed in while the lists are read keeps what it '
        'scheduled', () async {
      await auth.seedAccount(
        fullServer270(),
        tokens: issueTokens(issuedAt: now),
      );
      gateway.beforeCall = (call) async {
        if (call != 'pendingIds') return;
        gateway.beforeCall = null;
        final bob = await auth.seedAccount(
          oauthServer230(),
          tokens: issueTokens(issuedAt: now, userId: 8, username: 'bob'),
          activate: false,
        );
        gateway.pending[301] = pending(301, payloadOf(bob.id));
      };

      await container.read(accountDeletionsProvider).finishAll();

      expect(gateway.pending.keys, [301]);
      expect(gateway.cancelled, isEmpty);
    });

    test('a registry that turns unreadable meanwhile cancels '
        'nothing', () async {
      await auth.seedAccount(
        fullServer270(),
        tokens: issueTokens(issuedAt: now),
      );
      gateway.pending[102] = pending(102, payloadOf('removed'));
      gateway.beforeCall = (call) async {
        if (call == 'pendingIds') {
          auth.preferences.values[AccountRegistry.storageKey] = '{not json';
        }
      };

      await container.read(accountDeletionsProvider).finishAll();

      expect(gateway.cancelled, isEmpty);
    });

    for (final failing in ['pendingIds', 'delivered']) {
      test('a failure at $failing still deletes the kept images of an '
          'account the registry does not know', () async {
        final alice = await auth.seedAccount(
          fullServer270(),
          tokens: issueTokens(issuedAt: now),
        );
        final root = Directory.systemTemp.createTempSync('unknown_images');
        addTearDown(() => root.deleteSync(recursive: true));
        auth.imageCacheRoot = () async => root;
        final removed = Directory(p.join(root.path, 'removed'))..createSync();
        File(p.join(removed.path, '1-xl')).writeAsStringSync('image');
        final kept = Directory(p.join(root.path, alice.id))..createSync();
        gateway.beforeCall = (call) async {
          if (call == failing) throw StateError('refused');
        };

        expect(
          await container.read(accountDeletionsProvider).finishAll(),
          isTrue,
        );

        expect(removed.existsSync(), isFalse);
        expect(kept.existsSync(), isTrue);
      });
    }
  });
}
