import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ink/browser/unblock_proxy_io.dart';
import 'package:ink/core/services.dart';
import 'package:ink/core/store.dart';
import 'package:ink/platform/platform.dart';

class _Kv implements KvBackend {
  @override
  String? get location => null;
  @override
  Future<String?> read(String name) async => null;
  @override
  Future<void> write(String name, String content) async {}
  @override
  Future<void> delete(String name) async {}
  @override
  Future<List<String>> list(String prefix) async => [];
}

/// How the bytes sent into a CONNECT tunnel arrive at the far end.
Future<List<int>> _tunnelReads(bool split) async {
  App.settings.splitTls = split;
  final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final sizes = <int>[];
  final got = Completer<void>();
  var total = 0;
  server.listen((s) => s.listen((d) {
        sizes.add(d.length);
        total += d.length;
        if (total >= 3000 && !got.isCompleted) got.complete();
      }));
  final port = await UnblockProxy.instance.start();
  final c = await Socket.connect(InternetAddress.loopbackIPv4, port!);
  c.write('CONNECT 127.0.0.1:${server.port} HTTP/1.1\r\nHost: x\r\n\r\n');
  expect(utf8.decode(await c.first), startsWith('HTTP/1.1 200'));
  c.add(Uint8List(3000));
  await c.flush();
  await got.future.timeout(const Duration(seconds: 5));
  c.destroy();
  await server.close();
  return sizes;
}

void main() {
  setUpAll(() {
    HttpOverrides.global = null;
    App.settings = Settings(Store(_Kv()));
  });

  test('CONNECT tunnels: the connection start is split only when switched on', () async {
    final off = await _tunnelReads(false);
    final on = await _tunnelReads(true);
    expect(off.fold<int>(0, (a, b) => a + b), 3000);
    expect(on.fold<int>(0, (a, b) => a + b), 3000);
    expect(on.first, lessThanOrEqualTo(UnblockProxy.chunk));
    expect(on.length, greaterThan(off.length));
  });

  test('Ink’s own requests use the proxy only while split is on', () async {
    final asked = <String>[];
    final proxy = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    proxy.listen((s) => s.listen((d) {
          asked.add(ascii.decode(d).split('\r\n').first);
          s.destroy();
        }));
    final http = createHttp();
    setSplitProxy(proxy.port);
    await expectLater(http.get('https://ink.invalid/plugins.json'), throwsA(anything));
    expect(asked, ['CONNECT ink.invalid:443 HTTP/1.1']);
    setSplitProxy(null);
    await expectLater(http.get('https://ink.invalid/plugins.json'), throwsA(anything));
    expect(asked, hasLength(1));
    await proxy.close();
    HttpOverrides.global = null;
  });

  // INK_LIVE=1 INK_BLOCKED=site,site: opens sites your provider blocks, without and with split.
  test('blocked sites open', () async {
    final http = createHttp();
    for (final site in Platform.environment['INK_BLOCKED']!.split(',')) {
      for (final (dns, split) in [('system', false), ('cloudflare', false), ('system', true), ('cloudflare', true)]) {
        App.settings.splitTls = split;
        setDnsOverHttps(dns);
        setSplitProxy(split ? await UnblockProxy.direct.start() : null);
        final r = await http.get('https://$site/').timeout(const Duration(seconds: 12)).then((r) => 'HTTP ${r.status}', onError: (Object e) => '$e'.split('\n').first);
        // ignore: avoid_print
        print('$site dns=$dns split=$split: $r');
      }
    }
    setSplitProxy(null);
    HttpOverrides.global = null;
  }, skip: Platform.environment['INK_LIVE'] == '1' && Platform.environment['INK_BLOCKED'] != null ? null : 'live');

  test('plain http requests are forwarded in origin form', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((r) {
      r.response
        ..headers.contentType = ContentType.text
        ..write('${r.method} ${r.uri} ${r.headers.value('proxy-connection') ?? '-'}');
      r.response.close();
    });
    final port = await UnblockProxy.instance.start();
    final c = HttpClient()..findProxy = (_) => 'PROXY 127.0.0.1:$port';
    final res = await (await c.getUrl(Uri.parse('http://127.0.0.1:${server.port}/a/b?x=1'))).close();
    expect(await res.transform(utf8.decoder).join(), 'GET /a/b?x=1 -');
    await server.close();
  });

  test('the TLS hello is resent as small records', () {
    final body = List<int>.generate(100, (i) => i);
    final rec = Uint8List.fromList([0x16, 3, 1, 0, 100, ...body, 0x17, 0x17]);
    expect(splitHello(Uint8List.fromList(rec.sublist(0, 50))), isNull, reason: 'still arriving');
    final out = splitHello(rec)!;
    // 32 + 32 + 32 + 4 bytes, each with its own 5-byte header, then the rest as it was.
    expect(out.length, 100 + 4 * 5 + 2);
    expect(out.sublist(0, 5), [0x16, 3, 1, 0, 32]);
    expect(out.sublist(37, 42), [0x16, 3, 1, 0, 32]);
    expect(out.sublist(111, 116), [0x16, 3, 1, 0, 4]);
    final joined = <int>[];
    for (var i = 0; i < out.length - 2;) {
      final n = (out[i + 3] << 8) | out[i + 4];
      joined.addAll(out.sublist(i + 5, i + 5 + n));
      i += 5 + n;
    }
    expect(joined, body);
    expect(out.sublist(out.length - 2), [0x17, 0x17]);
    final notTls = Uint8List.fromList(ascii.encode('GET / HTTP/1.1'));
    expect(splitHello(notTls), same(notTls));
  });
}
