import 'package:intl/intl.dart' as intl;
import 'package:material_ui/material_ui.dart';
import 'package:vikunja_mobile/app/l10n/l10n.dart';
import 'package:vikunja_mobile/app/layout/large_text.dart';
import 'package:vikunja_mobile/features/common/presentation/list_section_header.dart';
import 'package:vikunja_mobile/features/common/presentation/section_card.dart';
import 'package:vikunja_mobile/features/common/presentation/section_semantics.dart';

const _dateColumnWidth = 40.0;

/// The start of one day of Upcoming's timeline: a date column (the day's
/// number, filled for today, its weekday and a line down to the next day)
/// beside the day's [title] and its [firstRow] at the top of a card;
/// without rows "Nothing planned". Each further row is a [TimelineDayRow]
/// of its own, so that a long day is built lazily. From 1.5 times the text
/// size without the date column and its line, so that the rows get the
/// whole width; the titles say the dates.
class TimelineDayHead extends StatelessWidget {
  const new({
    required this.day,
    required this.title,
    required this.today,
    required this.count,
    this.firstRow,
    super.key,
  }) : assert(
         (firstRow == null) == (count == 0),
         'A first row exactly when the day has rows',
       );

  /// Local midnight.
  final DateTime day;
  final String title;
  final bool today;

  /// The day's rows.
  final int count;
  final Widget? firstRow;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final firstRow = this.firstRow;
    final content = SectionSemantics(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ListSectionHeader(
            title: title,
            count: count == 0 ? null : count,
            countLabel: count == 0 ? null : l10n.sectionTaskCount(count),
            padding: const EdgeInsetsDirectional.fromSTEB(4, 2, 4, 4),
          ),
          if (firstRow == null)
            Padding(
              padding: const EdgeInsetsDirectional.only(start: 4),
              child: Text(
                l10n.upcomingNothingPlanned,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            )
          else
            SectionCardItem(
              key: firstRow.key is LocalKey ? firstRow.key : null,
              first: true,
              last: count == 1,
              child: firstRow,
            ),
        ],
      ),
    );
    return _TimelineEntry(
      gutter: _DateColumn(day: day, today: today),
      line: count > 0,
      last: count <= 1,
      child: content,
    );
  }
}

/// A row of a day after its first, below its [TimelineDayHead], beside the
/// day's line; the [last] one ends the day.
class TimelineDayRow extends StatelessWidget {
  const new({required this.row, required this.last, super.key});

  final Widget row;
  final bool last;

  @override
  Widget build(BuildContext context) => _TimelineEntry(
    gutter: const SizedBox(width: _dateColumnWidth),
    line: true,
    last: last,
    child: SectionCardItem(first: false, last: last, child: row),
  );
}

/// [child] beside the [gutter] and over the day's line, or alone at large
/// text sizes; the day's [last] entry leaves the gap to the next day.
class _TimelineEntry extends StatelessWidget {
  const new({
    required this.gutter,
    required this.line,
    required this.last,
    required this.child,
  });

  final Widget gutter;
  final bool line;
  final bool last;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final bottom = last ? 16.0 : 0.0;
    if (largeTextOf(context)) {
      return Padding(
        padding: EdgeInsets.fromLTRB(16, 0, 16, bottom),
        child: child,
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Stack(
        children: [
          if (line)
            PositionedDirectional(
              start: _dateColumnWidth / 2 - 0.5,
              top: 0,
              bottom: 0,
              child: ExcludeSemantics(
                child: SizedBox(
                  width: 1,
                  child: ColoredBox(
                    color: Theme.of(context).colorScheme.outlineVariant,
                  ),
                ),
              ),
            ),
          Padding(
            padding: EdgeInsets.only(bottom: bottom),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                gutter,
                const SizedBox(width: 12),
                Expanded(child: child),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The header says the date; this is its picture, and covers the line
/// behind it.
class _DateColumn extends StatelessWidget {
  const new({required this.day, required this.today});

  final DateTime day;
  final bool today;

  @override
  Widget build(BuildContext context) {
    final locale = context.l10n.localeName;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return ExcludeSemantics(
      child: MediaQuery.withClampedTextScaling(
        maxScaleFactor: 1.3,
        child: ColoredBox(
          color: colors.surface,
          child: SizedBox(
            width: _dateColumnWidth,
            child: Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Column(
                spacing: 2,
                children: [
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: today ? colors.primary : null,
                      shape: BoxShape.circle,
                    ),
                    child: SizedBox.square(
                      dimension: 36,
                      child: Center(
                        child: Text(
                          intl.DateFormat.d(locale).format(day),
                          style: theme.textTheme.titleMedium?.copyWith(
                            color: today ? colors.onPrimary : colors.onSurface,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                    ),
                  ),
                  Text(
                    intl.DateFormat.E(locale).format(day),
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
