import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

// Raising either level is a decision of its own, never a side effect of a
// Flutter update (decision log: Releases).
void main() {
  final gradle = File('android/app/build.gradle.kts').readAsStringSync();
  final manifests = [
    for (final entry in Directory('android/app/src').listSync(recursive: true))
      if (entry is File && entry.path.endsWith('AndroidManifest.xml'))
        entry.readAsStringSync(),
  ];

  List<String?> values(String name) => [
    for (final match in RegExp(
      '^\\s*$name\\s*=\\s*(.*?)\\s*\$',
      multiLine: true,
    ).allMatches(gradle))
      match[1],
  ];

  // API 37 asks for ACCESS_LOCAL_NETWORK and a Play declaration for servers
  // on the local network.
  test('targetSdk is set explicitly to 36, not taken from Flutter', () {
    expect(values('targetSdk'), ['36']);
    expect(gradle, isNot(contains('targetSdkVersion')));
    expect(manifests, isNotEmpty);
    for (final manifest in manifests) {
      expect(manifest, isNot(contains('targetSdkVersion')));
    }
  });

  // Android 7.0, which the README, the help page and the beta's invitations
  // promise.
  test('minSdk is set explicitly to 24, not taken from Flutter', () {
    expect(values('minSdk'), ['24']);
    expect(gradle, isNot(contains('minSdkVersion')));
    expect(manifests, isNotEmpty);
    for (final manifest in manifests) {
      expect(manifest, isNot(contains('minSdkVersion')));
    }
  });
}
