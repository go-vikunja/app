import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:vikunja_mobile/core/activity/foreground_activity.dart';

void main() {
  late List<String> syncs;
  late ForegroundActivity activity;
  late DateTime now;
  Completer<void>? gate;

  setUp(() {
    syncs = [];
    gate = null;
    now = DateTime.utc(2026, 11, 19, 9);
    activity = ForegroundActivity(
      syncActive: () async {
        syncs.add('active');
        await gate?.future;
      },
      syncInactive: () async => syncs.add('inactive'),
      clock: () => now,
    );
  });

  test('start and resume sync at once, a tick once five minutes have '
      'passed, however far apart the ticks are', () async {
    activity.onForeground(timed: false);
    await pumpEventQueue();
    expect(syncs, ['active', 'inactive']);

    final started = now;
    for (final minutes in [1, 3, 4]) {
      now = started.add(Duration(minutes: minutes));
      activity.onForeground(timed: true);
    }
    await pumpEventQueue();
    expect(syncs, hasLength(2));

    now = started.add(const Duration(minutes: 5));
    activity.onForeground(timed: true);
    await pumpEventQueue();
    expect(syncs, hasLength(4));

    activity.onForeground(timed: false);
    await pumpEventQueue();
    expect(syncs.skip(4), ['active']);
  });

  test("a resume within five minutes of the other accounts' last pull "
      'pulls only the active account', () async {
    activity.onForeground(timed: false);
    await pumpEventQueue();

    now = now.add(const Duration(minutes: 4, seconds: 59));
    activity.onForeground(timed: false);
    await pumpEventQueue();

    expect(syncs, ['active', 'inactive', 'active']);
  });

  test('a resume five minutes after it pulls the others too', () async {
    activity.onForeground(timed: false);
    await pumpEventQueue();

    now = now.add(const Duration(minutes: 5));
    activity.onForeground(timed: false);
    await pumpEventQueue();

    expect(syncs, ['active', 'inactive', 'active', 'inactive']);
  });

  test('a tick pulls the others once five minutes have passed since their '
      'last pull, though a resume pulled the active account since', () async {
    final started = now;
    activity.onForeground(timed: false);
    await pumpEventQueue();
    now = started.add(const Duration(minutes: 3));
    activity.onForeground(timed: false);
    await pumpEventQueue();
    syncs.clear();

    now = started.add(const Duration(minutes: 5));
    activity.onForeground(timed: true);
    await pumpEventQueue();

    expect(syncs, ['inactive']);
  });

  test('a clock set back pulls the others at the next resume', () async {
    activity.onForeground(timed: false);
    await pumpEventQueue();

    now = now.subtract(const Duration(minutes: 1));
    activity.onForeground(timed: false);
    await pumpEventQueue();

    expect(syncs, ['active', 'inactive', 'active', 'inactive']);
  });

  test('a resume restarts the count of ticks', () async {
    for (var tick = 1; tick <= 4; tick++) {
      activity.onForeground(timed: true);
    }
    activity.onForeground(timed: false);
    await pumpEventQueue();
    syncs.clear();

    activity.onForeground(timed: true);
    await pumpEventQueue();
    expect(syncs, isEmpty);
  });

  test('runs never overlap', () async {
    gate = Completer<void>();
    activity
      ..onForeground(timed: false)
      ..onForeground(timed: false);
    await pumpEventQueue();
    expect(syncs, ['active']);

    gate!.complete();
    await pumpEventQueue();
    expect(syncs, ['active', 'inactive']);
  });

  test(
    'a failure of the active account does not keep the others waiting',
    () async {
      ForegroundActivity(
        syncActive: () async => throw StateError('offline'),
        syncInactive: () async => syncs.add('inactive'),
      ).onForeground(timed: false);
      await pumpEventQueue();

      expect(syncs, ['inactive']);
    },
  );
}
