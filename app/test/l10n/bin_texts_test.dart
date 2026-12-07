import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../helpers/pump_app.dart';

void main() {
  test('English says "forever" for what the trash deletes, never '
      '"for good"', () {
    final english = jsonDecode(
      File('lib/l10n/arb/app_en.arb').readAsStringSync(),
    ) as Map<String, Object?>;
    final forGood = [
      for (final MapEntry(:key, :value) in english.entries)
        if (!key.startsWith('@') && (value! as String).contains('for good'))
          key,
    ];

    expect(forGood, isEmpty);
  });

  test('outside the trash a task that cannot be opened no longer exists or '
      'is no longer on this device, in full sentences', () {
    expect(en.taskOpenNotFound, 'This task no longer exists.');
    expect(en.taskEditGoneBody, 'This task is no longer on this device.');
    expect(en.inboxProjectNotLocal, 'This project is not on this device.');
    for (final text in [
      en.taskOpenInTrash,
      en.taskOpenProjectInTrash,
      en.taskOpenForbidden,
      en.taskOpenOffline,
      en.taskOpenFailed,
    ]) {
      expect(text, endsWith('.'));
    }
  });

  test('the restore paragraph of a project delete names the project, since '
      'it can follow the default-project paragraph', () {
    expect(en.projectTrashRestorable, startsWith('The project '));
    expect(de.projectTrashRestorable, contains(' das Projekt '));
  });
}
