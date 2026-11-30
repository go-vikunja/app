import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vikunja_mobile/core/platform/launch_theme.dart';
import 'package:vikunja_mobile/core/settings/appearance_settings.dart';

import '../../helpers/auth_fakes.dart';
import '../../helpers/launch_theme_fakes.dart';

void main() {
  late AuthFakes auth;
  late RecordingLaunchTheme launch;

  setUp(() {
    auth = AuthFakes();
    launch = RecordingLaunchTheme();
  });

  Future<ProviderContainer> following() async {
    final container = ProviderContainer(
      overrides: [
        ...auth.overrides,
        launchThemeProvider.overrideWithValue(launch),
      ],
    );
    addTearDown(container.dispose);
    container.listen(launchThemeFollowerProvider, (_, _) {});
    await pumpEventQueue();
    return container;
  }

  for (final (stored, mode) in [
    ('dark', ThemeMode.dark),
    ('light', ThemeMode.light),
    ('system', ThemeMode.system),
    (null, ThemeMode.system),
  ]) {
    test('the theme stored on this device, $stored, reaches the launch screen '
        'once it is read', () async {
      if (stored != null) auth.preferences.values[themeModeKey] = stored;

      await following();

      expect(launch.followed, [mode]);
    });
  }

  test('each change of the theme reaches the launch screen', () async {
    auth.preferences.values[themeModeKey] = 'dark';
    final app = await following();

    await app.read(themeChoiceProvider.notifier).set(ThemeMode.light);
    await app.read(themeChoiceProvider.notifier).set(ThemeMode.system);
    await pumpEventQueue();

    expect(launch.followed, [
      ThemeMode.dark,
      ThemeMode.light,
      ThemeMode.system,
    ]);
  });

  test('a theme that cannot be read leaves the launch screen as the system '
      'has it', () async {
    auth.preferences.failReads.add(themeModeKey);

    final app = await following();

    expect(app.read(themeChoiceProvider).hasError, isTrue);
    expect(launch.followed, isEmpty);
  });

  test('a launch screen that could not be told is logged, and the next change '
      'still reaches it', () async {
    final records = <LogRecord>[];
    final level = Logger.root.level;
    Logger.root.level = Level.ALL;
    final subscription = Logger.root.onRecord.listen(records.add);
    addTearDown(() {
      Logger.root.level = level;
      return subscription.cancel();
    });
    launch.failure = Exception('channel');
    final app = await following();

    launch.failure = null;
    await app.read(themeChoiceProvider.notifier).set(ThemeMode.dark);
    await pumpEventQueue();

    expect(launch.followed, [ThemeMode.system, ThemeMode.dark]);
    expect(
      records.map((record) => record.message),
      contains('Launch theme not changed: _Exception'),
    );
  });

  // The splash screen's theme needs Android 12 and a device; LaunchThemeTest
  // covers what the activity decides.
  test("the device channel hands the theme's name to Android 12's splash "
      'screen', () {
    const main = 'android/app/src/main';
    final channel = File('$main/kotlin/io/vikunja/app/DeviceChannel.kt')
        .readAsStringSync();
    final themes = File('$main/kotlin/io/vikunja/app/LaunchTheme.kt')
        .readAsStringSync();

    expect(channel, contains('"setLaunchTheme" ->'));
    expect(channel, contains('call.argument<String>("theme")'));
    expect(
      channel,
      contains(
        'if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S && '
        'activity != null) {',
      ),
    );
    expect(channel, contains('activity.splashScreen.setSplashScreenTheme('));
    for (final mode in ThemeMode.values) {
      expect(themes, contains('"${mode.name}" ->'), reason: mode.name);
    }
  });
}
