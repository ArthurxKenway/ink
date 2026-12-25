import 'package:flutter/material.dart';

import '../platform/form_factor.dart';
import '../core/extensions.dart';
import '../core/models.dart';
import '../core/services.dart';
import '../theme/ink_theme.dart';
import '../ui/primitives.dart';
import '../ui/shell.dart';
import 'source_screen.dart';

enum _Tab { sources, extensions }

class BrowseScreen extends StatefulWidget {
  const BrowseScreen({super.key});

  static final _searchFocus = FocusNode(debugLabel: 'browse search');

  /// Y button: jump to the search box.
  static void focusSearch() => WidgetsBinding.instance.addPostFrameCallback((_) => _searchFocus.requestFocus());

  @override
  State<BrowseScreen> createState() => _BrowseScreenState();
}

class _BrowseScreenState extends State<BrowseScreen> {
  _Tab tab = _Tab.sources;
  MediaKind kind = MediaKind.anime;
  String filter = '';
  final _search = TextEditingController();

  @override
  void initState() {
    super.initState();
    // Follow the text itself, so no keystroke is missed while the tab changes.
    _search.addListener(() {
      if (tab == _Tab.extensions && filter != _search.text) setState(() => filter = _search.text);
    });
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    return ListenableBuilder(
      listenable: App.extensions,
      builder: (context, _) {
        final installed = App.extensions.sources.where((s) => s.kind == kind).toList();
        final top = [
            PageHeader(
              title: 'Browse',
              trailing: _Tools(children: [
                Segmented<MediaKind>(
                  items: {for (final k in MediaKind.values) k: k.label},
                  value: kind,
                  onChanged: (k) {
                    setState(() => kind = k);
                    if (tab == _Tab.extensions && App.extensions.available(k) == null) App.extensions.refreshAvailable(k);
                  },
                ),
                const SizedBox(width: Gap.sm),
                InkSearchField(
                  controller: _search,
                  focusNode: BrowseScreen._searchFocus,
                  hint: tab == _Tab.sources ? 'Search all ${kind.adjective} sources' : 'Search extensions',
                  width: 260,
                  onChanged: tab == _Tab.extensions ? (v) => setState(() => filter = v) : null,
                  onSubmitted: tab == _Tab.sources
                      ? (q) {
                          if (q.trim().isEmpty) return;
                          Navigator.of(context).push(inkRoute(GlobalSearchScreen(kind: kind, query: q.trim())));
                        }
                      : null,
                ),
              ]),
              bottom: TextTabs<_Tab>(
                items: const {_Tab.sources: 'Sources', _Tab.extensions: 'Extensions'},
                counts: {_Tab.sources: installed.length},
                value: tab,
                onChanged: (t) {
                  _search.clear();
                  setState(() {
                    tab = t;
                    filter = '';
                  });
                  if (t == _Tab.extensions && App.extensions.available(kind) == null) App.extensions.refreshAvailable(kind);
                },
              ),
            ),
            Padding(padding: EdgeInsets.symmetric(horizontal: Gap.page), child: Divider(color: p.hairline)),
            if (kind != MediaKind.novel) _BridgeBanner(state: App.extensions.bridgeState, message: App.extensions.bridgeMessage),
        ];
        final list = tab == _Tab.sources
            ? _SourcesList(sources: installed, kind: kind, onFindMore: () {
                setState(() => tab = _Tab.extensions);
                if (App.extensions.available(kind) == null) App.extensions.refreshAvailable(kind);
              })
            : _ExtensionsList(kind: kind, filter: filter);
        // A phone held sideways has no room for both: there the top scrolls away.
        if (MediaQuery.sizeOf(context).height < 480) {
          return NestedScrollView(headerSliverBuilder: (_, _) => [for (final w in top) SliverToBoxAdapter(child: w)], body: list);
        }
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [...top, Expanded(child: list)]);
      },
    );
  }
}

/// The kinds and the search: side by side, or under each other on a phone.
class _Tools extends HeaderTools {
  const _Tools({required super.children});

  @override
  Widget build(BuildContext context) => MediaQuery.sizeOf(context).width < 720
      ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          for (final c in children) c is SizedBox ? const SizedBox(height: Gap.md) : c is InkSearchField ? Row(children: [Expanded(child: c)]) : c,
        ])
      : super.build(context);
}

class _BridgeBanner extends StatelessWidget {
  const _BridgeBanner({required this.state, this.message});
  final BridgeState state;
  final String? message;

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    // Stopped is normal: it starts by itself when an anime source needs it.
    if (state == BridgeState.running || state == BridgeState.stopped) return const SizedBox.shrink();
    final (String title, String body) = switch (state) {
      BridgeState.unsupported => ('These sources need the Ink app', 'Aniyomi extensions run in ink-bridge, which this preview build can’t start.'),
      BridgeState.notConfigured => ('ink-bridge isn’t set up', message ?? 'Point Ink at Java and ink-bridge.jar in Settings.'),
      BridgeState.starting => ('Starting ink-bridge…', 'Aniyomi extensions will appear in a moment.'),
      BridgeState.failed => ('ink-bridge failed to start', message ?? ''),
      _ => ('ink-bridge is stopped', 'Start it to browse and install Aniyomi extensions.'),
    };
    return Container(
      margin: EdgeInsets.fromLTRB(Gap.page, Gap.lg, Gap.page, 0),
      padding: const EdgeInsets.fromLTRB(0, Gap.lg, Gap.lg, Gap.lg),
      decoration: BoxDecoration(
        color: p.surface.withValues(alpha: .8),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: p.hairline),
      ),
      child: Row(
        children: [
          Padding(
            padding: const EdgeInsets.only(left: Gap.lg, right: Gap.lg),
            child: Icon(Icons.info_outline_rounded, size: 20, color: p.seal),
          ),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: InkType.title(p.ink)),
              const SizedBox(height: 3),
              Text(body, style: InkType.caption(p.inkMuted)),
            ]),
          ),
          if (state != BridgeState.unsupported && state != BridgeState.starting)
            InkButton(label: 'Open settings', onPressed: () => AppShell.of(context).go(Destination.settings)),
        ],
      ),
    );
  }
}

class _SourcesList extends StatelessWidget {
  const _SourcesList({required this.sources, required this.kind, required this.onFindMore});
  final List<SourceRef> sources;
  final MediaKind kind;
  final VoidCallback onFindMore;

  @override
  Widget build(BuildContext context) {
    if (sources.isEmpty) {
      return Notice(
        title: 'No ${kind.adjective} sources installed',
        body: switch (kind) {
          MediaKind.novel => 'Sources are LNReader plugins. Pick some from the Extensions tab; they install in a second.',
          MediaKind.anime => 'Sources are Aniyomi extensions. Add a repository in Settings, then install from the Extensions tab.',
          MediaKind.manga => 'Sources are Mihon (Tachiyomi) extensions. Add a repository in Settings, then install from the Extensions tab.',
        },
        action: InkButton(label: 'Find extensions', style: InkButtonStyle.primary, onPressed: onFindMore),
      );
    }
    final byLang = <String, List<SourceRef>>{};
    for (final s in sources) {
      (byLang[s.lang.isEmpty ? 'Other' : s.lang] ??= []).add(s);
    }
    final langs = byLang.keys.toList()..sort();
    return ListView(
      padding: EdgeInsets.fromLTRB(Gap.page, Gap.md, Gap.page, Gap.page),
      children: [
        for (final l in langs) ...[
          Padding(padding: const EdgeInsets.only(top: Gap.lg, bottom: Gap.xs), child: SectionLabel(l)),
          for (final s in byLang[l]!) _SourceRow(source: s),
        ],
      ],
    );
  }
}

class _SourceRow extends StatelessWidget {
  const _SourceRow({required this.source});
  final SourceRef source;

  void _open(BuildContext context, bool latest) =>
      Navigator.of(context).push(inkRoute(SourceScreen(source: source, latest: latest)));

  /// The extension this source came from (an LNReader plugin id or an Aniyomi package).
  String? get _extensionId => source.kind == MediaKind.novel ? source.id.substring(3) : source.extensionId;

  Future<void> _menu(BuildContext context, Offset pos) async {
    final r = await showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(pos.dx, pos.dy, pos.dx, pos.dy),
      items: [
        const PopupMenuItem(value: 'popular', child: Text('Popular')),
        if (source.supportsLatest) const PopupMenuItem(value: 'latest', child: Text('Latest')),
        if (_extensionId != null) ...[
          const PopupMenuDivider(),
          PopupMenuItem(value: 'uninstall', child: Text('Uninstall', style: InkType.label(context.ink.danger))),
        ],
      ],
    );
    if (!context.mounted) return;
    switch (r) {
      case 'popular':
        _open(context, false);
      case 'latest':
        _open(context, true);
      case 'uninstall':
        final kept = App.library.items(source.kind).where((i) => i.entry.sourceId == source.id).length;
        final ok = await confirm(
          context,
          title: 'Uninstall ${source.name}?',
          body: kept == 0
              ? 'You can install it again from the Extensions tab.'
              : '$kept title${kept == 1 ? '' : 's'} in your library come from it. They stay, but won’t open until it’s installed again.',
          action: 'Uninstall',
        );
        if (!ok || !context.mounted) return;
        try {
          await App.extensions.uninstall(source.kind, _extensionId!);
          if (context.mounted) toast(context, '${source.name} uninstalled');
        } catch (e) {
          if (context.mounted) toast(context, e is InkException ? e.message : '$e');
        }
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    return Hover(
      onTap: () => _open(context, false),
      onMenu: (at) => _menu(context, at),
      cursor: SystemMouseCursors.click,
      builder: (context, h) => GestureDetector(
        onTap: () => _open(context, false),
        onSecondaryTapUp: (d) => _menu(context, d.globalPosition),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          decoration: BoxDecoration(color: p.ink.withValues(alpha: h ? .08 : 0), borderRadius: BorderRadius.circular(12)),
          child: Container(
          height: 60,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            children: [
              ExtIcon(url: source.iconUrl, name: source.name, size: 36),
              const SizedBox(width: Gap.md),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(source.name, style: InkType.title(p.ink)),
                    if (source.site != null)
                      Text(Uri.tryParse(source.site!)?.host ?? source.site!, style: InkType.caption(p.inkFaint)),
                  ],
                ),
              ),
              if (h || touchUi) ...[
                if (!touchUi) InkButton(label: 'Popular', dense: true, style: InkButtonStyle.ghost, onPressed: () => _open(context, false)),
                if (source.supportsLatest)
                  InkButton(label: 'Latest', dense: true, style: InkButtonStyle.ghost, onPressed: () => _open(context, true)),
                Builder(
                  builder: (context) => InkIconButton(
                    icon: Icons.more_horiz_rounded,
                    tooltip: 'More',
                    size: 28,
                    onPressed: () {
                      final box = context.findRenderObject() as RenderBox;
                      _menu(context, box.localToGlobal(Offset(0, box.size.height)));
                    },
                  ),
                ),
              ] else
                Icon(Icons.chevron_right_rounded, size: 18, color: p.inkFaint),
            ],
          ),
        ),
        ),
      ),
    );
  }
}

class ExtIcon extends StatelessWidget {
  const ExtIcon({super.key, this.url, required this.name, this.size = 30});
  final String? url;
  final String name;
  final double size;

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    final letter = Container(
      color: p.raised,
      alignment: Alignment.center,
      child: Text(name.isEmpty ? '?' : name.characters.first.toUpperCase(), style: InkType.heading(p.inkMuted).copyWith(fontSize: size * .5)),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(6),
      child: SizedBox(
        width: size,
        height: size,
        child: url == null
            ? letter
            : Image.network(
                App.http.imageUrl(url!, const {}),
                fit: BoxFit.cover,
                frameBuilder: (context, child, frame, sync) => sync || frame != null ? child : letter,
                errorBuilder: (_, _, _) => letter,
              ),
      ),
    );
  }
}

enum _ExtShow { all, installed, updates, available }

class _ExtensionsList extends StatefulWidget {
  const _ExtensionsList({required this.kind, required this.filter});
  final MediaKind kind;
  final String filter;
  @override
  State<_ExtensionsList> createState() => _ExtensionsListState();
}

/// Every extension in your repositories, narrowed by search, install state and language.
class _ExtensionsListState extends State<_ExtensionsList> {
  _ExtShow show = _ExtShow.all;

  /// Picked languages; empty means your languages from Settings.
  Set<String>? langs;
  bool adult = false;

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    final kind = widget.kind;
    final ext = App.extensions;
    final listings = ext.available(kind);
    final repos = [
      ...App.settings.reposFor(kind),
      if (kind == MediaKind.novel) ...App.settings.ireaderRepos,
      if (kind == MediaKind.novel) ...App.settings.shosetsuRepos,
      if (kind == MediaKind.anime) ...App.settings.cloudstreamRepos,
    ];
    if (repos.isEmpty) {
      return Notice(
        title: 'No ${switch (kind) { MediaKind.novel => 'LNReader', MediaKind.anime => 'Aniyomi', MediaKind.manga => 'Mihon' }} repositories',
        body: switch (kind) {
          MediaKind.anime => 'Ink doesn’t ship with an anime repository. Add the index.min.json URL of an Aniyomi extension repository you trust, or a Cloudstream repo.json, in Settings → Anime extensions.',
          MediaKind.manga => 'Ink doesn’t ship with a manga repository. Add the index.min.json or index.pb URL of a Mihon or Tachiyomi extension repository you trust in Settings → Manga extensions. Forks that keep the same format (Komikku, TachiyomiSY, Aniyomi’s manga side) work too.',
          MediaKind.novel => 'Add an LNReader plugin repository (plugins.min.json) an IReader repository (index.min.json) or a Shosetsu repository (index.json) in Settings → Novel extensions.',
        },
        action: InkButton(label: 'Open settings', onPressed: () => AppShell.of(context).go(Destination.settings)),
      );
    }
    if (listings == null || (ext.isLoadingAvailable(kind) && listings.isEmpty)) {
      return ListView(
        padding: EdgeInsets.fromLTRB(Gap.page, Gap.xl, Gap.page, 0),
        children: [for (var i = 0; i < 8; i++) const Padding(padding: EdgeInsets.only(bottom: 14), child: Skeleton(height: 40))],
      );
    }
    final visible = listings.where((l) => !l.nsfw || App.settings.showNsfw).toList();
    final chosen = langs ?? {...App.settings.languages.where((l) => visible.any((x) => x.lang == l))};
    final q = widget.filter.toLowerCase().trim();

    bool matchShow(ExtensionListing l) => switch (show) {
          _ExtShow.all => true,
          _ExtShow.installed => ext.installedVersion(l) != null,
          _ExtShow.updates => ext.hasUpdate(l),
          _ExtShow.available => ext.installedVersion(l) == null,
        };
    bool matchQuery(ExtensionListing l) =>
        q.isEmpty || l.name.toLowerCase().contains(q) || l.lang.toLowerCase().contains(q) || (l.site ?? '').toLowerCase().contains(q);
    bool matchLang(ExtensionListing l) => chosen.isEmpty || chosen.contains(l.lang);
    bool matchAdult(ExtensionListing l) => !adult || l.nsfw;

    final shown = visible.where((l) => matchShow(l) && matchQuery(l) && matchLang(l) && matchAdult(l)).toList();
    shown.sort((a, b) {
      int rank(ExtensionListing l) => ext.hasUpdate(l) ? 0 : (ext.installedVersion(l) != null ? 1 : 2);
      final r = rank(a).compareTo(rank(b));
      return r != 0 ? r : a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });

    // Counts for the chips, each ignoring its own filter.
    int countShow(_ExtShow s) {
      final keep = show;
      show = s;
      final n = visible.where((l) => matchShow(l) && matchQuery(l) && matchLang(l) && matchAdult(l)).length;
      show = keep;
      return n;
    }

    final langCounts = <String, int>{};
    for (final l in visible.where((l) => matchShow(l) && matchQuery(l) && matchAdult(l))) {
      langCounts[l.lang] = (langCounts[l.lang] ?? 0) + 1;
    }
    final langOrder = langCounts.keys.toList()
      ..sort((a, b) {
        final c = (chosen.contains(b) ? 1 : 0).compareTo(chosen.contains(a) ? 1 : 0);
        return c != 0 ? c : langCounts[b]!.compareTo(langCounts[a]!);
      });
    final updates = listings.where(ext.hasUpdate).toList();

    return CustomScrollView(slivers: [
      SliverToBoxAdapter(
        child: Padding(
          padding: EdgeInsets.fromLTRB(Gap.page, Gap.md, Gap.page, 0),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
              for (final (s, label) in const [
                (_ExtShow.all, 'All'),
                (_ExtShow.installed, 'Installed'),
                (_ExtShow.updates, 'Updates'),
                (_ExtShow.available, 'Not installed'),
              ])
                ChoicePill(label: label, count: countShow(s), selected: show == s, onTap: () => setState(() => show = s)),
              if (App.settings.showNsfw)
                ChoicePill(label: '18+ only', selected: adult, onTap: () => setState(() => adult = !adult)),
            ]),
            const SizedBox(height: 12),
            SizedBox(
              height: 42,
              child: ListView(
                scrollDirection: Axis.horizontal,
                clipBehavior: Clip.none,
                padding: const EdgeInsets.symmetric(vertical: 4),
                children: [
                  ChoicePill(
                    label: 'All languages',
                    icon: Icons.translate_rounded,
                    selected: chosen.isEmpty,
                    onTap: () => setState(() => langs = {}),
                  ),
                  for (final l in langOrder) ...[
                    const SizedBox(width: 8),
                    ChoicePill(
                      label: l.isEmpty ? 'Other' : l,
                      count: langCounts[l],
                      selected: chosen.contains(l),
                      onTap: () => setState(() {
                        final next = {...chosen};
                        next.contains(l) ? next.remove(l) : next.add(l);
                        langs = next;
                      }),
                    ),
                  ],
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: Gap.sm),
              child: Row(children: [
                Text('${shown.length} of ${visible.length} extensions', style: InkType.caption(p.inkMuted)),
                const Spacer(),
                if (updates.isNotEmpty) ...[
                  InkButton(
                    label: 'Update all (${updates.length})',
                    icon: Icons.upgrade_rounded,
                    dense: true,
                    style: InkButtonStyle.primary,
                    busy: updates.any((l) => ext.busy.contains(l.id)),
                    onPressed: () async {
                      var failed = 0;
                      for (final l in updates) {
                        try {
                          await ext.install(l);
                        } catch (_) {
                          failed++;
                        }
                      }
                      if (context.mounted) {
                        toast(context, failed == 0 ? 'All up to date' : '${updates.length - failed} updated, $failed failed');
                      }
                    },
                  ),
                  const SizedBox(width: Gap.sm),
                ],
                InkButton(
                  label: 'Refresh',
                  icon: Icons.refresh_rounded,
                  dense: true,
                  style: InkButtonStyle.ghost,
                  busy: ext.isLoadingAvailable(kind),
                  onPressed: () => ext.refreshAvailable(kind),
                ),
              ]),
            ),
            if (ext.availableErrors[kind] != null)
              Padding(
                padding: const EdgeInsets.only(bottom: Gap.md),
                child: Text(ext.availableErrors[kind]!, style: InkType.caption(p.danger)),
              ),
          ]),
        ),
      ),
      if (shown.isEmpty)
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: Gap.page, vertical: Gap.xl),
            child: Text('No extensions match these filters.', style: InkType.body(p.inkMuted)),
          ),
        ),
      SliverPadding(
        padding: EdgeInsets.fromLTRB(Gap.page, 0, Gap.page, Gap.page),
        sliver: SliverList.builder(itemCount: shown.length, itemBuilder: (context, i) => _ExtensionRow(listing: shown[i])),
      ),
    ]);
  }
}

class _ExtensionRow extends StatelessWidget {
  const _ExtensionRow({required this.listing});
  final ExtensionListing listing;

  Future<void> _run(BuildContext context, Future<void> Function() f, String done) async {
    try {
      await f();
      if (context.mounted) toast(context, done);
    } catch (e) {
      if (context.mounted) toast(context, e is InkException ? e.message : '$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    final ext = App.extensions;
    final installed = ext.installedVersion(listing);
    final update = ext.hasUpdate(listing);
    final busy = ext.busy.contains(listing.id);
    return Container(
      height: 56,
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: p.hairline.withValues(alpha: .6)))),
      child: Row(
        children: [
          ExtIcon(url: listing.iconUrl, name: listing.name),
          const SizedBox(width: Gap.md),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  Flexible(child: Text(listing.name, overflow: TextOverflow.ellipsis, style: InkType.title(p.ink))),
                  if (listing.nsfw) ...[const SizedBox(width: 6), Text('18+', style: InkType.numeric(p.danger, size: 10.5))],
                ]),
                const SizedBox(height: 2),
                Text(
                  [listing.lang, 'v${listing.version}', if (installed != null && update) 'installed v$installed'].join('  ·  '),
                  style: InkType.caption(p.inkFaint),
                ),
              ],
            ),
          ),
          if (installed == null)
            InkButton(
              label: 'Install',
              dense: true,
              busy: busy,
              onPressed: () => _run(context, () => ext.install(listing), '${listing.name} installed'),
            )
          else ...[
            if (update)
              Padding(
                padding: const EdgeInsets.only(right: Gap.sm),
                child: InkButton(
                  label: 'Update',
                  dense: true,
                  style: InkButtonStyle.primary,
                  busy: busy,
                  onPressed: () => _run(context, () => ext.install(listing), '${listing.name} updated'),
                ),
              ),
            InkButton(
              label: 'Uninstall',
              dense: true,
              style: InkButtonStyle.ghost,
              onPressed: busy ? null : () => _run(context, () => ext.uninstall(listing.kind, listing.id), '${listing.name} removed'),
            ),
          ],
        ],
      ),
    );
  }
}
