import 'package:flutter/semantics.dart' show LocaleStringAttribute;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vikunja_domain/vikunja_domain.dart';
import 'package:vikunja_logic/vikunja_logic.dart';
import 'package:vikunja_mobile/app/l10n/l10n.dart';
import 'package:vikunja_mobile/app/theme/app_theme.dart';
import 'package:vikunja_mobile/features/quick_add/presentation/quick_add_help_sheet.dart';

import '../../../helpers/pump_app.dart';

void main() {
  Future<void> pumpGermanHelp(WidgetTester tester) async {
    usePhoneSurface(tester, logicalSize: const Size(360, 4000));
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        locale: const Locale('de'),
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: appSupportedLocales,
        home: Scaffold(
          body: QuickAddHelpSheet(
            mode: QuickAddMagicMode.vikunja,
            prefixes: quickAddPrefixes(QuickAddMagicMode.vikunja)!,
            now: DateTime(2026, 10, 13, 12),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// The parts of the label of [text]'s screen reader node that are marked
  /// as English, and the rest of it.
  ({List<String> english, String rest}) spoken(
    WidgetTester tester,
    Finder text,
  ) {
    final label = tester.getSemantics(text).attributedLabel;
    final ranges = [
      for (final attribute in label.attributes)
        if (attribute case LocaleStringAttribute(
          locale: const Locale('en'),
          :final range,
        ))
          range,
    ]..sort((a, b) => a.start.compareTo(b.start));
    final rest = StringBuffer();
    var at = 0;
    for (final range in ranges) {
      rest.write(label.string.substring(at, range.start));
      at = range.end;
    }
    rest.write(label.string.substring(at));
    return (
      english: [for (final range in ranges) range.textInside(label.string)],
      rest: rest.toString(),
    );
  }

  testWidgets('screen readers speak the English date, time and repeat words '
      'in English, and only those', (tester) async {
    final semantics = tester.ensureSemantics();
    await pumpGermanHelp(tester);

    final dates = spoken(tester, find.text('tomorrow'));
    expect(
      dates.english,
      containsAll(['today', 'later this week', 'in 30 minutes', 'at 3pm']),
    );
    expect(dates.rest, contains(de.quickAddHelpEnglish));
    expect(dates.rest, contains(de.quickAddHelpDatesBody));
    expect(dates.rest, contains(de.quickAddHelpTimesBody));

    final repeats = spoken(tester, find.text('every 2 weeks'));
    expect(repeats.english, containsAll(['every day', 'every 2 weeks']));
    expect(repeats.rest, contains(de.quickAddHelpRepeatsBody));

    final line = spoken(
      tester,
      find.text(
        '${de.quickAddHelpExampleTask} *${de.quickAddHelpExampleLabel} '
        '+${de.quickAddHelpExampleProject} !3 tomorrow at 9:00 every week',
      ),
    );
    expect(line.english, ['tomorrow at 9:00 every week']);
    expect(
      line.rest,
      contains(
        '${de.quickAddHelpExampleTask} *${de.quickAddHelpExampleLabel} '
        '+${de.quickAddHelpExampleProject} !3 ',
      ),
    );

    expect(
      spoken(tester, find.text('*${de.quickAddHelpExampleLabel}')).english,
      isEmpty,
    );
    semantics.dispose();
  });
}
