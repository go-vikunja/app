import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:logging/logging.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vikunja_mobile/app/l10n/l10n.dart';
import 'package:vikunja_mobile/app/layout/readable_app_bar.dart';
import 'package:vikunja_mobile/app/layout/readable_width.dart';
import 'package:vikunja_mobile/core/notifications/local_notification_gateway_provider.dart';
import 'package:vikunja_mobile/core/security/app_excursions.dart';
import 'package:vikunja_mobile/core/security/app_lock_controller.dart';
import 'package:vikunja_mobile/core/security/device_authenticator.dart';
import 'package:vikunja_mobile/core/security/privacy_providers.dart';
import 'package:vikunja_mobile/core/security/privacy_settings.dart';
import 'package:vikunja_mobile/core/widgets/widget_providers.dart';
import 'package:vikunja_mobile/features/account_settings/presentation/account_settings_rows.dart';
import 'package:vikunja_mobile/features/common/presentation/announce.dart';
import 'package:vikunja_mobile/features/common/presentation/list_note.dart';
import 'package:vikunja_mobile/features/common/presentation/option_sheet.dart';
import 'package:vikunja_mobile/features/common/presentation/screen_title.dart';
import 'package:vikunja_mobile/features/common/presentation/section_card.dart';
import 'package:vikunja_mobile/features/privacy/application/app_switcher_protection.dart';
import 'package:vikunja_mobile/features/privacy/application/security_settings.dart';
import 'package:vikunja_mobile/features/privacy/presentation/crash_reports_card.dart';
import 'package:vikunja_mobile/features/privacy/presentation/lock_after_texts.dart';

final _log = Logger('PrivacyPage');

enum _Setting { lockAfter, screenshots, widgetTitles }

/// The device's app lock and how long the app may be out of sight before it
/// locks, screenshots (Android), what notifications show, whether widgets
/// list task titles (where the device can show widgets) and, in a build
/// that has them, crash reports. Turning the lock on or off takes the
/// device's screen lock or biometrics first; without one, a note leads to
/// the system settings to set one up.
class PrivacyPage extends ConsumerStatefulWidget {
  const new({super.key});

  @override
  ConsumerState<PrivacyPage> createState() => _PrivacyPageState();
}

class _PrivacyPageState extends ConsumerState<PrivacyPage> {
  var _changingLock = false;
  String? _lockError;

  /// The control whose change could not be stored, which says so below
  /// it: a [_Setting], or the [NotificationContent] picked.
  Object? _saveFailed;

  Future<void> _setAppLock({required bool enabled}) async {
    final l10n = context.l10n;
    setState(() {
      _changingLock = true;
      _lockError = null;
      _saveFailed = null;
    });
    DeviceAuthResult? result;
    try {
      result = await ref
          .read(appLockControllerProvider.notifier)
          .setAppLock(
            enabled: enabled,
            prompt: DeviceAuthPrompt.forReason(
              l10n,
              enabled
                  ? l10n.privacyAppLockReasonOn
                  : l10n.privacyAppLockReasonOff,
            ),
          );
    } on Object catch (error) {
      _log.warning('Could not store the app lock: ${error.runtimeType}');
    }
    if (!mounted) return;
    final error = switch (result) {
      null => l10n.privacySaveFailed,
      DeviceAuthResult.success || DeviceAuthResult.cancelled => null,
      // Turning it on, the note under the switch says what to do; turning
      // it off, the controller did so without a screen lock to ask for.
      DeviceAuthResult.noCredentials => null,
      DeviceAuthResult.lockedOut => l10n.privacyAppLockLockedOut,
      DeviceAuthResult.inProgress => l10n.appLockPromptStuck,
      DeviceAuthResult.unavailable => l10n.privacyAppLockFailed,
    };
    if (result == DeviceAuthResult.noCredentials) {
      ref.invalidate(deviceAuthSupportedProvider);
    }
    setState(() {
      _changingLock = false;
      _lockError = error;
    });
    if (error != null) {
      announce(context, error);
    } else if (enabled && result == DeviceAuthResult.noCredentials) {
      announce(context, l10n.privacyAppLockNeedsScreenLock);
    }
  }

  Future<void> _chooseLockAfter(LockAfter current) async {
    final l10n = context.l10n;
    final picked = await showOptionSheet<LockAfter>(
      context,
      title: l10n.privacyLockAfter,
      options: [
        for (final option in LockAfter.values)
          SheetOption(
            value: option,
            label: lockAfterLabel(l10n, option),
            selected: option == current,
          ),
      ],
    );
    if (picked == null || picked == current || !mounted) return;
    await _change(
      _Setting.lockAfter,
      (settings) => settings.copyWith(lockAfter: picked),
    );
  }

  Future<void> _change(
    Object control,
    PrivacySettings Function(PrivacySettings settings) edit,
  ) async {
    setState(() => _saveFailed = null);
    try {
      await ref.read(privacySettingsControllerProvider.notifier).change(edit);
    } on Object catch (error) {
      _log.warning(
        'Could not store the privacy settings: ${error.runtimeType}',
      );
      if (!mounted) return;
      setState(() => _saveFailed = control);
      announce(context, context.l10n.privacySaveFailed);
    }
  }

  Future<void> _openSecuritySettings() async {
    final messenger = ScaffoldMessenger.of(context);
    final failed = context.l10n.privacySecuritySettingsNotOpened;
    if (await openSecuritySettings(ref.read(appExcursionsProvider))) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(failed)));
  }

  Future<void> _openNotificationSettings() async {
    try {
      await ref.read(notificationGatewayProvider).openNotificationSettings();
    } on Object catch (error) {
      _log.warning(
        'Could not open the notification settings: ${error.runtimeType}',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final platform = Theme.of(context).platform;
    final stored = ref.watch(privacySettingsControllerProvider).value;
    final settings = stored?.settings ?? const PrivacySettings();
    final supported = ref.watch(deviceAuthSupportedProvider).value;
    final bestEffort = ref.watch(appSwitcherBestEffortProvider).value ?? false;
    final lockError = _lockError;
    // A lock that is on can always be turned off: without a screen lock the
    // controller turns it off without a prompt.
    final canChangeLock =
        stored != null &&
        !_changingLock &&
        (settings.appLock || (supported ?? false));
    // The resume check enables the switch once a screen lock is set up.
    final needsScreenLock = supported == false && !settings.appLock;
    String? saveFailed(Object control) =>
        _saveFailed == control ? l10n.privacySaveFailed : null;

    return Scaffold(
      appBar: ReadableAppBar(
        maxWidth: ReadableWidth.form,
        title: ScreenTitle(l10n.privacyEntryTitle),
      ),
      body: SafeArea(
        top: false,
        child: ReadableWidth.builder(
          maxWidth: ReadableWidth.form,
          builder: (_, _, inset) => ListView(
            padding: EdgeInsets.fromLTRB(inset, 8, inset, 24),
            children: [
              if (stored?.unreadable ?? false)
                _PageNote(
                  icon: Icons.error_outline,
                  text: l10n.privacySettingsUnreadable,
                ),
              SectionCard(
                title: l10n.privacyAppLockHeading,
                children: [
                  SwitchListTile.adaptive(
                    secondary: const Icon(Icons.lock_outline),
                    title: Text(l10n.privacyAppLockSwitch),
                    subtitle: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(l10n.privacyAppLockSubtitle),
                        if (lockError != null) SettingErrorText(lockError),
                      ],
                    ),
                    value: settings.appLock,
                    onChanged: canChangeLock
                        ? (value) => unawaited(_setAppLock(enabled: value))
                        : null,
                  ),
                  if (needsScreenLock)
                    SettingsNote(
                      icon: Icons.screen_lock_portrait_outlined,
                      text: l10n.privacyAppLockNeedsScreenLock,
                      action: platform == TargetPlatform.android
                          ? TextButton(
                              onPressed: () =>
                                  unawaited(_openSecuritySettings()),
                              child: Text(l10n.privacyOpenSecuritySettings),
                            )
                          : null,
                    ),
                  if (settings.appLock)
                    SettingChoiceTile(
                      leading: const Icon(Icons.timer_outlined),
                      title: l10n.privacyLockAfter,
                      value: lockAfterLabel(l10n, settings.lockAfter),
                      help: l10n.privacyLockAfterRestart,
                      error: saveFailed(_Setting.lockAfter),
                      onTap: () =>
                          unawaited(_chooseLockAfter(settings.lockAfter)),
                    ),
                  if (settings.appLock && platform == TargetPlatform.android)
                    SettingsNote(
                      icon: Icons.notifications_outlined,
                      text: l10n.privacyAppLockNoDone,
                    ),
                  SettingsNote(
                    icon: Icons.visibility_off_outlined,
                    text: bestEffort
                        ? l10n.privacyAppSwitcherBestEffort
                        : l10n.privacyAppSwitcherHidden,
                  ),
                ],
              ),
              if (platform == TargetPlatform.android)
                SectionCard(
                  title: l10n.privacyScreenshotsHeading,
                  children: [
                    SettingSwitch(
                      icon: Icons.screenshot_outlined,
                      title: l10n.privacyBlockScreenshots,
                      subtitle: l10n.privacyBlockScreenshotsSubtitle,
                      value: settings.blockScreenshots,
                      error: saveFailed(_Setting.screenshots),
                      onChanged: stored == null
                          ? null
                          : (value) => unawaited(
                              _change(
                                _Setting.screenshots,
                                (current) =>
                                    current.copyWith(blockScreenshots: value),
                              ),
                            ),
                    ),
                  ],
                ),
              RadioGroup<NotificationContent>(
                groupValue: settings.notificationContent,
                onChanged: (value) {
                  if (value == null) return;
                  unawaited(
                    _change(
                      value,
                      (current) => current.copyWith(notificationContent: value),
                    ),
                  );
                },
                child: SectionCard(
                  title: l10n.privacyNotificationContentHeading,
                  children: [
                    _ContentChoice(
                      value: NotificationContent.all,
                      title: l10n.privacyNotificationContentAll,
                      subtitle: l10n.privacyNotificationContentAllSubtitle,
                      error: saveFailed(NotificationContent.all),
                      enabled: stored != null,
                    ),
                    _ContentChoice(
                      value: NotificationContent.hiddenOnLockScreen,
                      title: l10n.privacyNotificationContentHidden,
                      // Android leaves them off the secure lock screen
                      // entirely; iOS shows a placeholder when set up so.
                      subtitle: platform == TargetPlatform.android
                          ? l10n.privacyNotificationContentHiddenSubtitleAndroid
                          : l10n.privacyNotificationContentHiddenSubtitle,
                      error: saveFailed(NotificationContent.hiddenOnLockScreen),
                      enabled: stored != null,
                    ),
                    // iOS leaves the lock screen previews to its own
                    // setting.
                    if (platform == TargetPlatform.iOS &&
                        settings.notificationContent ==
                            NotificationContent.hiddenOnLockScreen)
                      SettingsNote(
                        icon: Icons.info_outline,
                        text: l10n.privacyNotificationContentIosHint,
                        action: TextButton(
                          onPressed: () =>
                              unawaited(_openNotificationSettings()),
                          child: Text(l10n.notificationsOpenSettings),
                        ),
                      ),
                    _ContentChoice(
                      value: NotificationContent.noTitles,
                      title: l10n.privacyNotificationContentNoTitles,
                      subtitle: l10n.privacyNotificationContentNoTitlesSubtitle,
                      error: saveFailed(NotificationContent.noTitles),
                      enabled: stored != null,
                    ),
                  ],
                ),
              ),
              if (ref.watch(widgetsSupportedProvider)) ...[
                SectionCard(
                  title: l10n.privacyWidgetsHeading,
                  children: [
                    SettingSwitch(
                      icon: Icons.widgets_outlined,
                      title: l10n.privacyWidgetTitles,
                      subtitle: l10n.privacyWidgetTitlesSubtitle,
                      value: settings.widgetTitles,
                      error: saveFailed(_Setting.widgetTitles),
                      onChanged: stored == null
                          ? null
                          : (value) => unawaited(
                              _change(
                                _Setting.widgetTitles,
                                (current) =>
                                    current.copyWith(widgetTitles: value),
                              ),
                            ),
                    ),
                  ],
                ),
                if (settings.widgetTitles)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                    child: ListNote(
                      icon: Icons.visibility_outlined,
                      text: l10n.widgetsPrivacyNote,
                    ),
                  ),
              ],
              const CrashReportsCard(),
            ],
          ),
        ),
      ),
    );
  }
}

class _ContentChoice extends StatelessWidget {
  const new({
    required this.value,
    required this.title,
    required this.subtitle,
    required this.error,
    required this.enabled,
  });

  final NotificationContent value;
  final String title;
  final String subtitle;
  final String? error;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final error = this.error;
    return RadioListTile<NotificationContent>.adaptive(
      value: value,
      title: Text(title),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [Text(subtitle), if (error != null) SettingErrorText(error)],
      ),
      enabled: enabled,
    );
  }
}

class _PageNote extends StatelessWidget {
  const new({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
    child: ListNote(icon: icon, text: text),
  );
}
