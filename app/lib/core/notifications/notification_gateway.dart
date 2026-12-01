import 'package:flutter/foundation.dart';

enum NotificationPermission { granted, denied, notAsked }

/// What the OS allows: notifications at all, and exact alarms on Android
/// (always true on iOS).
@immutable
final class NotificationCapabilities {
  const new({
    required this.permission,
    required this.exactAlarms,
    this.remindersChannelOff = false,
  });

  final NotificationPermission permission;
  final bool exactAlarms;

  /// Android: the user turned the Reminders channel off in the system
  /// settings, so reminders and due dates stay hidden although the
  /// permission is granted. Never true on iOS.
  final bool remindersChannelOff;
}

enum ScheduledNotificationKind { reminder, dueDate }

/// A notification the OS shows in its tray right now.
typedef DeliveredNotification = ({int osId, String? payload});

/// What the OS may show of a notification while the device is locked, from
/// the device's privacy settings.
@immutable
final class NotificationPrivacy {
  const new({this.hiddenOnLockScreen = false, this.doneNeedsUnlock = false});

  /// Android: no part of it on a secure lock screen. iOS decides this
  /// in its own settings.
  final bool hiddenOnLockScreen;

  /// iOS: the Done action asks for the device to be unlocked. Android
  /// cannot ask per action, so there the notification has no Done.
  final bool doneNeedsUnlock;

  @override
  bool operator ==(Object other) =>
      other is NotificationPrivacy &&
      other.hiddenOnLockScreen == hiddenOnLockScreen &&
      other.doneNeedsUnlock == doneNeedsUnlock;

  @override
  int get hashCode => Object.hash(hiddenOnLockScreen, doneNeedsUnlock);
}

/// One notification as handed to the OS. [osId] is the plugin's integer id;
/// [payload] travels back with a tap or an action.
@immutable
final class ScheduledNotification {
  const new({
    required this.osId,
    required this.fireAt,
    required this.title,
    required this.body,
    required this.payload,
    required this.exact,
    this.privacy = const NotificationPrivacy(),
    this.snoozeOnly = false,
    this.dueAt,
  });

  final int osId;

  /// UTC instant.
  final DateTime fireAt;
  final String title;
  final String body;
  final String payload;

  /// Exact alarm on Android when allowed, else inexact-allow-while-idle.
  final bool exact;
  final NotificationPrivacy privacy;

  /// Without Done: the user may not change the task, its project read-only
  /// or archived (decision log: Notifications and widgets).
  final bool snoozeOnly;

  /// A due date's own instant, which Android shows as the notification's
  /// time, so one that comes late shows when the task was due; iOS has no
  /// such time. None for one back from a snooze: Android 14 and later show
  /// no heads-up for a time a day old or older, and sort it below newer
  /// notifications.
  final DateTime? dueAt;
}

/// The thin wrapper around `flutter_local_notifications`; everything above
/// it is testable with a fake. Every method is safe to call from a
/// background isolate.
abstract interface class NotificationGateway {
  /// Channels, categories and action handlers; once per isolate.
  Future<void> initialize();

  Future<NotificationCapabilities> capabilities();

  /// Asks for the notification permission (Android 13+, iOS); returns the
  /// capabilities afterwards.
  Future<NotificationCapabilities> requestPermission();

  /// Android 14+: opens the system page where the user allows exact
  /// alarms; a no-op elsewhere.
  Future<void> openExactAlarmSettings();

  Future<void> openNotificationSettings();

  Future<void> schedule(ScheduledNotification notification);

  Future<void> cancel(int osId);

  /// The ids scheduled and not yet shown or cancelled, every account
  /// included, with their payloads. iOS answers from its own list; on
  /// Android the plugin answers from its record in the app's preferences,
  /// which a force stop leaves behind although it drops every alarm.
  Future<Map<int, String?>> pendingIds();

  /// What this app has in the tray, every account included.
  Future<List<DeliveredNotification>> delivered();

  /// Shows an activity notification at once (a comment, an assignment, a
  /// mention, a session that ended) on the separate activity channel,
  /// without the task actions. [subtitle] names the account when several
  /// are signed in; notifications of one [group] are bundled.
  Future<void> showActivity({
    required int osId,
    required String title,
    required String body,
    required String payload,
    String? subtitle,
    String? group,
    NotificationPrivacy privacy = const NotificationPrivacy(),
  });

  /// Schedules a notification at [fireAt] on the activity channel, like
  /// [showActivity] and without an exact alarm: the reminder to open the
  /// app before a session ends. An instant that has passed shows it at
  /// once.
  Future<void> scheduleActivity({
    required int osId,
    required DateTime fireAt,
    required String title,
    required String body,
    required String payload,
  });

  /// Shows the notification of the "Send a test notification" button at
  /// once, on the Reminders channel with the lock-screen visibility
  /// [privacy] gives, and without the task actions: it names no task for a
  /// Done or a snooze to act on.
  Future<void> showNow({
    required int osId,
    required String title,
    required String body,
    required String payload,
    NotificationPrivacy privacy = const NotificationPrivacy(),
  });
}
