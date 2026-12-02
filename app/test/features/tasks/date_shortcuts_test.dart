import 'package:flutter_test/flutter_test.dart';
import 'package:vikunja_domain/vikunja_domain.dart';
import 'package:vikunja_mobile/features/tasks/application/date_shortcuts.dart';

void main() {
  List<DateShortcut> keysAt(DateTime now) => [
    for (final option in buildDateShortcuts(now)) option.shortcut,
  ];

  Map<DateShortcut, DateTime> daysAt(DateTime now) => {
    for (final option in buildDateShortcuts(now)) option.shortcut: option.day,
  };

  group('buildDateShortcuts', () {
    test('the web vector for Friday 2026-09-11 10:00', () {
      expect(keysAt(DateTime(2026, 9, 11, 10)), [
        DateShortcut.today,
        DateShortcut.tomorrow,
        DateShortcut.nextMonday,
        DateShortcut.nextWeek,
        DateShortcut.nextWeekend,
        DateShortcut.endOfMonth,
        DateShortcut.inAMonth,
      ]);
      expect(daysAt(DateTime(2026, 9, 11, 10)), {
        DateShortcut.today: DateTime(2026, 9, 11),
        DateShortcut.tomorrow: DateTime(2026, 9, 12),
        DateShortcut.nextMonday: DateTime(2026, 9, 14),
        DateShortcut.nextWeek: DateTime(2026, 9, 18),
        DateShortcut.nextWeekend: DateTime(2026, 9, 19),
        DateShortcut.endOfMonth: DateTime(2026, 9, 30),
        DateShortcut.inAMonth: DateTime(2026, 10, 11),
      });
    });

    test('the web vector for Monday 2026-09-14', () {
      expect(keysAt(DateTime(2026, 9, 14, 8)), [
        DateShortcut.today,
        DateShortcut.tomorrow,
        DateShortcut.thisWeekend,
        DateShortcut.laterThisWeek,
        DateShortcut.nextWeek,
        DateShortcut.nextWeekend,
        DateShortcut.endOfMonth,
        DateShortcut.inAMonth,
      ]);
      final days = daysAt(DateTime(2026, 9, 14, 8));
      expect(days[DateShortcut.thisWeekend], DateTime(2026, 9, 19));
      expect(days[DateShortcut.laterThisWeek], DateTime(2026, 9, 16));
      expect(days[DateShortcut.nextWeekend], DateTime(2026, 9, 26));
    });

    test('the web vector for Tuesday 2026-09-15: all nine', () {
      expect(keysAt(DateTime(2026, 9, 15, 14, 30)), DateShortcut.values);
      final days = daysAt(DateTime(2026, 9, 15, 14, 30));
      expect(days[DateShortcut.nextMonday], DateTime(2026, 9, 21));
      expect(days[DateShortcut.thisWeekend], DateTime(2026, 9, 19));
      expect(days[DateShortcut.laterThisWeek], DateTime(2026, 9, 17));
      expect(days[DateShortcut.nextWeek], DateTime(2026, 9, 22));
      expect(days[DateShortcut.nextWeekend], DateTime(2026, 9, 26));
      expect(days[DateShortcut.inAMonth], DateTime(2026, 10, 15));
    });

    test('on 2026-09-30 the end of the month is today and hidden', () {
      final keys = keysAt(DateTime(2026, 9, 30, 9));
      expect(keys, contains(DateShortcut.today));
      expect(keys, isNot(contains(DateShortcut.endOfMonth)));
    });

    test('on Sunday this weekend is hidden and next weekend is the next '
        'Saturday', () {
      final now = DateTime(2026, 9, 13, 11);
      expect(now.weekday, DateTime.sunday);
      final days = daysAt(now);
      expect(days.containsKey(DateShortcut.thisWeekend), isFalse);
      expect(days[DateShortcut.nextWeekend], DateTime(2026, 9, 19));
      // Next Monday and later this week fall on days already listed.
      expect(keysAt(now), [
        DateShortcut.today,
        DateShortcut.tomorrow,
        DateShortcut.nextWeek,
        DateShortcut.nextWeekend,
        DateShortcut.endOfMonth,
        DateShortcut.inAMonth,
      ]);
    });

    test('from 21:00 today is hidden, as on the web, which still keeps a '
        'later shortcut that lands on today', () {
      expect(
        keysAt(DateTime(2026, 9, 15, 20, 59)),
        contains(DateShortcut.today),
      );
      expect(
        keysAt(DateTime(2026, 9, 15, 21)),
        isNot(contains(DateShortcut.today)),
      );
      // Friday 21:30: later this week is today.
      final friday = daysAt(DateTime(2026, 9, 11, 21, 30));
      expect(friday.keys, [
        DateShortcut.tomorrow,
        DateShortcut.nextMonday,
        DateShortcut.laterThisWeek,
        DateShortcut.nextWeek,
        DateShortcut.nextWeekend,
        DateShortcut.endOfMonth,
        DateShortcut.inAMonth,
      ]);
      expect(friday[DateShortcut.laterThisWeek], DateTime(2026, 9, 11));
      // Monday 21:00: next Monday is today.
      expect(
        daysAt(DateTime(2026, 9, 14, 21))[DateShortcut.nextMonday],
        DateTime(2026, 9, 14),
      );
    });

    test('in a month is clamped to the last day of the month', () {
      expect(
        daysAt(DateTime(2026, 1, 31, 10))[DateShortcut.inAMonth],
        DateTime(2026, 2, 28),
      );
      expect(
        daysAt(DateTime(2026, 12, 15, 10))[DateShortcut.inAMonth],
        DateTime(2027, 1, 15),
      );
      expect(
        daysAt(DateTime(2026, 12, 15, 10))[DateShortcut.endOfMonth],
        DateTime(2026, 12, 31),
      );
    });

    test('every day is the start of its day', () {
      for (final option in buildDateShortcuts(DateTime(2026, 9, 15, 14, 30))) {
        expect(option.day.hour, 0, reason: option.toString());
        expect(option.day.minute, 0, reason: option.toString());
      }
    });
  });

  group('shortcutDayAt', () {
    test('dates a shortcut shown before midnight by the new day', () {
      final shown = buildDateShortcuts(DateTime(2026, 9, 11, 23, 59));
      final later = DateTime(2026, 9, 12, 0, 0, 10);
      Map<DateShortcut, DateTime> dayAt(DateTime now) => {
        for (final option in shown) option.shortcut: shortcutDayAt(option, now),
      };

      expect(dayAt(later)[DateShortcut.tomorrow], DateTime(2026, 9, 13));
    });

    test('dates a today shown before 21:00 by the day of the tap, never '
        'an earlier one', () {
      final today = buildDateShortcuts(DateTime(2026, 9, 15, 20, 59))
          .firstWhere((option) => option.shortcut == DateShortcut.today);

      expect(
        shortcutDayAt(today, DateTime(2026, 9, 16, 21, 30)),
        DateTime(2026, 9, 16),
      );
    });

    test('keeps today for a today shown before 21:00', () {
      final today = buildDateShortcuts(DateTime(2026, 9, 15, 20, 59))
          .firstWhere((option) => option.shortcut == DateShortcut.today);

      expect(
        shortcutDayAt(today, DateTime(2026, 9, 15, 21, 0, 5)),
        DateTime(2026, 9, 15),
      );
    });

    test('keeps the day of a shortcut the new moment drops', () {
      // Thursday's This weekend is Friday's Tomorrow, which drops it.
      final weekend = buildDateShortcuts(DateTime(2026, 9, 10, 23, 59))
          .firstWhere((option) => option.shortcut == DateShortcut.thisWeekend);
      final friday = DateTime(2026, 9, 11, 0, 1);
      expect(keysAt(friday), isNot(contains(DateShortcut.thisWeekend)));

      expect(shortcutDayAt(weekend, friday), weekend.day);
    });
  });

  group('shortcutDayWithTime', () {
    final now = DateTime(2026, 9, 15, 13, 30);
    DateTime at(
      DateTime day, {
      DateTime? at,
      DateTime? current,
      ClockTime? time,
    }) => shortcutDayWithTime(
      day,
      current: current,
      now: at ?? now,
      defaultTime: time,
    );

    test('today takes the breakpoint, another day 9:00 as on the web', () {
      expect(at(DateTime(2026, 9, 15)), DateTime(2026, 9, 15, 15));
      expect(at(DateTime(2026, 9, 16)), DateTime(2026, 9, 16, 9));
      expect(at(DateTime(2026, 9, 22)), DateTime(2026, 9, 22, 9));
    });

    test("the user's default due time on every day", () {
      const time = ClockTime(17, 45);
      expect(
        at(DateTime(2026, 9, 15), time: time),
        DateTime(2026, 9, 15, 17, 45),
      );
      expect(
        at(DateTime(2026, 9, 16), time: time),
        DateTime(2026, 9, 16, 17, 45),
      );
    });

    test('a time to keep stays on any day', () {
      expect(
        at(DateTime(2026, 9, 16), current: DateTime(2026, 9, 20, 18, 30)),
        DateTime(2026, 9, 16, 18, 30),
      );
    });

    test('today after its default time passed is 23:59 (QA-8)', () {
      final late = DateTime(2026, 9, 15, 21, 30);
      expect(
        at(DateTime(2026, 9, 15), at: late),
        DateTime(2026, 9, 15, 23, 59),
      );
      expect(at(DateTime(2026, 9, 16), at: late), DateTime(2026, 9, 16, 9));
    });
  });

  group('nearestBreakpointHour', () {
    test('matches the web examples', () {
      expect(nearestBreakpointHour(DateTime(2026, 1, 1, 5, 30)), 9);
      expect(nearestBreakpointHour(DateTime(2026, 1, 1, 9)), 9);
      expect(nearestBreakpointHour(DateTime(2026, 1, 1, 9, 1)), 12);
      expect(nearestBreakpointHour(DateTime(2026, 1, 1, 10, 15)), 12);
      expect(nearestBreakpointHour(DateTime(2026, 1, 1, 12)), 12);
      expect(nearestBreakpointHour(DateTime(2026, 1, 1, 13, 5)), 15);
      expect(nearestBreakpointHour(DateTime(2026, 1, 1, 16, 45)), 18);
      expect(nearestBreakpointHour(DateTime(2026, 1, 1, 21)), 21);
      expect(nearestBreakpointHour(DateTime(2026, 1, 1, 21, 1)), 9);
      expect(nearestBreakpointHour(DateTime(2026, 1, 1, 22, 30)), 9);
    });
  });

  group('dayWithTime', () {
    final now = DateTime(2026, 9, 15, 10, 15);

    test('gives a date-only pick the breakpoint time without a default '
        'due time', () {
      expect(
        dayWithTime(
          DateTime(2026, 9, 20),
          current: null,
          now: now,
          defaultTime: null,
        ),
        DateTime(2026, 9, 20, 12),
      );
    });

    test("gives a date-only pick the user's default due time", () {
      expect(
        dayWithTime(
          DateTime(2026, 9, 20),
          current: null,
          now: now,
          defaultTime: const ClockTime(17, 45),
        ),
        DateTime(2026, 9, 20, 17, 45),
      );
      expect(
        dayWithTime(
          DateTime(2026, 9, 20),
          current: null,
          now: DateTime(2026, 9, 15, 22),
          defaultTime: const ClockTime(0, 0),
        ),
        DateTime(2026, 9, 20),
      );
    });

    test('gives today no time that has passed: 23:59 instead (QA-8)', () {
      for (final (now, defaultTime, expected) in [
        (DateTime(2026, 9, 15, 22), null, DateTime(2026, 9, 15, 23, 59)),
        (
          DateTime(2026, 9, 15, 10, 15),
          const ClockTime(9, 0),
          DateTime(2026, 9, 15, 23, 59),
        ),
        (
          DateTime(2026, 9, 15, 8),
          const ClockTime(9, 0),
          DateTime(2026, 9, 15, 9),
        ),
      ]) {
        expect(
          dayWithTime(
            DateTime(2026, 9, 15),
            current: null,
            now: now,
            defaultTime: defaultTime,
          ),
          expected,
          reason: '$now $defaultTime',
        );
      }
      expect(
        dayWithTime(
          DateTime(2026, 9, 15),
          current: DateTime(2026, 9, 11, 8),
          now: DateTime(2026, 9, 15, 7),
          defaultTime: null,
        ),
        DateTime(2026, 9, 15, 8),
        reason: 'a time already set is kept while it is ahead',
      );
      expect(
        dayWithTime(
          DateTime(2026, 9, 15),
          current: DateTime(2026, 9, 11, 8),
          now: DateTime(2026, 9, 15, 22),
          defaultTime: null,
        ),
        DateTime(2026, 9, 15, 23, 59),
        reason: 'a time already set that has passed today',
      );
    });

    test('keeps the time already set, in local time, over the default due '
        'time', () {
      final current = DateTime(2026, 9, 11, 17, 45).toUtc();
      for (final defaultTime in const [null, ClockTime(8, 0)]) {
        expect(
          dayWithTime(
            DateTime(2026, 9, 20),
            current: current,
            now: now,
            defaultTime: defaultTime,
          ),
          DateTime(2026, 9, 20, 17, 45),
          reason: '$defaultTime',
        );
      }
    });
  });
}
