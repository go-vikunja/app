import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:logging/logging.dart';
import 'package:material_ui/material_ui.dart' show ThemeMode;
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:vikunja_mobile/core/platform/device_channel.dart';
import 'package:vikunja_mobile/core/platform/device_platform.dart';
import 'package:vikunja_mobile/core/settings/appearance_settings.dart';

part 'launch_theme.g.dart';

final _log = Logger('LaunchTheme');

/// Android 12's splash screen theme, which the system keeps for the starts
/// that follow. Below Android 12 and on iOS the launch screen follows the
/// system's dark mode.
abstract interface class LaunchTheme {
  Future<void> follow(ThemeMode mode);
}

final class PlatformLaunchTheme implements LaunchTheme {
  new({this._channel = deviceChannel, bool? android})
    : _android = android ?? DevicePlatform.isAndroid;

  final MethodChannel _channel;
  final bool _android;

  @override
  Future<void> follow(ThemeMode mode) async {
    if (!_android) return;
    await _channel.invokeMethod<void>('setLaunchTheme', {'theme': mode.name});
  }
}

@Riverpod(keepAlive: true)
LaunchTheme launchTheme(Ref ref) => PlatformLaunchTheme();

/// Hands the device's theme to the launch screen once it is read and
/// whenever it changes; a theme that cannot be read leaves the one the
/// system has. Bootstrap listens from before the first frame on.
@Riverpod(keepAlive: true)
void launchThemeFollower(Ref ref) {
  final launch = ref.watch(launchThemeProvider);
  ref.listen(themeChoiceProvider.select((choice) => choice.value), (_, mode) {
    if (mode == null) return;
    unawaited(
      launch
          .follow(mode)
          .catchError(
            (Object error) =>
                _log.info('Launch theme not changed: ${error.runtimeType}'),
          ),
    );
  }, fireImmediately: true);
}
