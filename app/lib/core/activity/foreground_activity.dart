import 'dart:async';

import 'package:logging/logging.dart';

final _log = Logger('ForegroundActivity');

/// The activity sync while the app is in front, riding on the foreground
/// sync's ticks. The active account's on start, on resume and on the first
/// tick at least [every] after its last run; the ticks come one to five
/// minutes apart, so that is about every five minutes. The other accounts'
/// on start and then at most every [every], resumes included, as the
/// background job is skipped while the app is in front. The active
/// account's inbox shows what arrives; the other accounts get OS
/// notifications. Runs never overlap; errors are logged.
final class ForegroundActivity {
  new({
    required this._syncActive,
    required this._syncInactive,
    DateTime Function()? clock,
    this.every = const Duration(minutes: 5),
  }) : _clock = clock ?? DateTime.now;

  final Future<void> Function() _syncActive;
  final Future<void> Function() _syncInactive;
  final DateTime Function() _clock;
  final Duration every;
  DateTime? _activeRunAt;
  DateTime? _othersRunAt;
  Future<void>? _running;

  /// [timed] for a timer tick, false for the start and a resume.
  void onForeground({required bool timed}) {
    if (_running != null) return;
    final now = _clock();
    final active = !timed || _due(_activeRunAt, now);
    final others = _due(_othersRunAt, now);
    if (!active && !others) return;
    if (active) _activeRunAt = now;
    if (others) _othersRunAt = now;
    _running = _sync(
      active: active,
      others: others,
    ).whenComplete(() => _running = null);
  }

  bool _due(DateTime? lastRunAt, DateTime now) {
    if (lastRunAt == null) return true;
    final since = now.difference(lastRunAt);
    return since.isNegative || since >= every;
  }

  Future<void> _sync({required bool active, required bool others}) async {
    for (final (what, sync) in [
      if (active) ('active', _syncActive),
      if (others) ('inactive', _syncInactive),
    ]) {
      try {
        await sync();
      } on Object catch (error) {
        _log.info(
          'Activity sync of the $what account failed: ${error.runtimeType}',
        );
      }
    }
  }
}
