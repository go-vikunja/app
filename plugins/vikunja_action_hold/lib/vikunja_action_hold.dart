import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// An Android process that runs nothing Android counts as work may be
/// frozen or killed within seconds, also while Dart still writes and sends.
abstract final class ActionHold {
  static const channelName = 'io.vikunja.vikunja_action_hold';

  @visibleForTesting
  static const channel = MethodChannel(channelName);

  /// Starts a worker that keeps the process alive until [release] gets the
  /// id this returns, for at most 60 s after the latest hold. Null outside
  /// Android, which needs none.
  static Future<int?> hold() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return null;
    return await channel.invokeMethod<int>('hold');
  }

  static Future<void> release(int id) =>
      channel.invokeMethod<void>('release', {'id': id});
}
