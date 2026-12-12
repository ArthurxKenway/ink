import 'dart:convert';

import 'package:flutter/material.dart' hide InkResponse;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink/addons/addon_media.dart';
import 'package:ink/addons/local_stream_engine.dart';
import 'package:ink/addons/stream_picker.dart';
import 'package:ink/addons/stremio_addon_service.dart';
import 'package:ink/core/models.dart';
import 'package:ink/core/services.dart';
import 'package:ink/theme/ink_theme.dart';
import 'package:ink/core/store.dart';
import 'package:ink/platform/contracts.dart';

class _MemKv implements KvBackend {
  final m = <String, String>{};
  @override
  String? get location => null;
  @override
  Future<String?> read(String name) async => m[name];
  @override
  Future<void> write(String name, String content) async => m[name] = content;
  @override
  Future<void> delete(String name) async => m.remove(name);
  @override
  Future<List<String>> list(String prefix) async => m.keys.where((k) => k.startsWith('$prefix/')).toList();
}

/// Answers from a table of URL -> JSON; anything else is a 404.
class _FakeHttp extends InkHttpClient {
  _FakeHttp(this.routes);
  final Map<String, Object> routes;
  final asked = <String>[];
  final bodies = <String>[];

  @override
  Future<InkResponse> send(InkRequest r) async {
    asked.add(r.url);
    if (r.body != null) bodies.add(utf8.decode(r.body!));
    final body = routes[r.url];
    return InkResponse(
      status: body == null ? 404 : 200,
      url: r.url,
      headers: const {'content-type': 'application/json'},
      bytes: Uint8List.fromList(utf8.encode(body == null ? 'not found' : (body is String ? body : jsonEncode(body)))),
    );
  }
}

const _base = 'https://addon.test/abc%7Cconfig';

Map<String, Object> _manifest({List<Object> resources = const ['stream'], List<String> prefixes = const ['tt']}) => {
      'id': 'test.addon',
      'name': 'Test Addon',
      'version': '1.2.0',
      'description': 'For tests',
      'types': ['movie', 'series'],
      'idPrefixes': prefixes,
      'resources': resources,
    };

void main() {
  group('manifest URLs', () {
    test('drops manifest.json and keeps configuration segments', () {
      expect(AddonManifest.normalizeUrl(' https://addon.test/abc%7Cconfig/manifest.json '), _base);
      expect(AddonManifest.normalizeUrl('https://addon.test/abc%7Cconfig/'), _base);
      expect(AddonManifest.normalizeUrl('stremio://addon.test/abc%7Cconfig/manifest.json'), _base);
      expect(AddonManifest.normalizeUrl('addon.test/manifest.json'), 'https://addon.test');
      expect(AddonManifest.normalizeUrl('https://addon.test/a/b/manifest.json?x=1'), 'https://addon.test/a/b');
    });
  });

  group('manifest', () {
    test('parses and decides what it can answer', () {
      final m = AddonManifest.fromJson(_manifest(resources: [
        'catalog',
        {'name': 'stream', 'types': ['series'], 'idPrefixes': ['kitsu:']},
      ]), _base);
      expect(m.name, 'Test Addon');
      expect(m.servesStreams, isTrue);
      expect(m.canStream('series', 'kitsu:1:3'), isTrue);
      expect(m.canStream('movie', 'kitsu:1'), isFalse);
      expect(m.canStream('series', 'tt0388629:1:1'), isFalse);
      final back = AddonManifest.fromStored(m.toJson());
      expect(back.canStream('series', 'kitsu:1:3'), isTrue);
      expect(back.baseUrl, _base);
    });

    test('rejects JSON that is not a manifest', () {
      expect(() => AddonManifest.fromJson({'hello': 1}, _base), throwsFormatException);
    });
  });

  test('stream parsing: direct links play, torrents are listed only', () {
    final direct = AddonStream.fromJson({
      'name': 'Source\n1080p',
      'description': '2.1 GB',
      'url': 'https://cdn.test/v.mp4',
      'behaviorHints': {
        'proxyHeaders': {
          'request': {'Referer': 'https://cdn.test/'}
        }
      },
      'subtitles': [
        {'url': 'https://cdn.test/en.vtt', 'lang': 'eng'}
      ],
    }, 'A');
    expect(direct.playable, isTrue);
    expect(direct.title, '2.1 GB');
    expect(direct.headers['Referer'], 'https://cdn.test/');
    expect(direct.subtitles.single.lang, 'eng');
    final torrent = AddonStream.fromJson({'name': 'T', 'title': 'x', 'infoHash': 'abc', 'fileIdx': 2}, 'A');
    expect(torrent.playable, isFalse);
    expect(torrent.fileIdx, 2);
  });

  test('episode IDs', () {
    expect(addonEpisodeId('tt0388629', type: 'series', season: 2, episode: 5), 'tt0388629:2:5');
    expect(addonEpisodeId('tt0388629', type: 'series', episode: 5), 'tt0388629:1:5');
    expect(addonEpisodeId('kitsu:12', type: 'series', season: 3, episode: 5), 'kitsu:12:5');
    expect(addonEpisodeId('tt1', type: 'movie', episode: 1), 'tt1');
    expect(normalizeAddonId('https://www.imdb.com/title/tt0388629/'), 'tt0388629');
    expect(normalizeAddonId('kitsu:12'), 'kitsu:12');
    expect(normalizeAddonId('hello world'), isNull);
  });

  test('service: validate, install, query, persist, remove', () async {
    final http = _FakeHttp({
      '$_base/manifest.json': _manifest(),
      '$_base/stream/series/tt0388629%3A1%3A2.json': {
        'streams': [
          {'name': 'A 1080p', 'url': 'https://cdn.test/1.mp4'},
          {'name': 'B', 'infoHash': 'ff'},
        ]
      },
      'https://bad.test/manifest.json': '<html>',
    });
    final kv = _MemKv();
    final store = Store(kv);
    final svc = StremioAddonService(http, store);

    await expectLater(svc.fetchManifest('https://bad.test/manifest.json'), throwsA(isA<InkException>()));
    await expectLater(svc.fetchManifest('https://missing.test'), throwsA(isA<InkException>()));

    final m = await svc.fetchManifest('$_base/manifest.json');
    svc.install(m);
    svc.install(m); // same id: replaced, not duplicated
    expect(svc.addons.length, 1);

    final results = await svc.streams('series', 'tt0388629:1:2').toList();
    expect(results.single.streams.length, 2);
    expect(results.single.streams.first.playable, isTrue);

    // An ID the addon doesn't take isn't sent to it at all.
    http.asked.clear();
    expect(await svc.streams('series', 'kitsu:1:1').toList(), isEmpty);
    expect(http.asked, isEmpty);

    await store.flush();
    final again = StremioAddonService(http, Store(kv));
    await again.load();
    expect(again.addons.single.baseUrl, _base);

    svc.remove(m);
    expect(svc.addons, isEmpty);
  });

  testWidgets('picker: keys move between playable streams and Enter picks', (t) async {
    t.view.physicalSize = const Size(1400, 1000);
    t.view.devicePixelRatio = 1;
    final http = _FakeHttp({
      '$_base/manifest.json': _manifest(),
      '$_base/stream/series/tt1%3A1%3A1.json': {
        'streams': [
          {'name': 'First 1080p', 'url': 'https://cdn.test/1.mp4'},
          {'name': 'Torrent only', 'infoHash': 'ffffffffffffffffffffffffffffffffffffffff'},
          {'name': 'Second 720p', 'url': 'https://cdn.test/2.mp4'},
        ]
      },
    });
    final svc = StremioAddonService(http, Store(_MemKv()));
    svc.install(await t.runAsync(() => svc.fetchManifest(_base)) as AddonManifest);
    App.addons = svc;
    App.engine = LocalStreamEngine(http);

    AddonStream? picked;
    await t.pumpWidget(MaterialApp(
      theme: buildInkTheme(InkLooks.deck),
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () async => picked = await showAddonStreamPicker(context, types: const ['series'], id: 'tt1:1:1'),
            child: const Text('open'),
          ),
        ),
      ),
    ));
    await t.tap(find.text('open'));
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await t.pumpAndSettle();
    expect(find.text('First 1080p'), findsOneWidget);
    expect(find.text('Torrent: this copy of Ink has no streaming engine'), findsOneWidget);

    // Focus starts on the first playable stream; Down skips the torrent.
    await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await t.pumpAndSettle();
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pumpAndSettle();
    expect(picked?.url, 'https://cdn.test/2.mp4');
  });

  test('catalogs, search and details', () async {
    final manifest = {
      ..._manifest(resources: ['catalog', 'meta', 'stream']),
      'behaviorHints': {'configurable': true},
      'catalogs': [
        {
          'type': 'movie',
          'id': 'top',
          'name': 'Popular',
          'extra': [
            {'name': 'search'},
            {'name': 'genre', 'options': ['Action', 'Drama']},
            {'name': 'skip'},
          ],
        },
        {
          'type': 'series',
          'id': 'find',
          'name': 'Search only',
          'extra': [
            {'name': 'search', 'isRequired': true},
          ],
        },
      ],
    };
    final http = _FakeHttp({
      '$_base/manifest.json': manifest,
      '$_base/catalog/movie/top.json': {
        'metas': [
          {'id': 'tt1', 'type': 'movie', 'name': 'One', 'poster': 'https://img.test/1.jpg', 'releaseInfo': '2001'},
          {'broken': true},
        ]
      },
      '$_base/catalog/movie/top/genre=Drama&skip=1.json': {
        'metas': [
          {'id': 'tt2', 'type': 'movie', 'name': 'Two'}
        ]
      },
      '$_base/catalog/movie/top/search=the%20show.json': {'metas': []},
      '$_base/catalog/series/find/search=the%20show.json': {
        'metas': [
          {'id': 'tt9', 'type': 'series', 'name': 'The Show'}
        ]
      },
      '$_base/meta/series/tt9.json': {
        'meta': {
          'id': 'tt9',
          'type': 'series',
          'name': 'The Show',
          'imdbRating': 8.1,
          'links': [
            {'name': 'Drama', 'category': 'Genres'}
          ],
          'videos': [
            {'id': 'tt9:2:1', 'title': 'Back', 'season': 2, 'episode': 1},
            {'id': 'tt9:0:1', 'title': 'Special', 'season': 0, 'episode': 1},
            {'id': 'tt9:1:2', 'title': 'Two', 'season': 1, 'episode': 2},
            {'id': 'tt9:1:1', 'name': 'Pilot', 'season': 1, 'episode': 1},
          ],
        }
      },
    });
    final svc = StremioAddonService(http, Store(_MemKv()));
    final a = await svc.fetchManifest(_base);
    svc.install(a);
    expect(a.configurable, isTrue);
    expect(a.configureUrl, '$_base/configure');
    // Only browsable catalogs become rows.
    expect(svc.rows.map((r) => r.$2.id), ['top']);
    expect(a.catalogs.first.genres, ['Action', 'Drama']);

    final top = await svc.catalog(a, a.catalogs.first);
    expect(top.single.name, 'One');
    final more = await svc.catalog(a, a.catalogs.first, genre: 'Drama', skip: 1);
    expect(more.single.id, 'tt2');

    final found = await svc.search('the show').toList();
    expect(found.where((r) => r.$3.isNotEmpty).single.$3.single.id, 'tt9');

    final m = (await svc.meta('series', 'tt9'))!;
    expect(m.rating, '8.1');
    expect(m.genres, ['Drama']);
    expect(m.seasons, [1, 2, 0]);
    expect(m.videos.first.title, 'Pilot');

    final e = entryFromMeta(m);
    expect(e.isAddon, isTrue);
    expect(addonRef(e), ('series', 'tt9'));
    final units = unitsFromMeta(m);
    expect(units.first.path, 'tt9:1:1');
    expect(units.last.path, 'tt9:0:1'); // specials last
    expect(units.firstWhere((u) => u.path == 'tt9:1:1').extra['label'], 'S1 E1');

    // Stored manifests keep their catalogs and setup flag.
    final back = AddonManifest.fromStored(a.toJson());
    expect(back.catalogs.length, 2);
    expect(back.configurable, isTrue);
  });

  group('stream engine', () {
    final hash = 'A' * 40;
    test('torrent streams become local addresses (files counted from 1)', () {
      final t = AddonStream.fromJson({
        'name': 'T',
        'infoHash': hash,
        'fileIdx': 2,
        'sources': ['tracker:udp://tracker.test:1337/announce', 'dht:$hash'],
      }, 'A');
      expect(t.isTorrent, isTrue);
      expect(t.isDirect, isFalse);
      expect(t.trackers, ['udp://tracker.test:1337/announce']);
      final url = Uri.parse(LocalStreamEngine.streamUrl(t));
      expect(url.host, '127.0.0.1');
      expect(url.port, 8090);
      expect(url.path, '/stream');
      expect(url.queryParameters['index'], '3');
      expect(url.queryParameters.containsKey('play'), isTrue);
      final link = url.queryParameters['link']!;
      expect(link, startsWith('magnet:?xt=urn:btih:${hash.toLowerCase()}&tr=udp%3A%2F%2Ftracker.test%3A1337%2Fannounce&tr='));
      expect(Uri.parse(link).queryParametersAll['tr'], containsAll(LocalStreamEngine.fallbackTrackers));
      expect(LocalStreamEngine.parseStreamUrl(url.toString())?.hash, hash.toLowerCase());
      expect(LocalStreamEngine.parseStreamUrl('https://cdn.test/v.mp4'), isNull);

      final plain = AddonStream.fromJson({'infoHash': hash}, 'A');
      final u2 = Uri.parse(LocalStreamEngine.streamUrl(plain));
      expect(Uri.parse(u2.queryParameters['link']!).queryParametersAll['tr'], LocalStreamEngine.fallbackTrackers);
      expect(u2.queryParameters.containsKey('index'), isFalse); // chosen from the file list later
      expect(AddonStream.fromJson({'infoHash': 'nope'}, 'A').isTorrent, isFalse);
    });

    test('torrents are playable only while the engine runs', () async {
      final t = AddonStream.fromJson({'infoHash': hash}, 'A');
      final down = LocalStreamEngine(_FakeHttp({}));
      await down.start();
      expect(down.state, EngineState.missing); // nothing bundled beside the test runner
      expect(t.playable, isFalse);

      final up = LocalStreamEngine(_FakeHttp({'${LocalStreamEngine.base}/echo': 'MatriX.135'}));
      await up.start();
      expect(up.state, EngineState.running);
      expect(up.external, isTrue); // already running: used, never started or stopped by Ink
      expect(up.version, 'MatriX.135');
      expect(t.playable, isTrue);
      await up.stop();
      expect(t.playable, isTrue); // someone else's engine keeps running
      await up.stop(turnedOff: true);
      expect(t.playable, isFalse);
    });
  });

  test('engine tuning keeps the other settings and status reads progress', () async {
    final http = _FakeHttp({
      '${LocalStreamEngine.base}/settings': {'CacheSize': 1, 'PreloadCache': 50, 'ConnectionsLimit': 25, 'EnableBonjour': true},
      '${LocalStreamEngine.base}/torrents': {
        'stat_string': 'Torrent working',
        'active_peers': 12,
        'total_peers': 300,
        'download_speed': 2097152,
        'preloaded_bytes': LocalStreamEngine.readyBytes ~/ 2,
        'file_stats': [
          {'id': 1, 'path': 'a.mp4'}
        ],
      },
    });
    final e = LocalStreamEngine(http);
    await e.configure();
    final set = jsonDecode(http.bodies.last) as Map;
    expect(set['action'], 'set');
    final sets = set['sets'] as Map;
    expect(sets['ConnectionsLimit'], 25); // untouched
    expect(sets['CacheSize'], 64 * 1024 * 1024);
    expect(sets['PreloadCache'], 15);
    expect(sets['UseDisk'], false);
    expect(sets['EnableBonjour'], false);

    final st = (await e.status('ABC'))!;
    expect(jsonDecode(http.bodies.last), {'action': 'get', 'hash': 'abc'});
    expect(st.hasFiles, isTrue);
    expect(st.activePeers, 12);
    expect(st.preload, closeTo(.5, .01));
  });

  test('prepare picks the main video, waits for bytes, drop frees it', () async {
    const hash = 'abcdefabcdefabcdefabcdefabcdefabcdefabcd';
    final http = _FakeHttp({
      '${LocalStreamEngine.base}/torrents': {
        'stat_string': 'Torrent working',
        'active_peers': 4,
        'preloaded_bytes': LocalStreamEngine.readyBytes,
        'file_stats': [
          {'id': 1, 'path': 'Film/readme.txt', 'length': 900},
          {'id': 2, 'path': 'Film/Film.mkv', 'length': 900000000},
          {'id': 3, 'path': 'Film/Sample.mp4', 'length': 20000000},
          {'id': 4, 'path': 'Film/extras.zip', 'length': 2000000000},
        ],
      },
    });
    final e = LocalStreamEngine(http);
    final seen = <TorrentStatus>[];
    final noIdx = LocalStreamEngine.streamUrl(AddonStream.fromJson({'infoHash': hash}, 'A'));
    final url = await e.prepare(noIdx, onStatus: seen.add, poll: Duration.zero);
    expect(Uri.parse(url).queryParameters['index'], '2'); // largest video, not the bigger zip
    expect(seen, isNotEmpty);
    expect(jsonDecode(http.bodies.first), containsPair('action', 'add'));
    expect(jsonDecode(http.bodies.first), containsPair('save_to_db', false));
    expect(http.asked.any((u) => u.contains('/stream?') && u.endsWith('&index=2&preload')), isTrue);

    // The addon's own fileIdx wins (0-based → 1-based).
    final withIdx = LocalStreamEngine.streamUrl(AddonStream.fromJson({'infoHash': hash, 'fileIdx': 2}, 'A'));
    expect(Uri.parse(await e.prepare(withIdx, poll: Duration.zero)).queryParameters['index'], '3');

    await e.drop(hash.toUpperCase());
    expect(jsonDecode(http.bodies.last), {'action': 'rem', 'hash': hash});
  });
}
