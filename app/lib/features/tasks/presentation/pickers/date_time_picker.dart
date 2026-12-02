import 'package:material_ui/material_ui.dart';
import 'package:vikunja_logic/vikunja_logic.dart'
    show notPassedToday, withDefaultTime;
import 'package:vikunja_mobile/app/l10n/picker_localizations.dart';
import 'package:vikunja_mobile/features/common/presentation/day_picker.dart';
import 'package:vikunja_mobile/features/tasks/application/date_shortcuts.dart';
import 'package:vikunja_mobile/features/tasks/application/display_settings.dart';
import 'package:vikunja_mobile/features/tasks/presentation/pickers/time_picker.dart';

/// A date with a time: the Material date picker followed by the time
/// picker, or on iOS a wheel of days, months and years followed by one of
/// hours and minutes. Starts from [current], else today at the user's
/// default due time or the breakpoint time for the [clock]'s reading as it
/// opens. The calendar starts the week and the clock counts the hours as
/// [display] says. Returns a local instant, or null when the user backed
/// out of the date. Backing out of the time keeps the picked day as a
/// date-only pick ([dayWithTime]): at the time the clock started from,
/// except a time on today that has passed by the time the dialogs close,
/// which becomes 23:59 (QA-8).
Future<DateTime?> pickDateTime(
  BuildContext context, {
  required DateTime? current,
  required DateTime Function() clock,
  required DisplaySettings display,
}) async => (await pickMoment(
  context,
  current: current,
  clock: clock,
  display: display,
))?.moment;

/// A local instant and whether the user confirmed its time, which a
/// date-only pick did not.
typedef PickedMoment = ({DateTime moment, bool timePicked});

/// [pickDateTime] that also tells whether the time was picked.
Future<PickedMoment?> pickMoment(
  BuildContext context, {
  required DateTime? current,
  required DateTime Function() clock,
  required DisplaySettings display,
}) {
  final now = clock();
  // The default time even when it has passed today: the user picks the
  // day first, and the time next.
  final initial =
      current?.toLocal() ??
      withDefaultTime(now, now: now, defaultTime: display.defaultDueTime);
  return switch (Theme.of(context).platform) {
    TargetPlatform.iOS || TargetPlatform.macOS => _pickWithCupertinoWheels(
      context,
      current: current,
      initial: initial,
      now: now,
      clock: clock,
      display: display,
    ),
    _ => _pickWithMaterialDialogs(
      context,
      current: current,
      initial: initial,
      now: now,
      clock: clock,
      display: display,
    ),
  };
}

/// From 2000 to the end of the year 50 years on, widened to a stored date
/// outside that: clamping would change the date on a plain OK or Done.
({DateTime first, DateTime last}) _dayRange(DateTime initial, DateTime now) {
  final initialDay = DateUtils.dateOnly(initial);
  final usualFirst = DateTime(2000);
  final usualLast = DateTime(now.year + 50, 12, 31);
  return (
    first: initialDay.isBefore(usualFirst) ? initialDay : usualFirst,
    last: initialDay.isAfter(usualLast) ? initialDay : usualLast,
  );
}

/// The day on its own wheels shows the year and moves a month or a year
/// at a time, which one wheel of days with their times cannot.
Future<PickedMoment?> _pickWithCupertinoWheels(
  BuildContext context, {
  required DateTime? current,
  required DateTime initial,
  required DateTime now,
  required DateTime Function() clock,
  required DisplaySettings display,
}) async {
  final range = _dayRange(initial, now);
  final day = await pickDay(
    context,
    initial: initial,
    first: range.first,
    last: range.last,
    now: now,
  );
  if (day == null || !context.mounted) return null;
  final time = await pickTimeOfDay(
    context,
    initial: TimeOfDay.fromDateTime(initial),
    display: display,
    title: MaterialLocalizations.of(context).formatFullDate(day),
  );
  return _withTime(
    day,
    time,
    current: current,
    now: now,
    clock: clock,
    display: display,
  );
}

Future<PickedMoment?> _pickWithMaterialDialogs(
  BuildContext context, {
  required DateTime? current,
  required DateTime initial,
  required DateTime now,
  required DateTime Function() clock,
  required DisplaySettings display,
}) async {
  final formats = pickerFormatsBuilder(
    firstDayOfWeekIndex: display.firstDayOfWeekIndex,
    use24HourFormat: display.use24HourFormat,
  );
  final range = _dayRange(initial, now);
  final day = await showDatePicker(
    context: context,
    initialDate: initial,
    firstDate: range.first,
    lastDate: range.last,
    currentDate: now,
    builder: formats,
  );
  if (day == null || !context.mounted) return null;
  final time = await showTimePicker(
    context: context,
    initialTime: TimeOfDay.fromDateTime(initial),
    builder: formats,
  );
  return _withTime(
    day,
    time,
    current: current,
    now: now,
    clock: clock,
    display: display,
  );
}

PickedMoment _withTime(
  DateTime day,
  TimeOfDay? time, {
  required DateTime? current,
  required DateTime now,
  required DateTime Function() clock,
  required DisplaySettings display,
}) => time == null
    ? (
        moment: notPassedToday(
          dayWithTime(
            day,
            current: current,
            now: now,
            defaultTime: display.defaultDueTime,
          ),
          now: clock(),
        ),
        timePicked: false,
      )
    : (
        moment: DateTime(day.year, day.month, day.day, time.hour, time.minute),
        timePicked: true,
      );
