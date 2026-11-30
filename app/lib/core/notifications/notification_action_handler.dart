import 'dart:async';

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:flutter_local_notifications/flutter_local_notifications.dart'
    show NotificationResponse, NotificationResponseType;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:logging/logging.dart';
import 'package:vikunja_action_hold/vikunja_action_hold.dart';
import 'package:vikunja_mobile/core/auth/auth_providers.dart';
import 'package:vikunja_mobile/core/auth/session_manager.dart';
import 'package:vikunja_mobile/core/network/client_identity.dart';
import 'package:vikunja_mobile/core/network/network_providers.dart';
import 'package:vikunja_mobile/core/notifications/local_notification_gateway_provider.dart';
import 'package:vikunja_mobile/core/notifications/notification_actions.dart';
import 'package:vikunja_mobile/core/notifications/notification_providers.dart';
import 'package:vikunja_mobile/core/notifications/notification_scheduler.dart';
import 'package:vikunja_mobile/core/outbox/external_done.dart';
import 'package:vikunja_mobile/core/platform/app_part.dart';
import 'package:vikunja_mobile/core/repositories/repository_providers.dart';
import 'package:vikunja_mobile/core/storage/preferences_store.dart';
import 'package:vikunja_mobile/core/support/session_end_log.dart';
import 'package:vikunja_mobile/core/widgets/widget_taps.dart';

final _log = Logger('NotificationAction');

/// The Done, Snooze 10 min, Snooze 1 h and Tomorrow actions, in the isolate
/// the plugin starts for them: a container like bootstrap's, with session
/// managers that never refresh, the action, then the account's scheduler
/// brought in step. Never throws; the container's sync engines let go of
/// their leases, then it is disposed.
///
/// iOS completes the notification response before this runs and may
/// suspend the process within seconds, so the handler tells the OS what
/// changed before it waits for the network, and waits less there. On
/// Android the plugin's receiver has returned before this runs, so
/// [holdProcess] keeps the process alive from before the container until
/// after it is gone.
Future<void> handleNotificationAction(
  NotificationResponse response, {
  required ProcessHold holdProcess,
  Future<ProviderContainer> Function() createContainer =
      createNotificationActionContainer,
}) => holdProcess(() async {
  final ProviderContainer container;
  try {
    container = await createContainer();
  } on Object catch (error) {
    _log.severe(
      'Could not start for a notification action: ${error.runtimeType}',
    );
    return;
  }
  try {
    await NotificationActionHandler(
      container,
      drainTimeout: defaultTargetPlatform == TargetPlatform.iOS
          ? const Duration(seconds: 5)
          : const Duration(seconds: 20),
    ).handle(response);
  } finally {
    await releaseSyncLeases(container);
    container.dispose();
  }
});

Future<ProviderContainer> createNotificationActionContainer() async =>
    ProviderContainer(
      overrides: [
        clientIdentityProvider.overrideWithValue(await ClientIdentity.load()),
        deviceAppLocalizationsProvider.overrideWithValue(
          await loadDeviceAppLocalizations(SharedPreferencesStore()),
        ),
        ...notificationActionOverrides,
      ],
    );

/// Runs an action while nothing may end the process.
typedef ProcessHold = Future<void> Function(Future<void> Function() action);

/// [ActionHold] around [action]; a hold that fails leaves the action to run
/// without it.
Future<void> holdProcessDuring(Future<void> Function() action) async {
  int? id;
  try {
    id = await ActionHold.hold();
  } on Object catch (error) {
    _log.warning('Could not hold the process: ${error.runtimeType}');
  }
  try {
    await action();
  } finally {
    if (id != null) {
      try {
        await ActionHold.release(id);
      } on Object catch (error) {
        _log.info('Could not release the process: ${error.runtimeType}');
      }
    }
  }
}

/// Session managers that never rotate the refresh token: a stored access token
/// that is still valid is used, otherwise the op stays queued for the app to
/// send (decision log: Sessions).
final List<Override> backgroundActionOverrides = [
  sessionManagersProvider.overrideWith(_nonRefreshingSessionManagers),
  runsHeadlessProvider.overrideWithValue(true),
];

final List<Override> notificationActionOverrides = [
  ...backgroundActionOverrides,
  appPartProvider.overrideWithValue(AppPart.notificationAction),
];

SessionManagers _nonRefreshingSessionManagers(Ref ref) {
  final registry = ref.watch(accountRegistryProvider);
  return SessionManagers(
    tokenStore: ref.watch(tokenStoreProvider),
    clockOffsets: ref.watch(serverClockOffsetsProvider),
    tokenGateway: ref.watch(tokenGatewayProvider),
    connectionFor: (accountId) async =>
        (await registry.find(accountId))?.connection,
    markNeedsReauth: registry.markNeedsReauth,
    onSessionEnded: sessionEndRecorder(ref),
    diagnostics: ref.watch(sessionDiagnosticsProvider),
    part: ref.watch(appPartProvider),
    refreshes: false,
  );
}

final class NotificationActionHandler {
  new(this._container, {this.drainTimeout = const Duration(seconds: 20)});

  final ProviderContainer _container;

  /// How long Done waits for the outbox before the isolate may go; the op
  /// stays queued either way.
  final Duration drainTimeout;

  /// Done is [ExternalDone.markDone]: through the outbox, the task's other
  /// notifications cancelled, the drain awaited up to [drainTimeout], then
  /// a reconcile; ignored for a task done or moved past the occurrence the
  /// payload names, or one the user may not change (its project read-only
  /// or archived). A snooze moves the notification to now plus 10 min or
  /// 1 h ([NotificationScheduler.snooze]) or, with Tomorrow, to the next
  /// day at the user's default due time, else 9:00
  /// ([NotificationScheduler.snoozeUntilTomorrow]), unless the key's
  /// instant is no longer the one the payload names. A payload or account
  /// that is not understood is ignored. Errors are logged, never thrown.
  ///
  /// On iOS the widgets' waiting Done taps are imported first: the widget
  /// removed their tasks' notifications, and the scheduler this action
  /// starts would schedule them again for a task still open here. The
  /// import does not drain, so the network does not hold up this action's
  /// own Done. That Done drains its account's outbox, the taps' Done
  /// included, also when ignored because a tap just marked its task done.
  Future<void> handle(NotificationResponse response) async {
    try {
      await _handle(response);
    } on Object catch (error, stackTrace) {
      _log.warning(
        'Notification action ${response.actionId} failed: '
        '${error.runtimeType}',
        null,
        stackTrace,
      );
    }
  }

  Future<void> _handle(NotificationResponse response) async {
    final actionId = response.actionId;
    if (actionId == null ||
        response.notificationResponseType !=
            NotificationResponseType.selectedNotificationAction) {
      return;
    }
    final json = response.payload;
    if (json == null) {
      _log.info('Ignored a notification action without a payload');
      return;
    }
    final NotificationPayload payload;
    try {
      payload = NotificationPayload.fromJson(json);
    } on FormatException {
      _log.info('Ignored a notification action with an unreadable payload');
      return;
    }
    final accounts = await _container.read(accountsProvider.future);
    if (accounts.find(payload.accountId) == null) {
      _log.info('Ignored a notification action of an unknown account');
      return;
    }
    if (defaultTargetPlatform == TargetPlatform.iOS) {
      await importWidgetTaps(_container, drains: false);
    }
    switch (actionId) {
      case NotificationActionIds.markDone:
        await ExternalDone(_container, drainTimeout: drainTimeout).markDone(
          payload.accountId,
          payload.taskId,
          shown: switch (payload.occurrence) {
            final at? => TappedOccurrence.notification(
              key: payload.key,
              at: at,
            ),
            null => null,
          },
        );
      case NotificationActionIds.snooze10Minutes:
        await _snooze(payload, const Duration(minutes: 10));
      case NotificationActionIds.snooze1Hour:
        await _snooze(payload, const Duration(hours: 1));
      case NotificationActionIds.snoozeTomorrow:
        await _scheduler(payload)?.snoozeUntilTomorrow(
          key: payload.key,
          taskId: payload.taskId,
          shown: payload.occurrence,
        );
      default:
        _log.info('Ignored the unknown notification action $actionId');
    }
  }

  NotificationScheduler? _scheduler(NotificationPayload payload) =>
      _container.read(notificationSchedulerProvider(payload.accountId));

  Future<void> _snooze(NotificationPayload payload, Duration duration) =>
      _scheduler(payload)?.snooze(
        key: payload.key,
        taskId: payload.taskId,
        duration: duration,
        shown: payload.occurrence,
      ) ??
      Future.value();
}
