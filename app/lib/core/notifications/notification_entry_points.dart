import 'dart:async';

import 'package:flutter_local_notifications/flutter_local_notifications.dart'
    show NotificationResponse;
import 'package:vikunja_mobile/core/crash_reports/crash_report_providers.dart';
import 'package:vikunja_mobile/core/logging/logging_setup.dart';
import 'package:vikunja_mobile/core/notifications/notification_action_handler.dart';
import 'package:vikunja_mobile/core/platform/app_part.dart';

var _loggingConfigured = false;

/// What the plugin runs, in a separate engine, for a Done or Snooze chosen
/// on a notification: handed to it through
/// `notificationBackgroundEntryPointProvider`. The pragma keeps it from
/// being tree-shaken, as the native side looks it up by its callback
/// handle.
@pragma('vm:entry-point')
void onNotificationActionInBackground(NotificationResponse response) {
  if (!_loggingConfigured) {
    configureLogging(part: AppPart.notificationAction);
    _loggingConfigured = true;
  }
  unawaited(_handleInBackground(response));
}

Future<void> _handleInBackground(NotificationResponse response) =>
    handleNotificationAction(response, holdProcess: _holdWhileReporting);

// The crash reports of this engine keep nothing on the device, so the hold
// lasts until they have gone out.
Future<void> _holdWhileReporting(Future<void> Function() action) =>
    holdProcessDuring(() async {
      final reports = startHeadlessCrashReports(AppPart.notificationAction);
      try {
        await action();
      } finally {
        await (await reports).flush();
      }
    });
