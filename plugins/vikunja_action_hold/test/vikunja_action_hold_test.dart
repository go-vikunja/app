import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vikunja_action_hold/vikunja_action_hold.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final calls = <MethodCall>[];

  setUp(() {
    calls.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(ActionHold.channel, (call) async {
          calls.add(call);
          return call.method == 'hold' ? 3 : null;
        });
  });

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(ActionHold.channel, null);
  });

  test('Android registers the Dart channel name', () {
    expect(
      File(
        'android/src/main/kotlin/io/vikunja/vikunja_action_hold/'
        'VikunjaActionHoldPlugin.kt',
      ).readAsStringSync(),
      contains('"${ActionHold.channelName}"'),
    );
  });

  test('holds on Android and releases the hold it got', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;

    final id = await ActionHold.hold();
    await ActionHold.release(id!);

    expect(calls.map((call) => call.method), ['hold', 'release']);
    expect(calls.first.arguments, isNull);
    expect(calls.last.arguments, {'id': 3});
  });

  test('does nothing on iOS, which gives the action its time', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;

    expect(await ActionHold.hold(), isNull);
    expect(calls, isEmpty);
  });

  test('a failed hold reaches the caller', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          ActionHold.channel,
          (call) async => throw PlatformException(code: 'work'),
        );

    await expectLater(ActionHold.hold(), throwsA(isA<PlatformException>()));
  });
}
