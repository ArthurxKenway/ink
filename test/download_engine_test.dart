import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink/core/models.dart';
import 'package:ink/downloads/downloads_drawer.dart';
import 'package:ink/downloads/incoming_link.dart';
import 'package:ink/downloads/local_download_engine.dart';
import 'package:ink/downloads/site_rules.dart';
import 'package:ink/platform/contracts.dart';

/// Answers aria2 JSON-RPC calls from a table of method -> result.
class _FakeRpc extends InkHttpClient {
  _FakeRpc(this.results);
  final Map<String, Object?> results;
  final calls = <Map<String, dynamic>>[];

  @override
  Future<InkResponse> send(InkRequest r) async {
    final j = jsonDecode(utf8.decode(r.body!)) as Map<String, dynamic>;
    calls.add(j);
    final m = j['method'] as String;
    final body = results.containsKey(m)
        ? {'jsonrpc': '2.0', 'id': j['id'], 'result': results[m]}
        : {
            'jsonrpc': '2.0',
            'id': j['id'],
            'error': {'code': 1, 'message': 'GID not found'}
          };
    return InkResponse(status: 200, url: r.url, headers: const {}, bytes: Uint8List.fromList(utf8.encode(jsonEncode(body))));
  }
}

Map<String, dynamic> _dl(String gid, String status, {int total = 0, int done = 0, int speed = 0, List<String> files = const [], Map? bt, List<String>? followedBy}) => {
      'gid': gid,
      'status': status,
      'totalLength': '$total',
      'completedLength': '$done',
      'downloadSpeed': '$speed',
      'dir': 'C:/Downloads/Ink',
      'files': [
        for (final f in files)
          {
            'path': f,
            'uris': [
              {'uri': 'https://files.test/$f'}
            ]
          }
      ],
      'bittorrent': ?bt,
      'followedBy': ?followedBy,
    };

void main() {
  test('download items: progress, speed, time left, names', () {
    final d = DownloadItem.fromJson(_dl('1', 'active', total: 1000, done: 250, speed: 50, files: ['C:/Downloads/Ink/debian.iso']));
    expect(d.progress, .25);
    expect(d.eta, const Duration(seconds: 15));
    expect(d.name, 'debian.iso');
    expect(d.mainPath, 'C:/Downloads/Ink/debian.iso');

    final t = DownloadItem.fromJson(_dl('2', 'complete', total: 10, done: 10, files: ['C:/Downloads/Ink/Game/setup.exe', 'C:/Downloads/Ink/Game/data.bin'], bt: {
      'info': {'name': 'Game'}
    }));
    expect(t.name, 'Game');
    expect(t.torrent, isTrue);
    expect(t.mainPath, 'C:/Downloads/Ink/Game');
    expect(DownloadRow.gamesLike(t), isTrue);

    final err = DownloadItem.fromJson({..._dl('3', 'error'), 'errorMessage': 'Not found'});
    expect(err.error, 'Not found');
    expect(sizeLabel(1536 * 1024), '1.5 MB');
    expect(etaLabel(const Duration(minutes: 75)), '1 h 15 min');
  });

  test('RPC: secret on every call, add/pause/resume/remove, magnet steps hidden', () async {
    final rpc = _FakeRpc({
      'aria2.addUri': 'g1',
      'aria2.pause': 'g1',
      'aria2.unpause': 'g1',
      'aria2.forceRemove': 'g1',
      'aria2.removeDownloadResult': 'OK',
      'aria2.tellActive': [
        _dl('g1', 'active', total: 100, done: 10, files: ['C:/Downloads/Ink/a.iso'])
      ],
      'aria2.tellWaiting': <Object>[],
      'aria2.tellStopped': [
        _dl('meta', 'complete', bt: {}, followedBy: ['g9']),
        _dl('g2', 'complete', total: 5, done: 5, files: ['C:/Downloads/Ink/b.zip']),
      ],
    });
    final e = LocalDownloadEngine(rpc, secret: 's3cret');

    await expectLater(e.addDownload('ftp:/nope', 'C:/x'), throwsA(isA<InkException>()));
    expect(await e.addDownload(' https://files.test/a.iso ', 'C:/Downloads/Ink'), 'g1');
    final add = rpc.calls.last;
    expect(add['method'], 'aria2.addUri');
    expect(add['params'], [
      'token:s3cret',
      ['https://files.test/a.iso'],
      {'dir': 'C:/Downloads/Ink'}
    ]);
    expect(await e.addDownload('magnet:?xt=urn:btih:${'a' * 40}', 'C:/d'), 'g1');

    await e.pause('g1');
    expect(rpc.calls.last['method'], 'aria2.pause');
    await e.resume('g1');
    expect(rpc.calls.last['method'], 'aria2.unpause');

    final items = await e.refresh();
    expect(items.map((i) => i.gid), ['g1', 'g2']); // the magnet's metadata step is hidden
    expect(rpc.calls.every((c) => (c['params'] as List).first == 'token:s3cret'), isTrue);

    final seen = expectLater(e.updates, emits(hasLength(2)));
    await e.refresh();
    await seen;

    await e.remove('g1'); // running: cancelled, then cleared
    final methods = rpc.calls.reversed.take(5).map((c) => c['method']).toList();
    expect(methods, containsAll(['aria2.forceRemove', 'aria2.removeDownloadResult']));
  });

  test('engine reports missing when aria2c is not bundled', () async {
    final e = LocalDownloadEngine(_FakeRpc({}));
    await e.start(dir: 'C:/Downloads/Ink');
    expect(e.state, DownloadEngineState.missing);
  });

  test('site rules: subdomains, most specific wins, headers reach aria2', () async {
    final rules = [
      SiteRule(host: 'example.org', referer: 'https://example.org/'),
      SiteRule(host: 'cdn.example.org', userAgent: browserUserAgent),
    ];
    expect(ruleFor('https://dl.example.org/a.zip', rules)!.host, 'example.org');
    expect(ruleFor('https://x.cdn.example.org/a.zip', rules)!.host, 'cdn.example.org');
    expect(ruleFor('https://notexample.org/a.zip', rules), isNull);
    expect(SiteRule.hostOf('https://www.Example.org/path'), 'example.org');
    expect(SiteRule.hostOf('files.example.org'), 'files.example.org');

    final rpc = _FakeRpc({'aria2.addUri': 'g1', 'aria2.tellActive': <Object>[], 'aria2.tellWaiting': <Object>[], 'aria2.tellStopped': <Object>[]});
    final e = LocalDownloadEngine(rpc, secret: 's', rules: () => rules);
    await e.addDownload('https://dl.example.org/a.zip', 'C:/d');
    expect((rpc.calls.firstWhere((c) => c['method'] == 'aria2.addUri')['params'] as List)[2], {'dir': 'C:/d', 'referer': 'https://example.org/'});
    rpc.calls.clear();
    await e.addDownload('https://dl.example.org/a.zip', 'C:/d', referer: 'https://other.test/', userAgent: 'Agent/1');
    expect((rpc.calls.firstWhere((c) => c['method'] == 'aria2.addUri')['params'] as List)[2], {'dir': 'C:/d', 'referer': 'https://other.test/', 'user-agent': 'Agent/1'});
  });

  test('links Ink is opened with', () {
    const m = 'magnet:?xt=urn:btih:0123456789abcdef0123456789abcdef01234567&dn=x';
    expect(parseIncomingLink(m), m);
    expect(parseIncomingLink('ink://download?url=${Uri.encodeQueryComponent('https://files.test/a b.zip')}'), 'https://files.test/a b.zip');
    expect(parseIncomingLink('ink://download?url=${Uri.encodeQueryComponent(m)}'), m);
    expect(parseIncomingLink('ink://download?url=file:///C:/Windows/x'), isNull);
    expect(parseIncomingLink('ink://settings'), isNull);
    expect(parseIncomingLink('--flag'), isNull);
  });
}
