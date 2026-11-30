import 'package:material_ui/material_ui.dart' show ThemeMode;
import 'package:vikunja_mobile/core/platform/launch_theme.dart';

final class RecordingLaunchTheme implements LaunchTheme {
  final List<ThemeMode> followed = [];

  /// Thrown by each call while set, after it is recorded.
  Exception? failure;

  @override
  Future<void> follow(ThemeMode mode) async {
    followed.add(mode);
    if (failure case final failure?) throw failure;
  }
}
