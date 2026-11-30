import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:vikunja_domain/vikunja_domain.dart';
import 'package:vikunja_mobile/core/sync/sync_status.dart';
import 'package:vikunja_mobile/features/sync/application/foreground_sync_scheduler.dart';

import '../../helpers/sync_fakes.dart';

final class FakeTimer implements Timer {
  new(this.duration, this._callback);

  final Duration duration;
  final void Function() _callback;
  var _active = true;

  @override
  bool get isActive => _active;

  @override
  int get tick => 0;

  @override
  void cancel() => _active = false;

  void fire() {
    if (!_active) return;
    _active = false;
    _callback();
  }
}

final class FakeTimers {
  final created = <FakeTimer>[];

  Timer create(Duration duration, void Function() callback) {
    final timer = FakeTimer(duration, callback);
    created.add(timer);
    return timer;
  }

  List<FakeTimer> get active => [
    for (final timer in created)
      if (timer.isActive) timer,
  ];

  void fire() => active.single.fire();
}

void main() {
  const minute = Duration(seconds: 60);
  final start = DateTime.utc(2026, 10, 10, 12);
  late DateTime current;
  late FakeTimers timers;
  late FakeSyncEngine engine;

  setUp(() {
    current = start;
    timers = FakeTimers();
  });

  /// Unless [writes] is given, every run writes, as one that finds
  /// something new does, so the wait stays at a minute.
  ForegroundSyncScheduler buildScheduler({
    SyncStatus? status,
    void Function({required bool timed})? onForeground,
    Stream<void>? writes,
  }) {
    engine = FakeSyncEngine(
      initialStatus: status ?? SyncIdle(lastSyncedAt: start),
      clock: () => current,
    );
    final scheduler = ForegroundSyncScheduler(
      engine: engine,
      clock: () => current,
      dataWrites:
          writes ??
          engine.status.where((status) => status is SyncRunning).map((_) {}),
      createTimer: timers.create,
      onForeground: onForeground,
    );
    addTearDown(scheduler.dispose);
    return scheduler;
  }

  Duration pendingWait() => timers.active.single.duration;

  test('syncs a minute after the start and a minute after each run '
      'ends', () async {
    buildScheduler().start();
    expect(pendingWait(), minute);
    expect(engine.refreshCalls, 0);

    timers.fire();
    await pumpEventQueue();

    expect(engine.refreshCalls, 1);
    expect(engine.fullResyncCalls, 0);
    expect(engine.currentStatus, isA<SyncIdle>());
    expect(pendingWait(), minute);

    timers.fire();
    await pumpEventQueue();
    expect(engine.refreshCalls, 2);
  });

  test('reports the start, every tick and a resume after a pause', () async {
    final heard = <bool>[];
    final scheduler = buildScheduler(
      onForeground: ({required timed}) => heard.add(timed),
    )..start();
    expect(heard, [false]);

    timers.fire();
    await pumpEventQueue();
    timers.fire();
    await pumpEventQueue();
    expect(heard, [false, true, true]);

    scheduler
      ..onResume()
      ..onPause()
      ..onResume();
    expect(heard, [false, true, true, false]);
  });

  test('a run started elsewhere restarts the countdown', () async {
    buildScheduler().start();
    final armedAtStart = timers.active.single;

    await engine.refresh();
    await pumpEventQueue();

    expect(armedAtStart.isActive, isFalse);
    expect(pendingWait(), minute);
    expect(engine.refreshCalls, 1);
  });

  test('never starts a second run; the running one ends the wait', () async {
    buildScheduler().start();
    final gate = Completer<void>();
    engine.onRefresh = () => gate.future;
    final running = engine.refresh();
    await pumpEventQueue();

    timers.fire();
    await pumpEventQueue();
    expect(engine.refreshCalls, 1);
    expect(timers.active, isEmpty);

    gate.complete();
    await running;
    await pumpEventQueue();
    expect(pendingWait(), minute);
  });

  test('doubles the wait after network failures up to five minutes and '
      'resets it after a completed run', () async {
    final scheduler = buildScheduler()..start();
    engine.onRefresh = () async =>
        throw const NetworkFailure(NetworkProblem.unreachable);

    for (final seconds in [120, 240, 300, 300]) {
      timers.fire();
      await pumpEventQueue();
      expect(pendingWait(), Duration(seconds: seconds));
      expect(scheduler.wait, Duration(seconds: seconds));
    }
    expect(engine.refreshCalls, 4);

    engine.onRefresh = null;
    timers.fire();
    await pumpEventQueue();
    expect(pendingWait(), minute);
    expect(scheduler.wait, minute);
  });

  test('server errors back off like network failures', () async {
    final scheduler = buildScheduler()..start();
    engine.onRefresh = () async => throw const ServerFailure(503);

    for (final seconds in [120, 240]) {
      timers.fire();
      await pumpEventQueue();
      expect(scheduler.wait, Duration(seconds: seconds));
    }
  });

  test('a rate limit waits at least its Retry-After, also on resume', () async {
    final scheduler = buildScheduler()..start();
    engine.onRefresh = () async =>
        throw const RateLimited(retryAfter: Duration(minutes: 4));

    timers.fire();
    await pumpEventQueue();
    expect(pendingWait(), const Duration(minutes: 4));

    engine.onRefresh = null;
    scheduler.onPause();
    current = current.add(const Duration(minutes: 2));
    scheduler.onResume();
    await pumpEventQueue();
    expect(engine.refreshCalls, 1);
    expect(pendingWait(), const Duration(minutes: 2));
  });

  test('a Retry-After beyond five minutes is waited out too, up to '
      'fifteen', () async {
    final scheduler = buildScheduler()..start();
    engine.onRefresh = () async =>
        throw const RateLimited(retryAfter: Duration(minutes: 12));

    timers.fire();
    await pumpEventQueue();
    expect(pendingWait(), const Duration(minutes: 12));

    scheduler.onPause();
    current = current.add(const Duration(minutes: 6));
    scheduler.onResume();
    await pumpEventQueue();
    expect(engine.refreshCalls, 1);
    expect(pendingWait(), const Duration(minutes: 6));

    engine.onRefresh = () async =>
        throw const RateLimited(retryAfter: Duration(days: 1));
    timers.fire();
    await pumpEventQueue();
    expect(engine.refreshCalls, 2);
    expect(pendingWait(), ForegroundSyncScheduler.maxRetryAfter);
  });

  test('a run that ends without reporting itself running still arms the '
      'next wait', () async {
    buildScheduler().start();
    engine
      ..reportsRunning = false
      ..onRefresh = () async =>
          throw const NetworkFailure(NetworkProblem.unreachable);

    timers.fire();
    await pumpEventQueue();

    expect(engine.currentStatus, isA<SyncFailed>());
    expect(pendingWait(), minute);

    timers.fire();
    await pumpEventQueue();
    expect(engine.refreshCalls, 2);
    expect(pendingWait(), minute);
  });

  test('other failures keep the wait', () async {
    buildScheduler().start();
    engine.onRefresh = () async =>
        throw const UnexpectedResponse(null, message: 'odd');

    timers.fire();
    await pumpEventQueue();

    expect(engine.currentStatus, isA<SyncFailed>());
    expect(pendingWait(), minute);
  });

  group('adaptive wait', () {
    late StreamController<void> writes;

    setUp(() {
      writes = StreamController<void>.broadcast(sync: true);
      addTearDown(writes.close);
    });

    test('runs that find nothing new double the wait up to five minutes; a '
        'run after a write brings it back to a minute', () async {
      final scheduler = buildScheduler(writes: writes.stream)..start();
      expect(pendingWait(), minute);

      for (final seconds in [120, 240, 300, 300]) {
        timers.fire();
        await pumpEventQueue();
        expect(scheduler.wait, Duration(seconds: seconds));
      }

      engine.onRefresh = () async => writes.add(null);
      timers.fire();
      await pumpEventQueue();
      expect(scheduler.wait, minute);
    });

    test('a write during a long wait shortens it to a minute after the last '
        'run', () async {
      final scheduler = buildScheduler(writes: writes.stream)..start();
      timers.fire();
      await pumpEventQueue();
      timers.fire();
      await pumpEventQueue();
      expect(pendingWait(), const Duration(minutes: 4));

      current = current.add(const Duration(seconds: 20));
      writes.add(null);

      expect(scheduler.wait, minute);
      expect(pendingWait(), const Duration(seconds: 40));
    });

    test('a write does not shorten the wait after a server error', () async {
      buildScheduler(writes: writes.stream).start();
      engine.onRefresh = () async => throw const ServerFailure(500);
      timers.fire();
      await pumpEventQueue();
      expect(pendingWait(), const Duration(minutes: 2));

      writes.add(null);

      expect(pendingWait(), const Duration(minutes: 2));
    });
  });

  group('resume', () {
    test('syncs when the last run ended more than a minute ago', () async {
      final scheduler = buildScheduler(
        status: SyncIdle(
          lastSyncedAt: start.subtract(const Duration(hours: 1)),
        ),
      );
      await pumpEventQueue();

      scheduler.onResume();
      await pumpEventQueue();

      expect(engine.refreshCalls, 1);
      expect(pendingWait(), minute);
    });

    test('within a minute of the last run waits for the rest', () async {
      final scheduler = buildScheduler(
        status: SyncIdle(
          lastSyncedAt: start.subtract(const Duration(seconds: 45)),
        ),
      );
      await pumpEventQueue();

      scheduler.onResume();

      expect(engine.refreshCalls, 0);
      expect(pendingWait(), const Duration(seconds: 15));
    });

    test('after the clock was set back past the last run, syncs instead of '
        'waiting out the jump', () async {
      final scheduler = buildScheduler(
        status: SyncIdle(lastSyncedAt: start.add(const Duration(hours: 2))),
      );
      await pumpEventQueue();

      scheduler.onResume();
      await pumpEventQueue();

      expect(engine.refreshCalls, 1);
      expect(pendingWait(), minute);
    });

    test('during a run leaves it alone; its end starts the wait', () async {
      final scheduler = buildScheduler(
        status: const SyncRunning(
          phase: SyncPhase.tasks,
          done: 1,
          initial: false,
        ),
      );
      await pumpEventQueue();

      scheduler.onResume();
      expect(engine.refreshCalls, 0);
      expect(timers.active, isEmpty);

      engine.emit(SyncIdle(lastSyncedAt: current));
      await pumpEventQueue();
      expect(pendingWait(), minute);
    });

    test('after a failed run retries once a minute has passed', () async {
      final scheduler = buildScheduler()..start();
      engine.onRefresh = () async =>
          throw const NetworkFailure(NetworkProblem.unreachable);
      timers.fire();
      await pumpEventQueue();
      expect(scheduler.wait, const Duration(seconds: 120));
      scheduler.onPause();

      current = current.add(const Duration(seconds: 90));
      scheduler.onResume();
      await pumpEventQueue();

      expect(engine.refreshCalls, 2);
      expect(pendingWait(), const Duration(seconds: 240));
    });
  });

  test('a resume without a pause before it, like a dialog closing, leaves '
      'the wait after a failure alone', () async {
    final scheduler = buildScheduler()..start();
    engine.onRefresh = () async =>
        throw const NetworkFailure(NetworkProblem.unreachable);
    timers.fire();
    await pumpEventQueue();
    expect(scheduler.wait, const Duration(seconds: 120));
    final armed = timers.active.single;

    current = current.add(const Duration(seconds: 70));
    scheduler.onResume();
    await pumpEventQueue();

    expect(engine.refreshCalls, 1);
    expect(timers.active.single, same(armed));
  });

  test('pause stops the timer and a run ending while paused arms '
      'nothing', () async {
    final scheduler = buildScheduler()
      ..start()
      ..onPause();
    expect(timers.active, isEmpty);

    await engine.refresh();
    await pumpEventQueue();
    expect(timers.active, isEmpty);

    current = current.add(const Duration(minutes: 2));
    scheduler.onResume();
    await pumpEventQueue();
    expect(engine.refreshCalls, 2);
  });

  test('dispose cancels the timer and ignores everything after', () async {
    final scheduler = buildScheduler()
      ..start()
      ..dispose();
    expect(timers.active, isEmpty);

    await engine.refresh();
    await pumpEventQueue();
    current = current.add(const Duration(hours: 1));
    scheduler
      ..onResume()
      ..start();

    expect(timers.active, isEmpty);
    expect(engine.refreshCalls, 1);
  });

  test('leaves an account without a completed first sync to the first-sync '
      'screen and looks again later', () async {
    buildScheduler(status: const SyncNeverRun()).start();

    timers.fire();
    await pumpEventQueue();

    expect(engine.refreshCalls, 0);
    expect(pendingWait(), minute);
  });
}
