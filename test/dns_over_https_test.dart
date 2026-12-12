// Talks to the real Cloudflare and Google resolvers, so it needs a network connection.
@TestOn('vm')
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ink/platform/platform_io.dart';

void main() {
  for (final provider in ['cloudflare', 'google']) {
    test('$provider answers over HTTPS', () async {
      final addrs = await checkDnsOverHttps(provider, 'example.com');
      expect(addrs, isNotEmpty);
    });

    test('requests go through $provider DoH', () async {
      final http = createHttp();
      setDnsOverHttps(provider);
      final r = await http.get('https://www.wikipedia.org/');
      expect(r.status, 200);
      final redirected = await http.get('http://wikipedia.org/');
      expect(redirected.status, 200);
      setDnsOverHttps('system');
    });
  }

  test('system DNS still works when off', () async {
    setDnsOverHttps('system');
    final r = await createHttp().get('https://www.wikipedia.org/');
    expect(r.status, 200);
  });
}
