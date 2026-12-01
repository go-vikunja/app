import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vikunja_domain/vikunja_domain.dart';
import 'package:vikunja_mobile/core/db/app_database.dart';
import 'package:vikunja_mobile/core/notifications/notification_actions.dart';
import 'package:vikunja_mobile/core/notifications/notification_gateway.dart';
import 'package:vikunja_mobile/core/notifications/notification_os_ids.dart';
import 'package:vikunja_mobile/core/notifications/notification_plan.dart';
import 'package:vikunja_mobile/core/notifications/notification_preferences.dart';
import 'package:vikunja_mobile/core/notifications/notification_scheduler.dart';
import 'package:vikunja_mobile/core/notifications/notification_texts.dart';
import 'package:vikunja_mobile/core/notifications/session_reminders.dart';
import 'package:vikunja_mobile/l10n/generated/app_localizations_en.dart';

import '../../helpers/fake_timers.dart';
import '../../helpers/notification_fakes.dart';
import '../../helpers/sample_data.dart';
import '../../helpers/test_database.dart';

void main() {
  const accountId = 'a1';
  const alice = User(id: 7, username: 'alice');
  const bob = User(id: 8, username: 'bob');
  final monday = DateTime.utc(2026, 10, 12, 9);
  final reminderAt = monday.add(const Duration(hours: 1));
  final dueAt = monday.add(const Duration(hours: 2));
  final reminderId = notificationOsIdFor(accountId, '1:reminder:0');
  final dueId = notificationOsIdFor(accountId, '1:due');
  late AppDatabase db;
  late FakeNotificationGateway gateway;
  late FakeNotificationPreferencesStore preferences;
  late FakeTimers timers;
  late DateTime now;

  Task water({List<TaskReminder>? reminders, bool withDue = true}) =>
      sampleTask(
        id: 1,
        title: 'Water the plants',
        projectId: 7,
        due: withDue ? dueAt : null,
        reminders: reminders ?? [TaskReminder(reminder: reminderAt)],
      ).copyWith(createdBy: alice);

  setUp(() async {
    db = testDatabase();
    gateway = FakeNotificationGateway();
    preferences = FakeNotificationPreferencesStore();
    addTearDown(preferences.dispose);
    timers = FakeTimers();
    now = monday;
    await db.projectsDao.upsertAll([sampleProject(id: 7, title: 'Work')]);
    await db.tasksDao.upsertAll([water()], syncRunId: 'run');
  });

  NotificationScheduler scheduler({
    int window = 100,
    AppDatabase? database,
    NotificationPrivacy privacy = const NotificationPrivacy(),
    String? linkKey,
    bool followSubscriptions = false,
    Future<bool> Function()? signedOutMeanwhile,
  }) {
    final scheduler = NotificationScheduler(
      accountId: accountId,
      userId: alice.id,
      db: database ?? db,
      gateway: gateway,
      preferences: preferences,
      presentation: () async => (
        describe: describeNotificationsWith(AppLocalizationsEn()),
        privacy: privacy,
      ),
      window: () async => window,
      linkKey: () async => linkKey,
      now: () => now,
      createTimer: timers.create,
      followSubscriptions: followSubscriptions,
      signedOutMeanwhile: signedOutMeanwhile,
    );
    addTearDown(scheduler.dispose);
    return scheduler;
  }

  Future<List<ScheduledNotificationRow>> rows() =>
      db.scheduledNotificationsDao.all();

  /// What a run that changes nothing asks the gateway.
  const idle = ['capabilities', 'pendingIds', 'delivered'];

  test("the payloads carry the install's link key", () async {
    await scheduler(linkKey: 'link-key-marker').reconcile();

    expect(gateway.scheduled, hasLength(2));
    for (final scheduled in gateway.scheduled) {
      expect(
        NotificationPayload.fromJson(scheduled.payload).linkKey,
        'link-key-marker',
      );
    }
  });

  test(
    'reconcile schedules the plan, writes the table and is then idle',
    () async {
      final notifications = scheduler();

      await notifications.reconcile();

      expect(gateway.scheduled.map((n) => n.osId), [reminderId, dueId]);
      final reminder = gateway.scheduled.first;
      expect(reminder.fireAt, reminderAt);
      expect(reminder.title, 'Water the plants');
      expect(reminder.body, 'Reminder · Work');
      expect(reminder.exact, isTrue);
      final payload = NotificationPayload.fromJson(reminder.payload);
      expect(payload.accountId, accountId);
      expect(payload.taskId, 1);
      expect(payload.key, '1:reminder:0');
      expect(payload.linkKey, isNull);
      expect(gateway.scheduled.last.body, 'Due now · Work');
      expect(gateway.cancelled, isEmpty);
      final stored = await rows();
      expect(stored.map((r) => r.key), ['1:reminder:0', '1:due']);
      expect(stored.map((r) => r.osId), [reminderId, dueId]);
      expect(stored.first.kind, 'reminder');
      expect(stored.first.fireAt, reminderAt);
      expect(stored.first.snoozedUntil, isNull);

      gateway.calls.clear();
      await notifications.reconcile();

      expect(gateway.calls, idle);
    },
  );

  test('the payloads carry the instant of the occurrence, the snooze '
      "leaving it at the task's own", () async {
    final notifications = scheduler();
    await notifications.reconcile();

    expect(
      gateway.scheduled.map(
        (n) => NotificationPayload.fromJson(n.payload).occurrence,
      ),
      [reminderAt, dueAt],
    );

    now = reminderAt.add(const Duration(minutes: 1));
    gateway.fire(reminderId);
    await notifications.snooze(
      key: '1:reminder:0',
      taskId: 1,
      duration: const Duration(minutes: 10),
    );

    final snoozed = gateway.pending[reminderId]!;
    expect(snoozed.fireAt, now.add(const Duration(minutes: 10)));
    expect(
      NotificationPayload.fromJson(snoozed.payload).occurrence,
      reminderAt,
    );
  });

  test('without exact alarms the notifications are inexact', () async {
    gateway.current = const NotificationCapabilities(
      permission: NotificationPermission.granted,
      exactAlarms: false,
    );

    await scheduler().reconcile();

    expect(gateway.scheduled.map((n) => n.exact), [false, false]);
    expect((await rows()).map((r) => r.exact), [false, false]);
  });

  test('exact alarms allowed after the first run reschedules every row '
      'exactly', () async {
    gateway.current = const NotificationCapabilities(
      permission: NotificationPermission.granted,
      exactAlarms: false,
    );
    final notifications = scheduler();
    await notifications.reconcile();
    gateway.current = const NotificationCapabilities(
      permission: NotificationPermission.granted,
      exactAlarms: true,
    );
    gateway.calls.clear();

    await notifications.reconcile();

    expect(gateway.calls, [...idle, 'schedule $reminderId', 'schedule $dueId']);
    expect(gateway.pending.values.every((n) => n.exact), isTrue);
    expect((await rows()).map((r) => r.exact), [true, true]);
  });

  test('exact alarms revoked reschedules every row inexactly although '
      'pendingIds still lists them', () async {
    final notifications = scheduler();
    await notifications.reconcile();
    expect(gateway.pending.values.every((n) => n.exact), isTrue);
    // The plugin's pending list is a cache that does not notice the OS
    // dropping the exact alarms.
    gateway.current = const NotificationCapabilities(
      permission: NotificationPermission.granted,
      exactAlarms: false,
    );
    gateway.calls.clear();

    await notifications.reconcile();

    expect(gateway.calls.where((c) => c.startsWith('schedule')), [
      'schedule $reminderId',
      'schedule $dueId',
    ]);
    expect(gateway.pending.values.every((n) => !n.exact), isTrue);
    expect((await rows()).map((r) => r.exact), [false, false]);
  });

  test('a changed time is rescheduled under the same id without a cancel, '
      'a gone due date is cancelled, a new task takes its own id', () async {
    final notifications = scheduler();
    await notifications.reconcile();
    gateway.calls.clear();
    final later = reminderAt.add(const Duration(minutes: 30));
    await db.tasksDao.upsertAll([
      water(reminders: [TaskReminder(reminder: later)], withDue: false),
      sampleTask(
        id: 2,
        title: 'Second',
        projectId: 7,
        due: dueAt,
        assignees: const [alice],
      ).copyWith(createdBy: bob),
    ], syncRunId: 'run');

    await notifications.reconcile();

    final secondId = notificationOsIdFor(accountId, '2:due');
    expect(gateway.calls, [
      ...idle,
      'cancel $dueId',
      'schedule $reminderId',
      'schedule $secondId',
    ]);
    expect(gateway.pending.keys, unorderedEquals([reminderId, secondId]));
    expect(gateway.pending[reminderId]!.fireAt, later);
    expect((await rows()).map((r) => r.key), ['1:reminder:0', '2:due']);
  });

  test('only the first window entries reach the OS', () async {
    await scheduler(window: 1).reconcile();

    expect(gateway.scheduled.map((n) => n.osId), [reminderId]);
    expect((await rows()).map((r) => r.key), ['1:reminder:0']);
  });

  test('a database change reconciles after the debounce', () async {
    final notifications = scheduler();
    await notifications.reconcile();
    expect(timers.active, isEmpty);

    await db.tasksDao.upsertAll([water(withDue: false)], syncRunId: 'run');
    await pumpEventQueue();
    expect(timers.pendingWait, const Duration(milliseconds: 700));
    expect(gateway.cancelled, isEmpty);

    timers.fireNext();
    await pumpEventQueue();

    expect(gateway.cancelled, [dueId]);
    expect((await rows()).map((r) => r.key), ['1:reminder:0']);
  });

  test("a change of this account's preferences reconciles at once; other "
      "accounts' do not", () async {
    final notifications = scheduler();
    await notifications.reconcile();

    await preferences.write(
      'other',
      const NotificationPreferences(dueDates: false),
    );
    await pumpEventQueue();
    expect(gateway.cancelled, isEmpty);

    await preferences.write(
      accountId,
      const NotificationPreferences(dueDates: false),
    );
    await pumpEventQueue();

    expect(gateway.cancelled, [dueId]);
    expect(timers.active, isEmpty);
  });

  test('without the permission everything is cancelled and the table '
      'emptied', () async {
    final notifications = scheduler();
    await notifications.reconcile();
    gateway.current = const NotificationCapabilities(
      permission: NotificationPermission.denied,
      exactAlarms: true,
    );

    await notifications.reconcile();

    expect(gateway.cancelled, unorderedEquals([reminderId, dueId]));
    expect(gateway.pending, isEmpty);
    expect(await rows(), isEmpty);
  });

  test('with every kind switched off nothing is scheduled', () async {
    await preferences.write(
      accountId,
      const NotificationPreferences(reminders: false, dueDates: false),
    );

    await scheduler().reconcile();

    expect(gateway.scheduled, isEmpty);
    expect(await rows(), isEmpty);
  });

  test('a notification the OS dropped is scheduled again while it is still '
      'wanted', () async {
    final notifications = scheduler();
    await notifications.reconcile();
    gateway.drop(dueId);
    gateway.calls.clear();

    await notifications.reconcile();

    expect(gateway.calls, [...idle, 'schedule $dueId']);
  });

  test('a snooze whose schedule failed after its row was written comes back '
      'with the next run at the snoozed time, under its id', () async {
    final notifications = scheduler();
    await notifications.reconcile();
    now = reminderAt.add(const Duration(minutes: 1));
    final until = now.add(const Duration(minutes: 10));
    gateway
      ..fire(reminderId)
      ..beforeCall = (call) async {
        if (call == 'schedule $reminderId') throw StateError('plugin');
      };
    await expectLater(
      notifications.snooze(
        key: '1:reminder:0',
        taskId: 1,
        duration: const Duration(minutes: 10),
      ),
      throwsStateError,
    );
    gateway
      ..beforeCall = null
      ..calls.clear();

    await notifications.reconcile();

    expect(gateway.calls, [...idle, 'schedule $reminderId']);
    expect(gateway.pending[reminderId]!.fireAt, until);
    final stored = (await rows()).first;
    expect(stored.key, '1:reminder:0');
    expect(stored.fireAt, until);
    expect(stored.snoozedUntil, until);
    expect(stored.snoozeOriginalFireAt, reminderAt);

    // Once the snooze has fired too, the entry is gone.
    now = until.add(const Duration(minutes: 1));
    gateway.fire(reminderId);
    await notifications.reconcile();
    expect((await rows()).map((r) => r.key), ['1:due']);
  });

  test('a snooze written by another scheduler during a run is kept, and '
      'the OS ends up with the snoozed time', () async {
    final first = scheduler();
    final second = scheduler();
    await first.reconcile();
    now = reminderAt.add(const Duration(minutes: 1));
    gateway.fire(reminderId);
    final until = now.add(const Duration(minutes: 10));
    final gate = Completer<void>();
    var pendingCalls = 0;
    gateway.beforeCall = (call) => call == 'pendingIds' && ++pendingCalls == 1
        ? gate.future
        : Future.value();

    // The first run has read the table (without the snooze) and waits on
    // the OS; the second scheduler's snooze writes its row and tells the OS
    // meanwhile.
    final run = first.reconcile();
    await pumpEventQueue();
    await second.snooze(
      key: '1:reminder:0',
      taskId: 1,
      duration: const Duration(minutes: 10),
    );
    expect(gateway.pending[reminderId]!.fireAt, until);
    gate.complete();
    await run;

    expect(gateway.pending[reminderId]!.fireAt, until);
    final stored = (await rows()).firstWhere((r) => r.key == '1:reminder:0');
    expect(stored.fireAt, until);
    expect(stored.snoozedUntil, until);
    expect(stored.snoozeOriginalFireAt, reminderAt);
    // The snooze and its run looked once each; the first run saw the change
    // at its write and went once more.
    expect(pendingCalls, 4);
  });

  ScheduledNotification pendingOf(String account, int osId, String key) =>
      ScheduledNotification(
        osId: osId,
        fireAt: dueAt,
        title: 'Elsewhere',
        body: 'Due now',
        payload: NotificationPayload(
          accountId: account,
          taskId: parseNotificationKey(key)!.taskId,
          key: key,
        ).toJson(),
        exact: true,
      );

  group('what the OS holds pending beyond the table', () {
    test('a task done during a run that scheduled it again: the next pass '
        'cancels what that run could not record', () async {
      final notifications = scheduler();
      await notifications.reconcile();
      // The iOS widget's Done removes the task's pending notifications.
      gateway.pending.clear();
      final gate = Completer<void>();
      gateway.beforeCall = (call) =>
          call == 'schedule $reminderId' && !gate.isCompleted
          ? gate.future
          : Future.value();

      final run = notifications.reconcile();
      await pumpEventQueue();
      // The tap's import commits the Done and withdraws the task's
      // notifications before the run's schedules reach the OS.
      await db.tasksDao.upsertAll([
        sampleTask(id: 1, title: 'Water the plants', projectId: 7, done: true),
      ], syncRunId: 'run');
      for (final row in await db.scheduledNotificationsDao.forTasks([1])) {
        await gateway.cancel(row.osId);
      }
      await db.scheduledNotificationsDao.deleteForTasks([1]);
      gate.complete();
      await run;

      expect(gateway.pending, isEmpty);
      expect(await rows(), isEmpty);
    });

    test("only this account's reminders and due dates go: its session "
        "reminder, other accounts' and what the tray shows stay", () async {
      final notifications = scheduler();
      await notifications.reconcile();
      now = reminderAt.add(const Duration(minutes: 1));
      gateway.fire(reminderId);
      final unrecorded = notificationOsIdFor(accountId, '2:due');
      final bobs = notificationOsIdFor('b1', '1:due');
      gateway.pending.addAll({
        unrecorded: pendingOf(accountId, unrecorded, '2:due'),
        bobs: pendingOf('b1', bobs, '1:due'),
      });
      await gateway.scheduleActivity(
        osId: sessionReminderOsId(accountId),
        fireAt: dueAt,
        title: 'Open Vikunja',
        body: 'alice',
        payload: NotificationPayload(
          accountId: accountId,
          taskId: 0,
          key: SessionReminders.key(accountId),
        ).toJson(),
      );
      gateway.calls.clear();

      await notifications.reconcile();

      expect(gateway.cancelled, [unrecorded]);
      expect(
        gateway.pending.keys,
        unorderedEquals([dueId, bobs, sessionReminderOsId(accountId)]),
      );
      expect(gateway.tray.keys, [reminderId]);
      expect((await rows()).map((r) => r.key), ['1:due']);
    });

    test('a new key probes past an id another account holds pending, which '
        "stays that account's", () async {
      final bobs = pendingOf('b1', reminderId, '9:due');
      gateway.pending[reminderId] = bobs;

      await scheduler().reconcile();

      final moved = nextFreeNotificationOsId(reminderId, {reminderId, dueId});
      expect(gateway.pending[reminderId], same(bobs));
      expect(gateway.pending[moved]!.fireAt, reminderAt);
      expect(gateway.cancelled, isEmpty);
      expect((await rows()).map((r) => (r.key, r.osId)), [
        ('1:reminder:0', moved),
        ('1:due', dueId),
      ]);
    });

    test('an entry whose id another account has taken over moves to a free '
        'id, without a cancel', () async {
      final notifications = scheduler();
      await notifications.reconcile();
      final bobs = pendingOf('b1', reminderId, '9:due');
      gateway.pending[reminderId] = bobs;

      await notifications.reconcile();

      final moved = nextFreeNotificationOsId(reminderId, {reminderId, dueId});
      expect(gateway.pending[reminderId], same(bobs));
      expect(gateway.pending[moved]!.fireAt, reminderAt);
      expect(gateway.cancelled, isEmpty);
      expect((await rows()).map((r) => (r.key, r.osId)), [
        ('1:reminder:0', moved),
        ('1:due', dueId),
      ]);

      gateway.calls.clear();
      await notifications.reconcile();
      expect(gateway.calls, idle);
    });
  });

  group('privacy', () {
    const hidden = NotificationPrivacy(
      hiddenOnLockScreen: true,
      doneNeedsUnlock: true,
    );

    test(
      'every notification is handed to the OS with it, a snooze too',
      () async {
        final notifications = scheduler(privacy: hidden);
        await notifications.reconcile();
        now = reminderAt.add(const Duration(minutes: 1));
        gateway.fire(reminderId);

        await notifications.snooze(
          key: '1:reminder:0',
          taskId: 1,
          duration: const Duration(minutes: 10),
        );

        expect(gateway.scheduled, hasLength(3));
        expect(gateway.scheduled.map((n) => n.privacy), everyElement(hidden));
      },
    );

    test('a forced run schedules what is pending again under the same ids, '
        'without a cancel; the table and its snoozes stay', () async {
      await scheduler().reconcile();
      now = reminderAt.add(const Duration(minutes: 1));
      gateway.fire(reminderId);
      final until = now.add(const Duration(minutes: 10));
      await scheduler().snooze(
        key: '1:reminder:0',
        taskId: 1,
        duration: const Duration(minutes: 10),
      );
      expect(gateway.pending.keys, unorderedEquals([reminderId, dueId]));
      final before = await rows();
      gateway.calls.clear();

      final notifications = scheduler(privacy: hidden);
      await notifications.reconcile(force: true);

      expect(gateway.calls.where((c) => c.startsWith('cancel')), isEmpty);
      expect(
        gateway.calls.where((c) => c.startsWith('schedule')),
        unorderedEquals(['schedule $reminderId', 'schedule $dueId']),
      );
      expect(
        gateway.pending.values.map((n) => n.privacy),
        everyElement(hidden),
      );
      expect(gateway.pending[reminderId]!.fireAt, until);
      final after = await rows();
      expect(after.map((r) => (r.key, r.osId, r.snoozedUntil)), [
        for (final row in before) (row.key, row.osId, row.snoozedUntil),
      ]);

      gateway.calls.clear();
      await notifications.reconcile();
      expect(gateway.calls, idle);
    });

    test('a forced run leaves the tray alone: a fired reminder stays, and '
        'so does what is shown under an id it schedules again', () async {
      await scheduler().reconcile();
      now = reminderAt.add(const Duration(minutes: 1));
      gateway
        ..fire(reminderId)
        // An earlier due date of the task, shown by a build before step
        // 40e, under the id its pending one has.
        ..tray[dueId] = const NotificationPayload(
          accountId: accountId,
          taskId: 1,
          key: '1:due',
        ).toJson();
      gateway.calls.clear();

      await scheduler(privacy: hidden).reconcile(force: true);

      expect(gateway.cancelled, isEmpty);
      expect(gateway.calls.where((c) => c.startsWith('schedule')), [
        'schedule $dueId',
      ]);
      expect(gateway.pending[dueId]!.privacy, hidden);
      expect(gateway.tray.keys, unorderedEquals([reminderId, dueId]));
    });

    test('the table records it, so a later run schedules again what an '
        'earlier one scheduled with other settings', () async {
      await scheduler().reconcile();
      gateway.calls.clear();

      final notifications = scheduler(privacy: hidden);
      await notifications.reconcile();

      expect(gateway.calls.where((c) => c.startsWith('cancel')), isEmpty);
      expect(
        gateway.calls.where((c) => c.startsWith('schedule')),
        unorderedEquals(['schedule $reminderId', 'schedule $dueId']),
      );
      expect(gateway.pending.values.map((n) => n.privacy), [hidden, hidden]);
      expect(
        (await rows()).map((r) => (r.hiddenOnLockScreen, r.doneNeedsUnlock)),
        [(true, true), (true, true)],
      );
      gateway.calls.clear();
      await notifications.reconcile();
      expect(gateway.calls, idle);
    });

    test('a snooze from an isolate with older settings is scheduled again '
        "by the next run of this one's", () async {
      final notifications = scheduler(privacy: hidden);
      await notifications.reconcile();
      now = reminderAt.add(const Duration(minutes: 1));
      gateway.fire(reminderId);

      await scheduler().snooze(
        key: '1:reminder:0',
        taskId: 1,
        duration: const Duration(minutes: 10),
      );
      expect(gateway.pending[reminderId]!.privacy, const NotificationPrivacy());
      gateway.calls.clear();

      await notifications.reconcile();

      expect(gateway.calls, contains('schedule $reminderId'));
      expect(gateway.pending[reminderId]!.privacy, hidden);
    });

    test('a forced run that fails leaves the force to the next run', () async {
      final notifications = scheduler();
      await notifications.reconcile();
      gateway.beforeCall = (call) async {
        if (call == 'schedule $reminderId') throw StateError('plugin');
      };

      await expectLater(notifications.reconcile(force: true), throwsStateError);
      gateway
        ..beforeCall = null
        ..calls.clear();
      await notifications.reconcile();

      expect(
        gateway.calls.where((c) => c.startsWith('schedule')),
        unorderedEquals(['schedule $reminderId', 'schedule $dueId']),
      );
    });

    test('a force asked for during a run makes the next pass forced', () async {
      final notifications = scheduler();
      await notifications.reconcile();
      final gate = Completer<void>();
      gateway.beforeCall = (call) => call == 'pendingIds' && !gate.isCompleted
          ? gate.future
          : Future.value();
      gateway.calls.clear();

      final run = notifications.reconcile();
      await pumpEventQueue();
      final forced = notifications.reconcile(force: true);
      gate.complete();
      await Future.wait([run, forced]);

      expect(
        gateway.calls.where((c) => c.startsWith('schedule')),
        unorderedEquals(['schedule $reminderId', 'schedule $dueId']),
      );
    });
  });

  group('rearm', () {
    Iterable<String> schedulesAndCancels() => gateway.calls.where(
      (c) => c.startsWith('schedule') || c.startsWith('cancel'),
    );

    test('schedules again what the plugin still lists after a force stop, '
        'under the same ids and at the same times; the snoozes stay', () async {
      await scheduler().reconcile();
      now = reminderAt.add(const Duration(minutes: 1));
      gateway.fire(reminderId);
      final until = now.add(const Duration(minutes: 10));
      await scheduler().snooze(
        key: '1:reminder:0',
        taskId: 1,
        duration: const Duration(minutes: 10),
      );
      final before = await rows();
      gateway
        ..forceStop()
        ..calls.clear();

      await scheduler().reconcile();
      expect(schedulesAndCancels(), isEmpty);
      expect(gateway.alarms, isEmpty);

      final notifications = scheduler();
      await notifications.reconcile(rearm: true);

      expect(schedulesAndCancels(), [
        'schedule $reminderId',
        'schedule $dueId',
      ]);
      expect(gateway.alarms, unorderedEquals([reminderId, dueId]));
      expect(gateway.pending[reminderId]!.fireAt, until);
      expect(gateway.pending[dueId]!.fireAt, dueAt);
      expect(
        (await rows()).map((r) => (r.key, r.osId, r.fireAt, r.snoozedUntil)),
        [for (final r in before) (r.key, r.osId, r.fireAt, r.snoozedUntil)],
      );

      gateway.calls.clear();
      await notifications.reconcile();
      expect(gateway.calls, idle);
    });

    test('cancels nothing that is still wanted, so a notification shown '
        'under the same id stays in the tray', () async {
      await scheduler().reconcile();
      // Both fired and stay in the tray, the due date as a build before step
      // 40e showed it, without its instant, which keeps it there while the
      // task is open; the task's next due date is pending under its id.
      now = dueAt.add(const Duration(minutes: 1));
      gateway
        ..fire(reminderId)
        ..fire(dueId)
        ..tray[dueId] = const NotificationPayload(
          accountId: accountId,
          taskId: 1,
          key: '1:due',
        ).toJson();
      final nextDue = dueAt.add(const Duration(days: 1));
      await db.tasksDao.upsertAll([
        water().copyWith(dueDate: nextDue),
      ], syncRunId: 'run');
      await scheduler().reconcile();
      expect(gateway.pending.keys, [dueId]);
      gateway.calls.clear();

      await scheduler().reconcile(rearm: true);

      expect(schedulesAndCancels(), ['schedule $dueId']);
      expect(gateway.pending[dueId]!.fireAt, nextDue);
      expect(gateway.tray.keys, unorderedEquals([reminderId, dueId]));
    });

    test('a run that fails leaves it to the next run', () async {
      final notifications = scheduler();
      await notifications.reconcile();
      gateway.beforeCall = (call) async {
        if (call == 'schedule $reminderId') throw StateError('plugin');
      };

      await expectLater(notifications.reconcile(rearm: true), throwsStateError);
      gateway
        ..beforeCall = null
        ..calls.clear();
      await notifications.reconcile();

      expect(schedulesAndCancels(), [
        'schedule $reminderId',
        'schedule $dueId',
      ]);
    });
  });

  group('snooze', () {
    test('without a row, a fired reminder is taken from the task and '
        'handed to the OS before the reconcile', () async {
      final notifications = scheduler();
      await notifications.reconcile();
      now = reminderAt.add(const Duration(minutes: 1));
      gateway.fire(reminderId);
      await notifications.reconcile();
      expect((await rows()).map((r) => r.key), ['1:due']);
      gateway.calls.clear();

      await notifications.snooze(
        key: '1:reminder:0',
        taskId: 1,
        duration: const Duration(minutes: 10),
      );

      final until = now.add(const Duration(minutes: 10));
      expect(gateway.calls.take(3), [
        'capabilities',
        'pendingIds',
        'schedule $reminderId',
      ]);
      expect(gateway.pending[reminderId]!.fireAt, until);
      expect(gateway.pending[reminderId]!.title, 'Water the plants');
      expect(gateway.pending[reminderId]!.body, 'Reminder · Work');
      final stored = (await rows()).firstWhere((r) => r.key == '1:reminder:0');
      expect(stored.osId, reminderId);
      expect(stored.fireAt, until);
      expect(stored.snoozedUntil, until);
      expect(stored.snoozeOriginalFireAt, reminderAt);
      expect(stored.exact, isTrue);
    });

    test('without a row, it probes past an id another account holds '
        'pending', () async {
      final notifications = scheduler();
      await notifications.reconcile();
      now = reminderAt.add(const Duration(minutes: 1));
      gateway.fire(reminderId);
      await notifications.reconcile();
      final bobs = pendingOf('b1', reminderId, '9:due');
      gateway.pending[reminderId] = bobs;

      await notifications.snooze(
        key: '1:reminder:0',
        taskId: 1,
        duration: const Duration(minutes: 10),
      );

      final moved = nextFreeNotificationOsId(reminderId, {reminderId, dueId});
      expect(gateway.pending[reminderId], same(bobs));
      expect(
        gateway.pending[moved]!.fireAt,
        now.add(const Duration(minutes: 10)),
      );
      expect(
        (await db.scheduledNotificationsDao.find('1:reminder:0'))!.osId,
        moved,
      );
      expect(gateway.cancelled, isEmpty);
    });

    test('with a row, it moves past an id another account has taken over '
        "since it fired, which stays that account's", () async {
      final notifications = scheduler();
      await notifications.reconcile();
      now = reminderAt.add(const Duration(minutes: 1));
      gateway.fire(reminderId);
      final bobs = pendingOf('b1', reminderId, '9:due');
      gateway.pending[reminderId] = bobs;

      await notifications.snooze(
        key: '1:reminder:0',
        taskId: 1,
        duration: const Duration(minutes: 10),
      );

      final moved = nextFreeNotificationOsId(reminderId, {reminderId, dueId});
      expect(gateway.pending[reminderId], same(bobs));
      expect(
        gateway.pending[moved]!.fireAt,
        now.add(const Duration(minutes: 10)),
      );
      final stored = await db.scheduledNotificationsDao.find('1:reminder:0');
      expect(stored!.osId, moved);
      expect(stored.snoozeOriginalFireAt, reminderAt);
      expect(gateway.cancelled, isEmpty);
    });

    test('a due date back from a snooze says the task is overdue and has no '
        'due instant as its time, also when scheduled again; the next run '
        'changes nothing', () async {
      final notifications = scheduler();
      await notifications.reconcile();
      expect(gateway.pending[dueId]!.body, 'Due now · Work');
      expect(gateway.pending[dueId]!.dueAt, dueAt);
      expect(gateway.pending[reminderId]!.dueAt, isNull);
      now = dueAt.add(const Duration(minutes: 1));
      gateway
        ..fire(reminderId)
        ..fire(dueId);
      gateway.scheduled.clear();

      await notifications.snoozeUntilTomorrow(
        key: '1:due',
        taskId: 1,
        shown: dueAt,
      );

      final until = tomorrowAt(now, null).toUtc();
      final snoozed = gateway.scheduled.single;
      expect(snoozed.osId, dueId);
      expect(snoozed.fireAt, until);
      expect(snoozed.title, 'Water the plants');
      expect(snoozed.body, 'Overdue · Work');
      expect(snoozed.dueAt, isNull);
      final stored = await db.scheduledNotificationsDao.find('1:due');
      expect(stored!.body, 'Overdue · Work');

      gateway.calls.clear();
      await notifications.reconcile();

      expect(gateway.calls, idle);
      expect(gateway.scheduled, [same(snoozed)]);

      gateway
        ..drop(dueId)
        ..scheduled.clear();
      await notifications.reconcile();

      final again = gateway.scheduled.single;
      expect(again.osId, dueId);
      expect(again.fireAt, until);
      expect(again.body, 'Overdue · Work');
      expect(again.dueAt, isNull);
    });

    test(
      'a due date snoozed without a row is described as overdue too',
      () async {
        final notifications = scheduler();
        await notifications.reconcile();
        now = dueAt.add(const Duration(minutes: 1));
        gateway.fire(dueId);
        await db.scheduledNotificationsDao.deleteAll();
        gateway.scheduled.clear();

        await notifications.snooze(
          key: '1:due',
          taskId: 1,
          duration: const Duration(hours: 1),
        );

        final snoozed = gateway.scheduled.first;
        expect(snoozed.osId, dueId);
        expect(snoozed.body, 'Overdue · Work');
        expect(snoozed.dueAt, isNull);
        expect(
          (await db.scheduledNotificationsDao.find('1:due'))!.body,
          'Overdue · Work',
        );
      },
    );

    test('until tomorrow behind a full window stays, and is still there once '
        'the window has fired', () async {
      final notifications = scheduler(window: 1);
      await notifications.reconcile();
      now = reminderAt.add(const Duration(minutes: 1));
      gateway.fire(reminderId);
      await notifications.reconcile();
      expect((await rows()).map((r) => r.key), ['1:due']);

      await notifications.snoozeUntilTomorrow(
        key: '1:reminder:0',
        taskId: 1,
        shown: reminderAt,
      );

      final until = tomorrowAt(now, null).toUtc();
      expect(until.isAfter(dueAt), isTrue);
      expect(gateway.pending[reminderId]?.fireAt, until);
      final stored = await db.scheduledNotificationsDao.find('1:reminder:0');
      expect(stored?.snoozedUntil, until);
      expect(stored?.snoozeOriginalFireAt, reminderAt);

      now = dueAt.add(const Duration(minutes: 1));
      gateway.fire(dueId);
      await notifications.reconcile();

      expect((await rows()).map((r) => r.key), ['1:reminder:0']);
      expect(gateway.pending.keys, [reminderId]);
      expect(gateway.pending[reminderId]?.fireAt, until);
    });

    group('behind a full window', () {
      final soilReminderId = notificationOsIdFor(accountId, '2:reminder:0');
      final plumberReminderId = notificationOsIdFor(accountId, '3:reminder:0');
      final firstUntil = reminderAt.add(const Duration(hours: 3, minutes: 1));
      final secondUntil = reminderAt.add(const Duration(hours: 4, minutes: 1));

      /// Both reminders at [reminderAt] rang and were snoozed past the
      /// window, which holds the due date and a third task's reminder.
      Future<NotificationScheduler> twoSnoozed() async {
        await db.tasksDao.upsertAll([
          sampleTask(
            id: 2,
            title: 'Buy soil',
            projectId: 7,
            reminders: [TaskReminder(reminder: reminderAt)],
          ).copyWith(createdBy: alice),
          sampleTask(
            id: 3,
            title: 'Call the plumber',
            projectId: 7,
            reminders: [
              TaskReminder(reminder: dueAt.add(const Duration(minutes: 30))),
            ],
          ).copyWith(createdBy: alice),
        ], syncRunId: 'run');
        final notifications = scheduler(window: 2);
        await notifications.reconcile();
        expect(gateway.pending.keys, [reminderId, soilReminderId]);
        now = reminderAt.add(const Duration(minutes: 1));
        gateway
          ..fire(reminderId)
          ..fire(soilReminderId);
        await notifications.reconcile();
        await notifications.snooze(
          key: '1:reminder:0',
          taskId: 1,
          duration: const Duration(hours: 3),
          shown: reminderAt,
        );
        await notifications.snooze(
          key: '2:reminder:0',
          taskId: 2,
          duration: const Duration(hours: 4),
          shown: reminderAt,
        );
        return notifications;
      }

      Future<ScheduledNotificationRow?> soil() =>
          db.scheduledNotificationsDao.find('2:reminder:0');

      test('a second snooze is kept parked, and rings once the window '
          'reaches it', () async {
        final notifications = await twoSnoozed();

        expect(gateway.pending[reminderId]?.fireAt, firstUntil);
        expect(gateway.pending.keys, isNot(contains(soilReminderId)));
        final parked = (await soil())!;
        expect(parked.parked, isTrue);
        expect(parked.snoozedUntil, secondUntil);
        expect(parked.snoozeOriginalFireAt, reminderAt);
        expect(await db.scheduledNotificationsDao.heldOsIds(), {
          dueId,
          plumberReminderId,
          reminderId,
        });

        now = dueAt.add(const Duration(minutes: 31));
        gateway
          ..fire(dueId)
          ..fire(plumberReminderId);
        await notifications.reconcile();

        expect(gateway.pending[reminderId]?.fireAt, firstUntil);
        expect(gateway.pending[soilReminderId]?.fireAt, secondUntil);
        expect((await soil())!.parked, isFalse);
      });

      test('a parked snooze reaches the OS once the window reaches it, also '
          'when the gateway cannot list what is pending', () async {
        final notifications = await twoSnoozed();
        now = dueAt.add(const Duration(minutes: 31));
        gateway
          ..fire(dueId)
          ..fire(plumberReminderId)
          ..beforeCall = (call) async {
            if (call == 'pendingIds') throw StateError('plugin');
          };

        await notifications.reconcile();

        expect(gateway.pending[soilReminderId]?.fireAt, secondUntil);
        expect((await soil())!.parked, isFalse);
      });

      test('a parked snooze goes with its task, done or deleted, and its id '
          'stays with the account that holds it now', () async {
        final notifications = await twoSnoozed();
        final bobs = pendingOf('b1', soilReminderId, '9:due');
        gateway
          ..pending[soilReminderId] = bobs
          ..cancelled.clear();
        await db.tasksDao.upsertAll([
          sampleTask(
            id: 2,
            title: 'Buy soil',
            projectId: 7,
            reminders: [TaskReminder(reminder: reminderAt)],
          ).copyWith(createdBy: alice, done: true),
        ], syncRunId: 'run');

        await notifications.reconcile();

        expect(await soil(), isNull);
        expect(gateway.pending[soilReminderId], same(bobs));
        expect(gateway.cancelled, isNot(contains(soilReminderId)));

        gateway.pending.remove(soilReminderId);
        await db.tasksDao.upsertAll([
          sampleTask(
            id: 2,
            title: 'Buy soil',
            projectId: 7,
            reminders: [TaskReminder(reminder: reminderAt)],
          ).copyWith(createdBy: alice),
        ], syncRunId: 'run');
        await notifications.snooze(
          key: '2:reminder:0',
          taskId: 2,
          duration: const Duration(hours: 4),
          shown: reminderAt,
        );
        expect((await soil())!.parked, isTrue);
        gateway
          ..pending[soilReminderId] = bobs
          ..cancelled.clear();
        await db.tasksDao.deleteRow(2);

        await notifications.reconcile();

        expect(await soil(), isNull);
        expect(gateway.pending[soilReminderId], same(bobs));
        expect(gateway.cancelled, isNot(contains(soilReminderId)));
      });

      test('a parked snooze the OS holds all the same, from a run that could '
          'not record it, is cancelled', () async {
        final notifications = await twoSnoozed();
        gateway.pending[soilReminderId] = ScheduledNotification(
          osId: soilReminderId,
          fireAt: secondUntil,
          title: 'Buy soil',
          body: 'Reminder · Work',
          payload: const NotificationPayload(
            accountId: accountId,
            taskId: 2,
            key: '2:reminder:0',
          ).toJson(),
          exact: true,
        );

        await notifications.reconcile();

        expect(gateway.pending.keys, isNot(contains(soilReminderId)));
        expect((await soil())!.parked, isTrue);
      });

      test('snoozed again from the notification it showed, a parked entry '
          'is recorded as held before it reaches the OS', () async {
        final notifications = await twoSnoozed();
        bool? parkedWhenScheduled;
        gateway.beforeCall = (call) async {
          if (call == 'schedule $soilReminderId') {
            parkedWhenScheduled ??= (await soil())!.parked;
          }
        };

        await notifications.snooze(
          key: '2:reminder:0',
          taskId: 2,
          duration: const Duration(minutes: 10),
          shown: reminderAt,
        );

        expect(parkedWhenScheduled, isFalse);
        final until = now.add(const Duration(minutes: 10));
        expect(gateway.pending[soilReminderId]?.fireAt, until);
        final stored = (await soil())!;
        expect(stored.parked, isFalse);
        expect(stored.snoozedUntil, until);
      });

      test('sign-out cancels what the OS holds and leaves a parked id to the '
          'account that holds it now', () async {
        final notifications = await twoSnoozed();
        final bobs = pendingOf('b1', soilReminderId, '9:due');
        gateway
          ..pending[soilReminderId] = bobs
          ..cancelled.clear();

        await notifications.cancelAll();

        expect(
          gateway.cancelled,
          unorderedEquals([dueId, plumberReminderId, reminderId]),
        );
        expect(gateway.pending.values, [bobs]);
        expect(await rows(), isEmpty);
      });
    });

    test('a key of a temporary id follows the task to its server id', () async {
      await db.tasksDao.upsertAll([
        water(reminders: [TaskReminder(reminder: reminderAt)], withDue: false),
      ], syncRunId: 'run');
      await db
          .into(db.taskIdRemaps)
          .insert(TaskIdRemapRow(localId: -5, serverId: 1, at: now));
      now = reminderAt.add(const Duration(minutes: 1));
      final notifications = scheduler();
      await notifications.reconcile();

      await notifications.snooze(
        key: '-5:reminder:0',
        taskId: -5,
        duration: const Duration(minutes: 10),
      );

      final stored = await rows();
      expect(stored.map((r) => r.key), ['1:reminder:0']);
      expect(stored.single.taskId, 1);
      expect(gateway.pending.keys, [reminderId]);
    });

    test('is ignored for a task that is gone, done or whose time moved '
        'ahead, and for a key that is not one', () async {
      final notifications = scheduler();
      now = reminderAt.add(const Duration(minutes: 1));
      await notifications.reconcile();
      expect((await rows()).map((r) => r.key), ['1:due']);
      gateway.calls.clear();

      await notifications.snooze(
        key: '9:due',
        taskId: 9,
        duration: const Duration(minutes: 10),
      );
      await db.tasksDao.upsertAll([
        water(withDue: false).copyWith(done: true),
      ], syncRunId: 'run');
      await notifications.snooze(
        key: '1:reminder:0',
        taskId: 1,
        duration: const Duration(minutes: 10),
      );
      await db.tasksDao.upsertAll([
        water(reminders: [TaskReminder(reminder: dueAt)], withDue: false),
      ], syncRunId: 'run');
      await notifications.snooze(
        key: '1:reminder:0',
        taskId: 1,
        duration: const Duration(minutes: 10),
      );
      await notifications.snooze(
        key: 'test',
        taskId: 0,
        duration: const Duration(minutes: 10),
      );

      expect(gateway.calls.where((c) => c.startsWith('schedule')), isEmpty);
      expect(await db.scheduledNotificationsDao.find('1:reminder:0'), isNull);
    });
  });

  group('a task the user may not change '
      '(decision log: Notifications and widgets)', () {
    Map<String, bool> pendingSnoozeOnly() => {
      for (final notification in gateway.pending.values)
        NotificationPayload.fromJson(notification.payload).key:
            notification.snoozeOnly,
    };

    Future<Map<String, bool>> storedSnoozeOnly() async => {
      for (final row in await rows()) row.key: row.snoozeOnly,
    };

    Future<void> reconcileAfterDebounce(
      NotificationScheduler notifications,
    ) async {
      await pumpEventQueue();
      timers.fireNext();
      await notifications.idle;
    }

    test('its reminders and due dates reach the OS without Done when its '
        'project is read-only or archived, also through a parent, and the '
        'table records it; a project whose permission is unknown keeps '
        'Done', () async {
      await db.projectsDao.upsertAll([
        sampleProject(
          id: 8,
          title: 'Shared',
        ).copyWith(maxPermission: Permission.read),
        sampleProject(id: 9, title: 'Archive', archived: true),
        sampleProject(
          id: 10,
          title: 'Below the archive',
          parent: 9,
        ).copyWith(maxPermission: Permission.admin),
      ]);
      await db.tasksDao.upsertAll([
        for (final (id, projectId) in [(2, 8), (3, 9), (4, 10)])
          sampleTask(
            id: id,
            title: 'Task $id',
            projectId: projectId,
            due: dueAt,
            reminders: [TaskReminder(reminder: reminderAt)],
          ).copyWith(createdBy: alice),
      ], syncRunId: 'run');

      await scheduler().reconcile();

      final expected = {
        '1:reminder:0': false,
        '1:due': false,
        for (final id in [2, 3, 4]) ...{
          '$id:reminder:0': true,
          '$id:due': true,
        },
      };
      expect(pendingSnoozeOnly(), expected);
      expect(await storedSnoozeOnly(), expected);
    });

    test('a permission change alone reconciles after the debounce and '
        'schedules the entries again under their ids, without a cancel; '
        'write access brings Done back', () async {
      final notifications = scheduler();
      await notifications.reconcile();
      gateway.calls.clear();

      await db.projectsDao.upsertAll([
        sampleProject(
          id: 7,
          title: 'Work',
        ).copyWith(maxPermission: Permission.read),
      ]);
      await reconcileAfterDebounce(notifications);

      expect(gateway.calls, [
        ...idle,
        'schedule $reminderId',
        'schedule $dueId',
      ]);
      expect(pendingSnoozeOnly(), {'1:reminder:0': true, '1:due': true});
      expect(await storedSnoozeOnly(), {'1:reminder:0': true, '1:due': true});

      gateway.calls.clear();
      await db.projectsDao.upsertAll([
        sampleProject(
          id: 7,
          title: 'Work',
        ).copyWith(maxPermission: Permission.write),
      ]);
      await reconcileAfterDebounce(notifications);

      expect(gateway.calls, [
        ...idle,
        'schedule $reminderId',
        'schedule $dueId',
      ]);
      expect(pendingSnoozeOnly(), {'1:reminder:0': false, '1:due': false});
      expect(await storedSnoozeOnly(), {'1:reminder:0': false, '1:due': false});

      gateway.calls.clear();
      await notifications.reconcile();
      expect(gateway.calls, idle);
    });

    test("archiving a parent schedules its subprojects' entries again without "
        'Done', () async {
      await db.projectsDao.upsertAll([
        sampleProject(id: 9, title: 'Home'),
        sampleProject(id: 7, title: 'Work', parent: 9),
      ]);
      final notifications = scheduler();
      await notifications.reconcile();
      expect(pendingSnoozeOnly(), {'1:reminder:0': false, '1:due': false});
      gateway.calls.clear();

      await db.projectsDao.upsertAll([
        sampleProject(id: 9, title: 'Home', archived: true),
      ]);
      await reconcileAfterDebounce(notifications);

      expect(gateway.calls, [
        ...idle,
        'schedule $reminderId',
        'schedule $dueId',
      ]);
      expect(pendingSnoozeOnly(), {'1:reminder:0': true, '1:due': true});
      expect(await storedSnoozeOnly(), {'1:reminder:0': true, '1:due': true});
    });

    test('a snooze keeps it without Done, from its row and from the task '
        'once the row is gone', () async {
      await db.projectsDao.upsertAll([
        sampleProject(
          id: 7,
          title: 'Work',
        ).copyWith(maxPermission: Permission.read),
      ]);
      final notifications = scheduler();
      await notifications.reconcile();
      now = reminderAt.add(const Duration(minutes: 1));
      gateway.fire(reminderId);

      await scheduler().snooze(
        key: '1:reminder:0',
        taskId: 1,
        duration: const Duration(minutes: 10),
      );

      expect(gateway.pending[reminderId]!.snoozeOnly, isTrue);
      var stored = await db.scheduledNotificationsDao.find('1:reminder:0');
      expect(stored!.snoozedUntil, now.add(const Duration(minutes: 10)));
      expect(stored.snoozeOnly, isTrue);

      now = now.add(const Duration(minutes: 11));
      gateway.fire(reminderId);
      await notifications.reconcile();
      expect(await db.scheduledNotificationsDao.find('1:reminder:0'), isNull);

      await scheduler().snooze(
        key: '1:reminder:0',
        taskId: 1,
        duration: const Duration(minutes: 10),
      );

      expect(gateway.pending[reminderId]!.snoozeOnly, isTrue);
      stored = await db.scheduledNotificationsDao.find('1:reminder:0');
      expect(stored!.snoozedUntil, now.add(const Duration(minutes: 10)));
      expect(stored.snoozeOnly, isTrue);
    });
  });

  group('following subscriptions '
      '(decision log: Notifications and widgets)', () {
    const followWork = Subscription(
      entity: SubscriptionEntity.project,
      entityId: 7,
    );
    final bobsDueId = notificationOsIdFor(accountId, '2:due');

    setUp(() async {
      await db.projectsDao.upsertAll([sampleProject(id: 8, title: 'Shared')]);
      await db.tasksDao.upsertAll([
        sampleTask(
          id: 2,
          title: "Bob's",
          projectId: 8,
          due: dueAt,
        ).copyWith(createdBy: bob),
      ], syncRunId: 'run');
    });

    test("a task of bob's is planned once its project is followed, through "
        'the projects watch', () async {
      final notifications = scheduler(followSubscriptions: true);
      await notifications.reconcile();
      expect(gateway.scheduled.map((n) => n.osId), [reminderId, dueId]);

      await db.projectsDao.storeSubscription(
        8,
        const Subscription(entity: SubscriptionEntity.project, entityId: 8),
      );
      await pumpEventQueue();
      expect(timers.pendingWait, const Duration(milliseconds: 700));
      timers.fireNext();
      await pumpEventQueue();

      expect(gateway.pending.keys, contains(bobsDueId));
      expect((await rows()).map((r) => r.key), [
        '1:reminder:0',
        '1:due',
        '2:due',
      ]);
    });

    test(
      "an opt-out stored for alice's own task cancels its notifications",
      () async {
        await db.projectsDao.storeSubscription(7, followWork);
        final notifications = scheduler(followSubscriptions: true);
        await notifications.reconcile();
        expect(gateway.pending.keys, unorderedEquals([reminderId, dueId]));

        await db.tasksDao.storeOwnSubscription(1, null, userId: alice.id);
        await pumpEventQueue();
        timers.fireNext();
        await pumpEventQueue();

        expect(gateway.cancelled, unorderedEquals([reminderId, dueId]));
        expect(gateway.pending, isEmpty);
        expect(await rows(), isEmpty);
      },
    );

    test('without the flag the same data plans by the rule of older servers '
        '(decision log: Notifications and widgets)', () async {
      await db.projectsDao.storeSubscription(7, followWork);
      await db.projectsDao.storeSubscription(
        8,
        const Subscription(entity: SubscriptionEntity.project, entityId: 8),
      );
      await db.tasksDao.storeOwnSubscription(1, null, userId: alice.id);

      await scheduler().reconcile();

      expect(gateway.pending.keys, unorderedEquals([reminderId, dueId]));
      expect((await rows()).map((r) => r.key), ['1:reminder:0', '1:due']);
    });
  });

  test('a call during a run makes it look once more', () async {
    final notifications = scheduler();
    final gate = Completer<void>();
    gateway.beforeCall = (call) =>
        call == 'capabilities' && gateway.calls.length == 1
        ? gate.future
        : Future.value();

    final first = notifications.reconcile();
    final second = notifications.reconcile();
    expect(identical(first, second), isTrue);
    await pumpEventQueue();
    expect(gateway.calls, ['capabilities']);

    gate.complete();
    await first;

    expect(gateway.calls.where((c) => c == 'capabilities').length, 2);
  });

  test('dispose stops the triggers', () async {
    final notifications = scheduler();
    await notifications.reconcile();
    await notifications.dispose();

    await db.tasksDao.upsertAll([water(withDue: false)], syncRunId: 'run');
    await preferences.write(
      accountId,
      const NotificationPreferences(dueDates: false),
    );
    await pumpEventQueue();
    await notifications.reconcile();

    expect(timers.active, isEmpty);
    expect(gateway.cancelled, isEmpty);
  });

  test('cancelAll after dispose cancels the ids of the last run even once '
      'the database is closed', () async {
    final closable = AppDatabase(NativeDatabase.memory());
    await closable.projectsDao.upsertAll([sampleProject(id: 7, title: 'W')]);
    await closable.tasksDao.upsertAll([water()], syncRunId: 'run');
    final notifications = scheduler(database: closable);
    await notifications.reconcile();
    await notifications.dispose();
    await closable.close();

    await notifications.cancelAll();

    expect(gateway.cancelled, unorderedEquals([reminderId, dueId]));
    expect(gateway.pending, isEmpty);
  });

  test('cancelAll once the database is closed also cancels what another '
      "isolate scheduled since this one's last run: a snooze without a "
      'row', () async {
    final closable = AppDatabase(NativeDatabase.memory());
    await closable.projectsDao.upsertAll([sampleProject(id: 7, title: 'W')]);
    await closable.tasksDao.upsertAll([water()], syncRunId: 'run');
    final app = scheduler(database: closable);
    await app.reconcile();
    now = reminderAt.add(const Duration(minutes: 1));
    gateway.fire(reminderId);
    await app.reconcile();
    final kept = await closable.scheduledNotificationsDao.all();
    expect(kept.map((r) => r.key), ['1:due']);

    await scheduler(database: closable).snooze(
      key: '1:reminder:0',
      taskId: 1,
      duration: const Duration(hours: 1),
    );
    expect(gateway.pending.keys, contains(reminderId));
    await app.dispose();
    await closable.close();
    gateway.cancelled.clear();

    await app.cancelAll();

    expect(gateway.cancelled, unorderedEquals([reminderId, dueId]));
    expect(gateway.pending, isEmpty);
  });

  group('the tray', () {
    /// Both fired and are shown with the payloads they were scheduled with.
    Future<NotificationScheduler> bothShown() async {
      final notifications = scheduler();
      await notifications.reconcile();
      now = dueAt.add(const Duration(minutes: 1));
      gateway
        ..fire(reminderId)
        ..fire(dueId);
      return notifications;
    }

    test(
      'a task done in the app or by a sync takes its notifications out '
      "of the tray, not the account's activity or another account's",
      () async {
        final notifications = await bothShown();
        final activityId = notificationOsIdFor(accountId, 'activity:3');
        final othersId = notificationOsIdFor('other', '1:due');
        gateway.tray.addAll({
          activityId: const NotificationPayload(
            accountId: accountId,
            taskId: 1,
            key: 'activity:3',
          ).toJson(),
          othersId: NotificationPayload(
            accountId: 'other',
            taskId: 1,
            key: '1:due',
            occurrence: dueAt,
          ).toJson(),
        });

        await db.tasksDao.upsertAll([
          water().copyWith(done: true),
        ], syncRunId: 'run');
        await notifications.reconcile();

        expect(gateway.tray.keys, unorderedEquals([activityId, othersId]));
      },
    );

    test('a repeating task that moved on takes what it showed out of the '
        'tray before its next occurrence goes under the same id', () async {
      final notifications = await bothShown();
      final next =
          water(
            reminders: [
              TaskReminder(reminder: reminderAt.add(const Duration(days: 1))),
            ],
          ).copyWith(
            dueDate: dueAt.add(const Duration(days: 1)),
            repeatAfter: const Duration(days: 1),
          );
      await db.tasksDao.upsertAll([next], syncRunId: 'run');
      gateway.calls.clear();

      await notifications.reconcile();

      expect(gateway.tray, isEmpty);
      expect(
        gateway.calls.indexOf('cancel $dueId'),
        lessThan(gateway.calls.indexOf('schedule $dueId')),
      );
      expect(gateway.pending.keys, unorderedEquals([reminderId, dueId]));
      expect(gateway.pending[dueId]!.fireAt, next.dueDate);
    });

    test('what still applies stays, also over later runs', () async {
      final notifications = await bothShown();

      await notifications.reconcile();
      await notifications.reconcile();

      expect(gateway.tray.keys, unorderedEquals([reminderId, dueId]));
      expect(gateway.cancelled, isEmpty);
    });

    test('a payload scheduled before step 40e, without its instant, stays '
        'while its task is open, moved or not, and goes with it', () async {
      final notifications = scheduler();
      await notifications.reconcile();
      now = dueAt.add(const Duration(minutes: 1));
      gateway
        ..fire(dueId)
        ..tray[dueId] = const NotificationPayload(
          accountId: accountId,
          taskId: 1,
          key: '1:due',
        ).toJson();
      await db.tasksDao.upsertAll([
        water().copyWith(dueDate: dueAt.add(const Duration(days: 1))),
      ], syncRunId: 'run');

      await notifications.reconcile();
      expect(gateway.tray.keys, [dueId]);

      await db.tasksDao.upsertAll([
        water().copyWith(done: true),
      ], syncRunId: 'run');
      await notifications.reconcile();
      expect(gateway.tray, isEmpty);
    });

    test('a temporary id is followed to the server id', () async {
      final notifications = await bothShown();
      gateway.tray[reminderId] = NotificationPayload(
        accountId: accountId,
        taskId: -5,
        key: '-5:reminder:0',
        occurrence: reminderAt,
      ).toJson();
      await db
          .into(db.taskIdRemaps)
          .insert(TaskIdRemapRow(localId: -5, serverId: 1, at: now));

      await notifications.reconcile();
      expect(gateway.tray.keys, unorderedEquals([reminderId, dueId]));

      await db.tasksDao.upsertAll([
        water().copyWith(done: true),
      ], syncRunId: 'run');
      await notifications.reconcile();
      expect(gateway.tray, isEmpty);
    });

    test('a tray the gateway cannot list fails nothing', () async {
      final notifications = await bothShown();
      gateway.beforeCall = (call) async {
        if (call == 'delivered') throw StateError('plugin');
      };
      await db.tasksDao.upsertAll([
        water().copyWith(done: true),
      ], syncRunId: 'run');

      await notifications.reconcile();

      expect(await rows(), isEmpty);
      expect(gateway.tray.keys, unorderedEquals([reminderId, dueId]));
    });
  });

  group('an alarm Android deferred past its time', () {
    setUp(() {
      gateway.current = const NotificationCapabilities(
        permission: NotificationPermission.granted,
        exactAlarms: false,
      );
    });

    /// Both scheduled; the reminder's time has passed, but the OS has not
    /// shown it yet.
    Future<NotificationScheduler> deferred() async {
      final notifications = scheduler();
      await notifications.reconcile();
      now = reminderAt.add(const Duration(minutes: 20));
      gateway.calls.clear();
      return notifications;
    }

    test('stays pending while its task and its time do', () async {
      final notifications = await deferred();

      await notifications.reconcile();

      expect(gateway.calls, idle);
      expect(gateway.pending.keys, unorderedEquals([reminderId, dueId]));
      expect((await rows()).map((r) => r.key), ['1:reminder:0', '1:due']);
    });

    test('a forced run shows it at once, under its id, with what it now '
        'says', () async {
      final notifications = await deferred();

      await notifications.reconcile(force: true);

      final again = gateway.scheduled.where((n) => n.osId == reminderId).last;
      expect(again.fireAt, reminderAt);
      expect(gateway.cancelled, isEmpty);
    });

    test('is cancelled once its task is done', () async {
      final notifications = await deferred();
      await db.tasksDao.upsertAll([
        water().copyWith(done: true),
      ], syncRunId: 'run');

      await notifications.reconcile();

      expect(gateway.cancelled, unorderedEquals([reminderId, dueId]));
      expect(gateway.pending, isEmpty);
    });

    test('is cancelled once its time changed, also to another past one, '
        'and never scheduled anew at a time that has passed', () async {
      final notifications = await deferred();
      await db.tasksDao.upsertAll([
        water(
          reminders: [
            TaskReminder(reminder: reminderAt.add(const Duration(minutes: 5))),
          ],
        ),
      ], syncRunId: 'run');

      await notifications.reconcile();

      expect(gateway.cancelled, [reminderId]);
      expect(gateway.calls.where((c) => c.startsWith('schedule')), isEmpty);
      expect(gateway.pending.keys, [dueId]);
      expect((await rows()).map((r) => r.key), ['1:due']);
    });

    test('is cancelled once it is more than the limit late', () async {
      final notifications = await deferred();
      now = reminderAt.add(
        NotificationScheduler.lateLimit + const Duration(minutes: 1),
      );
      gateway.fire(dueId);

      await notifications.reconcile();

      expect(gateway.cancelled, [reminderId]);
      expect(await rows(), isEmpty);
    });

    test('one that fired is not scheduled again', () async {
      final notifications = await deferred();
      gateway.fire(reminderId);

      await notifications.reconcile();

      expect(gateway.calls, idle);
      expect((await rows()).map((r) => r.key), ['1:due']);
    });
  });

  group('in a headless isolate, an account the app signs out meanwhile '
      '(decision log: Notifications and widgets)', () {
    late Future<bool> Function() signedOut;
    late NotificationScheduler notifications;
    final rentId = notificationOsIdFor(accountId, '2:due');
    final rentReminderId = notificationOsIdFor(accountId, '2:reminder:0');

    setUp(() async {
      signedOut = () async => false;
      notifications = scheduler(signedOutMeanwhile: () => signedOut());
      await notifications.reconcile();
      // What the run's sync brings.
      await db.tasksDao.upsertAll([
        sampleTask(
          id: 2,
          title: 'Pay the rent',
          projectId: 7,
          due: dueAt,
          reminders: [TaskReminder(reminder: reminderAt)],
        ).copyWith(createdBy: alice),
      ], syncRunId: 'run');
      gateway.scheduled.clear();
    });

    void signOutAtFirstSchedule() => gateway.beforeCall = (call) async {
      if (call.startsWith('schedule ')) signedOut = () async => true;
    };

    test('gets nothing scheduled once it is gone, and everything it holds is '
        "cancelled, another isolate's snooze too; another account's stays, "
        'and the scheduler stays quiet', () async {
      final snoozed = notificationOsIdFor(accountId, '3:due');
      final bobs = notificationOsIdFor('b1', '1:due');
      gateway.pending.addAll({
        snoozed: pendingOf(accountId, snoozed, '3:due'),
        bobs: pendingOf('b1', bobs, '1:due'),
      });
      signedOut = () async => true;

      await notifications.reconcile();

      expect(gateway.scheduled, isEmpty);
      expect(gateway.pending.keys, [bobs]);
      expect(await rows(), isEmpty);
      gateway.calls.clear();
      await notifications.reconcile();
      expect(gateway.calls, isEmpty);
    });

    test('gone while the run schedules: what it scheduled, before and after, '
        'is cancelled', () async {
      signOutAtFirstSchedule();

      await notifications.reconcile();

      expect(
        gateway.scheduled.map((n) => n.osId),
        unorderedEquals([rentId, rentReminderId]),
      );
      expect(gateway.pending, isEmpty);
    });

    test('also when a schedule fails after one landed, a failure the run '
        'reports', () async {
      var schedules = 0;
      gateway.beforeCall = (call) async {
        if (!call.startsWith('schedule ')) return;
        signedOut = () async => true;
        if (++schedules == 2) throw StateError('refused');
      };

      await expectLater(notifications.reconcile(), throwsStateError);

      expect(gateway.scheduled, hasLength(1));
      expect(gateway.pending, isEmpty);
    });

    test('a snooze that lands after the sign-out is cancelled at once, with '
        'what the tray shows', () async {
      now = reminderAt.add(const Duration(minutes: 1));
      gateway.fire(reminderId);
      signOutAtFirstSchedule();

      await notifications.snooze(
        key: '1:reminder:0',
        taskId: 1,
        duration: const Duration(minutes: 10),
      );

      expect(gateway.scheduled.map((n) => n.osId), [reminderId]);
      expect(gateway.pending, isEmpty);
      expect(gateway.tray, isEmpty);
    });

    test('a registry that cannot be read signs nobody out', () async {
      signedOut = () async => throw StateError('unreadable');

      await notifications.reconcile();

      expect(
        gateway.pending.keys,
        unorderedEquals([reminderId, dueId, rentId, rentReminderId]),
      );
    });
  });
}
