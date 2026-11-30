import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:vikunja_mobile/core/db/app_database.dart';
import 'package:vikunja_mobile/core/db/tables/scheduled_notifications.dart';

part 'scheduled_notifications_dao.g.dart';

@DriftAccessor(tables: [ScheduledNotifications])
final class ScheduledNotificationsDao extends DatabaseAccessor<AppDatabase>
    with _$ScheduledNotificationsDaoMixin {
  new(super.attachedDatabase);

  /// Every row, by fire time then key.
  Future<List<ScheduledNotificationRow>> all() =>
      (select(scheduledNotifications)..orderBy([
            (n) => OrderingTerm.asc(n.fireAt),
            (n) => OrderingTerm.asc(n.key),
          ]))
          .get();

  Future<ScheduledNotificationRow?> find(String key) => (select(
    scheduledNotifications,
  )..where((n) => n.key.equals(key))).getSingleOrNull();

  /// Every row's, the parked ones' included: a new row needs an id none of
  /// them holds.
  Future<Set<int>> osIds() => _osIds();

  /// The ids the OS was given, which a cancel may take; a parked row's id
  /// may be another account's by now.
  Future<Set<int>> heldOsIds() => _osIds(held: true);

  Future<Set<int>> _osIds({bool held = false}) async {
    final query = selectOnly(scheduledNotifications)
      ..addColumns([scheduledNotifications.osId]);
    if (held) query.where(scheduledNotifications.parked.not());
    return {
      for (final row in await query.get())
        row.read(scheduledNotifications.osId)!,
    };
  }

  /// How many the OS was given, the parked ones left out.
  Stream<int> watchCount() {
    final count = scheduledNotifications.key.count();
    final query = selectOnly(scheduledNotifications)
      ..addColumns([count])
      ..where(scheduledNotifications.parked.not());
    return query.map((row) => row.read(count) ?? 0).watchSingle();
  }

  /// The table becomes exactly [rows], in one transaction. With [sinceRead],
  /// the rows the caller planned from, nothing is written and false comes
  /// back when the table changed meanwhile (another isolate's reconcile or
  /// snooze): the caller plans again from the table as it is now.
  Future<bool> replaceAll(
    List<ScheduledNotificationRow> rows, {
    List<ScheduledNotificationRow>? sinceRead,
  }) => transaction(() async {
    if (sinceRead != null && !listEquals(await all(), sinceRead)) return false;
    await delete(scheduledNotifications).go();
    await batch(
      (b) => b.insertAll(scheduledNotifications, [
        for (final row in rows) row.toCompanion(false),
      ]),
    );
    return true;
  });

  /// Inserts the row or replaces the one with its key; the caller chooses
  /// an os id no other key holds.
  Future<void> upsert(ScheduledNotificationRow row) =>
      into(scheduledNotifications).insertOnConflictUpdate(row);

  Future<List<ScheduledNotificationRow>> forTasks(Iterable<int> taskIds) =>
      (select(
        scheduledNotifications,
      )..where((n) => n.taskId.isIn(taskIds))).get();

  Future<int> deleteForTasks(Iterable<int> taskIds) => (delete(
    scheduledNotifications,
  )..where((n) => n.taskId.isIn(taskIds))).go();

  Future<int> deleteAll() => delete(scheduledNotifications).go();
}
