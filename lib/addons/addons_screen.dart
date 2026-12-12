import 'dart:async';

import 'package:flutter/material.dart';

import '../core/models.dart';
import '../core/services.dart';
import '../theme/ink_theme.dart';
import '../ui/cover.dart';
import '../ui/primitives.dart';
import '../ui/shell.dart';
import 'addon_media.dart';
import 'stremio_addon_service.dart';

/// Movies & TV: everything your Stremio addons offer, in one place.
/// Continue watching and your list on top, then each addon's catalogs as rows.
class AddonsScreen extends StatefulWidget {
  const AddonsScreen({super.key});
  @override
  State<AddonsScreen> createState() => _AddonsScreenState();
}

class _AddonsScreenState extends State<AddonsScreen> {
  String _query = '';
  Timer? _debounce;

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  void _search(String v) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 450), () => setState(() => _query = v.trim()));
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([App.addons, App.library]),
      builder: (context, _) {
        final addons = App.addons.addons;
        final rows = App.addons.rows;
        final canSearch = addons.any((a) => a.catalogs.any((c) => c.searchable));
        final mine = App.library.all(kind: MediaKind.anime).where((i) => i.entry.isAddon).toList();
        final watching = App.library.history().where((i) => i.entry.isAddon).take(20).toList();
        return ListView(
          padding: EdgeInsets.only(bottom: Gap.page * 2),
          children: [
            PageHeader(
              title: 'Movies & TV',
              subtitle: addons.isEmpty ? null : 'From ${addons.length} addon${addons.length == 1 ? '' : 's'}',
              trailing: canSearch ? InkSearchField(hint: 'Search movies and shows', width: 320, onChanged: _search, onSubmitted: (v) => setState(() => _query = v.trim())) : null,
            ),
            if (addons.isEmpty)
              Padding(
                padding: EdgeInsets.all(Gap.page),
                child: Notice(
                  icon: Icons.extension_rounded,
                  title: 'Add a Stremio addon to start',
                  body: 'Movies & TV shows what your addons offer. Ink doesn’t come with any: in Settings → Stremio addons, paste the manifest.json address of each addon you use. '
                      'You’ll want one that lists titles (catalogs and details) and one or more that find streams.',
                  action: InkButton(label: 'Open Settings', style: InkButtonStyle.primary, onPressed: () => AppShell.of(context).go(Destination.settings)),
                ),
              )
            else if (_query.isNotEmpty)
              _SearchResults(key: ValueKey(_query), query: _query)
            else ...[
              if (watching.isNotEmpty)
                _Row(
                  title: 'Continue watching',
                  count: watching.length,
                  tiles: [for (final it in watching) _libraryTile(context, it, resume: true)],
                ),
              if (mine.isNotEmpty) _Row(title: 'Your list', count: mine.length, tiles: [for (final it in mine) _libraryTile(context, it)]),
              for (final (a, c) in rows) _CatalogRow(key: ValueKey('${a.id}/${c.type}/${c.id}'), addon: a, catalog: c),
              if (rows.isEmpty)
                Padding(
                  padding: EdgeInsets.all(Gap.page),
                  child: const Notice(
                    icon: Icons.view_carousel_rounded,
                    title: 'No catalogs yet',
                    body: 'Your addons find streams but none of them lists titles. Add an addon that provides catalogs and details to browse here.',
                  ),
                ),
            ],
          ],
        );
      },
    );
  }

  Widget Function(BuildContext) _libraryTile(BuildContext context, LibraryItem it, {bool resume = false}) => (context) {
        final last = it.lastUnitPath == null ? null : it.units.where((u) => u.path == it.lastUnitPath).firstOrNull;
        final label = last == null || it.units.length <= 1 ? (it.entry.extra['year'] as String?) : '${last.extra['label'] ?? ''} ${last.name}'.trim();
        return CoverTile(
          entry: it.entry,
          subtitle: label,
          inLibrary: it.inLibrary,
          onTap: () => AppShell.of(context).openEntry(it.entry),
        );
      };
}

/// A titled row of posters that scrolls sideways.
class _Row extends StatelessWidget {
  const _Row({required this.title, required this.tiles, this.count, this.trailing, this.loading = false, this.error});
  final String title;
  final int? count;
  final List<Widget Function(BuildContext)> tiles;
  final Widget? trailing;
  final bool loading;
  final String? error;

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    final w = Gap.compact ? 118.0 : 150.0;
    return Padding(
      padding: const EdgeInsets.only(top: 26),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(padding: EdgeInsets.symmetric(horizontal: Gap.page), child: SectionLabel(title, count: count, trailing: trailing)),
        const SizedBox(height: 8),
        if (error != null)
          Padding(padding: EdgeInsets.symmetric(horizontal: Gap.page, vertical: 8), child: Text(error!, style: InkType.caption(p.inkFaint)))
        else
          SizedBox(
            height: w * 1.5 + 60,
            child: FocusTraversalGroup(
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                clipBehavior: Clip.none,
                padding: EdgeInsets.symmetric(horizontal: Gap.page - 6, vertical: 6),
                itemCount: loading ? 8 : tiles.length,
                separatorBuilder: (_, _) => const SizedBox(width: 10),
                itemBuilder: (context, i) => SizedBox(
                  width: w,
                  child: loading
                      ? Column(children: [AspectRatio(aspectRatio: 2 / 3, child: Skeleton(height: double.infinity, radius: 8))])
                      : tiles[i](context),
                ),
              ),
            ),
          ),
      ]),
    );
  }
}

Widget Function(BuildContext) metaTile(AddonMeta m) => (context) {
      final e = entryFromMeta(m);
      final kept = App.library[e.key];
      return CoverTile(
        entry: kept?.entry ?? e,
        subtitle: m.releaseInfo,
        inLibrary: kept?.inLibrary ?? false,
        onTap: () => AppShell.of(context).openEntry(kept?.entry.merge(e) ?? e),
      );
    };

class _CatalogRow extends StatefulWidget {
  const _CatalogRow({super.key, required this.addon, required this.catalog});
  final AddonManifest addon;
  final AddonCatalog catalog;
  @override
  State<_CatalogRow> createState() => _CatalogRowState();
}

class _CatalogRowState extends State<_CatalogRow> {
  static final Map<String, List<AddonMeta>> _cache = {};
  late Future<List<AddonMeta>> _f;

  String get _key => '${widget.addon.baseUrl}|${widget.catalog.type}|${widget.catalog.id}';

  @override
  void initState() {
    super.initState();
    final hit = _cache[_key];
    _f = hit != null ? Future.value(hit) : App.addons.catalog(widget.addon, widget.catalog).then((l) => _cache[_key] = l);
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.catalog;
    final title = '${c.name} · ${_typeLabel(c.type)}';
    return FutureBuilder<List<AddonMeta>>(
      future: _f,
      builder: (context, snap) {
        if (snap.hasError) return _Row(title: title, tiles: const [], error: '${widget.addon.name} didn’t answer: ${snap.error}');
        final list = snap.data;
        if (list != null && list.isEmpty) return const SizedBox.shrink();
        return _Row(
          title: title,
          loading: list == null,
          tiles: [for (final m in list ?? const <AddonMeta>[]) metaTile(m)],
          trailing: list == null
              ? null
              : InkButton(
                  label: 'See all',
                  dense: true,
                  style: InkButtonStyle.ghost,
                  onPressed: () => AppShell.of(context).push(CatalogScreen(addon: widget.addon, catalog: c, first: list)),
                ),
        );
      },
    );
  }
}

String _typeLabel(String t) => switch (t) {
      'movie' => 'Movies',
      'series' => 'Shows',
      'anime' => 'Anime',
      'tv' => 'TV',
      'channel' => 'Channels',
      _ => t.isEmpty ? t : t[0].toUpperCase() + t.substring(1),
    };

class _SearchResults extends StatefulWidget {
  const _SearchResults({super.key, required this.query});
  final String query;
  @override
  State<_SearchResults> createState() => _SearchResultsState();
}

class _SearchResultsState extends State<_SearchResults> {
  final List<(AddonManifest, AddonCatalog, List<AddonMeta>)> _found = [];
  bool _done = false;
  StreamSubscription? _sub;

  @override
  void initState() {
    super.initState();
    _sub = App.addons.search(widget.query).listen(
          (r) => setState(() => _found.add(r)),
          onDone: () => mounted ? setState(() => _done = true) : null,
        );
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    final shown = _found.where((r) => r.$3.isNotEmpty).toList();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (final (a, c, l) in shown) _Row(title: '${_typeLabel(c.type)} · ${a.name}', count: l.length, tiles: [for (final m in l) metaTile(m)]),
      if (!_done)
        Padding(
          padding: EdgeInsets.all(Gap.page),
          child: Row(children: [
            SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: p.inkMuted)),
            const SizedBox(width: 12),
            Text('Searching your addons…', style: InkType.caption(p.inkMuted)),
          ]),
        )
      else if (shown.isEmpty)
        Padding(padding: EdgeInsets.all(Gap.page), child: Notice(title: 'Nothing found for “${widget.query}”', body: 'None of your addons that can search found it.')),
    ]);
  }
}

/// A whole catalog as a grid, loading more as you scroll, with genre filters.
class CatalogScreen extends StatefulWidget {
  const CatalogScreen({super.key, required this.addon, required this.catalog, this.first = const []});
  final AddonManifest addon;
  final AddonCatalog catalog;
  final List<AddonMeta> first;
  @override
  State<CatalogScreen> createState() => _CatalogScreenState();
}

class _CatalogScreenState extends State<CatalogScreen> {
  late final List<AddonMeta> _items = [...widget.first];
  String? _genre;
  bool _loading = false, _end = false;
  Object? _error;

  @override
  void initState() {
    super.initState();
    if (_items.isEmpty) _more();
  }

  Future<void> _more() async {
    if (_loading || _end) return;
    setState(() => _loading = true);
    try {
      final l = await App.addons.catalog(widget.addon, widget.catalog, genre: _genre, skip: _items.length);
      if (!mounted) return;
      final seen = {for (final m in _items) m.id};
      final fresh = l.where((m) => !seen.contains(m.id)).toList();
      setState(() {
        _items.addAll(fresh);
        _end = fresh.isEmpty;
      });
    } catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _setGenre(String? g) {
    setState(() {
      _genre = g;
      _items.clear();
      _end = false;
      _error = null;
    });
    _more();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.catalog;
    final w = Gap.compact ? 118.0 : 150.0;
    return NotificationListener<ScrollNotification>(
      onNotification: (n) {
        if (n.metrics.pixels > n.metrics.maxScrollExtent - 600) _more();
        return false;
      },
      child: CustomScrollView(slivers: [
        SliverToBoxAdapter(
          child: PageHeader(
            title: c.name,
            subtitle: '${_typeLabel(c.type)} · ${widget.addon.name}',
            onBack: () => Navigator.of(context).maybePop(),
            bottom: c.genres.isEmpty
                ? null
                : SizedBox(
                    height: 40,
                    child: ListView(scrollDirection: Axis.horizontal, children: [
                      if (!c.genreRequired) Padding(padding: const EdgeInsets.only(right: 8), child: ChoicePill(label: 'All', selected: _genre == null, onTap: () => _setGenre(null))),
                      for (final g in c.genres)
                        Padding(padding: const EdgeInsets.only(right: 8), child: ChoicePill(label: g, selected: _genre == g, onTap: () => _setGenre(g))),
                    ]),
                  ),
          ),
        ),
        SliverPadding(
          padding: EdgeInsets.fromLTRB(Gap.page - 6, Gap.lg, Gap.page - 6, Gap.page),
          sliver: SliverGrid.builder(
            gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: w + 10, childAspectRatio: w / (w * 1.5 + 56), mainAxisSpacing: 10, crossAxisSpacing: 10),
            itemCount: _items.length,
            itemBuilder: (context, i) => metaTile(_items[i])(context),
          ),
        ),
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.only(bottom: 40),
            child: Center(
              child: _error != null
                  ? ErrorNotice(error: _error!, onRetry: () {
                      setState(() => _error = null);
                      _more();
                    })
                  : _loading
                      ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))
                      : const SizedBox.shrink(),
            ),
          ),
        ),
      ]),
    );
  }
}
