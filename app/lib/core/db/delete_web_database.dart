import 'package:drift/wasm.dart';

Future<void> deleteWebDatabase(String name) async {
  final storage = await WasmDatabase.probe(
    databaseName: name,
    sqlite3Uri: Uri.base.resolve('sqlite3.wasm'),
    driftWorkerUri: Uri.base.resolve('drift_worker.js'),
  );
  for (final database in storage.existingDatabases) {
    if (database.$2 == name) await storage.deleteDatabase(database);
  }
}
