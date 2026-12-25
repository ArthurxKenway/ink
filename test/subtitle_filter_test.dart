import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink/core/extensions.dart';
import 'package:ink/core/models.dart';
import 'package:ink/core/services.dart';
import 'package:ink/core/store.dart';
import 'package:ink/ln/ln_plugins.dart';
import 'package:ink/ln/ln_runtime.dart';
import 'package:ink/platform/platform.dart';
import 'package:ink/screens/source_screen.dart';
import 'package:ink/sources/filters.dart';
import 'package:ink/sources/source.dart';
import 'package:ink/theme/ink_theme.dart';

import 'music_test.dart' show MemKv;

/// Ten videos a page; [marked] says which carry their subtitles in the title.
class _Site extends AnimeSource {
  _Site({required this.own, this.marked});
  final bool own;
  final String? Function(int n)? marked;
  final asked = <String>[];

  @override
  SourceRef get ref => const SourceRef(id: 's', name: 'Site', kind: MediaKind.anime, lang: 'en');
  CatalogPage _page(int page, [String? all]) => CatalogPage([
        for (var i = (page - 1) * 10; i < page * 10; i++)
          Entry(sourceId: 's', kind: MediaKind.anime, path: '/$i', title: ['Video $i', ?(all ?? marked?.call(i))].join(' ')),
      ], hasNextPage: page < 30);
  @override
  Future<CatalogPage> popular(int page) async {
    asked.add('popular $page');
    return _page(page);
  }

  @override
  Future<CatalogPage> latest(int page) => popular(page);
  @override
  Future<CatalogPage> search(String query, int page) => popular(page);
  @override
  Future<List<SourceFilter>> filters() async => own ? [SourceFilter(type: FilterType.select, name: 'Genre', options: const ['All', 'Comedy', 'English Subtitle'])] : const [];
  @override
  Future<CatalogPage> filtered(String query, List<SourceFilter> filters, int page) async {
    asked.add('filter ${filters.single.index} page $page');
    return _page(page, 'from the filter');
  }

  @override
  Future<(Entry, List<Unit>)> details(Entry entry, {void Function(String status)? onProgress}) async => (entry, const <Unit>[]);
  @override
  Future<List<VideoStream>> videos(Unit episode) async => const [];
}

class _Ext extends Extensions {
  _Ext(super.http, super.store, super.settings, super.ln, super.launcher);
  @override
  Future<InkSource> source(String sourceId) async => _site;
}

late _Site _site;

void main() {
  Future<void> open(WidgetTester t, _Site site) async {
    _site = site;
    await t.pumpWidget(MaterialApp(theme: buildInkTheme(InkLooks.deck), home: Scaffold(body: SourceScreen(key: UniqueKey(), source: site.ref))));
    for (var i = 0; i < 25; i++) {
      await t.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> tap(WidgetTester t, String label) async {
    await t.tap(find.text(label));
    for (var i = 0; i < 25; i++) {
      await t.pump(const Duration(milliseconds: 50));
    }
  }

  setUpAll(() {
    App.store = Store(MemKv());
    App.settings = Settings(App.store);
    final http = createHttp(), store = App.store;
    App.library = Library(store);
    App.extensions = _Ext(http, store, App.settings, LnPlugins(http, store, LnRuntime(http, store)), createBridgeLauncher());
  });
  setUp(() => App.settings.sourceSubtitles.clear());
  // The saved choice is written a moment later.
  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 30));
  }

  testWidgets('a source that marks its titles: only those show, and it’s remembered', (t) async {
    final site = _Site(own: false, marked: (n) => n % 5 == 0 ? '[English Sub]' : null);
    await open(t, site);
    expect(find.text('Video 1'), findsWidgets);
    await tap(t, 'English subtitles');
    expect(find.text('Video 1'), findsNothing);
    expect(find.text('Video 0 [English Sub]'), findsWidgets);
    expect(find.text('Video 10 [English Sub]'), findsWidgets, reason: 'it loads on to fill the page');
    expect(App.settings.sourceSubtitles, {'s': 'English'});
    await open(t, site);
    expect(find.text('Video 1'), findsNothing);
    expect(find.text('Video 0 [English Sub]'), findsWidgets);
    await tap(t, 'All videos');
    expect(find.text('Video 1'), findsWidgets);
    expect(App.settings.sourceSubtitles, isEmpty);
    await close(t);
  });

  testWidgets('a source with its own filter is asked for them', (t) async {
    final site = _Site(own: true);
    await open(t, site);
    await tap(t, 'English subtitles');
    expect(site.asked.last, startsWith('filter 2'));
    expect(find.text('Video 1 from the filter'), findsWidgets, reason: 'the site chose them, whatever their titles say');
    await tap(t, 'All videos');
    expect(site.asked.last, startsWith('popular'));
    expect(find.text('Video 1'), findsWidgets);
    await tap(t, 'English subtitles');
    await tap(t, 'Popular');
    expect(find.text('Video 1'), findsWidgets);
    await close(t);
  });

  testWidgets('no subtitled videos: nothing to pick, and a kept choice stops looking', (t) async {
    await open(t, _Site(own: false));
    expect(find.text('All videos'), findsNothing);
    App.settings.sourceSubtitles['s'] = 'English';
    final site = _Site(own: false);
    await open(t, site);
    expect(site.asked, hasLength(8));
    expect(find.text('No subtitled videos so far'), findsOneWidget);
    await tap(t, 'Look further');
    expect(site.asked, hasLength(16));
    await close(t);
  });
}
