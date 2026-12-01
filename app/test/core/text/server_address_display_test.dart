import 'package:flutter_test/flutter_test.dart';
import 'package:vikunja_mobile/core/text/server_address_display.dart';

void main() {
  group('a server among others', () {
    final http = Uri.parse('http://vikunja.home');
    final https = Uri.parse('https://vikunja.home');

    test('has its scheme beside the same host over the other scheme', () {
      expect(displayServer(http, [http, https]), 'http://vikunja.home');
      expect(displayServer(https, [http, https]), 'https://vikunja.home');
    });

    test('also when that one has another port or path', () {
      final elsewhere = Uri.parse('http://vikunja.home:3456/tasks');

      expect(displayServer(elsewhere, [https]), 'http://vikunja.home:3456');
      expect(displayServer(https, [elsewhere]), 'https://vikunja.home');
    });

    test('is its bare host alone, beside other hosts and beside the same '
        'scheme', () {
      expect(displayServer(http, [http]), 'vikunja.home');
      expect(displayServer(http, const []), 'vikunja.home');
      expect(
        displayServer(http, [Uri.parse('https://tasks.example.org')]),
        'vikunja.home',
      );
      expect(
        displayServer(https, [https, Uri.parse('https://vikunja.home:8443')]),
        'vikunja.home',
      );
    });

    test('keeps an IPv6 host in brackets', () {
      final v6 = Uri.parse('http://[fd00::1]:3456');

      expect(
        displayServer(v6, [Uri.parse('https://[fd00::1]')]),
        'http://[fd00::1]:3456',
      );
      expect(displayServer(v6, [v6]), '[fd00::1]:3456');
    });
  });
}
