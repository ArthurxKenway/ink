import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:ink/addons/stremio_addon_service.dart';
import 'package:ink/core/backup.dart';
import 'package:ink/core/first_run_setup_service.dart';
import 'package:ink/core/store.dart';
import 'package:ink/feeds/feed_source_service.dart';
import 'package:ink/games/games.dart';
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

class _FakeHttp extends InkHttpClient {
  _FakeHttp(this.routes);
  final Map<String, Object> routes;
  @override
  Future<InkResponse> send(InkRequest r) async {
    final body = routes[r.url];
    return InkResponse(
      status: body == null ? 404 : 200,
      url: r.url,
      headers: const {'content-type': 'application/json'},
      bytes: Uint8List.fromList(utf8.encode(body == null ? 'not found' : jsonEncode(body))),
    );
  }
}

const _setup = {
  'repos': {
    'novel': ['https://repo.test/novel.json'],
    'anime': ['https://repo.test/anime.json', ''],
  },
  'addons': ['https://addon.test/manifest.json'],
  'feeds': [
    {'url': 'https://news.test/rss', 'title': 'Test News'},
    'https://other.test/feed',
  ],
  'siteRules': [
    {'host': 'www.files.test', 'referer': 'https://files.test/'},
    {'host': 'empty.test'},
  ],
  'settings': {'adBlock': false, 'dns': 'cloudflare', 'splitTls': true, 'adBlockLists': ['https://lists.test/a.txt'], 'look': 'paper', 'dns2': 1},
};

class _Rig {
  _Rig() {
    store = Store(kv);
    settings = Settings(store);
    library = Library(store);
    addons = StremioAddonService(
        _FakeHttp({
          'https://addon.test/manifest.json': {'id': 'test.addon', 'name': 'Test Addon', 'version': '1.0.0', 'types': ['movie'], 'resources': ['stream']},
        }),
        store);
    feeds = FeedSourceService(_FakeHttp({}), store);
    backups = Backups(store, library, settings, Games(store, _FakeHttp({})), addons, feeds);
  }
  final kv = _MemKv();
  late final Store store;
  late final Settings settings;
  late final Library library;
  late final StremioAddonService addons;
  late final FeedSourceService feeds;
  late final Backups backups;
  var synced = 0;

  FirstRunSetup setup(String? text) => FirstRunSetup(
        store: store,
        settings: settings,
        backups: backups,
        addons: addons,
        syncRepositories: () async => synced++,
        loadAsset: () async => text,
      );
}

Future<void> _settle() => Future<void>.delayed(const Duration(milliseconds: 50));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('the bundled onboarding_defaults.json loads and parses', () async {
    final j = FirstRunSetup.parse(await rootBundle.loadString(FirstRunSetup.asset));
    expect(j, isNotNull);
    for (final k in ['novelRepos', 'animeRepos', 'stremioAddons', 'feeds']) {
      expect(j![k], isA<List>(), reason: k);
    }
    expect(j!['stremioAddons'], contains('https://v3-cinemeta.strem.io/manifest.json'));
  });

  test('the onboarding keys add repositories, addons and feeds, and start the engines', () async {
    final r = _Rig();
    var engines = 0;
    final setup = FirstRunSetup(
      store: r.store,
      settings: r.settings,
      backups: r.backups,
      addons: r.addons,
      syncRepositories: () async => r.synced++,
      startEngines: () async => engines++,
      loadAsset: () async => jsonEncode({
        'novelRepos': ['https://repo.test/novel.json'],
        'animeRepos': ['https://repo.test/anime.json', '  '],
        'stremioAddons': ['https://addon.test/manifest.json'],
        'feeds': ['https://news.test/rss'],
      }),
    );
    final seen = <bool>[];
    setup.addListener(() => seen.add(setup.busy));
    await setup.runIfNeeded(freshInstall: true);
    await setup.done;
    expect(r.settings.lnRepos, contains('https://repo.test/novel.json'));
    expect(r.settings.aniRepos, ['https://repo.test/anime.json']);
    expect(r.addons.addons.map((a) => a.id), ['test.addon']);
    expect(r.feeds.feeds.map((f) => f.url), ['https://news.test/rss']);
    expect(engines, 1);
    expect(r.synced, 1);
    expect(seen, [true, false], reason: 'the banner shows while it works, then goes');
    expect(await r.store.readJson(FirstRunSetup.doneKey), isTrue);
  });

  test('installs that finished the older setup count as onboarded', () async {
    final r = _Rig();
    await r.store.writeNow(FirstRunSetup.legacyDoneKey, true);
    await r.setup(jsonEncode(_setup)).runIfNeeded(freshInstall: true);
    expect(r.settings.aniRepos, isEmpty);
    expect(await r.store.readJson(FirstRunSetup.doneKey), isTrue);
  });

  test('parse: missing, empty or broken files give nothing', () {
    expect(FirstRunSetup.parse(null), isNull);
    expect(FirstRunSetup.parse('   '), isNull);
    expect(FirstRunSetup.parse('{}'), isNull);
    expect(FirstRunSetup.parse('[1,2]'), isNull);
    expect(FirstRunSetup.parse('{not json'), isNull);
    expect(FirstRunSetup.parse('{"feeds": []}'), isNotNull);
  });

  test('a fresh install gets everything, then syncs in the background', () async {
    final r = _Rig();
    final lnBefore = List.of(r.settings.lnRepos);
    await r.setup(jsonEncode(_setup)).runIfNeeded(freshInstall: true);
    await _settle();

    expect(r.settings.lnRepos, [...lnBefore, 'https://repo.test/novel.json']);
    expect(r.settings.aniRepos, ['https://repo.test/anime.json']);
    expect(r.feeds.feeds.map((f) => f.url), ['https://news.test/rss', 'https://other.test/feed']);
    expect(r.feeds.feeds.first.title, 'Test News');
    expect(r.settings.siteRules.map((s) => s.host), ['files.test']);
    expect(r.settings.adBlock, isFalse);
    expect(r.settings.dns, 'cloudflare');
    expect(r.settings.splitTls, isTrue);
    expect(r.settings.adBlockLists, ['https://lists.test/a.txt']);
    expect(r.settings.look, isNot('paper'), reason: 'only the allowed settings are applied');
    expect(r.addons.addons.map((a) => a.id), ['test.addon'], reason: 'the manifest was fetched and checked');
    expect(r.synced, 1);
    expect(await r.store.readJson(FirstRunSetup.doneKey), isTrue);
    expect(await r.store.readJson('news-seeded'), isTrue);
  });

  test('it runs once only', () async {
    final r = _Rig();
    await r.setup('{"feeds": ["https://a.test/rss"]}').runIfNeeded(freshInstall: true);
    r.feeds.unsubscribe(r.feeds.feeds.single);
    await r.setup('{"feeds": ["https://a.test/rss"]}').runIfNeeded(freshInstall: true);
    expect(r.feeds.feeds, isEmpty);
  });

  test('an existing install is only marked as done', () async {
    final r = _Rig();
    await r.setup(jsonEncode(_setup)).runIfNeeded(freshInstall: false);
    expect(r.settings.aniRepos, isEmpty);
    expect(r.settings.dns, 'system');
    expect(await r.store.readJson(FirstRunSetup.doneKey), isTrue);
  });

  test('a missing file still lets Ink start', () async {
    final r = _Rig();
    await r.setup(null).runIfNeeded(freshInstall: true);
    expect(await r.store.readJson(FirstRunSetup.doneKey), isTrue);
    expect(await r.setup(null).restoreSources(), isNull);
  });

  test('restore defaults adds sources back and leaves settings and the library alone', () async {
    final r = _Rig();
    r.settings.update((s) => s
      ..dns = 'google'
      ..aniRepos = ['https://mine.test/index.json']);
    final res = await r.setup(jsonEncode(_setup)).restoreSources();
    await _settle();
    expect(res!.repositories, 2);
    expect(r.settings.aniRepos, ['https://mine.test/index.json', 'https://repo.test/anime.json']);
    expect(r.settings.dns, 'google');
    expect(r.settings.adBlock, isTrue);
    expect(r.library.all(), isEmpty);
    expect(r.kv.m.containsKey('library'), isFalse);

    final again = await r.setup(jsonEncode(_setup)).restoreSources();
    expect(again!.repositories, 0, reason: 'nothing is added twice');
    expect(r.settings.siteRules.length, 1);
    expect(r.feeds.feeds.length, 2);
  });
}
