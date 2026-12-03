import 'package:flutter/foundation.dart';
import 'package:vikunja_domain/vikunja_domain.dart';
import 'package:vikunja_logic/vikunja_logic.dart';

export 'package:vikunja_logic/vikunja_logic.dart' show nearestBreakpointHour;

/// The web's `buildDateShortcuts` keys, in its order.
enum DateShortcut {
  today,
  tomorrow,
  nextMonday,
  thisWeekend,
  laterThisWeek,
  nextWeek,
  nextWeekend,
  endOfMonth,
  inAMonth,
}

/// A shortcut and the start of the day it stands for, in local time.
@immutable
final class DateShortcutOption {
  const new(this.shortcut, this.day);

  final DateShortcut shortcut;
  final DateTime day;

  @override
  bool operator ==(Object other) =>
      other is DateShortcutOption &&
      other.shortcut == shortcut &&
      other.day == day;

  @override
  int get hashCode => Object.hash(shortcut, day);

  @override
  String toString() => 'DateShortcutOption(${shortcut.name}, $day)';
}

DateTime _startOfDay(DateTime moment) =>
    DateTime(moment.year, moment.month, moment.day);

DateTime _addDays(DateTime day, int days) =>
    DateTime(day.year, day.month, day.day + days);

int _lastDayOfMonth(int year, int month) => DateTime(year, month + 1, 0).day;

/// The web's rules: `today` is hidden from 21:00 and `thisWeekend` on
/// Sunday; `inAMonth` is clamped to the month's last day; of two shortcuts
/// on the same day the later one is dropped.
List<DateShortcutOption> buildDateShortcuts(DateTime now) {
  final today = _startOfDay(now);
  final weekday = now.weekday % 7;
  final seen = <DateTime>{};
  final options = <DateShortcutOption>[];
  DateTime after(DayInterval interval) =>
      _addDays(today, calculateDayInterval(interval, now));
  for (final shortcut in DateShortcut.values) {
    if (shortcut == DateShortcut.thisWeekend && weekday == 0) continue;
    if (shortcut == DateShortcut.today && now.hour >= 21) continue;
    final day = switch (shortcut) {
      DateShortcut.endOfMonth => DateTime(
        today.year,
        today.month,
        _lastDayOfMonth(today.year, today.month),
      ),
      DateShortcut.inAMonth => DateTime(
        today.year,
        today.month + 1,
        today.day.clamp(1, _lastDayOfMonth(today.year, today.month + 1)),
      ),
      DateShortcut.today => after(DayInterval.today),
      DateShortcut.tomorrow => after(DayInterval.tomorrow),
      DateShortcut.nextMonday => after(DayInterval.nextMonday),
      DateShortcut.thisWeekend => after(DayInterval.thisWeekend),
      DateShortcut.laterThisWeek => after(DayInterval.laterThisWeek),
      DateShortcut.nextWeek => after(DayInterval.nextWeek),
      DateShortcut.nextWeekend => after(DayInterval.nextWeekend),
    };
    if (seen.add(day)) options.add(DateShortcutOption(shortcut, day));
  }
  return options;
}

/// The day [option]'s shortcut stands for at [now], else (dropped at
/// [now], as This weekend on a Sunday or Today from 21:00) its own, but
/// never a day before [now]'s: shortcuts shown a while ago can be from
/// before midnight.
DateTime shortcutDayAt(DateShortcutOption option, DateTime now) {
  final day = buildDateShortcuts(now)
      .firstWhere(
        (current) => current.shortcut == option.shortcut,
        orElse: () => option,
      )
      .day;
  final today = _startOfDay(now);
  return day.isBefore(today) ? today : day;
}

/// [day] at the time a shortcut gives it: as [dayWithTime] on today or
/// with a [current] time to keep; on another day the user's [defaultTime],
/// else 9:00, as the web dates a shortcut's day from its start (QA-7).
DateTime shortcutDayWithTime(
  DateTime day, {
  required DateTime? current,
  required DateTime now,
  required ClockTime? defaultTime,
}) {
  final today =
      day.year == now.year && day.month == now.month && day.day == now.day;
  if (current != null || today) {
    return dayWithTime(
      day,
      current: current,
      now: now,
      defaultTime: defaultTime,
    );
  }
  return withDefaultTime(day, now: _startOfDay(day), defaultTime: defaultTime);
}

/// [day] at a time of day: the one [current] already has, else the user's
/// [defaultTime], else the breakpoint for [now]; on today never one that
/// has passed, which becomes 23:59 (`notPassedToday`, QA-8; local time,
/// seconds dropped).
DateTime dayWithTime(
  DateTime day, {
  required DateTime? current,
  required DateTime now,
  required ClockTime? defaultTime,
}) => switch (current?.toLocal()) {
  final local? => notPassedToday(
    DateTime(day.year, day.month, day.day, local.hour, local.minute),
    now: now,
  ),
  null => atDefaultTime(day, now: now, defaultTime: defaultTime),
};
