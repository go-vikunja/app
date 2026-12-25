import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show ThemeMode;
import 'package:vikunja_mobile/core/platform/app_backgrounding.dart';
import 'package:vikunja_mobile/core/platform/backup_exclusion.dart';
import 'package:vikunja_mobile/core/platform/device_channel.dart';
import 'package:vikunja_mobile/core/platform/launch_theme.dart';
import 'package:vikunja_mobile/core/platform/location_removal.dart';
import 'package:vikunja_mobile/core/platform/recents_screenshots.dart';
import 'package:vikunja_mobile/core/platform/secure_display.dart';
import 'package:vikunja_mobile/core/platform/sensitive_clipboard.dart';
import 'package:vikunja_mobile/core/time/boot_clock.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const secret = 'tk_00000000000000000000000000000000000000a1';
  late List<MethodCall> deviceCalls;
  late List<MethodCall> platformCalls;

  setUp(() {
    deviceCalls = [];
    platformCalls = [];
    messenger
      ..setMockMethodCallHandler(deviceChannel, (call) async {
        deviceCalls.add(call);
        return null;
      })
      ..setMockMethodCallHandler(SystemChannels.platform, (call) async {
        platformCalls.add(call);
        return null;
      });
    addTearDown(
      () => messenger
        ..setMockMethodCallHandler(deviceChannel, null)
        ..setMockMethodCallHandler(SystemChannels.platform, null),
    );
  });

  group('the sensitive clipboard', () {
    test(
      'on Android marks the copy sensitive through the device channel',
      () async {
        await PlatformSensitiveClipboard(android: true).copy(secret);

        expect(deviceCalls.single.method, 'copySensitive');
        expect(deviceCalls.single.arguments, {'text': secret});
        expect(platformCalls, isEmpty);
      },
    );

    test('on iOS asks the app for a local, expiring copy', () async {
      await PlatformSensitiveClipboard(android: false, ios: true).copy(secret);

      expect(deviceCalls.single.method, 'copySensitive');
      expect(deviceCalls.single.arguments, {'text': secret});
      expect(platformCalls, isEmpty);
    });

    for (final failure in [
      MissingPluginException(),
      PlatformException(code: 'unavailable'),
    ]) {
      test('on iOS copies plainly when the channel answers with '
          '${failure.runtimeType}', () async {
        messenger.setMockMethodCallHandler(deviceChannel, (call) async {
          deviceCalls.add(call);
          throw failure;
        });

        await PlatformSensitiveClipboard(
          android: false,
          ios: true,
        ).copy(secret);

        expect(deviceCalls.single.method, 'copySensitive');
        expect(platformCalls.single.method, 'Clipboard.setData');
        expect(platformCalls.single.arguments, {'text': secret});
      });
    }

    test('elsewhere copies plainly', () async {
      await PlatformSensitiveClipboard(android: false, ios: false).copy(secret);

      expect(deviceCalls, isEmpty);
      expect(platformCalls.single.method, 'Clipboard.setData');
    });

    test('a copy the system refused fails', () async {
      messenger.setMockMethodCallHandler(
        deviceChannel,
        (call) async => throw PlatformException(code: 'unavailable'),
      );

      await expectLater(
        PlatformSensitiveClipboard(android: true).copy(secret),
        throwsA(isA<PlatformException>()),
      );
    });
  });

  group('the backup exclusion', () {
    test('on iOS hands the paths to the app', () async {
      await PlatformBackupExclusion(ios: true).exclude(['/a', '/b']);

      expect(deviceCalls.single.method, 'excludeFromBackup');
      expect(deviceCalls.single.arguments, {
        'paths': ['/a', '/b'],
      });
    });

    test('on Android does nothing: the extraction rules cover it', () async {
      await PlatformBackupExclusion(ios: false).exclude(['/a']);

      expect(deviceCalls, isEmpty);
    });
  });

  group('the secure window', () {
    test("on Android sets and clears the window's flag", () async {
      final display = PlatformSecureWindow(android: true, ios: false);

      await display.setSecure(true);
      await display.setSecure(false);

      expect(deviceCalls.map((call) => call.method), [
        'setSecure',
        'setSecure',
      ]);
      expect(deviceCalls.map((call) => call.arguments), [
        {'secure': true},
        {'secure': false},
      ]);
    });

    test('on Android keeps itself out of captures', () async {
      final window = PlatformSecureWindow(android: true, ios: false);

      expect(await window.setSecure(true), isFalse);
      expect(window.captures, isNull);
    });

    test('on iOS asks the app to watch for captures and answers whether '
        'the screen is captured', () async {
      messenger.setMockMethodCallHandler(deviceChannel, (call) async {
        deviceCalls.add(call);
        return (call.arguments as Map<Object?, Object?>)['secure'];
      });
      final window = PlatformSecureWindow(android: false, ios: true);

      expect(await window.setSecure(true), isTrue);
      expect(await window.setSecure(false), isFalse);

      expect(deviceCalls.map((call) => call.method), [
        'setSecure',
        'setSecure',
      ]);
      expect(deviceCalls.map((call) => call.arguments), [
        {'secure': true},
        {'secure': false},
      ]);
    });

    test('on iOS passes on what the app says about captures', () async {
      final window = PlatformSecureWindow(android: false, ios: true);
      addTearDown(() => deviceChannel.setMethodCallHandler(null));
      final heard = <bool>[];
      window.captures!.listen(heard.add);

      for (final captured in [true, false]) {
        await messenger.handlePlatformMessage(
          deviceChannel.name,
          deviceChannel.codec.encodeMethodCall(
            MethodCall('screenCaptureChanged', captured),
          ),
          (_) {},
        );
      }
      await pumpEventQueue();

      expect(heard, [true, false]);
    });

    test('elsewhere does nothing', () async {
      final window = PlatformSecureWindow(android: false, ios: false);

      expect(await window.setSecure(true), isFalse);
      expect(window.captures, isNull);
      expect(deviceCalls, isEmpty);
    });
  });

  test('the location removal hands the path to the app', () async {
    await PlatformLocationRemoval().removeFrom('/tmp/image_picker_1.jpg');

    expect(deviceCalls.single.method, 'removeLocation');
    expect(deviceCalls.single.arguments, {
      'path': '/tmp/image_picker_1.jpg',
      'picturesOnly': false,
    });
  });

  group('the Recents screenshot', () {
    test('on Android asks the activity and reports whether it '
        'applied', () async {
      messenger.setMockMethodCallHandler(deviceChannel, (call) async {
        deviceCalls.add(call);
        return true;
      });

      final applied = await PlatformRecentsScreenshots(android: true)
          .setEnabled(false);

      expect(applied, isTrue);
      expect(deviceCalls.single.method, 'setRecentsScreenshotEnabled');
      expect(deviceCalls.single.arguments, {'enabled': false});
    });

    test('below Android 13 the activity answers that it did not', () async {
      messenger.setMockMethodCallHandler(deviceChannel, (call) async => false);

      expect(
        await PlatformRecentsScreenshots(android: true).setEnabled(false),
        isFalse,
      );
    });

    test('on iOS does nothing', () async {
      expect(
        await PlatformRecentsScreenshots(android: false).setEnabled(false),
        isFalse,
      );
      expect(deviceCalls, isEmpty);
    });
  });

  group('the launch theme', () {
    test('on Android hands each theme to the activity by its name', () async {
      final launch = PlatformLaunchTheme(android: true);

      for (final mode in ThemeMode.values) {
        await launch.follow(mode);
      }

      expect(deviceCalls.map((call) => call.method), [
        'setLaunchTheme',
        'setLaunchTheme',
        'setLaunchTheme',
      ]);
      expect(deviceCalls.map((call) => call.arguments), [
        {'theme': 'system'},
        {'theme': 'light'},
        {'theme': 'dark'},
      ]);
    });

    test('on iOS does nothing', () async {
      await PlatformLaunchTheme(android: false).follow(ThemeMode.dark);

      expect(deviceCalls, isEmpty);
    });
  });

  test('moving to the back asks the activity on Android only', () async {
    await PlatformAppBackgrounding(android: true).moveToBack();
    await PlatformAppBackgrounding(android: false).moveToBack();

    expect(deviceCalls.map((call) => call.method), ['moveTaskToBack']);
  });

  test('back moving the app to the back is switched on Android only', () async {
    await PlatformAppBackgrounding(android: true)
        .setBackMovesToBack(enabled: true);
    await PlatformAppBackgrounding(android: false)
        .setBackMovesToBack(enabled: false);

    expect(deviceCalls.map((call) => call.method), ['setBackMovesTaskToBack']);
    expect(deviceCalls.single.arguments, {'enabled': true});
  });

  group('the clock that counts sleep', () {
    test('on Android and iOS reads the milliseconds since boot', () async {
      messenger.setMockMethodCallHandler(deviceChannel, (call) async {
        deviceCalls.add(call);
        return 7200123;
      });

      expect(
        await PlatformBootClock(supported: true).sinceBoot(),
        const Duration(milliseconds: 7200123),
      );
      expect(deviceCalls.single.method, 'sinceBoot');
    });

    test('elsewhere has no reading, at once', () {
      final reading = PlatformBootClock(supported: false).sinceBoot();

      expect(reading, isA<SynchronousFuture<Duration?>>());
      expect(deviceCalls, isEmpty);
    });

    for (final failure in [
      MissingPluginException(),
      PlatformException(code: 'unavailable'),
    ]) {
      test('has no reading when the channel fails with '
          '${failure.runtimeType}', () async {
        messenger.setMockMethodCallHandler(
          deviceChannel,
          (call) async => throw failure,
        );

        expect(await PlatformBootClock(supported: true).sinceBoot(), isNull);
      });
    }

    testWidgets('has no reading when the answer does not come in time', (
      tester,
    ) async {
      final never = Completer<Object?>();
      messenger.setMockMethodCallHandler(deviceChannel, (call) => never.future);
      Duration? reading = const Duration(days: 1);
      var done = false;
      unawaited(
        PlatformBootClock(supported: true).sinceBoot().then((value) {
          reading = value;
          done = true;
        }),
      );

      await tester.pump(
        PlatformBootClock.timeLimit - const Duration(milliseconds: 1),
      );
      expect(done, isFalse);
      await tester.pump(const Duration(milliseconds: 1));

      expect(done, isTrue);
      expect(reading, isNull);
    });
  });
}
