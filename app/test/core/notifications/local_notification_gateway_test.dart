import 'dart:ui' show Locale;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vikunja_mobile/core/auth/auth_providers.dart';
import 'package:vikunja_mobile/core/notifications/local_notification_gateway.dart';
import 'package:vikunja_mobile/core/notifications/local_notification_gateway_provider.dart';
import 'package:vikunja_mobile/core/notifications/notification_actions.dart';
import 'package:vikunja_mobile/core/notifications/notification_gateway.dart';
import 'package:vikunja_mobile/core/notifications/notification_payload_records.dart';
import 'package:vikunja_mobile/core/storage/preferences_store.dart';
import 'package:vikunja_mobile/l10n/generated/app_localizations.dart';

import '../../helpers/unshipped_language.dart';

const _channel = MethodChannel('dexterous.com/flutter/local_notifications');

final AppLocalizations en = lookupAppLocalizations(const Locale('en'));
final AppLocalizations de = lookupAppLocalizations(const Locale('de'));

@pragma('vm:entry-point')
void _backgroundEntryPoint(NotificationResponse response) {}

final class _MemoryPreferences implements PrefixedPreferencesStore {
  final Map<String, String> values = {};

  @override
  Future<String?> getString(String key) async => values[key];

  @override
  Future<void> setString(String key, String value) async => values[key] = value;

  @override
  Future<void> remove(String key) async => values.remove(key);

  @override
  Future<Map<String, String>> stringsUnder(String prefix) async => {
    for (final MapEntry(:key, :value) in values.entries)
      if (key.startsWith(prefix)) key: value,
  };
}

/// A preferences file the platform cannot read or write, as a broken
/// DataStore file on Android.
final class _BrokenPreferences implements PrefixedPreferencesStore {
  @override
  Future<String?> getString(String key) async =>
      throw Exception('Unable to parse preferences');

  @override
  Future<void> setString(String key, String value) async =>
      throw Exception('Unable to parse preferences');

  @override
  Future<void> remove(String key) async =>
      throw Exception('Unable to parse preferences');

  @override
  Future<Map<String, String>> stringsUnder(String prefix) async =>
      throw Exception('Unable to parse preferences');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final now = DateTime.utc(2026, 10, 12, 20);
  late List<MethodCall> calls;
  late Map<String, Object?> answers;
  late Exception? Function(MethodCall call)? throwing;
  late _MemoryPreferences preferences;
  late List<NotificationResponse> responses;

  setUp(() {
    calls = [];
    // The Android initialise answers whether it succeeded.
    answers = {'initialize': true};
    throwing = null;
    preferences = _MemoryPreferences();
    responses = [];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, (call) async {
          calls.add(call);
          final error = throwing?.call(call);
          if (error != null) throw error;
          return answers[call.method];
        });
  });

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, null);
  });

  LocalNotificationGateway gateway({
    TargetPlatform platform = TargetPlatform.android,
    bool background = true,
    PrefixedPreferencesStore? payloads,
  }) {
    debugDefaultTargetPlatformOverride = platform;
    switch (platform) {
      case TargetPlatform.iOS:
        IOSFlutterLocalNotificationsPlugin.registerWith();
      case _:
        AndroidFlutterLocalNotificationsPlugin.registerWith();
    }
    return LocalNotificationGateway(
      texts: localNotificationTexts(en),
      preferences: preferences,
      payloads: NotificationPayloadRecords(payloads ?? preferences),
      onResponse: responses.add,
      onBackgroundResponse: background ? _backgroundEntryPoint : null,
      clock: () => now,
    );
  }

  MethodCall call(String method) =>
      calls.singleWhere((call) => call.method == method);

  Map<String, Object?> args(MethodCall call) =>
      Map<String, Object?>.from(call.arguments as Map);

  Map<String, Object?> platformSpecifics(MethodCall call) =>
      Map<String, Object?>.from(args(call)['platformSpecifics']! as Map);

  // The plugin refuses an instant before the real clock, so the fixture
  // lies well ahead of any test run.
  final notification = ScheduledNotification(
    osId: 77,
    fireAt: DateTime.utc(2036, 10, 13, 8, 30),
    title: 'Water the plants',
    body: 'Reminder · Home',
    payload: '{"account":"a","task":5,"key":"5:due"}',
    exact: true,
  );

  group('initialize', () {
    test('Android: the icon, both callbacks, then the channel', () async {
      final gateway0 = gateway();
      await gateway0.initialize();
      await gateway0.initialize();
      await gateway0.cancel(1);

      expect(calls.map((c) => c.method), [
        'initialize',
        'createNotificationChannel',
        'createNotificationChannel',
        'cancel',
      ]);
      final init = args(call('initialize'));
      expect(init['defaultIcon'], LocalNotificationGateway.androidIcon);
      expect(init['dispatcher_handle'], isA<int>());
      expect(init['callback_handle'], isA<int>());
      final channels = [
        for (final call in calls)
          if (call.method == 'createNotificationChannel') args(call),
      ];
      final channel = channels.first;
      expect(channel['id'], LocalNotificationGateway.channelId);
      expect(channel['name'], en.notificationChannelReminders);
      expect(
        channel['description'],
        en.notificationChannelRemindersDescription,
      );
      expect(channel['importance'], Importance.high.value);
      final activity = channels.last;
      expect(activity['id'], LocalNotificationGateway.activityChannelId);
      expect(activity['name'], en.notificationChannelActivity);
      expect(
        activity['description'],
        en.notificationChannelActivityDescription,
      );
      expect(activity['importance'], Importance.defaultImportance.value);
    });

    test('iOS: the three task categories with background actions, no '
        'prompt; the locked one asks for the device unlock for Done '
        'only, the snooze-only one has no Done', () async {
      // Implied by the first use.
      await gateway(platform: TargetPlatform.iOS).cancel(1);

      expect(calls.map((c) => c.method), ['initialize', 'cancel']);
      final init = args(call('initialize'));
      expect(init['requestAlertPermission'], isFalse);
      expect(init['requestBadgePermission'], isFalse);
      expect(init['requestSoundPermission'], isFalse);
      final categories = [
        for (final category in init['notificationCategories']! as List)
          Map<String, Object?>.from(category as Map),
      ];
      expect(categories.map((c) => c['identifier']), [
        LocalNotificationGateway.darwinCategoryId,
        LocalNotificationGateway.darwinLockedCategoryId,
        LocalNotificationGateway.darwinSnoozeOnlyCategoryId,
      ]);
      List<Map<String, Object?>> actionsOf(Map<String, Object?> category) =>
          (category['actions']! as List)
              .map((a) => Map<String, Object?>.from(a as Map))
              .toList();
      final [plain, locked, snoozeOnly] = categories;
      for (final category in [plain, locked]) {
        final actions = actionsOf(category);
        expect(actions.map((a) => a['identifier']), [
          NotificationActionIds.markDone,
          NotificationActionIds.snooze10Minutes,
          NotificationActionIds.snooze1Hour,
          NotificationActionIds.snoozeTomorrow,
        ]);
        expect(actions.map((a) => a['title']), [
          en.notificationActionDone,
          en.notificationActionSnooze10Minutes,
          en.notificationActionSnooze1Hour,
          en.notificationActionSnoozeTomorrow,
        ]);
        for (final action in actions) {
          expect(action['type'], 'plain');
        }
      }
      for (final action in actionsOf(plain)) {
        expect(action['options'], isEmpty, reason: 'no foreground option');
      }
      expect(actionsOf(locked).map((a) => a['options']), [
        [DarwinNotificationActionOption.authenticationRequired.value],
        isEmpty,
        isEmpty,
        isEmpty,
      ]);
      final snoozes = actionsOf(snoozeOnly);
      expect(snoozes.map((a) => a['identifier']), [
        NotificationActionIds.snooze10Minutes,
        NotificationActionIds.snooze1Hour,
        NotificationActionIds.snoozeTomorrow,
      ]);
      expect(snoozes.map((a) => a['title']), [
        en.notificationActionSnooze10Minutes,
        en.notificationActionSnooze1Hour,
        en.notificationActionSnoozeTomorrow,
      ]);
      for (final action in snoozes) {
        expect(action['type'], 'plain');
        expect(action['options'], isEmpty);
      }
    });

    test('without a background entry point', () async {
      await gateway(background: false).initialize();

      final init = args(call('initialize'));
      expect(init.containsKey('callback_handle'), isFalse);
    });
  });

  group('updateTexts', () {
    List<Map<String, Object?>> channels() => [
      for (final call in calls)
        if (call.method == 'createNotificationChannel') args(call),
    ];

    test('Android, once initialised: both channels again under their ids '
        'with the new names; what is scheduled later has the new action '
        'titles', () async {
      final gateway0 = gateway();
      await gateway0.initialize();
      calls.clear();

      await gateway0.updateTexts(localNotificationTexts(de));

      expect(calls.map((c) => c.method), [
        'createNotificationChannel',
        'createNotificationChannel',
      ]);
      expect(channels().map((c) => c['id']), [
        LocalNotificationGateway.channelId,
        LocalNotificationGateway.activityChannelId,
      ]);
      expect(channels().map((c) => c['name']), [
        de.notificationChannelReminders,
        de.notificationChannelActivity,
      ]);
      expect(channels().map((c) => c['description']), [
        de.notificationChannelRemindersDescription,
        de.notificationChannelActivityDescription,
      ]);
      expect(channels().first['importance'], Importance.high.value);

      await gateway0.schedule(notification);
      final specifics = platformSpecifics(call('zonedSchedule'));
      expect(specifics['channelName'], de.notificationChannelReminders);
      expect(
        [
          for (final action in specifics['actions']! as List)
            (action as Map)['title'],
        ],
        [
          de.notificationActionDone,
          de.notificationActionSnooze1Hour,
          de.notificationActionSnoozeTomorrow,
        ],
      );
    });

    test('before the plugin is initialised nothing is called; the first '
        'use creates the channels with the new names', () async {
      final gateway0 = gateway();

      await gateway0.updateTexts(localNotificationTexts(de));
      expect(calls, isEmpty);

      await gateway0.cancel(1);
      expect(channels().map((c) => c['name']), [
        de.notificationChannelReminders,
        de.notificationChannelActivity,
      ]);
    });

    test('a channel the plugin refuses is logged, not thrown', () async {
      final gateway0 = gateway();
      await gateway0.initialize();
      throwing = (call) => call.method == 'createNotificationChannel'
          ? PlatformException(code: 'error')
          : null;

      await expectLater(
        gateway0.updateTexts(localNotificationTexts(de)),
        completes,
      );
    });

    test('iOS: nothing is called, since the app restarts for a new '
        'language', () async {
      final gateway0 = gateway(platform: TargetPlatform.iOS);
      await gateway0.initialize();
      calls.clear();

      await gateway0.updateTexts(localNotificationTexts(de));

      expect(calls, isEmpty);
    });
  });

  group('schedule', () {
    test('an exact alarm at the UTC instant with the actions', () async {
      await gateway().schedule(notification);

      final scheduled = args(call('zonedSchedule'));
      expect(scheduled['id'], 77);
      expect(scheduled['title'], notification.title);
      expect(scheduled['body'], notification.body);
      expect(scheduled['payload'], notification.payload);
      expect(scheduled['timeZoneName'], 'Etc/UTC');
      expect(scheduled['scheduledDateTime'], '2036-10-13T08:30:00');
      final specifics = platformSpecifics(call('zonedSchedule'));
      expect(specifics['scheduleMode'], 'exactAllowWhileIdle');
      expect(specifics['channelId'], LocalNotificationGateway.channelId);
      expect(specifics['channelName'], en.notificationChannelReminders);
      expect(specifics['importance'], Importance.high.value);
      expect(specifics['priority'], Priority.high.value);
      expect(specifics['category'], 'reminder');
      final actions = (specifics['actions']! as List)
          .map((a) => Map<String, Object?>.from(a as Map))
          .toList();
      expect(actions.map((a) => a['id']), [
        NotificationActionIds.markDone,
        NotificationActionIds.snooze1Hour,
        NotificationActionIds.snoozeTomorrow,
      ]);
      expect(actions.map((a) => a['title']), [
        en.notificationActionDone,
        en.notificationActionSnooze1Hour,
        en.notificationActionSnoozeTomorrow,
      ]);
      for (final action in actions) {
        expect(action['showsUserInterface'], isFalse);
        expect(action['cancelNotification'], isTrue);
      }
      expect(specifics['visibility'], isNull);
    });

    test('hidden on the lock screen: secret, not private, which would '
        'still show the title', () async {
      await gateway().schedule(
        ScheduledNotification(
          osId: 1,
          fireAt: notification.fireAt,
          title: 't',
          body: 'b',
          payload: 'p',
          exact: true,
          privacy: const NotificationPrivacy(hiddenOnLockScreen: true),
        ),
      );

      expect(
        platformSpecifics(call('zonedSchedule'))['visibility'],
        NotificationVisibility.secret.index,
      );
    });

    test('inexact when exact alarms are not allowed', () async {
      await gateway().schedule(
        ScheduledNotification(
          osId: 1,
          fireAt: notification.fireAt,
          title: 't',
          body: 'b',
          payload: 'p',
          exact: false,
        ),
      );

      expect(
        platformSpecifics(call('zonedSchedule'))['scheduleMode'],
        'inexactAllowWhileIdle',
      );
    });

    test('iOS: the task category, shown in the foreground too', () async {
      await gateway(platform: TargetPlatform.iOS).schedule(notification);

      final scheduled = args(call('zonedSchedule'));
      expect(scheduled['timeZoneName'], 'Etc/UTC');
      expect(scheduled['scheduledDateTime'], '2036-10-13T08:30:00');
      final specifics = platformSpecifics(call('zonedSchedule'));
      expect(
        specifics['categoryIdentifier'],
        LocalNotificationGateway.darwinCategoryId,
      );
      expect(specifics['presentAlert'], isTrue);
      expect(specifics['presentBanner'], isTrue);
      expect(specifics['presentList'], isTrue);
    });

    test('iOS: the locked category while Done needs the device '
        'unlocked, also when shown at once', () async {
      const locked = NotificationPrivacy(doneNeedsUnlock: true);
      final gateway0 = gateway(platform: TargetPlatform.iOS);
      await gateway0.schedule(
        ScheduledNotification(
          osId: 1,
          fireAt: notification.fireAt,
          title: 't',
          body: 'b',
          payload: 'p',
          exact: true,
          privacy: locked,
        ),
      );
      await gateway0.schedule(
        ScheduledNotification(
          osId: 2,
          fireAt: now,
          title: 't',
          body: 'b',
          payload: 'p',
          exact: true,
          privacy: locked,
        ),
      );

      expect(
        platformSpecifics(call('zonedSchedule'))['categoryIdentifier'],
        LocalNotificationGateway.darwinLockedCategoryId,
      );
      expect(
        platformSpecifics(call('show'))['categoryIdentifier'],
        LocalNotificationGateway.darwinLockedCategoryId,
      );
    });

    test('Android: no Done, which would run from the lock screen, while '
        'Done needs the device unlocked, also when shown at once; the '
        'snoozes stay', () async {
      const locked = NotificationPrivacy(doneNeedsUnlock: true);
      final gateway0 = gateway();
      await gateway0.schedule(
        ScheduledNotification(
          osId: 1,
          fireAt: notification.fireAt,
          title: 't',
          body: 'b',
          payload: 'p',
          exact: true,
          privacy: locked,
        ),
      );
      await gateway0.schedule(
        ScheduledNotification(
          osId: 2,
          fireAt: now,
          title: 't',
          body: 'b',
          payload: 'p',
          exact: true,
          privacy: locked,
        ),
      );

      for (final method in ['zonedSchedule', 'show']) {
        final actions = (platformSpecifics(call(method))['actions']! as List)
            .map((a) => (a as Map)['id']);
        expect(actions, [
          NotificationActionIds.snooze1Hour,
          NotificationActionIds.snoozeTomorrow,
        ], reason: method);
      }
    });

    const privacies = [
      NotificationPrivacy(),
      NotificationPrivacy(doneNeedsUnlock: true),
    ];

    Future<void> scheduleSnoozeOnlyLaterAndAtOnce(
      LocalNotificationGateway gateway0,
      NotificationPrivacy privacy,
    ) async {
      calls.clear();
      for (final (osId, fireAt) in [(1, notification.fireAt), (2, now)]) {
        await gateway0.schedule(
          ScheduledNotification(
            osId: osId,
            fireAt: fireAt,
            title: 't',
            body: 'b',
            payload: 'p',
            exact: true,
            privacy: privacy,
            snoozeOnly: true,
          ),
        );
      }
    }

    test('Android: only 1 hour and Tomorrow for a task the user may not '
        'change, also when shown at once', () async {
      final gateway0 = gateway();
      for (final privacy in privacies) {
        await scheduleSnoozeOnlyLaterAndAtOnce(gateway0, privacy);

        for (final method in ['zonedSchedule', 'show']) {
          final actions = (platformSpecifics(call(method))['actions']! as List)
              .map((a) => (a as Map)['id']);
          expect(actions, [
            NotificationActionIds.snooze1Hour,
            NotificationActionIds.snoozeTomorrow,
          ], reason: '$method, doneNeedsUnlock: ${privacy.doneNeedsUnlock}');
        }
      }
    });

    test('iOS: the snooze-only category for a task the user may not change, '
        'also while Done needs the device unlocked and when shown at '
        'once', () async {
      final gateway0 = gateway(platform: TargetPlatform.iOS);
      for (final privacy in privacies) {
        await scheduleSnoozeOnlyLaterAndAtOnce(gateway0, privacy);

        for (final method in ['zonedSchedule', 'show']) {
          expect(
            platformSpecifics(call(method))['categoryIdentifier'],
            'task_snooze',
            reason: '$method, doneNeedsUnlock: ${privacy.doneNeedsUnlock}',
          );
        }
      }
    });

    test('an instant due within a second is shown at once', () async {
      await gateway().schedule(
        ScheduledNotification(
          osId: 3,
          fireAt: now.add(const Duration(milliseconds: 900)),
          title: 't',
          body: 'b',
          payload: 'p',
          exact: true,
        ),
      );

      expect(calls.map((c) => c.method), isNot(contains('zonedSchedule')));
      final shown = args(call('show'));
      expect(shown['id'], 3);
      expect(shown['payload'], 'p');
      expect(platformSpecifics(call('show'))['actions'], hasLength(3));
    });

    test('a late one first cancels an alarm still pending under its id, '
        'which would show it again', () async {
      await gateway().schedule(
        ScheduledNotification(
          osId: 3,
          fireAt: now.subtract(const Duration(minutes: 20)),
          title: 't',
          body: 'b',
          payload: 'p',
          exact: false,
        ),
      );

      final methods = calls.map((c) => c.method).toList();
      expect(methods.indexOf('cancel'), lessThan(methods.indexOf('show')));
      expect(args(call('cancel'))['id'], 3);
      expect(args(call('show'))['id'], 3);
    });

    test("Android: a due date's own instant is its time, also when it is "
        'shown late; a reminder has none', () async {
      final dueAt = now.subtract(const Duration(hours: 1));
      final gateway0 = gateway();
      for (final (osId, fireAt) in [
        (1, notification.fireAt),
        (2, now.subtract(const Duration(minutes: 20))),
      ]) {
        await gateway0.schedule(
          ScheduledNotification(
            osId: osId,
            fireAt: fireAt,
            title: 't',
            body: 'b',
            payload: 'p',
            exact: true,
            dueAt: dueAt,
          ),
        );
      }

      expect(
        platformSpecifics(call('zonedSchedule'))['when'],
        dueAt.millisecondsSinceEpoch,
      );
      expect(
        platformSpecifics(call('show'))['when'],
        dueAt.millisecondsSinceEpoch,
      );

      calls.clear();
      await gateway0.schedule(notification);

      expect(platformSpecifics(call('zonedSchedule'))['when'], isNull);
    });

    test('a refused exact alarm is scheduled inexactly', () async {
      throwing = (call) =>
          call.method == 'zonedSchedule' &&
              platformSpecifics(call)['scheduleMode'] == 'exactAllowWhileIdle'
          ? PlatformException(code: 'exact_alarms_not_permitted')
          : null;

      await gateway().schedule(notification);

      expect(
        calls
            .where((c) => c.method == 'zonedSchedule')
            .map((c) => platformSpecifics(c)['scheduleMode']),
        ['exactAllowWhileIdle', 'inexactAllowWhileIdle'],
      );
    });

    test('any other failure propagates', () async {
      throwing = (call) => call.method == 'zonedSchedule'
          ? PlatformException(code: 'boom')
          : null;

      await expectLater(
        gateway().schedule(
          ScheduledNotification(
            osId: 1,
            fireAt: notification.fireAt,
            title: 't',
            body: 'b',
            payload: 'p',
            exact: false,
          ),
        ),
        throwsA(isA<PlatformException>()),
      );
    });
  });

  test('cancel, pendingIds with their payloads and showNow', () async {
    answers['pendingNotificationRequests'] = [
      {'id': 4, 'title': 't', 'body': 'b', 'payload': 'p4'},
      {'id': 9, 'title': 't', 'body': 'b', 'payload': null},
    ];
    final gateway0 = gateway();

    await gateway0.cancel(4);
    expect(await gateway0.pendingIds(), {4: 'p4', 9: null});
    await gateway0.showNow(osId: 1, title: 'Test', body: 'Body', payload: 'p');

    expect(args(call('cancel'))['id'], 4);
    final shown = args(call('show'));
    expect(shown['id'], 1);
    expect(shown['title'], 'Test');
    expect(shown['body'], 'Body');
    expect(shown['payload'], 'p');
    expect(
      platformSpecifics(call('show'))['channelId'],
      LocalNotificationGateway.channelId,
    );
  });

  group('delivered', () {
    const payload = '{"account":"a","task":5,"key":"5:due"}';
    const kept = 'notifications.payload.';

    test('Android hands no payload back: a shown notification gets the one '
        'it was scheduled or shown with', () async {
      final gateway0 = gateway();
      await gateway0.schedule(notification);
      await gateway0.showNow(osId: 5, title: 't', body: 'b', payload: 'now');
      await gateway0.showActivity(
        osId: 6,
        title: 't',
        body: 'b',
        payload: 'activity',
      );
      await gateway0.scheduleActivity(
        osId: 7,
        fireAt: DateTime.utc(2036, 10, 13, 9),
        title: 't',
        body: 'b',
        payload: 'later',
      );
      answers['getActiveNotifications'] = [
        for (final id in [77, 5, 6, 7, 8]) {'id': id, 'title': 't'},
      ];
      answers['pendingNotificationRequests'] = <Object?>[];

      expect(await gateway0.delivered(), [
        (osId: 77, payload: payload),
        (osId: 5, payload: 'now'),
        (osId: 6, payload: 'activity'),
        (osId: 7, payload: 'later'),
        (osId: 8, payload: null),
      ]);
    });

    test("Android: another isolate's gateway reads what this one "
        'kept', () async {
      await gateway().schedule(notification);
      answers['getActiveNotifications'] = [
        {'id': 77},
      ];
      answers['pendingNotificationRequests'] = <Object?>[];

      expect(await gateway().delivered(), [(osId: 77, payload: payload)]);
    });

    test('Android: a cancel forgets the payload, before the system is '
        'asked', () async {
      final gateway0 = gateway();
      await gateway0.schedule(notification);
      expect(preferences.values['${kept}77'], payload);
      throwing = (call) {
        if (call.method != 'cancel') return null;
        expect(preferences.values, isNot(contains('${kept}77')));
        return null;
      };

      await gateway0.cancel(77);

      expect(calls.last.method, 'cancel');
      expect(preferences.values, isNot(contains('${kept}77')));
    });

    test('Android: what the user dismissed is forgotten, what is still '
        'pending or shown is not', () async {
      final gateway0 = gateway();
      for (final osId in [77, 78, 79]) {
        await gateway0.showNow(
          osId: osId,
          title: 't',
          body: 'b',
          payload: 'p$osId',
        );
      }
      answers['getActiveNotifications'] = [
        {'id': 78},
      ];
      answers['pendingNotificationRequests'] = [
        {'id': 79, 'title': 't', 'body': 'b', 'payload': 'p79'},
      ];

      expect(await gateway0.delivered(), [(osId: 78, payload: 'p78')]);
      expect(preferences.values.keys.where((key) => key.startsWith(kept)), [
        '${kept}78',
        '${kept}79',
      ]);
    });

    test('Android: a pending list that cannot be read forgets '
        'nothing', () async {
      final gateway0 = gateway();
      await gateway0.schedule(notification);
      answers['getActiveNotifications'] = <Object?>[];
      throwing = (call) => call.method == 'pendingNotificationRequests'
          ? PlatformException(code: 'error')
          : null;

      expect(await gateway0.delivered(), isEmpty);
      expect(preferences.values['${kept}77'], payload);
    });

    test('Android: preferences that cannot be read or written stop neither '
        'a schedule, a cancel nor the list of what is shown', () async {
      final gateway0 = gateway(payloads: _BrokenPreferences());
      await gateway0.schedule(notification);
      await gateway0.cancel(77);
      answers['getActiveNotifications'] = [
        {'id': 77},
      ];

      expect(await gateway0.delivered(), [(osId: 77, payload: null)]);
      expect(calls.map((call) => call.method), [
        'initialize',
        'createNotificationChannel',
        'createNotificationChannel',
        'zonedSchedule',
        'cancel',
        'pendingNotificationRequests',
        'getActiveNotifications',
      ]);
    });

    test('Android: a pending notification without a kept payload gets the '
        'one the system holds for it, so it can be told once it '
        'shows', () async {
      final gateway0 = gateway();
      answers['pendingNotificationRequests'] = [
        {'id': 9, 'title': 't', 'body': 'b', 'payload': 'p9'},
        {'id': 10, 'title': 't', 'body': 'b', 'payload': null},
      ];
      answers['getActiveNotifications'] = <Object?>[];
      expect(await gateway0.delivered(), isEmpty);
      expect(preferences.values, {'${kept}9': 'p9'});

      answers['pendingNotificationRequests'] = <Object?>[];
      answers['getActiveNotifications'] = [
        {'id': 9},
      ];
      expect(await gateway0.delivered(), [(osId: 9, payload: 'p9')]);
    });

    test('Android: a kept payload is not replaced by the one of a pending '
        'notification under its id, as the shown one may be the older '
        'one', () async {
      final gateway0 = gateway();
      await gateway0.showNow(osId: 9, title: 't', body: 'b', payload: 'old');
      answers['pendingNotificationRequests'] = [
        {'id': 9, 'title': 't', 'body': 'b', 'payload': 'new'},
      ];
      answers['getActiveNotifications'] = [
        {'id': 9},
      ];

      expect(await gateway0.delivered(), [(osId: 9, payload: 'old')]);
      expect(preferences.values['${kept}9'], 'old');
    });

    test('iOS returns its own payloads, so nothing is kept', () async {
      final gateway0 = gateway(platform: TargetPlatform.iOS);
      await gateway0.schedule(notification);
      await gateway0.showNow(osId: 5, title: 't', body: 'b', payload: 'now');
      answers['getActiveNotifications'] = [
        {'id': 77, 'title': 't', 'body': 'b', 'payload': payload},
      ];

      expect(await gateway0.delivered(), [(osId: 77, payload: payload)]);
      expect(preferences.values, isEmpty);
      expect(
        calls.map((call) => call.method),
        isNot(contains('pendingNotificationRequests')),
      );
    });
  });

  test('showNow follows the privacy it is given', () async {
    await gateway().showNow(
      osId: 1,
      title: 'Test',
      body: 'Body',
      payload: 'p',
      privacy: const NotificationPrivacy(hiddenOnLockScreen: true),
    );

    expect(
      platformSpecifics(call('show'))['visibility'],
      NotificationVisibility.secret.index,
    );
  });

  test('showNow: the Reminders channel without the task actions, which '
      'would have no task to act on, also while Done needs the device '
      'unlocked', () async {
    final gateway0 = gateway();
    await gateway0.showNow(osId: 1, title: 't', body: 'b', payload: 'p');
    await gateway0.showNow(
      osId: 2,
      title: 't',
      body: 'b',
      payload: 'p',
      privacy: const NotificationPrivacy(doneNeedsUnlock: true),
    );

    final shown = [
      for (final call in calls)
        if (call.method == 'show') platformSpecifics(call),
    ];
    expect(shown, hasLength(2));
    for (final specifics in shown) {
      expect(specifics['channelId'], LocalNotificationGateway.channelId);
      expect(specifics['category'], 'reminder');
      expect(specifics['actions'], anyOf(isNull, isEmpty));
    }
    expect(shown.first['visibility'], isNull);
  });

  test('showNow on iOS: no category, so no task actions, the locked one '
      'neither', () async {
    await gateway(platform: TargetPlatform.iOS).showNow(
      osId: 1,
      title: 't',
      body: 'b',
      payload: 'p',
      privacy: const NotificationPrivacy(doneNeedsUnlock: true),
    );

    final specifics = platformSpecifics(call('show'));
    expect(specifics['categoryIdentifier'], isNull);
    expect(specifics['presentAlert'], isTrue);
  });

  group('showActivity', () {
    test(
      'Android: the activity channel, default importance, no actions',
      () async {
        await gateway().showActivity(
          osId: 42,
          title: 'Water the plants',
          body: 'Anna commented: Please check the pots',
          payload: '{"account":"a","task":5,"key":"activity:9"}',
        );

        final shown = args(call('show'));
        expect(shown['id'], 42);
        expect(shown['title'], 'Water the plants');
        expect(shown['body'], 'Anna commented: Please check the pots');
        expect(shown['payload'], '{"account":"a","task":5,"key":"activity:9"}');
        final specifics = platformSpecifics(call('show'));
        expect(
          specifics['channelId'],
          LocalNotificationGateway.activityChannelId,
        );
        expect(specifics['channelName'], en.notificationChannelActivity);
        expect(specifics['importance'], Importance.defaultImportance.value);
        expect(specifics['category'], 'social');
        expect(specifics['actions'], anyOf(isNull, isEmpty));
        expect(specifics['visibility'], isNull);
      },
    );

    test('Android: secret while hidden on the lock screen', () async {
      await gateway().showActivity(
        osId: 42,
        title: 't',
        body: 'b',
        payload: 'p',
        privacy: const NotificationPrivacy(hiddenOnLockScreen: true),
      );

      expect(
        platformSpecifics(call('show'))['visibility'],
        NotificationVisibility.secret.index,
      );
    });

    test('iOS: no category, so no task actions', () async {
      await gateway(platform: TargetPlatform.iOS)
          .showActivity(osId: 42, title: 't', body: 'b', payload: 'p');

      final specifics = platformSpecifics(call('show'));
      expect(specifics['categoryIdentifier'], isNull);
      expect(specifics['presentAlert'], isTrue);
    });
  });

  group('scheduleActivity', () {
    test('Android: the activity channel at the UTC instant, inexact, without '
        'actions', () async {
      await gateway().scheduleActivity(
        osId: -5,
        fireAt: DateTime.utc(2036, 10, 13, 8, 30),
        title: 'Open the app to stay signed in to tasks.example.com',
        body: 'Otherwise your session ends soon.',
        payload: '{"account":"a","task":0,"key":"session-reminder:a"}',
      );

      final scheduled = args(call('zonedSchedule'));
      expect(scheduled['id'], -5);
      expect(
        scheduled['title'],
        'Open the app to stay signed in to tasks.example.com',
      );
      expect(scheduled['timeZoneName'], 'Etc/UTC');
      expect(scheduled['scheduledDateTime'], '2036-10-13T08:30:00');
      expect(
        scheduled['payload'],
        '{"account":"a","task":0,"key":"session-reminder:a"}',
      );
      final specifics = platformSpecifics(call('zonedSchedule'));
      expect(specifics['scheduleMode'], 'inexactAllowWhileIdle');
      expect(
        specifics['channelId'],
        LocalNotificationGateway.activityChannelId,
      );
      expect(specifics['actions'], anyOf(isNull, isEmpty));
    });

    test('iOS: no category, so no task actions', () async {
      await gateway(platform: TargetPlatform.iOS).scheduleActivity(
        osId: -5,
        fireAt: DateTime.utc(2036, 10, 13, 8, 30),
        title: 't',
        body: 'b',
        payload: 'p',
      );

      final specifics = platformSpecifics(call('zonedSchedule'));
      expect(specifics['categoryIdentifier'], isNull);
      expect(specifics['presentAlert'], isTrue);
    });

    test('an instant that has passed is shown at once', () async {
      await gateway().scheduleActivity(
        osId: -5,
        fireAt: now,
        title: 't',
        body: 'b',
        payload: 'p',
      );

      expect(calls.map((c) => c.method), isNot(contains('zonedSchedule')));
      expect(
        platformSpecifics(call('show'))['channelId'],
        LocalNotificationGateway.activityChannelId,
      );
    });
  });

  group('capabilities', () {
    test('Android: granted, exact alarms not allowed', () async {
      answers['areNotificationsEnabled'] = true;
      answers['canScheduleExactNotifications'] = false;

      final capabilities = await gateway().capabilities();

      expect(capabilities.permission, NotificationPermission.granted);
      expect(capabilities.exactAlarms, isFalse);
    });

    test('not asked until requestPermission, denied afterwards', () async {
      answers['areNotificationsEnabled'] = false;
      answers['canScheduleExactNotifications'] = true;
      answers['requestNotificationsPermission'] = false;
      final gateway0 = gateway();

      expect(
        (await gateway0.capabilities()).permission,
        NotificationPermission.notAsked,
      );
      final afterRequest = await gateway0.requestPermission();

      expect(call('requestNotificationsPermission'), isNotNull);
      expect(afterRequest.permission, NotificationPermission.denied);
      expect(afterRequest.exactAlarms, isTrue);
      expect(
        preferences.values[LocalNotificationGateway.permissionAskedKey],
        isNotNull,
      );
      expect(
        (await gateway0.capabilities()).permission,
        NotificationPermission.denied,
      );
    });

    test('a failed request still counts as asked', () async {
      answers['areNotificationsEnabled'] = false;
      throwing = (call) => call.method == 'requestNotificationsPermission'
          ? PlatformException(code: 'permissionRequestInProgress')
          : null;

      final capabilities = await gateway().requestPermission();

      expect(capabilities.permission, NotificationPermission.denied);
    });

    group('Android: the Reminders channel', () {
      // As the plugin's getNotificationChannels sends a channel.
      Map<String, Object?> channel(String id, Importance importance) => {
        'id': id,
        'name': id,
        'description': null,
        'groupId': null,
        'showBadge': true,
        'importance': importance.value,
        'bypassDnd': false,
        'playSound': true,
        'enableVibration': true,
        'vibrationPattern': null,
        'enableLights': false,
        'ledColor': 0,
        'audioAttributesUsage': 5,
      };

      setUp(() {
        answers['areNotificationsEnabled'] = true;
        answers['canScheduleExactNotifications'] = true;
      });

      test('turned off in the system settings: off although granted', () async {
        answers['getNotificationChannels'] = [
          channel(LocalNotificationGateway.channelId, Importance.none),
          channel(LocalNotificationGateway.activityChannelId, Importance.high),
        ];

        final capabilities = await gateway().capabilities();

        expect(capabilities.permission, NotificationPermission.granted);
        expect(capabilities.remindersChannelOff, isTrue);
      });

      test('on, or only the activity channel off: on', () async {
        answers['getNotificationChannels'] = [
          channel(LocalNotificationGateway.channelId, Importance.low),
          channel(LocalNotificationGateway.activityChannelId, Importance.none),
        ];

        expect((await gateway().capabilities()).remindersChannelOff, isFalse);
      });

      test('channels that cannot be read count as on', () async {
        throwing = (call) => call.method == 'getNotificationChannels'
            ? PlatformException(code: 'getNotificationChannelsError')
            : null;

        final capabilities = await gateway().capabilities();

        expect(capabilities.permission, NotificationPermission.granted);
        expect(capabilities.remindersChannelOff, isFalse);
      });

      test('not read without the permission', () async {
        answers['areNotificationsEnabled'] = false;

        final capabilities = await gateway().capabilities();

        expect(capabilities.remindersChannelOff, isFalse);
        expect(
          calls.map((c) => c.method),
          isNot(contains('getNotificationChannels')),
        );
      });
    });

    test('iOS: from checkPermissions, exact alarms always', () async {
      answers['checkPermissions'] = {'isEnabled': true};
      answers['requestPermissions'] = true;
      final gateway0 = gateway(platform: TargetPlatform.iOS);

      final capabilities = await gateway0.capabilities();
      expect(capabilities.permission, NotificationPermission.granted);
      expect(capabilities.exactAlarms, isTrue);
      expect(capabilities.remindersChannelOff, isFalse);

      await gateway0.requestPermission();
      final request = args(call('requestPermissions'));
      expect(request['alert'], isTrue);
      expect(request['badge'], isTrue);
      expect(request['sound'], isTrue);
    });
  });

  group('settings', () {
    test('exact alarms: the Android request, nothing on iOS', () async {
      answers['requestExactAlarmsPermission'] = true;
      await gateway().openExactAlarmSettings();
      expect(calls.map((c) => c.method), ['requestExactAlarmsPermission']);

      calls.clear();
      await gateway(platform: TargetPlatform.iOS).openExactAlarmSettings();
      expect(calls, isEmpty);
    });

    test('notification settings open on both', () async {
      answers['openAppNotificationSettings'] = true;
      await gateway().openNotificationSettings();
      await gateway(platform: TargetPlatform.iOS).openNotificationSettings();

      expect(calls.map((c) => c.method), [
        'openAppNotificationSettings',
        'openAppNotificationSettings',
      ]);
    });

    test('a settings page that cannot open is not an error', () async {
      throwing = (call) => call.method == 'requestExactAlarmsPermission'
          ? PlatformException(code: 'permissionRequestInProgress')
          : null;

      await gateway().openExactAlarmSettings();
    });
  });

  group('device localizations', () {
    final unshipped = unshippedLanguageWithArb();
    final noUnshipped = unshipped == null
        ? 'every language with an ARB file ships'
        : null;

    test("the engine's locales resolve as MaterialApp resolves them, with "
        'the region, and the result is noted', () async {
      // MaterialApp takes the exact en over the language match of de_AT
      // below the first locale.
      for (final (locales, resolved, noted) in [
        (const [Locale('eo'), Locale('de', 'AT')], 'de_AT', 'de-AT'),
        (const [Locale('eo'), Locale('de', 'AT'), Locale('en')], 'en', 'en'),
        (const [Locale('en', 'GB')], 'en_GB', 'en-GB'),
      ]) {
        final l10n = await loadDeviceAppLocalizations(
          preferences,
          locales: locales,
        );

        expect(l10n.localeName, resolved, reason: '$locales');
        expect(preferences.values[notificationLocaleKey], noted);
      }
    });

    test('a language with an ARB file that is not shipped is passed over, '
        'or falls back to English', () async {
      final passedOver = await loadDeviceAppLocalizations(
        preferences,
        locales: [unshipped!, const Locale('de')],
      );
      expect(passedOver.localeName, 'de');
      expect(preferences.values[notificationLocaleKey], 'de');

      final alone = await loadDeviceAppLocalizations(
        preferences,
        locales: [unshipped],
      );
      expect(alone.localeName, 'en');
      expect(preferences.values[notificationLocaleKey], 'en');
    }, skip: noUnshipped);

    test('a noted language with an ARB file that is not shipped gives '
        'English', () async {
      preferences.values[notificationLocaleKey] = unshipped!.toLanguageTag();

      final l10n = await loadDeviceAppLocalizations(
        preferences,
        locales: const [],
      );

      expect(l10n.localeName, 'en');
    }, skip: noUnshipped);

    test('an engine with only unsupported locales gets English, which is '
        'noted too', () async {
      preferences.values[notificationLocaleKey] = 'de';

      final l10n = await loadDeviceAppLocalizations(
        preferences,
        locales: const [Locale('eo')],
      );

      expect(l10n.localeName, 'en');
      expect(preferences.values[notificationLocaleKey], 'en');
    });

    group('follow', () {
      late ProviderContainer container;

      setUp(() {
        container = ProviderContainer(
          overrides: [
            preferencesStoreProvider.overrideWithValue(preferences),
            deviceAppLocalizationsProvider.overrideWithBuild((_, _) => en),
          ],
        );
        addTearDown(container.dispose);
      });

      DeviceAppLocalizations notifier() =>
          container.read(deviceAppLocalizationsProvider.notifier);

      test('switches to the first supported locale and notes it', () async {
        final changes = <String>[];
        container.listen(
          deviceAppLocalizationsProvider,
          (_, next) => changes.add(next.localeName),
        );

        await notifier().follow(const [Locale('eo'), Locale('de', 'AT')]);

        expect(changes, ['de_AT']);
        expect(preferences.values[notificationLocaleKey], 'de-AT');
      });

      test('the same locale, or no locale at all, changes and notes '
          'nothing', () async {
        final changes = <String>[];
        container.listen(
          deviceAppLocalizationsProvider,
          (_, next) => changes.add(next.localeName),
        );

        await notifier().follow(const [Locale('en')]);
        await notifier().follow(const []);

        expect(changes, isEmpty);
        expect(preferences.values, isEmpty);
      });

      test("another region of the language switches, as the widgets' "
          'dates follow it', () async {
        final changes = <String>[];
        container.listen(
          deviceAppLocalizationsProvider,
          (_, next) => changes.add(next.localeName),
        );

        await notifier().follow(const [Locale('en', 'GB')]);

        expect(changes, ['en_GB']);
        expect(preferences.values[notificationLocaleKey], 'en-GB');
      });
    });

    test(
      'an engine without locales takes the noted tag, else English',
      () async {
        expect(
          (await loadDeviceAppLocalizations(
            preferences,
            locales: const [],
          )).localeName,
          'en',
        );

        preferences.values[notificationLocaleKey] = 'de-DE';
        expect(
          (await loadDeviceAppLocalizations(
            preferences,
            locales: const [],
          )).localeName,
          'de_DE',
        );

        preferences.values[notificationLocaleKey] = 'eo';
        expect(
          (await loadDeviceAppLocalizations(
            preferences,
            locales: const [],
          )).localeName,
          'en',
        );
      },
    );

    test('preferences that cannot be written still give the locales '
        'reported, and ones that cannot be read English', () async {
      final broken = _BrokenPreferences();

      expect(
        (await loadDeviceAppLocalizations(
          broken,
          locales: const [Locale('de', 'DE')],
        )).localeName,
        'de_DE',
      );
      expect(
        (await loadDeviceAppLocalizations(
          broken,
          locales: const [],
        )).localeName,
        'en',
      );
    });
  });

  group('responses', () {
    test('the launch tap, only when a notification launched the app', () async {
      answers['getNotificationAppLaunchDetails'] = {
        'notificationLaunchedApp': true,
        'notificationResponse': {
          'notificationId': 77,
          'notificationResponseType': 0,
          'payload': 'p',
        },
      };
      final launch = await gateway().launchResponse();
      expect(launch?.id, 77);
      expect(launch?.payload, 'p');
      expect(
        launch?.notificationResponseType,
        NotificationResponseType.selectedNotification,
      );

      answers['getNotificationAppLaunchDetails'] = {
        'notificationLaunchedApp': false,
      };
      expect(await gateway().launchResponse(), isNull);
    });

    test('a tap while running reaches the callback', () async {
      await gateway().initialize();

      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
            _channel.name,
            _channel.codec.encodeMethodCall(
              const MethodCall('didReceiveNotificationResponse', {
                'notificationId': 77,
                'notificationResponseType': 1,
                'actionId': 'mark_done',
                'payload': 'p',
              }),
            ),
            (_) {},
          );

      expect(responses, hasLength(1));
      expect(responses.single.actionId, 'mark_done');
      expect(responses.single.payload, 'p');
    });

    test(
      'NotificationResponses keeps what arrived before a listener',
      () async {
        final bus = NotificationResponses();
        const early = NotificationResponse(
          notificationResponseType:
              NotificationResponseType.selectedNotification,
          payload: 'early',
        );
        const late = NotificationResponse(
          notificationResponseType:
              NotificationResponseType.selectedNotification,
          payload: 'late',
        );
        bus.add(early);

        final received = <NotificationResponse>[];
        final subscription = bus.stream.listen(received.add);
        bus.add(late);
        await Future<void>.delayed(Duration.zero);

        expect(received.map((r) => r.payload), ['early', 'late']);
        await subscription.cancel();
        bus
          ..dispose()
          ..add(early);
      },
    );
  });
}
