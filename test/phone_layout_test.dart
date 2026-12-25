// Every tab, page and dialog at the size of a phone, with the status and navigation
// bars a real one has: nothing may overflow.
//
// To look at them, not only measure them: flutter test --update-goldens
// --dart-define=SHOTS=true test/phone_layout_test.dart writes pictures to build/phone_shots.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart' hide InkResponse;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink/addons/local_stream_engine.dart';
import 'package:ink/addons/stream_picker.dart';
import 'package:ink/addons/stremio_addon_service.dart';
import 'package:ink/core/app_update_host.dart';
import 'package:ink/core/app_updater.dart';
import 'package:ink/core/backup.dart';
import 'package:ink/core/extensions.dart';
import 'package:ink/core/first_run_setup_service.dart';
import 'package:ink/core/models.dart';
import 'package:ink/core/services.dart';
import 'package:ink/core/store.dart';
import 'package:ink/core/updates.dart';
import 'package:ink/downloads/downloads_drawer.dart';
import 'package:ink/downloads/local_download_engine.dart';
import 'package:ink/downloads/site_rules_editor.dart';
import 'package:ink/feeds/feed_screen.dart';
import 'package:ink/feeds/feed_source_service.dart';
import 'package:ink/games/games.dart';
import 'package:ink/ln/ln_plugins.dart';
import 'package:ink/ln/ln_runtime.dart';
import 'package:ink/music/audio_out.dart';
import 'package:ink/music/music_models.dart';
import 'package:ink/music/music_screen.dart';
import 'package:ink/music/music_service.dart';
import 'package:ink/music/yt_dlp.dart';
import 'package:ink/music/now_playing_bar.dart';
import 'package:ink/news/news_screen.dart';
import 'package:ink/platform/form_factor.dart';
import 'package:ink/platform/platform.dart';
import 'package:ink/screens/filter_panel.dart';
import 'package:ink/screens/game_look.dart';
import 'package:ink/screens/game_screen.dart';
import 'package:ink/screens/pc_games.dart';
import 'package:ink/games/pc/pc_tuning.dart';
import 'package:ink/screens/manga_reader_screen.dart';
import 'package:ink/screens/onboarding_screen.dart';
import 'package:ink/screens/reader_screen.dart';
import 'package:ink/screens/settings_screen.dart' show SettingsSectionPage;
import 'package:ink/screens/source_screen.dart';
import 'package:ink/sources/filters.dart';
import 'package:ink/sources/source.dart';
import 'package:ink/theme/ink_theme.dart';
import 'package:ink/ui/primitives.dart';
import 'package:ink/ui/shell.dart';
import 'package:ink/ui/whats_new.dart';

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

class _NoHttp extends InkHttpClient {
  @override
  Future<InkResponse> send(InkRequest r) async {
    final body = _answer(r.url);
    return InkResponse(status: body == null ? 404 : 200, url: r.url, headers: const {}, bytes: Uint8List.fromList(utf8.encode(body ?? 'not found')));
  }

  /// A Stremio addon and a news feed, both full of long names.
  static String? _answer(String url) {
    if (url.contains('addon.test/manifest')) {
      return jsonEncode({
        'id': 'test.addon', 'name': 'An Addon With a Rather Long Name', 'version': '1.0.0', 'description': _long, 'types': ['movie', 'series'],
        'resources': ['catalog', 'meta', 'stream'],
        'catalogs': [for (final t in ['movie', 'series']) {'type': t, 'id': 'top', 'name': 'Popular This Week Everywhere', 'extra': [{'name': 'genre', 'options': ['Action', 'Slice of Life']}, {'name': 'search'}]}],
      });
    }
    Map<String, dynamic> meta(int i) => {
          'id': 'tt$i', 'type': 'series', 'name': '$_long $i', 'description': List.filled(6, _long).join('. '), 'genres': ['Action', 'Slice of Life', 'Supernatural', 'Mystery'],
          'releaseInfo': '2019-2024', 'imdbRating': '8.9', 'runtime': '24 min', 'cast': ['Somebody Longname', 'Another Longname'],
          'videos': [for (var s = 1; s < 7; s++) for (var e = 1; e < 6; e++) {'id': 'tt$i:$s:$e', 'title': _long, 'season': s, 'episode': e, 'released': '2020-01-0${e}T00:00:00.000Z', 'overview': _long}],
        };
    if (url.contains('addon.test/catalog')) return jsonEncode({'metas': [for (var i = 0; i < 20; i++) meta(i)]});
    if (url.contains('addon.test/meta')) return jsonEncode({'meta': meta(1)});
    if (url.contains('addon.test/stream')) {
      return jsonEncode({'streams': [for (var i = 0; i < 9; i++) {'name': 'Addon\n1080p HDR', 'title': 'Show.Name.S01E01.1080p.WEB-DL.DDP5.1.H.264-GROUP.mkv\n👤 120 💾 2.4 GB', 'url': 'https://cdn.test/$i.mp4'}]});
    }
    if (url.contains('feed') || url.contains('rss')) {
      return '<?xml version="1.0"?><rss version="2.0"><channel><title>A News Site With a Long Name</title>'
          '${[for (var i = 0; i < 14; i++) '<item><title>$_long, part $i</title><link>https://site.test/$i</link><description>$_long. $_long.</description><pubDate>Tue, 0${i % 9 + 1} Dec 2026 10:00:00 GMT</pubDate><enclosure url="https://site.test/$i.epub" type="application/epub+zip"/></item>'].join()}</channel></rss>';
    }
    return null;
  }
}

class _Run implements YtRun {
  _Run(List<String> out) : lines = Stream.fromIterable(out);
  @override
  final Stream<String> lines;
  @override
  String get errors => '';
  @override
  Future<int> get exitCode async => 0;
  @override
  void kill() {}
}

class _Yt implements YtDlpHost {
  @override
  bool get supported => true;
  @override
  Future<String?> installed() async => 'yt-dlp';
  @override
  Future<String> install({void Function(double progress)? onProgress}) async => 'yt-dlp';
  @override
  Future<bool> update(String exe) async => true;
  @override
  YtRun run(String exe, List<String> args) => _Run([File('test/fixtures/music/search_songs.json').readAsStringSync()]);
}

class _Audio implements AudioOut {
  final _playing = StreamController<bool>.broadcast();
  @override
  Future<void> open(String url, Map<String, String> headers, {String? segments}) async => _playing.add(true);
  @override
  Stream<bool> get playing => _playing.stream;
  @override
  dynamic noSuchMethod(Invocation i) => i.isGetter ? _streams[i.memberName] : Future<void>.value();
  final _streams = {
    #position: const Stream<Duration>.empty(),
    #duration: const Stream<Duration>.empty(),
    #buffering: const Stream<bool>.empty(),
    #finished: const Stream<void>.empty(),
    #errors: const Stream<String>.empty(),
  };
  @override
  Future<List<(String, String)>> devices() async => const [];
}

/// Sources that always answer.
class _Ext extends Extensions {
  _Ext(super.http, super.store, super.settings, super.ln, super.launcher);
  @override
  List<SourceRef> get sources => [for (final k in MediaKind.values) _ref(k)];
  @override
  SourceRef? refOf(String sourceId) => sources.first;
  @override
  Future<InkSource> source(String sourceId) async => sourceId.endsWith('manga') ? _Manga() : _Novel();
}

SourceRef _ref(MediaKind k) => SourceRef(id: 'src-${k.name}', name: 'A Source With a Rather Long Name', kind: k, lang: 'Portuguese (Brazil)');

List<SourceFilter> _filters() => [
      SourceFilter(type: FilterType.text, name: 'Author'),
      SourceFilter(type: FilterType.select, name: 'Status of the original publication', options: const ['Any', 'Ongoing and still being translated', 'Done']),
      SourceFilter(type: FilterType.sort, name: 'Sort by', options: const ['Popularity over the last month', 'Latest', 'Rating']),
      SourceFilter(type: FilterType.check, name: 'Only show stories with a finished translation'),
      SourceFilter(type: FilterType.group, name: 'Genres', children: [
        for (final g in ['Action', 'Slice of Life', 'Supernatural', 'Psychological Thriller', 'Mystery', 'School Life']) SourceFilter(type: FilterType.tri, name: g),
      ]),
    ];

mixin _Answers on InkSource {
  MediaKind get kind;
  @override
  SourceRef get ref => _ref(kind);
  @override
  Future<CatalogPage> popular(int page) async =>
      CatalogPage([for (var i = 0; i < 24; i++) Entry(sourceId: ref.id, kind: kind, path: '/$page/$i', title: '$_long $i')], hasNextPage: false);
  @override
  Future<CatalogPage> latest(int page) => popular(page);
  @override
  Future<CatalogPage> search(String query, int page) => popular(page);
  @override
  Future<List<SourceFilter>> filters() async => _filters();
  @override
  Future<(Entry, List<Unit>)> details(Entry entry, {void Function(String status)? onProgress}) async => (
        Entry(sourceId: entry.sourceId, kind: entry.kind, path: entry.path, title: entry.title, author: 'Somebody With a Long Name', summary: List.filled(6, _long).join('. '), genres: const ['Action', 'Slice of Life', 'Supernatural', 'Psychological Thriller', 'Mystery'], status: EntryStatus.ongoing),
        [for (var i = 1; i < 30; i++) Unit(path: '/$i', name: 'Chapter $i: $_long', number: i.toDouble(), date: '2026-12-01')],
      );
  @override
  String? webUrl(Entry entry) => 'https://site.test/';
}

class _Novel extends NovelSource with _Answers {
  @override
  MediaKind get kind => MediaKind.novel;
  @override
  Future<String> chapter(Unit unit) async => [for (var i = 0; i < 30; i++) '<p>${List.filled(5, _long).join('. ')}</p>'].join();
}

class _Manga extends MangaSource with _Answers {
  @override
  MediaKind get kind => MediaKind.manga;
  @override
  Future<List<MangaPage>> pages(Unit chapter) async => [for (var i = 0; i < 8; i++) MangaPage(index: i)];
  @override
  Future<Uint8List> image(MangaPage page) async =>
      base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==');
}

const _long = 'The Extraordinarily Long Title of a Story That Never Quite Seems to End';

Future<void> _setUp() async {
  final http = App.http = _NoHttp();
  final store = App.store = Store(_MemKv());
  final settings = App.settings = Settings(store);
  final library = App.library = Library(store);
  App.games = Games(store, http);
  App.addons = StremioAddonService(http, store);
  App.feeds = FeedSourceService(http, store);
  App.lnRuntime = LnRuntime(http, store);
  App.music = MusicService(store, YtDlp(_Yt()), audio: _Audio.new);
  App.extensions = _Ext(http, store, settings, LnPlugins(http, store, App.lnRuntime), createBridgeLauncher())
    // With its notice showing, Browse has the least room.
    ..bridgeState = BridgeState.failed
    ..bridgeMessage = _long;
  App.updater = LibraryUpdater(library, App.extensions);
  App.backups = Backups(store, library, settings, App.games, App.addons, App.feeds);
  App.firstRun = FirstRunSetup(store: store, settings: settings, backups: App.backups, addons: App.addons, syncRepositories: () async {});
  App.appUpdater = AppUpdater(host: AppUpdateHost(), settings: settings);
  App.engine = LocalStreamEngine(http);
  App.downloads = LocalDownloadEngine(http, rules: () => const [], proxy: () async => null);
  settings.onboarded = true;
  await store.writeNow('whatsNewSeen', '99.0.0');
  for (final kind in MediaKind.values) {
    final e = Entry(sourceId: 'src-${kind.name}', kind: kind, path: '/${kind.name}', title: '$_long (${kind.name})', author: 'Somebody With a Long Name');
    final units = [for (var i = 1; i < 30; i++) Unit(path: '/$i', name: 'Chapter $i: $_long', number: i.toDouble())];
    library.setInLibrary(e, true, units: units);
    library.markOpened(e, units[3], units);
    library.setProgress(e, units[3], position: .4);
  }
  App.addons.install(await App.addons.fetchManifest('https://addon.test/manifest.json'));
  App.games.add(_game);
  App.downloads.items = [
    for (final s in DownloadStatus.values) DownloadItem(gid: s.name, status: s, name: '$_long.mkv', total: 4 << 30, done: 1 << 30, speed: 5 << 20, error: s == DownloadStatus.error ? _long : null),
  ];
}

final _game = Game(id: 'exe:1', source: GameSource.manual, name: _long, summary: _long, developer: 'A Studio With a Long Name', genres: const ['Role-playing', 'Adventure'], released: '2024', playMinutes: 1234, lastPlayed: DateTime(2026, 1, 2));
final _show = Entry(sourceId: addonSource, kind: MediaKind.anime, path: 'series/tt1', title: _long);
const _shots = bool.fromEnvironment('SHOTS');

final _tracks = [
  for (var i = 0; i < 12; i++)
    Track(id: 'id$i', title: '$_long $i', artist: 'First Artist, Second Artist, Third Artist', album: _long, duration: const Duration(minutes: 63, seconds: 12)),
];

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    touchUi = true;
    final dir = Directory.systemTemp.createTempSync('ink_phone_test');
    addTearDown(() => dir.deleteSync(recursive: true));
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/path_provider'), (_) async => dir.path);
    // Ink's own fonts: the test font is far wider than any real one.
    for (final f in jsonDecode(await rootBundle.loadString('FontManifest.json')) as List) {
      final loader = FontLoader(f['family'] as String);
      for (final a in f['fonts'] as List) {
        loader.addFont(rootBundle.load(a['asset'] as String));
      }
      await loader.load();
    }
    await _setUp();
    // A music folder, so Local Music shows its list.
    App.music.localFolders.add('/storage/emulated/0/Music');
  });

  final problems = <String>[];
  var shot = 0;
  var at = '';
  void Function(FlutterErrorDetails)? restore;

  Future<void> check(WidgetTester t) async {
    for (var i = 0; i < 6; i++) {
      await t.pump(const Duration(milliseconds: 200));
    }
    if (!_shots) return;
    final h = FlutterError.onError;
    FlutterError.onError = restore;
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('../build/phone_shots/$at-${(shot++).toString().padLeft(3, '0')}.png'));
    FlutterError.onError = h;
  }

  /// [check], then the rest of the page, a screenful at a time.
  Future<void> through(WidgetTester t, {int most = 40}) async {
    await check(t);
    ScrollableState? page;
    for (final e in find.byType(Scrollable).hitTestable().evaluate()) {
      final s = (e as StatefulElement).state as ScrollableState;
      if (s.position.axis != Axis.vertical || !s.position.hasContentDimensions) continue;
      if (page == null || s.position.viewportDimension > page.position.viewportDimension) page = s;
    }
    if (page == null) return;
    for (var i = 0; i < most && page.mounted && page.position.extentAfter > 1; i++) {
      page.position.jumpTo((page.position.pixels + page.position.viewportDimension * .85).clamp(0, page.position.maxScrollExtent));
      await check(t);
    }
  }

  Future<void> done(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 30));
    FlutterError.onError = restore;
    final p = problems.toList();
    problems.clear();
    expect(p.join('\n'), '');
  }

  for (final (size, scale) in const [(Size(360, 740), 1.0), (Size(412, 915), 1.3), (Size(800, 360), 1.0)]) {
    final name = '${size.width.toInt()}x${size.height.toInt()} at text size $scale';

    void phone(WidgetTester t) {
      t.view
        ..physicalSize = size
        ..devicePixelRatio = 1
        ..padding = size.width > size.height ? const FakeViewPadding(left: 36, bottom: 20) : const FakeViewPadding(top: 40, bottom: 24)
        ..viewPadding = t.view.padding;
      at = '${size.width.toInt()}';
      t.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(t.view.reset);
      addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      // Report every overflow with where it is, not only the first.
      restore = FlutterError.onError;
      FlutterError.onError = (d) {
        final at = RegExp(r'lib/[\w/]+\.dart:\d+').firstMatch(d.toString())?.group(0);
        final p = '${d.exceptionAsString().split('\n').first} ($at)';
        if (!problems.contains(p)) problems.add(p);
      };
    }

    Widget app(Widget home) => MaterialApp(debugShowCheckedModeBanner: false, theme: buildInkTheme(InkLooks.deck), home: home);

    testWidgets('every tab fits $name', (t) async {
      phone(t);
      await t.pumpWidget(app(const AppShell()));
      await check(t);
      // The patch notes open first; they have their own test.
      if (find.text('Got it').evaluate().isNotEmpty) await t.tap(find.text('Got it'));
      await check(t);
      for (final d in Destination.shown.where((d) => d != Destination.web)) {
        problems.add('-- ${d.name}');
        final n = problems.length;
        t.state<AppShellState>(find.byType(AppShell)).go(d);
        await through(t);
        if (problems.length == n) problems.removeLast();
      }
      await done(t);
    });

    testWidgets('pages and dialogs fit $name', (t) async {
      phone(t);
      await t.pumpWidget(app(const AppShell()));
      final shell = t.state<AppShellState>(find.byType(AppShell));
      final context = t.element(find.byType(AppShell));

      Future<void> part(String name, void Function(BuildContext context) open, {bool typing = false}) async {
        problems.add('-- $name');
        final n = problems.length;
        open(context);
        await through(t, most: 6);
        if (typing) {
          // The keyboard comes up.
          t.view.viewInsets = FakeViewPadding(bottom: size.height * .42);
          await check(t);
          t.view.viewInsets = FakeViewPadding.zero;
          await check(t);
        }
        final root = Navigator.of(context, rootNavigator: true);
        root.popUntil((r) => r.isFirst);
        shell.go(shell.current);
        await t.pump(const Duration(seconds: 1));
        if (problems.length == n) problems.removeLast();
      }

      for (final it in App.library.all()) {
        await part('${it.entry.kind.name} page', (_) => shell.openEntry(it.entry));
      }
      for (final s in SettingsSectionPage.titles) {
        await part('settings: $s', (_) => shell.push(SettingsSectionPage(title: s)));
      }
      if (find.text('More').evaluate().isNotEmpty) {
        await t.tap(find.text('More').last);
        await part('more', (_) {});
      }
      await part('addon title', (_) => shell.openEntry(_show));
      await part('source', (_) => shell.push(SourceScreen(source: _ref(MediaKind.novel))));
      App.settings.sourceSubtitles['src-anime'] = 'Indonesian';
      await part('subtitle choices', (_) => shell.push(SourceScreen(source: _ref(MediaKind.anime))));
      await part('search everywhere', (_) => shell.push(const GlobalSearchScreen(kind: MediaKind.novel, query: _long)));
      await part('game', (_) => shell.push(GameScreen(game: _game)));
      await part('game look', (c) => unawaited(showGameLook(c, _game)), typing: true);
      final pc = App.games.pc
        ..loaded = true
        ..device = const PcDevice(gpu: 'Adreno (TM) 740', adreno: 740, vulkan: 103, ramMb: 11500, free: 90 << 30)
        ..storage = const {'This phone': '/storage/emulated/0', 'Card': '/storage/AAAA-BBBB'};
      await part('pc games, new', (_) => shell.push(const PcGamesScreen()));
      pc
        ..busy = 'Downloading'
        ..progress = .4;
      await part('pc games, downloading', (_) => shell.push(const PcGamesScreen()));
      pc
        ..busy = null
        ..installed = true;
      final windows = Game(id: 'pc:/storage/emulated/0/Games/$_long/game.exe', source: GameSource.pc, name: _long, exe: '/storage/emulated/0/Games/$_long/game.exe');
      await part('pc games, empty', (_) => shell.push(const PcGamesScreen()));
      App.games.add(windows);
      await part('pc games', (_) => shell.push(const PcGamesScreen()));
      await part('pc game', (_) => shell.push(GameScreen(game: windows)));
      await part('pc settings', (c) => unawaited(showPcSettings(c, windows)), typing: true);
      await part('pc settings, all', (c) => unawaited(showPcSettings(c, windows, all: true)));
      await part('pc trouble', (c) => unawaited(showPcTrouble(c, windows)));
      await part('pc remove', (c) => unawaited(removePcGame(c, windows)));
      await part(
        'pc files',
        (c) => unawaited(showDialog<String>(
          context: c,
          builder: (_) => PcFileBrowser(
            places: const {'This phone': '/s', 'A Memory Card With a Long Name': '/c', 'Downloads': '/s/Download'},
            start: '/s/$_long',
            list: (_) async => (folders: ['/s/$_long/$_long', '/s/b'], programs: [(path: '/s/$_long.exe', size: 9 << 20), (path: '/s/setup.exe', size: 3 << 30), (path: '/s/unins000.exe', size: 1 << 20)]),
          ),
        )),
      );
      await part('feed', (_) => shell.push(const FeedScreen(url: 'https://site.test/feed', title: _long)));
      await part('feeds', (_) => shell.push(const FeedsHomeScreen()));
      await part('filters', (c) => unawaited(showFilterPanel(c, sourceName: _long, current: _filters(), defaults: _filters())), typing: true);
      await part('streams', (c) => unawaited(showAddonStreamPicker(c, types: ['series'], id: 'tt1:1:1', title: _long)), typing: true);
      await part('downloads', (c) => unawaited(showDownloadsDrawer(c)));
      await part('add download', (c) => unawaited(showAddDownload(c, link: 'https://site.test/a.zip')), typing: true);
      await part('site rule', (c) => unawaited(editSiteRule(c, null)), typing: true);
      await part('add news source', (c) => unawaited(showAddNewsSource(c)), typing: true);
      await part('confirm', (c) => unawaited(confirm(c, title: _long, body: _long, action: 'Do the thing with a long name')));
      await part('patch notes', (c) => unawaited(showDialog<void>(context: c, builder: (_) => WhatsNewDialog(notes: patchNotes.take(3).toList()))));
      await part('toast', (c) => toast(c, _long, action: 'Undo', onAction: () {}));
      await t.pumpWidget(app(const OnboardingScreen()));
      await through(t);
      await done(t);
    });

    testWidgets('music with a queue fits $name', (t) async {
      phone(t);
      unawaited(App.music.playList(_tracks, from: _long));
      await t.pumpWidget(app(const Scaffold(body: Column(children: [Expanded(child: MusicScreen()), NowPlayingBar(compact: true)]))));
      await check(t);
      for (final label in ['Library', 'Search', 'Explore', 'Liked Songs', 'Replay', 'Local Music', 'Downloads', 'Queue', 'Lyrics', 'Recently played', 'Music settings']) {
        if (!['Library', 'Search', 'Explore'].contains(label)) {
          if (find.text('More').evaluate().isEmpty) continue; // sideways: the sidebar has them
          await t.tap(find.text('More').first);
          await check(t);
        }
        final tab = find.descendant(of: find.byType(BottomSheet).evaluate().isEmpty ? find.byType(MusicScreen) : find.byType(BottomSheet), matching: find.text(label));
        if (tab.evaluate().isEmpty) continue;
        problems.add('-- $label');
        final n = problems.length;
        await t.ensureVisible(tab.first);
        await t.tap(tab.first, warnIfMissed: false);
        await check(t);
        if (problems.length == n) problems.removeLast();
      }
      await done(t);
    });

    testWidgets('the full-screen player fits $name', (t) async {
      phone(t);
      unawaited(App.music.playList(_tracks, from: _long));
      await t.pumpWidget(app(const FullScreenPlayer()));
      await check(t);
      for (final icon in [Icons.queue_music_rounded, Icons.lyrics_outlined]) {
        await t.tap(find.byIcon(icon).first);
        await check(t);
      }
      await done(t);
    });

    testWidgets('readers fit $name', (t) async {
      phone(t);
      for (final it in App.library.all()) {
        if (!it.entry.kind.reads) continue;
        await t.pumpWidget(app(it.entry.kind == MediaKind.manga
            ? MangaReaderScreen(entry: it.entry, units: it.units, start: it.units[2])
            : ReaderScreen(entry: it.entry, units: it.units, start: it.units[2])));
        await check(t);
        // The bars, then each of their panels.
        await t.tapAt(Offset(size.width / 2, size.height / 2));
        await check(t);
        for (final icon in [Icons.text_fields_rounded, Icons.tune_rounded, Icons.format_list_bulleted_rounded, Icons.toc_rounded]) {
          final b = find.byIcon(icon).hitTestable();
          if (b.evaluate().isEmpty) continue;
          await t.tap(b.first);
          await through(t, most: 4);
        }
        await t.pumpWidget(const SizedBox());
      }
      await done(t);
    });
  }
}
