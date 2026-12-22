/// The [candidates] a typed project identifier [wanted] names: those whose
/// identifier is exactly [wanted], else those equal to it ignoring case
/// (both sides lower-cased, as Go's upper-casing keeps `ß`); never one
/// without an identifier. Vikunja 2.4 to 2.8 store identifiers upper-cased
/// and unique ignoring case, so at most one matches there. From 2.9 a
/// project shared with the user can have the identifier of another one of
/// theirs; the server then means their own, else the oldest. 2.3 keeps them
/// as typed and unique only as typed: `ab` and `AB` can both exist, and `Ab`
/// then names both. A caller that needs one project takes a single match
/// only.
List<T> namedByIdentifier<T>(
  String wanted,
  Iterable<T> candidates, {
  required String Function(T candidate) identifierOf,
}) {
  final exact = [
    for (final candidate in candidates)
      if (identifierOf(candidate) case final identifier
          when identifier.isNotEmpty && identifier == wanted)
        candidate,
  ];
  if (exact.isNotEmpty) return exact;
  final lower = wanted.toLowerCase();
  return [
    for (final candidate in candidates)
      if (identifierOf(candidate) case final identifier
          when identifier.isNotEmpty && identifier.toLowerCase() == lower)
        candidate,
  ];
}
