final class ProcessLockTimeout implements Exception {
  const new(this.name);

  final String name;

  @override
  String toString() => 'Could not acquire process lock $name';
}
