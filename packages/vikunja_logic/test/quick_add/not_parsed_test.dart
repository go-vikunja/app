import 'package:flutter_test/flutter_test.dart';
import 'package:vikunja_logic/vikunja_logic.dart';

import 'parse_helpers.dart';

void main() {
  group('partial keywords in words are no dates (the web list)', () {
    for (final text in [
      'renewed',
      'github',
      'fix monitor stand',
      'order wedding cake',
      'investigate thumping noise',
      'iron frilly napkins',
      'take photo of saturn',
      'fix sunglasses',
      'monitor blood pressure',
      'Monitor blood pressure',
      'buy almonds',
      'Renovation',
      'Remark',
      'Renovation - 2nd Floor Bath',
      'Remark - 13th floor',
      '13th floor - remark',
    ]) {
      test('$text at the beginning', () {
        expect(
          parse('$text dolor sit amet'),
          ParsedTaskText(text: '$text dolor sit amet'),
        );
      });

      test('$text at the end', () {
        expect(
          parse('Lorem Ipsum $text'),
          ParsedTaskText(text: 'Lorem Ipsum $text'),
        );
      });

      test('$text in the middle', () {
        expect(
          parse('Lorem Ipsum $text dolor'),
          ParsedTaskText(text: 'Lorem Ipsum $text dolor'),
        );
      });

      test('$text alone', () {
        expect(parse(text), ParsedTaskText(text: text));
      });
    }
  });

  group('dates in the middle of the text', () {
    for (final text in [
      'The 9/11 Report',
      'The 01/02 Report',
      'a]7/8 debate',
    ]) {
      test(text, () {
        expect(parse(text), ParsedTaskText(text: text));
      });
    }

    test('a dot-separated date', () {
      expect(
        parse('The 1.2 formula'),
        const ParsedTaskText(text: 'The 1.2 formula'),
      );
    });
  });

  test('numbers without spaces around them', () {
    expect(
      parse('Lorem Ispum v1.1.1'),
      const ParsedTaskText(text: 'Lorem Ispum v1.1.1'),
    );
  });

  test('dates in urls', () {
    const text = 'https://some-url.org/blog/2019/1/233526-some-more-text';
    expect(parse(text), const ParsedTaskText(text: text));
  });

  group('QA-5: day-and-month dates need whole words', () {
    for (final text in [
      'buy 12 decorations',
      'buy 12 decorations for the party',
      'Run my 13th marathon',
      'Party 3rd juneteenth',
      'Pay the 2nd novelist',
      'Send sep 17th tasks',
      'Meet 2 mayors',
      'Clean jun 30th room',
      'Order 5 marchers',
      'Fix dec 123',
    ]) {
      test(text, () {
        expect(parse(text), ParsedTaskText(text: text));
      });
    }

    test('`12 dec` and `dec 12` still parse', () {
      final now = DateTime(2021, 6, 24, 12);
      final before = parse('buy 12 dec', now: now);
      expect(before.text, 'buy');
      expect(before.date, DateTime(2021, 12, 12, 12));
      final after = parse('buy dec 12', now: now);
      expect(after.text, 'buy');
      expect(after.date, DateTime(2021, 12, 12, 12));
      expect(parse('buy 12 dec, quick', now: now).text, 'buy, quick');
    });

    test('QA-6: a day no month has stays text (the web drops it)', () {
      for (final text in ['x dec 45', 'x 0 oct', 'x jan 0', '45 nov']) {
        expect(parse(text), ParsedTaskText(text: text), reason: text);
      }
    });
  });

  group('QA-3, QA-5, QA-6: a letter of any alphabet continues the word '
      '(the web stops at the first one outside A to Z)', () {
    for (final text in [
      'Reunião 3 março',
      '5 mayúsculas',
      '2 junções',
      'Feira mar 3ã',
      'Comprar 5th março',
      'x 5 may\u0301',
      'Ver todayú',
      'x tomorrowç',
      'x tonightã',
      'x in 2 daysç',
      'x in a weekú',
      'x in 3 hourã',
    ]) {
      test(text, () {
        expect(parse(text), ParsedTaskText(text: text));
      });
    }

    test('after a word with such letters a date still counts', () {
      final now = DateTime(2021, 6, 24, 12);
      final month = parse('Reunião 3 mar', now: now);
      expect(month.text, 'Reunião');
      expect(month.date, DateTime(2022, 3, 3, 12));
      final keyword = parse('Café tomorrow', now: now);
      expect(keyword.text, 'Café');
      expect(keyword.date, DateTime(2021, 6, 25, 12));
    });
  });

  group('QA-6: the in rule needs whole words', () {
    test('within 2 days', () {
      // Before 2.8.0 the web gave 2021-6-26 and the text "Reply with".
      expect(
        parse('Reply within 2 days'),
        const ParsedTaskText(text: 'Reply within 2 days'),
      );
    });

    test('in 2 daysx', () {
      expect(parse('x in 2 daysx'), const ParsedTaskText(text: 'x in 2 daysx'));
    });

    test('one space between the words', () {
      expect(parse('x in  2 days').date, isNull);
      expect(parse('x in  two days').date, isNull);
      expect(parse('x in 2days').date, isNull);
      expect(parse('x in aweek').date, isNull);
    });

    test('the unit is a whole word', () {
      for (final text in [
        'Book the cabin in two weekends',
        'Buy in an hourglass',
        'x in 3 minutesx',
        'x in a yearbook',
      ]) {
        expect(parse(text), ParsedTaskText(text: text), reason: text);
      }
    });

    test('in ends a longer word', () {
      for (final text in ['Clean the cabin 3 days', 'Fix the bin a week']) {
        expect(parse(text), ParsedTaskText(text: text), reason: text);
      }
    });

    test('an apostrophe after the unit (the web wants a space)', () {
      for (final text in [
        "All in a day's work",
        "Finish in 2 days' time",
        'Done in a day’s time',
        'Ship in two weeks’',
      ]) {
        expect(parse(text), ParsedTaskText(text: text), reason: text);
      }
    });
  });

  group('amounts the in rule does not know', () {
    for (final text in [
      'x in thirteen days',
      'x in a few days',
      'x in another day',
      'x in twenty minutes',
      'x in 1.5 hours',
      'x in -2 days',
    ]) {
      test(text, () => expect(parse(text).date, isNull));
    }
  });

  group('an in date after the year 9999 (the server refuses it)', () {
    for (final text in [
      'Time capsule in 9000 years',
      'x in 8000 years',
      'x in 7979 years',
      'x in 100000 years',
      'x in 100000 months',
      'x in 95743 months',
    ]) {
      test(text, () => expect(parse(text), ParsedTaskText(text: text)));
    }

    test('a time after it still counts, as for too large amounts', () {
      final result = parse('x in 8000 years at 5pm');
      expect(result.text, 'x in 8000 years');
      expect(result.date, DateTime(2021, 6, 24, 17));
    });
  });

  group("QA-21: a repeat over the server's 10 years (it refuses the task)", () {
    for (final (text, repeat) in [
      ('x every 87601 hours', 'every 87601 hours'),
      ('x every 3651 days', 'every 3651 days'),
      ('x every 522 weeks', 'every 522 weeks'),
      ('x every 122 months', 'every 122 months'),
      ('Renew passport every 11 years', 'every 11 years'),
      ('x Each Twelve Years', 'Each Twelve Years'),
      ('x every 100000 years', 'every 100000 years'),
      ('x every 100001 hours', 'every 100001 hours'),
      ('x every 99999999999999999999 days', 'every 99999999999999999999 days'),
      ('x every 11 years.', 'every 11 years'),
      ('Every 11 years: renew', 'Every 11 years'),
    ]) {
      test(text, () {
        expect(
          parse(text),
          ParsedTaskText(text: text, tooLongRepeatPhrase: repeat),
        );
      });
    }

    test("it is the line's repeat, so a later one stays text too", () {
      expect(
        parse('x every 4000 days daily'),
        const ParsedTaskText(
          text: 'x every 4000 days daily',
          tooLongRepeatPhrase: 'every 4000 days',
        ),
      );
    });

    test('ending at a space, it keeps one before punctuation as text too', () {
      for (final (text, repeat) in [
        ('Water plants daily. Renew passport every 11 years', 'every 11 years'),
        ('x every 4000 days daily.', 'every 4000 days'),
      ]) {
        expect(
          parse(text),
          ParsedTaskText(text: text, tooLongRepeatPhrase: repeat),
          reason: text,
        );
      }
    });

    test('before punctuation, it gives way to a phrase ending at a space', () {
      for (final (text, rest) in [
        (
          'Renew passport every 11 years. Water plants daily',
          'Renew passport every 11 years. Water plants',
        ),
        ('x every 11 years: renew daily', 'x every 11 years: renew'),
      ]) {
        final result = parse(text);
        expect(result.text, rest, reason: text);
        expect(
          result.repeats,
          const QuickAddRepeat(amount: 1, unit: QuickAddRepeatUnit.days),
          reason: text,
        );
        expect(result.repeatPhrase, 'daily', reason: text);
        expect(result.tooLongRepeatPhrase, isNull, reason: text);
      }
    });

    test('the other parts still count', () {
      final result = parse('Renew passport every 11 years tomorrow *admin !2');
      expect(result.text, 'Renew passport every 11 years');
      expect(result.date, DateTime(2021, 6, 25, 12));
      expect(result.labels, ['admin']);
      expect(result.priority, 2);
      expect(result.repeats, isNull);
      expect(result.repeatPhrase, isNull);
      expect(result.tooLongRepeatPhrase, 'every 11 years');
    });
  });

  test('a bare 5pm without at is no time', () {
    expect(parse('call 5pm').date, isNull);
  });

  test('a time at the very start has no space before at', () {
    expect(parse('at 15:00 call'), const ParsedTaskText(text: 'at 15:00 call'));
  });

  test('@15:00 without a space is an assignee', () {
    final result = parse('x @15:00');
    expect(result.date, isNull);
    expect(result.assignees, ['15:00']);
  });

  test('a non-breaking space is no space', () {
    expect(parse('x today').date, isNull);
  });
}
