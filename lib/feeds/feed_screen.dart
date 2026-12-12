import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/models.dart';
import '../core/services.dart';
import '../downloads/downloads_drawer.dart';
import '../downloads/local_download_engine.dart';
import '../theme/ink_theme.dart';
import '../ui/art.dart';
import '../ui/primitives.dart';
import '../ui/shell.dart';
import 'feed_source_service.dart';

/// Your feeds, from the Downloads drawer.
class FeedsHomeScreen extends StatelessWidget {
  const FeedsHomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    return ListenableBuilder(
      listenable: App.feeds,
      builder: (context, _) {
        final feeds = App.feeds.feeds;
        return ListView(padding: EdgeInsets.only(bottom: Gap.page), children: [
          const PageHeader(title: 'Feeds', subtitle: 'RSS, Atom and OPDS feeds you follow'),
          SizedBox(height: Gap.lg),
          if (feeds.isEmpty)
            Padding(
              padding: EdgeInsets.all(Gap.page),
              child: Notice(
                icon: Icons.rss_feed_rounded,
                title: 'No feeds yet',
                body: 'Add RSS, Atom or OPDS feed addresses in Settings → Feeds: an itch.io feed, an Internet Archive collection, a book catalog.',
                action: InkButton(label: 'Open Settings', style: InkButtonStyle.primary, onPressed: () => AppShell.of(context).go(Destination.settings)),
              ),
            ),
          for (final (i, f) in feeds.indexed)
            Padding(
              padding: EdgeInsets.symmetric(horizontal: Gap.page - 8),
              child: Hover(
                onTap: () => openFeed(context, f.url, f.title),
                autofocus: i == 0,
                ring: 12,
                cursor: SystemMouseCursors.click,
                builder: (context, h) => GestureDetector(
                  onTap: () => openFeed(context, f.url, f.title),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 120),
                    margin: const EdgeInsets.symmetric(vertical: 3),
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(color: p.ink.withValues(alpha: h ? .08 : .03), borderRadius: BorderRadius.circular(12)),
                    child: Row(children: [
                      Icon(f.kind == FeedKind.opds ? Icons.menu_book_rounded : Icons.rss_feed_rounded, color: p.inkMuted),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(f.title, style: InkType.label(p.ink).copyWith(fontWeight: FontWeight.w700, fontSize: 15)),
                          const SizedBox(height: 2),
                          Text(f.url, maxLines: 1, overflow: TextOverflow.ellipsis, style: InkType.numeric(p.inkFaint, size: 11.5)),
                        ]),
                      ),
                      Icon(Icons.chevron_right_rounded, color: p.inkFaint),
                    ]),
                  ),
                ),
              ),
            ),
        ]);
      },
    );
  }
}

void openFeed(BuildContext context, String url, [String? title]) => AppShell.of(context).push(FeedScreen(url: url, title: title));

/// One feed page: its entries, OPDS shelves, search when the catalog offers it,
/// and downloads straight into the Downloads list.
class FeedScreen extends StatefulWidget {
  const FeedScreen({super.key, required this.url, this.title});
  final String url;
  final String? title;
  @override
  State<FeedScreen> createState() => _FeedScreenState();
}

class _FeedScreenState extends State<FeedScreen> {
  FeedDoc? doc;
  final List<FeedEntry> entries = [];
  String? next;
  String? searchTemplate;

  /// Narrows the entries already loaded, by title, author or description.
  String filter = '';

  List<FeedEntry> get shown {
    final q = filter.trim().toLowerCase();
    if (q.isEmpty) return entries;
    final words = q.split(RegExp(r'\s+'));
    return [
      for (final e in entries)
        if (words.every((w) => '${e.title} ${e.author ?? ''} ${e.summary ?? ''}'.toLowerCase().contains(w))) e,
    ];
  }
  Object? error;
  bool loading = true, loadingMore = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final d = await App.feeds.fetch(widget.url);
      if (!mounted) return;
      setState(() {
        doc = d;
        entries
          ..clear()
          ..addAll(d.entries);
        next = d.next;
        loading = false;
      });
      final t = await App.feeds.searchTemplate(d);
      if (mounted) setState(() => searchTemplate = t);
    } catch (e) {
      if (mounted) {
        setState(() {
          error = e;
          loading = false;
        });
      }
    }
  }

  Future<void> _more() async {
    if (next == null || loadingMore) return;
    setState(() => loadingMore = true);
    try {
      final d = await App.feeds.fetch(next!);
      if (!mounted) return;
      setState(() {
        entries.addAll(d.entries);
        next = d.next != next ? d.next : null;
      });
    } catch (e) {
      if (mounted) toast(context, e is InkException ? e.message : '$e');
    } finally {
      if (mounted) setState(() => loadingMore = false);
    }
  }

  Future<void> _open(FeedEntry e) async {
    if (e.navigation != null) return openFeed(context, e.navigation!, e.title);
    if (e.downloads.isEmpty) {
      if (e.page != null) await launchUrl(Uri.parse(e.page!), mode: LaunchMode.externalApplication);
      return;
    }
    final link = e.downloads.length == 1 ? e.downloads.first : await _chooseFormat(e);
    if (link == null || !mounted) return;
    await startFeedDownload(context, link, e.title);
  }

  Future<FeedLink?> _chooseFormat(FeedEntry e) => showDialog<FeedLink>(
        context: context,
        builder: (context) {
          final p = context.ink;
          return Shortcuts(
            shortcuts: const {
              SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
              SingleActivator(LogicalKeyboardKey.gameButtonA): ActivateIntent(),
              SingleActivator(LogicalKeyboardKey.arrowDown): DirectionalFocusIntent(TraversalDirection.down),
              SingleActivator(LogicalKeyboardKey.arrowUp): DirectionalFocusIntent(TraversalDirection.up),
            },
            child: AlertDialog(
              title: Text(e.title, maxLines: 2, overflow: TextOverflow.ellipsis),
              content: SizedBox(
                width: 380,
                child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Text('Download as', style: InkType.caption(p.inkMuted)),
                  const SizedBox(height: 8),
                  for (final (i, l) in e.downloads.indexed)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: InkButton(
                        label: [l.format, if (l.size != null && l.size! > 0) sizeLabel(l.size!)].join('  ·  '),
                        icon: l.isTorrent ? Icons.hub_rounded : Icons.download_rounded,
                        autofocus: i == 0,
                        onPressed: () => Navigator.pop(context, l),
                      ),
                    ),
                ]),
              ),
              actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel'))],
            ),
          );
        },
      );

  void _search(String q) {
    if (q.trim().isEmpty || searchTemplate == null) return;
    openFeed(context, FeedSourceService.searchUrl(searchTemplate!, q), 'Search: ${q.trim()}');
  }

  @override
  Widget build(BuildContext context) {
    final d = doc;
    final list = shown;
    final filtering = filter.trim().isNotEmpty;
    return ListenableBuilder(
      listenable: App.feeds,
      builder: (context, _) {
        final subscribed = d != null && App.feeds.feeds.any((f) => f.url == d.url);
        return NotificationListener<ScrollNotification>(
          onNotification: (n) {
            if (n.metrics.pixels > n.metrics.maxScrollExtent - 500) _more();
            return false;
          },
          child: CustomScrollView(slivers: [
            SliverToBoxAdapter(
              child: PageHeader(
                title: d?.title ?? widget.title ?? 'Feed',
                subtitle: d == null
                    ? null
                    : [
                        switch (d.kind) { FeedKind.opds => 'OPDS catalog', FeedKind.atom => 'Atom feed', FeedKind.rss => 'RSS feed' },
                        filtering ? '${list.length} of ${entries.length}${next != null ? '+' : ''} entries' : '${entries.length}${next != null ? '+' : ''} entries',
                      ].join(' · '),
                bottom: d == null || entries.isEmpty
                    ? null
                    : Padding(
                        padding: const EdgeInsets.only(top: 14),
                        child: InkSearchField(hint: 'Filter these entries', width: 360, onChanged: (v) => setState(() => filter = v)),
                      ),
                onBack: () => Navigator.of(context).maybePop(),
                trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                  if (searchTemplate != null) ...[InkSearchField(hint: 'Search this catalog', width: 260, onSubmitted: _search), const SizedBox(width: 10)],
                  if (d != null)
                    InkButton(
                      label: subscribed ? 'Following' : 'Follow',
                      icon: subscribed ? Icons.check_rounded : Icons.add_rounded,
                      dense: true,
                      onPressed: subscribed ? null : () => App.feeds.subscribe(d),
                    ),
                ]),
              ),
            ),
            if (loading)
              SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.all(Gap.page),
                  child: Column(children: [for (var i = 0; i < 6; i++) const Padding(padding: EdgeInsets.only(top: 12), child: Skeleton(height: 64))]),
                ),
              )
            else if (error != null)
              SliverToBoxAdapter(child: Padding(padding: EdgeInsets.all(Gap.page), child: ErrorNotice(error: error!, onRetry: _load)))
            else if (filtering && list.isEmpty)
              SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.all(Gap.page),
                  child: Notice(
                    title: 'No entries match “${filter.trim()}”',
                    body: next != null ? 'Only the entries loaded so far are filtered. Load more to look further.' : 'Try fewer or different words.',
                    action: next != null ? InkButton(label: 'Load more', busy: loadingMore, onPressed: _more) : null,
                  ),
                ),
              )
            else if (entries.isEmpty)
              SliverToBoxAdapter(child: Padding(padding: EdgeInsets.all(Gap.page), child: const Notice(title: 'Nothing here', body: 'The feed has no entries right now.')))
            else
              SliverPadding(
                padding: EdgeInsets.fromLTRB(Gap.page - 8, Gap.md, Gap.page - 8, Gap.page),
                sliver: SliverList.builder(
                  itemCount: list.length + (next != null ? 1 : 0),
                  itemBuilder: (context, i) => i == list.length
                      ? Padding(
                          padding: const EdgeInsets.all(20),
                          child: Center(child: loadingMore ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2)) : InkButton(label: 'Load more', dense: true, onPressed: _more)),
                        )
                      : _EntryRow(key: ObjectKey(list[i]), entry: list[i], autofocus: i == 0 && !filtering, onOpen: () => _open(list[i])),
                ),
              ),
          ]),
        );
      },
    );
  }
}

/// Sends a feed link to the Downloads list.
Future<void> startFeedDownload(BuildContext context, FeedLink link, String title) async {
  if (!App.downloads.running) {
    toast(context, App.downloads.state == DownloadEngineState.missing ? 'This copy of Ink has no download engine.' : 'The download engine isn’t running. See Settings → Downloads.');
    return;
  }
  try {
    await App.downloads.addDownload(link.url, App.downloadDir);
    if (context.mounted) toast(context, 'Downloading “$title”', action: 'Show', onAction: () => showDownloadsDrawer(context));
  } catch (e) {
    if (context.mounted) toast(context, e is InkException ? [e.message, ?e.hint].join(' ') : '$e');
  }
}

class _EntryRow extends StatelessWidget {
  const _EntryRow({super.key, required this.entry, required this.onOpen, this.autofocus = false});
  final FeedEntry entry;
  final VoidCallback onOpen;
  final bool autofocus;

  static String _date(DateTime d) {
    final l = d.toLocal();
    return '${l.year}-${l.month.toString().padLeft(2, '0')}-${l.day.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    final e = entry;
    final size = e.downloads.map((l) => l.size ?? 0).fold<int>(0, (a, b) => b > a ? b : a);
    final meta = [
      ?e.author,
      if (e.updated != null) _date(e.updated!),
      if (e.downloads.isNotEmpty) e.downloads.map((l) => l.format).toSet().join(', '),
      if (size > 0) sizeLabel(size),
    ].join('  ·  ');
    final (IconData icon, String hint) = e.navigation != null
        ? (Icons.chevron_right_rounded, 'Open')
        : e.downloads.isNotEmpty
            ? (Icons.download_rounded, 'Download')
            : e.page != null
                ? (Icons.open_in_new_rounded, 'Open page')
                : (Icons.remove_rounded, '');
    return Hover(
      onTap: onOpen,
      autofocus: autofocus,
      ring: 12,
      cursor: SystemMouseCursors.click,
      builder: (context, h) => GestureDetector(
        onTap: onOpen,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          margin: const EdgeInsets.symmetric(vertical: 3),
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(color: p.ink.withValues(alpha: h ? .08 : .03), borderRadius: BorderRadius.circular(12)),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (e.cover != null) ...[
              ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: SizedBox(width: 48, height: 68, child: ArtImage(sources: [e.cover], fallback: Container(color: p.raised))),
              ),
              const SizedBox(width: 12),
            ],
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(e.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: InkType.label(p.ink).copyWith(fontWeight: FontWeight.w600, fontSize: 15, height: 1.3)),
                if (meta.isNotEmpty) ...[
                  const SizedBox(height: 3),
                  Text(meta, maxLines: 1, overflow: TextOverflow.ellipsis, style: InkType.caption(p.inkFaint)),
                ],
                if ((e.summary ?? '').isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(e.summary!, maxLines: 2, overflow: TextOverflow.ellipsis, style: InkType.caption(p.inkMuted).copyWith(height: 1.4)),
                ],
              ]),
            ),
            const SizedBox(width: 10),
            Tooltip(message: hint, child: Padding(padding: const EdgeInsets.only(top: 4), child: Icon(icon, size: 20, color: h ? p.seal : p.inkFaint))),
          ]),
        ),
      ),
    );
  }
}
