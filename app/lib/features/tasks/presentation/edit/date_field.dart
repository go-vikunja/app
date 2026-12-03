import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vikunja_logic/vikunja_logic.dart' show withDefaultTime;
import 'package:vikunja_mobile/app/l10n/l10n.dart';
import 'package:vikunja_mobile/core/time/clock_provider.dart';
import 'package:vikunja_mobile/features/tasks/application/date_shortcuts.dart';
import 'package:vikunja_mobile/features/tasks/application/display_settings.dart';
import 'package:vikunja_mobile/features/tasks/presentation/edit/shortcut_chips.dart';
import 'package:vikunja_mobile/features/tasks/presentation/edit/task_form_parts.dart';
import 'package:vikunja_mobile/features/tasks/presentation/moment_formatter.dart';
import 'package:vikunja_mobile/features/tasks/presentation/pickers/date_time_picker.dart';

// The checkmark goes in the avatar's fixed box; without an avatar it takes
// a square as tall as the label, which grows with the text size.
const _chipIconBox = BoxConstraints.tightFor(width: 20, height: 20);

/// One date of the edit page laid out as the New task sheet lays out its
/// due date: a heading, then one row of the [shortcuts], a chip for a date
/// on none of them, whose delete button clears it, and "Pick date…", the
/// last two named with the field for screen readers, as the shortcuts are. A
/// shortcut jumps to its day and keeps the time the task came with or the
/// user picked (else the user's default due time, else the breakpoint
/// time on today and 9:00 on another day); tapping the chosen one again
/// clears. Both are dated at the tap, as the [shortcuts] can be a minute
/// old, from before midnight or before a default time passed.
class DateField extends ConsumerStatefulWidget {
  const new({
    required this.label,
    required this.clearLabel,
    required this.icon,
    required this.value,
    required this.shortcuts,
    required this.onChanged,
    super.key,
  });

  final String label;

  /// The tooltip of the delete button of a date on no shortcut, naming the
  /// field.
  final String clearLabel;
  final IconData icon;
  final DateTime? value;
  final List<DateShortcutOption> shortcuts;
  final ValueChanged<DateTime?> onChanged;

  @override
  ConsumerState<DateField> createState() => _DateFieldState();
}

class _DateFieldState extends ConsumerState<DateField> {
  /// The value this field set at a time that is not the user's: by a
  /// shortcut or a date-only pick. A shortcut does not pass such a time on,
  /// as 23:59 of a today whose default time had passed would become
  /// tomorrow's (QA-8).
  DateTime? _setAtDefault;

  bool get _timeIsUsers {
    final value = widget.value;
    final setAtDefault = _setAtDefault;
    return value != null &&
        (setAtDefault == null || !value.isAtSameMomentAs(setAtDefault));
  }

  Future<void> _pick() async {
    final clock = ref.read(clockProvider);
    final display = ref.read(displaySettingsProvider);
    final now = clock();
    final value = widget.value;
    final picked = await pickMoment(
      context,
      // Today at a time not the user's can be 23:59 (QA-8), which a day
      // picked without a time would take on: the clock starts at the
      // default time instead.
      current:
          value == null ||
              _timeIsUsers ||
              !DateUtils.isSameDay(value.toLocal(), now)
          ? value
          : withDefaultTime(
              value.toLocal(),
              now: now,
              defaultTime: display.defaultDueTime,
            ),
      clock: clock,
      display: display,
    );
    if (picked == null || !mounted) return;
    _setAtDefault = picked.timePicked ? null : picked.moment;
    widget.onChanged(picked.moment);
  }

  @override
  Widget build(BuildContext context) {
    final label = widget.label;
    final shortcuts = widget.shortcuts;
    final l10n = context.l10n;
    final colors = Theme.of(context).colorScheme;
    final formatter = MomentFormatter.watch(context, ref);
    final defaultTime = ref.watch(
      displaySettingsProvider.select((display) => display.defaultDueTime),
    );
    final value = widget.value;
    final local = value?.toLocal();
    final selectedDay = local == null
        ? null
        : DateTime(local.year, local.month, local.day);
    final onShortcut = shortcuts.any((option) => option.day == selectedDay);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TaskFormHeading(icon: widget.icon, text: label, top: 10, bottom: 0),
        DateShortcutChips(
          options: shortcuts,
          selectedDay: selectedDay,
          selectedTime: value == null ? null : formatter.timeOfDay(value),
          fieldLabel: label,
          onSelected: (option) {
            if (option == null) {
              widget.onChanged(null);
              return;
            }
            final now = ref.read(clockProvider)();
            final keepTime = _timeIsUsers;
            final dated = shortcutDayWithTime(
              shortcutDayAt(option, now),
              current: keepTime ? value : null,
              now: now,
              defaultTime: defaultTime,
            );
            _setAtDefault = keepTime ? null : dated;
            widget.onChanged(dated);
          },
          trailing: [
            if (value != null && !onShortcut)
              InputChip(
                avatar: const SizedBox.shrink(),
                avatarBoxConstraints: _chipIconBox,
                deleteIconBoxConstraints: _chipIconBox,
                label: Text(
                  formatter.absolute(value),
                  semanticsLabel: l10n.dateFieldChipSemantics(
                    label,
                    formatter.spokenAbsolute(value),
                  ),
                ),
                selected: true,
                onDeleted: () => widget.onChanged(null),
                deleteButtonTooltipMessage: widget.clearLabel,
              ),
            ActionChip(
              avatar: Icon(
                Icons.calendar_month_outlined,
                color: colors.onSurfaceVariant,
              ),
              label: Text(
                l10n.newTaskPickDate,
                semanticsLabel: l10n.dateFieldChipSemantics(
                  label,
                  l10n.newTaskPickDate,
                ),
              ),
              onPressed: () => unawaited(_pick()),
            ),
          ],
        ),
      ],
    );
  }
}
