import 'dart:async';
import 'dart:io';
import 'dart:ui' show IsolateNameServer;

import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:vikunja_mobile/core/db/account_database_files.dart';
import 'package:vikunja_mobile/core/db/open_account_database.dart';
import 'package:vikunja_mobile/core/logging/diagnostics_log.dart';

const _secret = 'refresh_token=c0ffee42c0ffee42c0ffee42 Garden TITLE-MARKER';

// Run in the database isolate, so top-level: a closure would take the
// test's state with it.
void _failSoon() => Timer(const Duration(milliseconds: 50), _fail);

void _fail() => throw StateError(_secret);

Future<T> Function() _constant<T>(T value) =>
    () async => value;

// A file-backed database in its drift_flutter isolate, as on a device; the
// test binding has the IsolateNameServer the isolate registers with.
void main() {
  const accountId = '0123456789abcdef0123456789abcdef';

  test('an uncaught error of the database isolate is logged by the isolate '
      'that started it, with its stack but not its text, and the '
      'diagnostics log keeps neither', () async {
    final support = Directory.systemTemp.createTempSync('vikunja-db-errors');
    addTearDown(() => support.delete(recursive: true));
    // The isolate the error ended never unregisters.
    final portName = accountDatabasePortName(accountId);
    addTearDown(() {
      IsolateNameServer.removePortNameMapping(portName);
      IsolateNameServer.removePortNameMapping('$portName/control');
    });
    final logged = Completer<LogRecord>();
    final subscription = Logger.root.onRecord.listen((record) {
      if (record.loggerName == 'AccountDatabase' && !logged.isCompleted) {
        logged.complete(record);
      }
    });
    addTearDown(subscription.cancel);

    openAccountDatabase(
      accountId: accountId,
      files: PathProviderAccountDatabaseFiles(
        supportDirectory: _constant(support),
      ),
      tempDirectoryPath: _constant(support.path),
      inDatabaseIsolate: _failSoon,
    );
    final record = await logged.future.timeout(const Duration(seconds: 10));

    expect(record.level, Level.SEVERE);
    expect(
      record.message,
      'Uncaught error in the database isolate of account $accountId',
    );
    expect(record.error, isNull);
    expect('${record.stackTrace}', contains('_fail'));
    expect('${record.stackTrace}', isNot(contains('TITLE-MARKER')));
    final kept = DiagnosticsEntry.capture(record, part: 'app');
    expect(kept.error, isNull);
    expect('${kept.toJson()}', isNot(contains('TITLE-MARKER')));
    expect('${kept.toJson()}', isNot(contains('c0ffee42')));
  });
}
