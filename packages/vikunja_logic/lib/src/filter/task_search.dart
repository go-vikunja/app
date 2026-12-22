import 'package:vikunja_logic/src/filter/filterable_task.dart';
import 'package:vikunja_logic/src/filter/go_values.dart';
import 'package:vikunja_logic/src/filter/sql_text.dart';

/// The server's `s`/`q` search without ParadeDB: the search (trimmed) is a
/// substring of the title or the stored description, ignoring ASCII case,
/// with `%` and `_` as wildcards; the first `#12` in it also matches index
/// 12 in any project. With `findsPlainNumbers`, as from Vikunja 2.9, a
/// search that is only a number also matches the tasks with that index or
/// id. An empty search matches everything.
final class TaskSearchMatcher {
  new(String search, {bool findsPlainNumbers = true})
    : this._trimmed(goTrimSpace(search), findsPlainNumbers);

  new _trimmed(String text, bool findsPlainNumbers)
    : _pattern = text.isEmpty ? null : ContainsPattern(text),
      _index = _numberOf(
        _indexReference.firstMatch(text)?[1] ?? (findsPlainNumbers ? text : ''),
      ),
      _id = findsPlainNumbers ? _numberOf(text) : null;

  final ContainsPattern? _pattern;
  final int? _index;
  final int? _id;

  bool matches(FilterableTask task) {
    final pattern = _pattern;
    if (pattern == null) return true;
    return pattern.matches(task.title) ||
        pattern.matches(task.description) ||
        task.index == _index ||
        task.id == _id;
  }
}

final _indexReference = RegExp('#([0-9]+)');
final _digits = RegExp(r'^[0-9]+$');

int? _numberOf(String text) {
  final number = _digits.hasMatch(text) ? goParseInt(text) : null;
  return number != null && number > 0 ? number : null;
}
