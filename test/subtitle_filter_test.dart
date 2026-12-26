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
  _Site({required this.own, this.marked, this.name = 'Site', this.sorts, this.genres = false});
  final List<String>? sorts;
  final bool genres;
  final String name;
  final bool own;
  final String? Function(int n)? marked;
  final asked = <String>[];

  @override
  SourceRef get ref => SourceRef(id: 's', name: name, kind: MediaKind.anime, lang: 'en', supportsLatest: true);
  @override
  Future<CatalogPage> adjusted(SourceList list, Map<String, dynamic> adjust, int page, {String query = '', List<SourceFilter>? filters}) async {
    asked.add([list.name, (adjust['query'] as Map)['filters'], if (query.isNotEmpty) '"$query"', if (filters != null) 'genre ${filters.first.index}', page].join(' '));
    return _page(page, 'from the site');
  }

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
  Future<CatalogPage> latest(int page) async {
    asked.add('latest $page');
    return _page(page);
  }

  @override
  Future<CatalogPage> search(String query, int page) async {
    asked.add('search "$query" $page');
    return _page(page);
  }

  @override
  Future<List<SourceFilter>> filters() async => [
        if (own || genres) SourceFilter(type: FilterType.select, name: 'Genre', options: ['All', 'Comedy', if (own) 'English Subtitle']),
        if (sorts != null) SourceFilter(type: FilterType.select, name: 'Sort by', options: sorts!),
      ];
  @override
  Future<CatalogPage> filtered(String query, List<SourceFilter> filters, int page) async {
    asked.add('filter ${filters.map((f) => f.index).join('+')}${query.isEmpty ? '' : ' "$query"'} page $page');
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

  Future<void> search(WidgetTester t, String words) async {
    await t.enterText(find.byType(TextField).first, words);
    await t.testTextInput.receiveAction(TextInputAction.search);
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
    // It can't sort, so there's the one subtitled list and no Popular or Latest to mislead.
    await tap(t, 'English subtitles');
    expect(find.text('Subtitled'), findsOneWidget);
    expect(find.text('Popular'), findsNothing);
    expect(find.text('Latest'), findsNothing);
    await search(t, 'cats');
    expect(site.asked.last, startsWith('filter 2 "cats"'));
    await close(t);
  });

  testWidgets('its own filter and sorting: the most popular and the newest subtitled ones', (t) async {
    final site = _Site(own: true, sorts: ['Relevance', 'Newest', 'Most viewed']);
    await open(t, site);
    await tap(t, 'English subtitles');
    expect(site.asked.last, startsWith('filter 2+2'));
    await tap(t, 'Latest');
    expect(site.asked.last, startsWith('filter 2+1'));
    expect(App.settings.sourceSubtitles, {'s': 'English'});
    await tap(t, 'All videos');
    expect(site.asked.last, startsWith('latest'));
    await close(t);
  });

  testWidgets('a site that can do it although its extension can’t: with every list, category and search', (t) async {
    final site = _Site(own: false, name: 'MissAV', genres: true);
    await open(t, site);
    expect(find.text('Chinese subtitles'), findsOneWidget, reason: 'there from the start');
    await tap(t, 'English subtitles');
    expect(site.asked.last, startsWith('popular english-subtitle'));
    expect(find.text('Video 1 from the site'), findsWidgets);
    await tap(t, 'Latest');
    expect(site.asked.last, startsWith('latest english-subtitle'));
    await tap(t, 'Filters');
    await tap(t, 'Comedy');
    await tap(t, 'Apply');
    expect(site.asked.last, startsWith('search english-subtitle genre 1'));
    await tap(t, 'Chinese subtitles');
    expect(site.asked.last, startsWith('search chinese-subtitle genre 1'), reason: 'the category stays');
    await tap(t, 'Popular');
    expect(site.asked.last, startsWith('popular chinese-subtitle'));
    expect(find.text('Filters'), findsOneWidget, reason: 'and the category is off again');
    await search(t, 'cats');
    expect(site.asked.last, startsWith('search chinese-subtitle "cats"'));
    await tap(t, 'All videos');
    expect(site.asked.last, startsWith('search "cats"'), reason: 'the search stays');
    await tap(t, 'English subtitles');
    // Opened again, it goes straight there.
    final again = _Site(own: false, name: 'MissAV');
    await open(t, again);
    expect(again.asked.first, 'popular english-subtitle 1');
    await tap(t, 'All videos');
    expect(again.asked.last, startsWith('popular '));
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
