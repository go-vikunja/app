import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Android: a time-zone change reaches the widgets through a receiver '
      'that is not exported', () {
    final manifest = File('android/app/src/main/AndroidManifest.xml')
        .readAsStringSync();
    final receiver = RegExp(
      r'<receiver\b([^>]*android:name="\.widgets\.WidgetTimeZoneReceiver"'
      '[^>]*)>(.*?)</receiver>',
      dotAll: true,
    ).firstMatch(manifest);
    final source = File(
      'android/app/src/main/kotlin/io/vikunja/app/widgets/'
      'WidgetTimeZoneReceiver.kt',
    ).readAsStringSync();

    expect(receiver, isNotNull);
    expect(receiver![1], contains('android:exported="false"'));
    expect(
      [
        for (final action in RegExp(
          '<action android:name="([^"]+)"',
        ).allMatches(receiver[2]!))
          action[1],
      ],
      ['android.intent.action.TIMEZONE_CHANGED'],
    );
    expect(
      source,
      contains('class WidgetTimeZoneReceiver : BroadcastReceiver'),
    );
    expect(source, contains('Intent.ACTION_TIMEZONE_CHANGED'));
    expect(
      source,
      contains('WidgetActionsWorker.enqueue(context, publish = true)'),
    );
  });
}
