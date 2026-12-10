import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:watcher/watcher.dart';

Future<void> main(List<String> arguments) async {
  final flutter = await Process.start('flutter', arguments);
  String? appId;
  var requestId = 0;
  var changed = false;

  void reload() {
    if (!changed || appId == null) return;
    changed = false;
    flutter.stdin.writeln(
      jsonEncode([
        {
          'id': ++requestId,
          'method': 'app.restart',
          'params': {'appId': appId, 'fullRestart': false, 'debounce': true},
        },
      ]),
    );
  }

  final libraries = [
    Directory('lib'),
    for (final root in ['../packages', '../plugins'])
      for (final package in Directory(root).listSync().whereType<Directory>())
        if (Directory('${package.path}/lib').existsSync())
          Directory('${package.path}/lib'),
  ];
  final watchers = [
    for (final library in libraries)
      DirectoryWatcher(library.path).events.listen((event) {
        if (event.path.endsWith('.dart') &&
            !event.path.contains('/l10n/generated/')) {
          changed = true;
          reload();
        }
      }),
  ];
  final signals = [
    for (final signal in [ProcessSignal.sigterm, ProcessSignal.sigint])
      signal.watch().listen((_) => flutter.kill(signal)),
  ];

  final errors = stderr.addStream(flutter.stderr);
  try {
    await for (final line
        in flutter.stdout
            .transform(utf8.decoder)
            .transform(const LineSplitter())) {
      if (!line.startsWith('[{')) {
        stdout.writeln(line);
        continue;
      }
      switch (jsonDecode(line)) {
        case [{'event': 'app.start', 'params': {'appId': final String id}}]:
          appId = id;
          reload();
        case [{'params': {'log': final String message}}] ||
            [{'params': {'message': final String message}}] ||
            [{'result': {'message': final String message}}] ||
            [{'error': final String message}]:
          if (message.isNotEmpty) stdout.writeln(message);
      }
    }
    await errors;
    exitCode = await flutter.exitCode;
  } finally {
    for (final subscription in [...watchers, ...signals]) {
      await subscription.cancel();
    }
    await flutter.stdin.close();
  }
}
