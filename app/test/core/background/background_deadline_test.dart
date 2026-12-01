import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vikunja_mobile/core/background/background_entry_point.dart';
import 'package:vikunja_mobile/core/background/background_sync_runner.dart';

// iOS ends a refresh task about 30 s after it woke the app, a time that
// starts before the engine and so before the run's own clock; a rotated
// token whose answer is still being stored then is lost (decision log:
// Sync, Sessions).
void main() {
  BackgroundSyncRunner runner(Duration deadline) => BackgroundSyncRunner(
    createContainer: () => throw UnimplementedError(),
    deadline: deadline,
  );

  test('on iOS the deadline, the settle for token answers and an engine '
      'start stay under the time iOS grants', () {
    final deadline = backgroundRunDeadline(
      BackgroundRunKind.sync,
      TargetPlatform.iOS,
    );
    const engineStart = Duration(seconds: 3);
    const iosGrants = Duration(seconds: 30);

    expect(
      deadline + runner(deadline).settleGrace + engineStart,
      lessThan(iosGrants),
    );
  });

  test('on iOS a refresh may start for as long as a turn may', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final deadline = backgroundRunDeadline(
      BackgroundRunKind.sync,
      TargetPlatform.iOS,
    );
    final run = runner(deadline);
    final answersBy = deadline + run.settleGrace - run.answerMargin;

    expect(
      answersBy - backgroundConnectTimeout - backgroundTokenTimeout,
      greaterThanOrEqualTo(deadline - run.minimumTimeToStart),
      reason: 'a turn that may still start may still refresh',
    );
  });

  test('a drain has 2 min and Android 9 min, under the 10 min of a worker', () {
    for (final platform in TargetPlatform.values) {
      expect(
        backgroundRunDeadline(BackgroundRunKind.drain, platform),
        const Duration(minutes: 2),
      );
    }
    expect(
      backgroundRunDeadline(BackgroundRunKind.sync, TargetPlatform.android),
      const Duration(minutes: 9),
    );
  });
}
