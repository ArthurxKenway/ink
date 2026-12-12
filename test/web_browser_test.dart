import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink/browser/web_address.dart';
import 'package:ink/downloads/local_download_engine.dart';
import 'package:ink/platform/contracts.dart';

class _Rpc extends InkHttpClient {
  final calls = <Map<String, dynamic>>[];
  @override
  Future<InkResponse> send(InkRequest r) async {
    final j = jsonDecode(utf8.decode(r.body!)) as Map<String, dynamic>;
    calls.add(j);
    final result = j['method'] == 'aria2.addUri' ? 'g1' : <Object>[];
    return InkResponse(status: 200, url: r.url, headers: const {}, bytes: Uint8List.fromList(utf8.encode(jsonEncode({'id': j['id'], 'result': result}))));
  }
}

void main() {
  test('address bar: addresses, domains, magnets, searches', () {
    expect(addressToUrl('https://example.org/a?b=1'), 'https://example.org/a?b=1');
    expect(addressToUrl('example.org'), 'https://example.org');
    expect(addressToUrl('archive.org/details/x'), 'https://archive.org/details/x');
    expect(addressToUrl('localhost:8080'), 'https://localhost:8080');
    expect(addressToUrl('magnet:?xt=urn:btih:abc'), 'magnet:?xt=urn:btih:abc');
    expect(addressToUrl('public domain books'), 'https://www.google.com/search?q=public+domain+books');
    expect(addressToUrl('node.js tutorial'), 'https://www.google.com/search?q=node.js+tutorial');
    expect(addressToUrl('  '), 'about:blank');
    expect(bookmarkLabel('', 'https://www.gutenberg.org/x'), 'gutenberg.org');
    expect(bookmarkLabel('Short', 'https://a.test'), 'Short');
  });

  test('browser downloads carry Referer, User-Agent and cookies to aria2', () async {
    final rpc = _Rpc();
    final e = LocalDownloadEngine(rpc, secret: 's');
    await e.addDownload('https://files.test/game.zip', 'C:/d', referer: 'https://files.test/page', userAgent: 'Edg/1', headers: ['Cookie: session=abc']);
    final opts = (rpc.calls.firstWhere((c) => c['method'] == 'aria2.addUri')['params'] as List)[2];
    expect(opts, {
      'dir': 'C:/d',
      'referer': 'https://files.test/page',
      'user-agent': 'Edg/1',
      'header': ['Cookie: session=abc'],
    });
  });
}
