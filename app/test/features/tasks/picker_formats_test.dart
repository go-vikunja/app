import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vikunja_domain/vikunja_domain.dart';
import 'package:vikunja_mobile/app/l10n/l10n.dart';
import 'package:vikunja_mobile/app/l10n/picker_localizations.dart';
import 'package:vikunja_mobile/app/l10n/shipped_locales.dart';
import 'package:vikunja_mobile/app/theme/app_theme.dart';
import 'package:vikunja_mobile/features/common/presentation/day_range_picker.dart';
import 'package:vikunja_mobile/features/tasks/application/display_settings.dart';
import 'package:vikunja_mobile/features/tasks/presentation/pickers/date_time_picker.dart';

import '../../helpers/pump_app.dart';
import '../../helpers/sample_data.dart';
import '../../helpers/sync_fakes.dart';
import 'edit_page_harness.dart';

/// The week start and the time format of the web in the app's pickers.
void main() {
  final now = DateTime(2026, 10, 19, 12);

  Future<void> pumpOpener(
    WidgetTester tester, {
    required Locale locale,
    required void Function(BuildContext context) onOpen,
    bool device24Hour = false,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(alwaysUse24HourFormat: device24Hour),
          child: child!,
        ),
        locale: locale,
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: appSupportedLocales,
        localeListResolutionCallback: appLocaleResolution,
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => onOpen(context),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  Future<void> openDateTime(
    WidgetTester tester, {
    required DisplaySettings display,
    Locale locale = const Locale('en'),
    bool device24Hour = false,
  }) => pumpOpener(
    tester,
    locale: locale,
    device24Hour: device24Hour,
    onOpen: (context) => unawaited(
      pickDateTime(
        context,
        current: DateTime(2026, 10, 19, 9, 30),
        clock: () => now,
        display: display,
      ),
    ),
  );

  /// The weekday letters of the calendar's header row, left to right.
  List<String> weekdayHeader(WidgetTester tester) {
    final letters = [
      for (final element
          in find
              .descendant(
                of: find.byType(CalendarDatePicker),
                matching: find.byWidgetPredicate(
                  (widget) =>
                      widget is Text &&
                      RegExp(r'^[A-Z]$').hasMatch(widget.data!),
                ),
              )
              .evaluate())
        (tester.getTopLeft(find.byWidget(element.widget)), element.widget),
    ];
    final top = letters
        .map((letter) => letter.$1.dy)
        .reduce((a, b) => a < b ? a : b);
    final row = letters.where((letter) => letter.$1.dy == top).toList()
      ..sort((a, b) => a.$1.dx.compareTo(b.$1.dx));
    return [for (final (_, text) in row) (text as Text).data!];
  }

  int firstDayOfWeekInPicker(WidgetTester tester) =>
      MaterialLocalizations.of(tester.element(find.byType(CalendarDatePicker)))
          .firstDayOfWeekIndex;

  group('week start in the Material calendar', () {
    testWidgets("a week start the user picked replaces the locale's", (
      tester,
    ) async {
      await openDateTime(tester, display: const DisplaySettings(weekStart: 1));

      expect(firstDayOfWeekInPicker(tester), 1);
      expect(weekdayHeader(tester), ['M', 'T', 'W', 'T', 'F', 'S', 'S']);
    });

    testWidgets("Sunday, the server's default, keeps the German Monday", (
      tester,
    ) async {
      await openDateTime(
        tester,
        display: const DisplaySettings(),
        locale: const Locale('de'),
      );

      expect(firstDayOfWeekInPicker(tester), 1);
      expect(weekdayHeader(tester), ['M', 'D', 'M', 'D', 'F', 'S', 'S']);
    });

    testWidgets('Saturday in German', (tester) async {
      await openDateTime(
        tester,
        display: const DisplaySettings(weekStart: 6),
        locale: const Locale('de'),
      );

      expect(firstDayOfWeekInPicker(tester), 6);
      expect(weekdayHeader(tester), ['S', 'S', 'M', 'D', 'M', 'D', 'F']);
      // The rest of the dialog stays German.
      expect(find.text('Abbrechen'), findsOneWidget);
    });

    testWidgets("Upcoming's range picker starts the week alike", (
      tester,
    ) async {
      await pumpOpener(
        tester,
        locale: const Locale('en'),
        onOpen: (context) => unawaited(
          pickDayRange(
            context,
            first: now,
            last: now,
            now: now,
            firstDayOfWeekIndex: 3,
          ),
        ),
      );

      expect(firstDayOfWeekInPicker(tester), 3);
      expect(weekdayHeader(tester).first, 'W');
    });
  });

  group("the device's region in the Material date picker", () {
    Future<DateTime? Function()> openDatePicker(
      WidgetTester tester, {
      required Locale locale,
      DisplaySettings display = const DisplaySettings(),
    }) async {
      DateTime? picked;
      await pumpOpener(
        tester,
        locale: locale,
        onOpen: (context) async => picked = await pickDateTime(
          context,
          current: DateTime(2026, 10, 19, 9, 30),
          clock: () => now,
          display: display,
        ),
      );
      return () => picked;
    }

    MaterialLocalizations dialogTexts(WidgetTester tester) =>
        MaterialLocalizations.of(tester.element(find.byType(DatePickerDialog)));

    Future<void> switchToInput(WidgetTester tester) async {
      await tester.tap(
        find.byTooltip(dialogTexts(tester).inputDateModeButtonLabel),
      );
      await tester.pumpAndSettle();
    }

    /// Confirms [typed], and the time picker after it if it opens.
    Future<void> typeDate(WidgetTester tester, String typed) async {
      final ok = dialogTexts(tester).okButtonLabel;
      await tester.enterText(find.byType(TextField), typed);
      await tester.tap(find.text(ok));
      await tester.pumpAndSettle();
      if (find.byType(TimePickerDialog).evaluate().isNotEmpty) {
        await tester.tap(find.text(ok));
        await tester.pumpAndSettle();
      }
    }

    testWidgets('a British device types the day first and starts the week '
        'on Monday', (tester) async {
      final picked = await openDatePicker(
        tester,
        locale: const Locale('en', 'GB'),
      );

      expect(firstDayOfWeekInPicker(tester), 1);
      expect(weekdayHeader(tester), ['M', 'T', 'W', 'T', 'F', 'S', 'S']);

      await switchToInput(tester);
      expect(find.text('dd/mm/yyyy'), findsOneWidget);
      await typeDate(tester, '13/10/2026');

      expect(picked(), DateTime(2026, 10, 13, 9, 30));
    });

    testWidgets("the account's week start and clock still win, and the "
        'British input still takes the day first', (tester) async {
      final picked = await openDatePicker(
        tester,
        locale: const Locale('en', 'GB'),
        display: const DisplaySettings(
          weekStart: 3,
          timeFormat: TimeFormat.twelveHour,
        ),
      );

      expect(firstDayOfWeekInPicker(tester), 3);

      await switchToInput(tester);
      expect(find.text('dd/mm/yyyy'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '13/10/2026');
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(find.text('AM'), findsOneWidget);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();

      expect(picked(), DateTime(2026, 10, 13, 9, 30));
    });

    testWidgets('a US device keeps the month first and Sunday', (tester) async {
      final picked = await openDatePicker(
        tester,
        locale: const Locale('en', 'US'),
      );

      expect(firstDayOfWeekInPicker(tester), 0);

      await switchToInput(tester);
      expect(find.text('mm/dd/yyyy'), findsOneWidget);
      await typeDate(tester, '13/10/2026');
      expect(find.text('Invalid format.'), findsOneWidget);
      await typeDate(tester, '10/13/2026');

      expect(picked(), DateTime(2026, 10, 13, 9, 30));
    });

    testWidgets('a Swiss device keeps the German picker', (tester) async {
      await openDateTime(
        tester,
        display: const DisplaySettings(weekStart: 6),
        locale: const Locale('de', 'CH'),
      );

      expect(firstDayOfWeekInPicker(tester), 6);
      expect(find.text('Abbrechen'), findsOneWidget);
      expect(find.text('ABBRECHEN'), findsNothing);
    });
  });

  group('the clock of the Material time picker', () {
    Future<void> toTimePicker(WidgetTester tester) async {
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(find.byType(TimePickerDialog), findsOneWidget);
    }

    testWidgets('12 hours in German', (tester) async {
      await openDateTime(
        tester,
        display: const DisplaySettings(timeFormat: TimeFormat.twelveHour),
        locale: const Locale('de'),
      );
      await toTimePicker(tester);

      expect(find.text('AM'), findsOneWidget);
      expect(find.text('PM'), findsOneWidget);
      expect(find.text('9'), findsWidgets);
    });

    testWidgets('24 hours in English', (tester) async {
      await openDateTime(
        tester,
        display: const DisplaySettings(timeFormat: TimeFormat.twentyFourHour),
      );
      await toTimePicker(tester);

      expect(find.text('AM'), findsNothing);
      expect(find.text('PM'), findsNothing);
      expect(find.text('09'), findsWidgets);
    });

    testWidgets("never set, the locale's clock", (tester) async {
      await openDateTime(tester, display: const DisplaySettings());
      await toTimePicker(tester);

      expect(find.text('AM'), findsOneWidget);
    });

    for (final (locale, name) in [
      (const Locale('en', 'GB'), 'British'),
      (const Locale('de', 'DE'), 'German'),
    ]) {
      for (final (device24Hour, account, amPm) in [
        (false, null, findsOneWidget),
        (true, null, findsNothing),
        (false, TimeFormat.twentyFourHour, findsNothing),
        (true, TimeFormat.twelveHour, findsOneWidget),
      ]) {
        testWidgets('on a $name device with the 24-hour switch '
            "${device24Hour ? 'on' : 'off'}, "
            "${account?.name ?? 'never set'}", (tester) async {
          await openDateTime(
            tester,
            display: DisplaySettings(timeFormat: account),
            locale: locale,
            device24Hour: device24Hour,
          );
          await toTimePicker(tester);

          expect(find.text('AM'), amPm);
        });
      }
    }

    testWidgets('picking in 12 hours returns the right instant', (
      tester,
    ) async {
      DateTime? picked;
      await pumpOpener(
        tester,
        locale: const Locale('de'),
        onOpen: (context) async => picked = await pickDateTime(
          context,
          current: DateTime(2026, 10, 19, 9, 30),
          clock: () => now,
          display: const DisplaySettings(timeFormat: TimeFormat.twelveHour),
        ),
      );
      await toTimePicker(tester);
      await tester.tap(find.text('PM'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();

      expect(picked, DateTime(2026, 10, 19, 21, 30));
    });
  });

  /// Done on the date wheel, in whatever language, opens the time wheel.
  Future<void> toTimeWheel(WidgetTester tester) async {
    await tester.tap(find.byType(CupertinoButton).last);
    await tester.pumpAndSettle();
    expect(
      tester.widget<CupertinoDatePicker>(find.byType(CupertinoDatePicker)).mode,
      CupertinoDatePickerMode.time,
    );
  }

  testWidgets('the Cupertino wheel follows the time format, else the device', (
    tester,
  ) async {
    Future<bool> wheelUses24Hours(
      DisplaySettings display, {
      Locale locale = const Locale('en'),
    }) async {
      await openDateTime(tester, display: display, locale: locale);
      await toTimeWheel(tester);
      final uses24Hours = tester
          .widget<CupertinoDatePicker>(find.byType(CupertinoDatePicker))
          .use24hFormat;
      await tester.tap(find.byType(CupertinoButton).first);
      await tester.pumpAndSettle();
      return uses24Hours;
    }

    expect(
      await wheelUses24Hours(
        const DisplaySettings(timeFormat: TimeFormat.twentyFourHour),
      ),
      isTrue,
    );
    expect(
      await wheelUses24Hours(
        const DisplaySettings(timeFormat: TimeFormat.twelveHour),
        locale: const Locale('de'),
      ),
      isFalse,
    );
    expect(await wheelUses24Hours(const DisplaySettings()), isFalse);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets(
    "without a time format the wheel follows the device's 24-hour switch",
    (tester) async {
      await openDateTime(
        tester,
        display: const DisplaySettings(),
        device24Hour: true,
      );
      await toTimeWheel(tester);

      expect(
        tester
            .widget<CupertinoDatePicker>(find.byType(CupertinoDatePicker))
            .use24hFormat,
        isTrue,
      );
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  testWidgets("the edit page's pickers take the account's settings", (
    tester,
  ) async {
    final data = SyncFakes(now: now)
      ..projects.all = [sampleProject(id: 1, title: 'Work')]
      ..tasks.all = [sampleTask(id: 1, title: 'Plan')]
      ..shared.settings = const UserSettings(
        weekStart: 5,
        timeFormat: TimeFormat.twentyFourHour,
      );
    await openEditPageWith(tester, data: data, taskId: 1, now: now);

    await tapVisible(tester, find.text(en.newTaskPickDate).first);
    expect(firstDayOfWeekInPicker(tester), 5);
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(find.text('AM'), findsNothing);
  });

  testWidgets('every shipped language keeps the week start and the clock '
      'the user picked, and its own texts in a region', (tester) async {
    for (final locale in [
      ...shippedLocales,
      for (final shipped in shippedLocales) Locale(shipped.languageCode, 'CH'),
    ]) {
      late MaterialLocalizations picker;
      late Locale shown;
      await tester.pumpWidget(
        MaterialApp(
          locale: locale,
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: appSupportedLocales,
          localeListResolutionCallback: appLocaleResolution,
          home: Builder(
            builder: (context) =>
                pickerFormatsBuilder(
                  firstDayOfWeekIndex: 3,
                  use24HourFormat: false,
                )(
                  context,
                  Builder(
                    builder: (context) {
                      picker = MaterialLocalizations.of(context);
                      shown = Localizations.localeOf(context);
                      return const SizedBox.shrink();
                    },
                  ),
                ),
          ),
        ),
      );
      final material = await GlobalMaterialLocalizations.delegate.load(
        Locale(locale.languageCode),
      );

      expect(shown, locale);
      expect(picker.firstDayOfWeekIndex, 3, reason: '$locale');
      expect(
        picker.timeOfDayFormat(),
        TimeOfDayFormat.h_colon_mm_space_a,
        reason: '$locale',
      );
      expect(
        picker.cancelButtonLabel,
        material.cancelButtonLabel,
        reason: '$locale',
      );
    }
  });
}
