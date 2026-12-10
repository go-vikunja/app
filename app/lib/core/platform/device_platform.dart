import 'dart:io';

import 'package:flutter/foundation.dart';

abstract final class DevicePlatform {
  static bool get isAndroid => !kIsWeb && Platform.isAndroid;
  static bool get isIOS => !kIsWeb && Platform.isIOS;
  static String get operatingSystem =>
      kIsWeb ? 'web' : Platform.operatingSystem;
  static String get operatingSystemVersion =>
      kIsWeb ? '' : Platform.operatingSystemVersion;
  static Map<String, String> get environment =>
      kIsWeb ? const {} : Platform.environment;

  // Tabs sharing a database must respect each other's sync and outbox leases.
  static int get processId => kIsWeb ? 0 : pid;
}
