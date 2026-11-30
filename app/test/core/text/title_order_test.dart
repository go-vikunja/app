import 'package:flutter_test/flutter_test.dart';
import 'package:vikunja_mobile/core/text/title_order.dart';

void main() {
  List<String> sorted(List<String> titles) => [...titles]..sort(compareTitles);

  test('letters with accents sort with their base letters, as the web '
      'lists them with localeCompare', () {
    expect(sorted(['Zuhause', 'Übersicht', 'Bugs', 'Ärger', 'Apfel']), [
      'Apfel',
      'Ärger',
      'Bugs',
      'Übersicht',
      'Zuhause',
    ]);
    expect(sorted(['zèbre', 'Été', 'éclair', 'dent']), [
      'dent',
      'éclair',
      'Été',
      'zèbre',
    ]);
  });

  test('ß, æ and œ count as two letters', () {
    expect(sorted(['Strasze', 'Straße', 'Strast']), [
      'Straße',
      'Strast',
      'Strasze',
    ]);
    expect(sorted(['Aeb', 'Æa']), ['Æa', 'Aeb']);
    expect(sorted(['Oez', 'Œuvre']), ['Œuvre', 'Oez']);
  });

  test('a decomposed accent sorts like the composed one', () {
    expect(sorted(['Zoo', 'Übersicht']), ['Übersicht', 'Zoo']);
  });

  test('an accent alone decides after the letters; case alone is equal', () {
    expect(compareTitles('Ubersicht', 'Übersicht'), lessThan(0));
    expect(compareTitles('Übersicht', 'Ubersicht'), greaterThan(0));
    expect(compareTitles('Same', 'same'), 0);
    expect(compareTitles('ÜBER', 'über'), 0);
  });

  test('Romanian ș and ț, with a comma below, sort with s and t', () {
    expect(sorted(['Tara', 'Șanț', 'Sat']), ['Șanț', 'Sat', 'Tara']);
  });

  test('Greek, Vietnamese and ё sort with their base letters too', () {
    expect(sorted(['Ζήτα', 'Έλα', 'Δέκα']), ['Δέκα', 'Έλα', 'Ζήτα']);
    expect(sorted(['Phở', 'Ở nhà', 'Nam']), ['Nam', 'Ở nhà', 'Phở']);
    expect(sorted(['Жук', 'Ёлка', 'Ель']), ['Ёлка', 'Ель', 'Жук']);
  });

  group('foldAccents', () {
    test('drops the accents of Latin letters and writes out æ, œ, ß and '
        'þ', () {
      expect(foldAccents('café'), 'cafe');
      expect(foldAccents('ärger mit öl'), 'arger mit ol');
      expect(foldAccents('straße'), 'strasse');
      expect(foldAccents('œuvre'), 'oeuvre');
      expect(foldAccents('æble'), 'aeble');
      expect(foldAccents('þing'), 'thing');
      expect(foldAccents('șanț'), 'sant');
    });

    test('writes out ſ and the Latin ligatures', () {
      expect(foldAccents('ﬁle ſ ﬀ'), 'file s ff');
    });

    test('drops the accents unaccent drops in Vietnamese, Pinyin and '
        'transliterations', () {
      expect(foldAccents('tiếng việt'), 'tieng viet');
      expect(foldAccents('đường phố'), 'duong pho');
      expect(foldAccents('lǜsè'), 'luse');
      expect(foldAccents('kṛṣṇa'), 'krsna');
    });

    test('drops Greek accents, the polytonic ones and the iota '
        'subscript', () {
      expect(foldAccents('ελληνικά'), 'ελληνικα');
      expect(foldAccents('προϊόν'), 'προιον');
      expect(foldAccents('ΐ ΰ'), 'ι υ');
      expect(foldAccents('ἀρχὴ τῷ'), 'αρχη τω');
    });

    test('writes ё as е but keeps й and the other Cyrillic letters, as '
        'unaccent does', () {
      expect(foldAccents('ёлка'), 'елка');
      expect(foldAccents('йогурт'), 'йогурт');
      expect(foldAccents('їжак ўсё'), 'їжак ўсе');
      expect(foldAccents('ѓ ќ'), 'ѓ ќ');
    });

    test('keeps the letterlike and fullwidth forms and the letters '
        'unaccent folds in one case only', () {
      expect(foldAccents('ℓ ℯ ⅆ ℎ'), 'ℓ ℯ ⅆ ℎ');
      expect(foldAccents('ａｂｃ'), 'ａｂｃ');
      expect(foldAccents('ƕ ƞ ʀ'), 'ƕ ƞ ʀ');
      expect(foldAccents('Ɩ'.toLowerCase()), 'ɩ');
    });

    test('drops a decomposed accent', () {
      expect(foldAccents('cafe\u0301'), 'cafe');
      expect(foldAccents('u\u0308bersicht'), 'ubersicht');
    });

    test('drops only the combining marks unaccent drops', () {
      expect(foldAccents('a\u20dd'), 'a');
      expect(foldAccents('e\u0363'), 'e\u0363');
    });

    test('keeps plain ASCII and the scripts unaccent keeps', () {
      const ascii = 'plain ascii, 12 #3 - PROJ';
      expect(foldAccents(ascii), same(ascii));
      expect(foldAccents('أهلا'), 'أهلا');
      expect(foldAccents('שָׁלוֹם'), 'שָׁלוֹם');
      expect(foldAccents('がっこう'), 'がっこう');
    });
  });
}
