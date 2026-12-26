import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/models.dart';
import '../core/services.dart';
import '../sources/filters.dart';
import '../sources/source.dart';
import '../sources/subtitled.dart';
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

  /// The source's filters as it ships them, and as currently applied. The subtitles it can
  /// filter by aren't in there: that's [_subs], which goes on top of any list.
  List<SourceFilter> _defaults = const [];
  List<SourceFilter> _filters = const [];
  int get _active => activeFilterCount(_filters, _defaults);

  /// The subtitles asked for, or null for everything.
  String? _subs;

  /// The source's own ways to ask for them, and the ones named by what has loaded.
  List<SubtitleOption> _subOptions = const [];
  final Set<String> _subsSeen = {};

  /// Pages in a row that had nothing with [_subs]: after a while Ink stops looking by itself.
  int _dry = 0;
  static const _dryLimit = 8;

  SubtitleOption? get _subOption => _subOptions.where((o) => o.language == _subs).firstOrNull;

  /// How to ask the site for subtitles its extension has no filter for.
  late final Map<String, Map<String, dynamic>> _site = widget.source.kind == MediaKind.anime ? siteSubtitles(widget.source) : const {};

  bool get _searchTakesFilters => _source?.filtersApplyToSearch ?? true;

  /// The source's own filter is picking them out.
  bool get _ownFilter => _subOption != null && (query.isEmpty || _searchTakesFilters);

  /// The lists to choose from. A source's own subtitle filter only goes with Popular and
  /// Latest when it can sort by them; when it can't, there is just the one subtitled list.
  Map<_Mode, String> get _tabs {
    bool sorts(bool popular) => _subOption == null || sortFilters([for (final f in _defaults) f.clone()], popular: popular);
    final latest = widget.source.supportsLatest && sorts(false), popular = sorts(true);
    return {
      if (popular || !latest) _Mode.popular: popular ? 'Popular' : 'Subtitled',
      if (latest) _Mode.latest: 'Latest',
      if (mode == _Mode.search) _Mode.search: '“$query”',
      if (mode == _Mode.filtered) _Mode.filtered: query.isEmpty ? 'Filtered' : 'Filtered “$query”',
    };
  }

  /// [from] with the subtitle choice on, as the source's own filter takes it.
  List<SourceFilter> _withSubs(List<SourceFilter> from) {
    final all = [for (final f in from) f.clone()];
    _subOption?.turnOn(all);
    return all;
  }

  List<Entry> get _visible {
    final want = _subs;
    // What the site picks out is right even when a video's name and link don't say so.
    if (want == null || _site.containsKey(want)) return _items;
    // Some sources forget their filters during a search, so there the names count when they say anything.
    if (_ownFilter && (query.isEmpty || !hasSubtitles(_subsSeen, want))) return _items;
    return [for (final e in _items) if (hasSubtitles(subtitlesOf(e), want)) e];
  }

  List<String> get _subChoices {
    if (widget.source.kind != MediaKind.anime) return const [];
    final all = {for (final o in _subOptions) o.language, ..._site.keys, ..._subsSeen, ?_subs};
    if (_subOptions.isEmpty && _site.isEmpty && all.length > 1) all.add(anySubs);
    int rank(String l) => l == anySubs ? 0 : (l == 'English' ? 1 : 2);
    return all.toList()..sort((a, b) => rank(a) != rank(b) ? rank(a) - rank(b) : a.compareTo(b));
  }

  void _pickSubs(String? want) {
    if (want == _subs) return;
    App.settings.update((s) => want == null ? s.sourceSubtitles.remove(widget.source.id) : s.sourceSubtitles[widget.source.id] = want);
    final asked = _ownFilter || _site.containsKey(_subs);
    _subs = want;
    _dry = 0;
    if (asked || _ownFilter || _site.containsKey(want)) {
      _reset();
    } else {
      setState(() {});
      _fill();
    }
  }

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      if (_scroll.position.extentAfter < 600) _loadMore();
    });
    if (widget.source.kind == MediaKind.anime) _subs = App.settings.sourceSubtitles[widget.source.id];
    if (_subs == null) {
      _reset();
      _loadFilters();
    } else {
      // The source's own filter decides what to ask for, so it comes first.
      _loading = true;
      _loadFilters().then((_) {
        if (mounted) _reset();
      });
    }
  }

  Future<void> _loadFilters() async {
    try {
      final s = _source ??= await App.extensions.source(widget.source.id);
      final d = await s.filters();
      if (!mounted || d.isEmpty) return;
      setState(() {
        _defaults = d;
        _filters = [for (final f in d) f.clone()];
        _subOptions = widget.source.kind == MediaKind.anime ? subtitleOptions(d) : const [];
      });
    } catch (_) {
      // No filters is a fine answer; the catalogue still works.
    }
  }

  Future<void> _openFilters() async {
    final r = await showFilterPanel(
      context,
      sourceName: widget.source.name,
      current: _withSubs(_filters),
      defaults: _defaults,
      appliesToSearch: _source?.filtersApplyToSearch ?? true,
    );
    if (r == null || !mounted) return;
    // The subtitle choice is in that list too: take it out, and keep the two in step.
    final on = _subOptions.where((o) => o.isOn(r)).firstOrNull;
    if (on != null || _subOption != null) {
      _subs = on?.language;
      App.settings.update((s) => on == null ? s.sourceSubtitles.remove(widget.source.id) : s.sourceSubtitles[widget.source.id] = on.language);
      for (final o in _subOptions) {
        if (o.isOn(r)) o.turnOff(r, _defaults);
      }
    }
    _filters = r;
    if (_active > 0) {
      // Filters win over a search the source can't combine them with.
      if (!_searchTakesFilters) {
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
    if (!_tabs.containsKey(mode)) mode = _tabs.keys.first;
    setState(() {
      _items.clear();
      _dry = 0;
      _seen.clear();
      _page = 0;
      _hasNext = true;
      _error = null;
      _loading = false;
    });
    _loadMore();
  }

  /// The filters may have failed to load for the same reason.
  void _retry() {
    if (_defaults.isEmpty) _loadFilters();
    _reset();
  }

  /// Loads until the window is full.
  void _fill() => WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _scroll.hasClients && _scroll.position.maxScrollExtent < 200) _loadMore();
      });

  Future<void> _loadMore() async {
    if (_loading || !_hasNext || _error != null || _dry >= _dryLimit) return;
    final gen = _generation;
    setState(() => _loading = true);
    try {
      final s = _source ??= await App.extensions.source(widget.source.id);
      final next = _page + 1;
      final how = _site[_subs];
      final own = _subOption != null;
      // Popular and Latest through the source's own filter: its subtitled videos, sorted that way.
      List<SourceFilter> sorted({required bool popular}) {
        final f = _withSubs(_defaults);
        sortFilters(f, popular: popular);
        return f;
      }

      final res = await switch (mode) {
        _Mode.popular when how != null => s.adjusted(SourceList.popular, how, next),
        _Mode.latest when how != null => s.adjusted(SourceList.latest, how, next),
        _Mode.search when how != null => s.adjusted(SourceList.search, how, next, query: query),
        _Mode.filtered when how != null => s.adjusted(SourceList.search, how, next, query: query, filters: _filters),
        _Mode.popular when own => s.filtered('', sorted(popular: true), next),
        _Mode.latest when own => s.filtered('', sorted(popular: false), next),
        _Mode.search when own && s.filtersApplyToSearch => s.filtered(query, _withSubs(_filters), next),
        _Mode.popular => s.popular(next),
        _Mode.latest => s.latest(next),
        _Mode.search => s.search(query, next),
        _Mode.filtered => s.filtered(query, _withSubs(_filters), next),
      };
      if (gen != _generation || !mounted) return;
      final fresh = res.entries.where((e) => _seen.add(e.path)).toList();
      setState(() {
        final before = _visible.length;
        _items.addAll(fresh);
        for (final e in fresh) {
          _subsSeen.addAll(subtitlesOf(e));
        }
        _dry = _visible.length > before ? 0 : _dry + 1;
        _page = next;
        // Some sources repeat the last page forever; stop when nothing new arrives.
        _hasNext = res.hasNextPage && fresh.isNotEmpty;
        _loading = false;
      });
      _fill();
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
    final items = _visible, choices = _subChoices;
    final stopped = _dry >= _dryLimit && _hasNext && !_loading;
    final lookFurther = InkButton(
      label: 'Look further',
      icon: Icons.search_rounded,
      onPressed: () {
        _dry = 0;
        _loadMore();
      },
    );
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
                  final keep = _active > 0 && (query.isEmpty || _searchTakesFilters);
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
              items: _tabs,
              value: mode,
              onChanged: (m) {
                if (m == mode) return;
                // Popular and Latest are the whole list again (the subtitle choice stays).
                query = '';
                _searchCtl.clear();
                _filters = [for (final f in _defaults) f.clone()];
                mode = m;
                _reset();
              },
            ),
          ),
        ),
        SliverToBoxAdapter(child: Padding(padding: EdgeInsets.symmetric(horizontal: Gap.page), child: Divider(color: p.hairline))),
        if (choices.isNotEmpty)
          SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.fromLTRB(Gap.page, Gap.md, Gap.page, 0),
              child: Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
                Icon(Icons.subtitles_rounded, size: 18, color: p.inkMuted),
                for (final c in <String?>[null, ...choices])
                  ChoicePill(
                    label: c == null ? 'All videos' : (c == anySubs ? 'Subtitled' : '$c subtitles'),
                    selected: _subs == c,
                    onTap: () => _pickSubs(c),
                  ),
              ]),
            ),
          ),
        if (items.isEmpty && _error != null)
          SliverFillRemaining(hasScrollBody: false, child: ErrorNotice(error: _error!, onRetry: _retry))
        else if (_subs != null && items.isEmpty && !_loading && (stopped || !_hasNext))
          SliverFillRemaining(
            hasScrollBody: false,
            child: Notice(
              title: stopped ? 'No subtitled videos so far' : 'No subtitled videos here',
              body: stopped
                  ? 'None of the ${_items.length} videos Ink looked through are marked as subtitled.'
                  : query.isNotEmpty
                      ? 'Nothing found for “$query” has these subtitles.'
                      : mode == _Mode.filtered
                          ? 'Nothing that matches these filters has these subtitles.'
                          : 'Nothing in this list has these subtitles.',
              action: stopped ? lookFurther : InkButton(label: 'Show all videos', onPressed: () => _pickSubs(null)),
            ),
          )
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
              itemCount: items.length + (_loading ? 12 : 0),
              itemBuilder: (context, i) {
                if (i >= items.length) return const _TileSkeleton();
                final e = items[i];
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
        if (items.isNotEmpty && stopped) SliverToBoxAdapter(child: Center(child: lookFurther)),
        if (items.isNotEmpty && _error != null)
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
