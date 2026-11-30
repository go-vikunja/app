import 'package:flutter_test/flutter_test.dart';
import 'package:vikunja_domain/vikunja_domain.dart';

void main() {
  group('webFrontendBase', () {
    final https = Uri.parse('https://tasks.example.com');
    final http = Uri.parse('http://192.168.1.5:3456');

    test('the frontend the server names, as a directory', () {
      expect(
        webFrontendBase(
          serverRoot: https,
          frontendUrl: Uri.parse('https://web.example.com/app'),
        ).toString(),
        'https://web.example.com/app/',
      );
      expect(
        webFrontendBase(
          serverRoot: http,
          frontendUrl: Uri.parse('http://192.168.1.5:8080/'),
        ).toString(),
        'http://192.168.1.5:8080/',
      );
    });

    test('the server root without a usable frontend', () {
      expect(webFrontendBase(serverRoot: https).toString(), '$https/');
      expect(
        webFrontendBase(
          serverRoot: https,
          frontendUrl: Uri.parse('vikunja://x'),
        ).toString(),
        '$https/',
      );
      expect(
        webFrontendBase(
          serverRoot: http,
          frontendUrl: Uri.parse('/relative'),
        ).toString(),
        '$http/',
      );
    });

    test('never an http frontend for an https server', () {
      expect(
        webFrontendBase(
          serverRoot: https,
          frontendUrl: Uri.parse('http://tasks.example.com/'),
        ).toString(),
        '$https/',
      );
    });
  });
}
