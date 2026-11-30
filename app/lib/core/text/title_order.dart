/// Orders titles by their letters, ignoring case and accents, as the web's
/// `localeCompare` lists them: "Übersicht" among the U's, not after "z".
/// Titles differing only in accents keep a fixed order; titles differing
/// only in case compare equal, for the caller's own tie-break.
int compareTitles(String a, String b) {
  final lowerA = a.toLowerCase();
  final lowerB = b.toLowerCase();
  final byLetters = foldAccents(lowerA).compareTo(foldAccents(lowerB));
  return byLetters != 0 ? byLetters : lowerA.compareTo(lowerB);
}

/// [lower], already lower-cased, without accents as Vikunja 2.8.0's search
/// drops them on PostgreSQL with unaccent: "ärger" becomes "arger",
/// "ἀρχή" "αρχη" and "ёж" "еж", while "й" keeps its breve; æ, œ, ß and þ
/// are written out. Decomposed accents, the combining marks unaccent
/// drops, go too.
String foldAccents(String lower) {
  // The search folds whole descriptions, mostly plain ASCII.
  if (_isAscii(lower)) return lower;
  final buffer = StringBuffer();
  for (final rune in lower.runes) {
    if (_isCombiningMark(rune)) continue;
    final base = _baseOf[rune];
    if (base != null) {
      buffer.write(base);
    } else {
      buffer.writeCharCode(rune);
    }
  }
  return buffer.toString();
}

// No collation in the SDK, and no dependency for one: the Latin, Greek and
// Cyrillic letters PostgreSQL 16's unaccent.rules folds, lower-cased as Dart
// lowers them, but not its letterlike and fullwidth forms (decision log:
// Tasks) nor ƕ, ƞ, ʀ and the capital Ɩ, which it folds in one case only.
// PostgreSQL License and Unicode's data licence; see
// assets/legal/unaccent.md.
const _foldedLetters = {
  "'n": 'ŉ',
  'a': 'àáâãäåāăąǎǟǡǻȁȃȧᴀᶏḁẚạảấầẩẫậắằẳẵặⱥ',
  'aa': 'ꜳ',
  'ae': 'æᴁ',
  'ao': 'ꜵ',
  'au': 'ꜷ',
  'av': 'ꜹꜻ',
  'ay': 'ꜽ',
  'b': 'ƀƃɓʙᴃᵬᶀḃḅḇ',
  'c': 'çćĉċčƈȼɕᴄḉꞒꞓ',
  'd': 'ðďđƌȡɖɗᴅᴆᵭᶁᶑḋḍḏḑḓꝱꝺ',
  'db': 'ȸ',
  'dz': 'ǆǳʣʥ',
  'e': 'èéêëēĕėęěȅȇȩɇɛᴇᶒᶓḕḗḙḛḝẹẻẽếềểễệⱸ',
  'f': 'ƒᵮᶂḟꜰꝼ',
  'ff': 'ﬀ',
  'ffi': 'ﬃ',
  'ffl': 'ﬄ',
  'fi': 'ﬁ',
  'fl': 'ﬂ',
  'g': 'ĝğġģǥǧǵɠɡɢʛᶃḡꞠꞡ',
  'h': 'ĥħȟɦɧʜḣḥḧḩḫẖⱨꞪ',
  'i': 'ìíîïĩīĭįıǐȉȋɨɪᵻᶖḭḯỉị',
  'ij': 'ĳ',
  'j': 'ĵǰȷɉɟʝᴊ',
  'k': 'ķƙǩᴋᶄḱḳḵⱪꝁꝃꝅꞢꞣ',
  'l': 'ĺļľŀłƚȴɫɬɭʟᴌᶅḷḹḻḽⱡꝇꝉꝲ',
  'lj': 'ǉ',
  'll': 'ỻ',
  'ls': 'ʪ',
  'lz': 'ʫ',
  'm': 'ɱᴍᵯᶆḿṁṃꝳ',
  'n': 'ñńņňŋǹȵɲɳɴᵰᶇṅṇṉṋꝴꞐꞑꞤꞥ',
  'nj': 'ǌ',
  'o': 'òóôõöøōŏőơǒǫǭȍȏȫȭȯȱᴏṍṏṑṓọỏốồổỗộớờởỡợⱺꝋꝍ',
  'oe': 'œɶ',
  'oi': 'ƣ',
  'oo': 'ꝏ',
  'p': 'ƥᴘᵱᵽᶈṕṗꝑꝓꝕ',
  'q': 'ĸʠꝗꝙ',
  'qp': 'ȹ',
  'r': 'ŕŗřȑȓɍɼɽɾᵲᵳᶉṙṛṝṟꝵꝶꞦꞧ',
  's': 'śŝşšſșȿʂᵴᶊṡṣṥṧṩẜẝⱾꜱꞨꞩ',
  'ss': 'ß',
  'st': 'ﬅﬆ',
  't': 'ţťŧƫƭțȶʈᴛᵵṫṭṯṱẗⱦꝷꞇ',
  'th': 'þᵺꝥꝧ',
  'ts': 'ʦ',
  'u': 'ùúûüũūŭůűųưǔǖǘǚǜȕȗʉᴜᵾᶙṳṵṷṹṻụủứừửữự',
  'ue': 'ᵫ',
  'v': 'ʋᴠᶌṽṿỽⱱⱴꝟ',
  'vy': 'ꝡ',
  'w': 'ŵᴡẁẃẅẇẉẘⱳ',
  'x': 'ᶍẋẍ',
  'y': 'ýÿŷƴȳɏʏẏẙỳỵỷỹỿ',
  'z': 'źżžƶȥɀʐʑᴢᵶᶎẑẓẕⱬⱿ',
  'α': 'άἀἁἂἃἄἅἆἇὰᾀᾁᾂᾃᾄᾅᾆᾇᾰᾱᾲᾳᾴᾶᾷ',
  'ε': 'έἐἑἒἓἔἕὲ',
  'η': 'ήἠἡἢἣἤἥἦἧὴᾐᾑᾒᾓᾔᾕᾖᾗῂῃῄῆῇ',
  'ι': 'ΐίϊἰἱἲἳἴἵἶἷὶῐῑῒῖῗ',
  'ο': 'όὀὁὂὃὄὅὸ',
  'ρ': 'ῤῥ',
  'υ': 'ΰϋύὐὑὒὓὔὕὖὗὺῠῡῢῦῧ',
  'ω': 'ώὠὡὢὣὤὥὦὧὼᾠᾡᾢᾣᾤᾥᾦᾧῲῳῴῶῷ',
  'е': 'ё',
};

final Map<int, String> _baseOf = {
  for (final MapEntry(key: base, value: letters) in _foldedLetters.entries)
    for (final rune in letters.runes) rune: base,
};

// The marks unaccent.rules drops; it keeps the others, such as Hebrew
// points.
bool _isCombiningMark(int rune) =>
    (rune >= 0x0300 && rune <= 0x0362) ||
    (rune >= 0x20DD && rune <= 0x20E4 && rune != 0x20E1);

bool _isAscii(String text) {
  for (var i = 0; i < text.length; i++) {
    if (text.codeUnitAt(i) >= 0x80) return false;
  }
  return true;
}
