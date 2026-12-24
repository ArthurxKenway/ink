import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/models.dart';
import '../core/services.dart';
import '../sources/filters.dart';
import '../sources/source.dart';
import '../theme/ink_theme.dart';
import '../ui/cover.dart';
import '../ui/primitives.dart';
import '../ui/shell.dart';
import 'browse_screen.dart';
import 'filter_panel.dart';

enum _Mode { popular, latest, search, filtered }

/// Right-click on a catalogue cover: keep it (or let it go) without opening it.
Future<void> entryQuickMenu(BuildContext context, Entry e, Offset pos) async {
  final kept = App.library.contains(e);
  final r = await showMenu<String>(
    context: context,
    position: RelativeRect.fromLTRB(pos.dx, pos.dy, pos.dx, pos.dy),
    items: [
      const PopupMenuItem(value: 'open', child: Text('Open')),
      PopupMenuItem(value: 'toggle', child: Text(kept ? 'Remove from library' : 'Add to library')),
    ],
  );
  if (!context.mounted) return;
  switch (r) {
    case 'open':
      AppShell.of(context).openEntry(e);
    case 'toggle':
      if (kept) {
        final snap = App.library.removeMany([e.key]);
        toast(context, 'Removed “${e.title}”', action: 'Undo', onAction: () => App.library.restore(snap));
      } else {
        App.library.setInLibrary(e, true);
        toast(context, 'Kept “${e.title}”');
        // Fetch the chapter list quietly so unread counts are right straight away.
        App.extensions
            .source(e.sourceId)
            .then((s) => s.details(e))
            .then((r) => App.library.applyFetchedUnits(e.merge(r.$1), r.$2))
            .ignore();
      }
  }
}

/// Paged catalogue of one source: popular, latest or search results.
class SourceScreen extends StatefulWidget {
  const SourceScreen({super.key, required this.source, this.latest = false, this.query});
  final SourceRef source;
  final bool latest;
  final String? query;

  @override
  State<SourceScreen> createState() => _SourceScreenState();
}

class _SourceScreenState extends State<SourceScreen> {
  late _Mode mode = widget.query != null ? _Mode.search : (widget.latest ? _Mode.latest : _Mode.popular);
  late String query = widget.query ?? '';
  final List<Entry> _items = [];
  final Set<String> _seen = {};
  int _page = 0;
  bool _hasNext = true;
  bool _loading = false;
  Object? _error;
  int _generation = 0;
  InkSource? _source;
  final _scroll = ScrollController();
  late final _searchCtl = TextEditingController(text: widget.query ?? '');

  /// The source's filters as it ships them, and as currently applied.
  List<SourceFilter> _defaults = const [];
  List<SourceFilter> _filters = const [];
  int get _active => activeFilterCount(_filters, _defaults);

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      if (_scroll.position.extentAfter < 600) _loadMore();
    });
    _reset();
    _loadFilters();
  }

  Future<void> _loadFilters() async {
    try {
      final s = _source ??= await App.extensions.source(widget.source.id);
      final d = await s.filters();
      if (!mounted || d.isEmpty) return;
      setState(() {
        _defaults = d;
        _filters = [for (final f in d) f.clone()];
      });
    } catch (_) {
      // No filters is a fine answer; the catalogue still works.
    }
  }

  Future<void> _openFilters() async {
    final r = await showFilterPanel(
      context,
      sourceName: widget.source.name,
      current: _filters,
      defaults: _defaults,
      appliesToSearch: _source?.filtersApplyToSearch ?? true,
    );
    if (r == null || !mounted) return;
    _filters = r;
    if (_active > 0) {
      // Filters win over a search the source can't combine them with.
      if (!(_source?.filtersApplyToSearch ?? true)) {
        query = '';
        _searchCtl.clear();
      }
      mode = _Mode.filtered;
    } else if (mode == _Mode.filtered) {
      mode = query.isEmpty ? _Mode.popular : _Mode.search;
    }
    _reset();
  }

  @override
  void dispose() {
    _scroll.dispose();
    _searchCtl.dispose();
    super.dispose();
  }

  void _reset() {
    _generation++;
    setState(() {
      _items.clear();
      _seen.clear();
      _page = 0;
      _hasNext = true;
      _error = null;
      _loading = false;
    });
    _loadMore();
  }

  Future<void> _loadMore() async {
    if (_loading || !_hasNext || _error != null) return;
    final gen = _generation;
    setState(() => _loading = true);
    try {
      final s = _source ??= await App.extensions.source(widget.source.id);
      final next = _page + 1;
      final res = switch (mode) {
        _Mode.popular => await s.popular(next),
        _Mode.latest => await s.latest(next),
        _Mode.search => await s.search(query, next),
        _Mode.filtered => await s.filtered(query, _filters, next),
      };
      if (gen != _generation || !mounted) return;
      final fresh = res.entries.where((e) => _seen.add(e.path)).toList();
      setState(() {
        _items.addAll(fresh);
        _page = next;
        // Some sources repeat the last page forever; stop when nothing new arrives.
        _hasNext = res.hasNextPage && fresh.isNotEmpty;
        _loading = false;
      });
      // Fill tall windows.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _scroll.hasClients && _scroll.position.maxScrollExtent < 200) _loadMore();
      });
    } catch (e) {
      if (gen != _generation || !mounted) return;
      setState(() {
        _error = e;
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    return CustomScrollView(
      controller: _scroll,
      slivers: [
        SliverToBoxAdapter(
          child: PageHeader(
            onBack: () => Navigator.of(context).maybePop(),
            title: widget.source.name,
            trailing: HeaderTools(children: [
              InkSearchField(
                hint: 'Search ${widget.source.name}',
                width: 260,
                controller: _searchCtl,
                onSubmitted: (q) {
                  query = q.trim();
                  // A search keeps the filters when the source can combine them.
                  final keep = _active > 0 && (query.isEmpty || (_source?.filtersApplyToSearch ?? true));
                  mode = keep ? _Mode.filtered : (query.isEmpty ? _Mode.popular : _Mode.search);
                  _reset();
                },
              ),
              if (_defaults.isNotEmpty) ...[
                const SizedBox(width: Gap.md),
                InkButton(
                  label: _active == 0 ? 'Filters' : 'Filters · $_active',
                  icon: Icons.tune_rounded,
                  style: _active == 0 ? InkButtonStyle.secondary : InkButtonStyle.primary,
                  onPressed: _openFilters,
                ),
              ],
              if (widget.source.site != null) ...[
                const SizedBox(width: Gap.xs),
                InkIconButton(
                  icon: Icons.open_in_new_rounded,
                  tooltip: 'Open site in browser',
                  onPressed: () => launchUrl(Uri.parse(widget.source.site!)),
                ),
              ],
            ]),
            bottom: TextTabs<_Mode>(
              items: {
                _Mode.popular: 'Popular',
                if (widget.source.supportsLatest) _Mode.latest: 'Latest',
                if (mode == _Mode.search) _Mode.search: '“$query”',
                if (mode == _Mode.filtered) _Mode.filtered: query.isEmpty ? 'Filtered' : 'Filtered “$query”',
              },
              value: mode,
              onChanged: (m) {
                if (m == mode) return;
                mode = m;
                _reset();
              },
            ),
          ),
        ),
        SliverToBoxAdapter(child: Padding(padding: EdgeInsets.symmetric(horizontal: Gap.page), child: Divider(color: p.hairline))),
        if (_items.isEmpty && _error != null)
          SliverFillRemaining(hasScrollBody: false, child: ErrorNotice(error: _error!, onRetry: _reset))
        else if (_items.isEmpty && !_loading && !_hasNext)
          SliverFillRemaining(
            hasScrollBody: false,
            child: Notice(
              title: switch (mode) {
                _Mode.search => 'No results for “$query”',
                _Mode.filtered => 'Nothing matches these filters',
                _ => 'This source returned nothing',
              },
              body: mode == _Mode.filtered ? 'Loosen a filter or two and try again.' : 'Try another search, or open the site to check it’s up.',
              action: mode == _Mode.filtered ? InkButton(label: 'Edit filters', icon: Icons.tune_rounded, onPressed: _openFilters) : null,
            ),
          )
        else
          SliverPadding(
            padding: EdgeInsets.fromLTRB(Gap.page, Gap.xl, Gap.page, Gap.lg),
            sliver: SliverGrid.builder(
              gridDelegate: coverGridDelegate(),
              itemCount: _items.length + (_loading ? 12 : 0),
              itemBuilder: (context, i) {
                if (i >= _items.length) return const _TileSkeleton();
                final e = _items[i];
                return ListenableBuilder(
                  listenable: App.library,
                  builder: (context, _) => CoverTile(
                    entry: e,
                    inLibrary: App.library.contains(e),
                    onTap: () => AppShell.of(context).openEntry(e),
                    onSecondaryTap: (pos) => entryQuickMenu(context, e, pos),
                  ),
                );
              },
            ),
          ),
        if (_items.isNotEmpty && _error != null)
          SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.only(bottom: Gap.page),
              child: Center(
                child: InkButton(
                  label: 'Couldn’t load more. Retry',
                  icon: Icons.refresh_rounded,
                  onPressed: () {
                    setState(() => _error = null);
                    _loadMore();
                  },
                ),
              ),
            ),
          ),
        SliverToBoxAdapter(child: SizedBox(height: Gap.page)),
      ],
    );
  }
}

class _TileSkeleton extends StatelessWidget {
  const _TileSkeleton();
  @override
  Widget build(BuildContext context) => const Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: Skeleton()),
          SizedBox(height: 10),
          Skeleton(height: 11, width: 120),
          SizedBox(height: 6),
          Skeleton(height: 11, width: 70),
        ],
      );
}

/// Searches every installed source of a kind at once; one row per source.
class GlobalSearchScreen extends StatefulWidget {
  const GlobalSearchScreen({super.key, required this.kind, required this.query});
  final MediaKind kind;
  final String query;

  @override
  State<GlobalSearchScreen> createState() => _GlobalSearchScreenState();
}

class _GlobalSearchScreenState extends State<GlobalSearchScreen> {
  late final List<SourceRef> sources = App.extensions.sources.where((s) => s.kind == widget.kind).toList();
  final Map<String, Future<CatalogPage>> _results = {};

  @override
  void initState() {
    super.initState();
    for (final s in sources) {
      _results[s.id] = App.extensions.source(s.id).then((src) => src.search(widget.query, 1)).timeout(const Duration(seconds: 60));
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    return ListView(
      padding: EdgeInsets.only(bottom: Gap.page),
      children: [
        PageHeader(
          onBack: () => Navigator.of(context).maybePop(),
          title: '“${widget.query}”',
          subtitle: 'Across ${sources.length} ${widget.kind.adjective} source${sources.length == 1 ? '' : 's'}',
        ),
        if (sources.isEmpty) const Notice(title: 'No sources installed', body: 'Install some from the Extensions tab first.'),
        for (final s in sources)
          FutureBuilder<CatalogPage>(
            future: _results[s.id],
            builder: (context, snap) {
              return Padding(
                padding: EdgeInsets.fromLTRB(Gap.page, Gap.xl, 0, 0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(children: [
                      ExtIcon(url: s.iconUrl, name: s.name, size: 20),
                      const SizedBox(width: Gap.sm),
                      Expanded(
                        child: Row(children: [
                          Flexible(child: Text(s.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: InkType.title(p.ink))),
                          const SizedBox(width: Gap.sm),
                          if (snap.hasData) Text('${snap.data!.entries.length}', style: InkType.numeric(p.inkFaint)),
                        ]),
                      ),
                      if (snap.hasData && snap.data!.entries.isNotEmpty)
                        InkButton(
                          label: 'See all',
                          dense: true,
                          style: InkButtonStyle.ghost,
                          onPressed: () => Navigator.of(context).push(inkRoute(SourceScreen(source: s, query: widget.query))),
                        ),
                      SizedBox(width: Gap.page),
                    ]),
                    const SizedBox(height: Gap.md),
                    SizedBox(
                      height: snap.hasError || (snap.hasData && snap.data!.entries.isEmpty) ? 24 : 250,
                      child: snap.hasError
                          ? Text(snap.error is InkException ? (snap.error as InkException).message : '${snap.error}', style: InkType.caption(p.danger))
                          : snap.hasData && snap.data!.entries.isEmpty
                              ? Text('No results', style: InkType.caption(p.inkFaint))
                              : ListView.separated(
                                  scrollDirection: Axis.horizontal,
                                  itemCount: snap.hasData ? snap.data!.entries.length : 6,
                                  separatorBuilder: (_, _) => const SizedBox(width: 18),
                                  itemBuilder: (context, i) => SizedBox(
                                    width: 130,
                                    child: !snap.hasData
                                        ? const _TileSkeleton()
                                        : ListenableBuilder(
                                            listenable: App.library,
                                            builder: (context, _) => CoverTile(
                                              entry: snap.data!.entries[i],
                                              inLibrary: App.library.contains(snap.data!.entries[i]),
                                              onTap: () => AppShell.of(context).openEntry(snap.data!.entries[i]),
                                              onSecondaryTap: (pos) => entryQuickMenu(context, snap.data!.entries[i], pos),
                                            ),
                                          ),
                                  ),
                                ),
                    ),
                  ],
                ),
              );
            },
          ),
      ],
    );
  }
}
