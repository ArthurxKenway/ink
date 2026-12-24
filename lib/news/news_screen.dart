import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../browser/web_browser_screen.dart';
import '../core/models.dart';
import '../core/services.dart';
import '../feeds/feed_source_service.dart';
import '../platform/form_factor.dart';
import '../theme/ink_theme.dart';
import '../ui/brand.dart';
import '../ui/primitives.dart';
import '../ui/shell.dart';
import 'article.dart';
import 'news_service.dart';

String timeAgo(DateTime? t) {
  if (t == null) return '';
  final d = DateTime.now().difference(t.toLocal());
  if (d.isNegative || d.inMinutes < 1) return 'just now';
  if (d.inHours < 1) return '${d.inMinutes} min ago';
  if (d.inDays < 1) return '${d.inHours} h ago';
  if (d.inDays < 7) return '${d.inDays} d ago';
  const m = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  final l = t.toLocal();
  return '${l.day} ${m[l.month - 1]}${l.year == DateTime.now().year ? '' : ' ${l.year}'}';
}

/// Opens a story's page in the Web tab (or the system browser without one).
void openOnSite(BuildContext context, String url) {
  if (webBrowserSupported) {
    webOpenRequests.value = url;
    AppShell.of(context).go(Destination.web);
  } else {
    launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
  }
}

/// News: the latest stories from the sites you follow, read inside Ink.
class NewsScreen extends StatefulWidget {
  const NewsScreen({super.key});
  @override
  State<NewsScreen> createState() => _NewsScreenState();
}

class _NewsScreenState extends State<NewsScreen> {
  String? source; // feed address, or null for all
  String filter = '';
  final _search = TextEditingController();

  NewsService get news => NewsService.instance;

  @override
  void initState() {
    super.initState();
    news.ensureSeeded().then((_) => news.refresh());
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _open(NewsItem it) => AppShell.of(context).push(ArticleScreen(item: it));

  void _remove(FeedSubscription f) {
    final at = App.feeds.feeds.indexOf(f);
    App.feeds.unsubscribe(f);
    if (source == f.url) setState(() => source = null);
    toast(context, 'Removed ${f.title}', action: 'Undo', onAction: () => App.feeds.restore(f, at));
  }

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    return ListenableBuilder(
      listenable: Listenable.merge([news, App.feeds]),
      builder: (context, _) {
        final feeds = App.feeds.feeds;
        if (source != null && !feeds.any((f) => f.url == source)) source = null;
        final q = filter.trim().toLowerCase();
        final all = news.items(source: source).where((it) => q.isEmpty || it.title.toLowerCase().contains(q) || (it.summary?.toLowerCase().contains(q) ?? false)).toList();
        final failed = [for (final f in feeds) if (news.errors.containsKey(f.url) && (source == null || source == f.url)) f];
        final width = MediaQuery.sizeOf(context).width;

        return CustomScrollView(slivers: [
          SliverToBoxAdapter(
            child: PageHeader(
              title: 'News',
              subtitle: feeds.isEmpty ? null : 'The latest from ${feeds.length} source${feeds.length == 1 ? '' : 's'}',
              trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                if (width > 900) ...[
                  InkSearchField(hint: 'Filter stories', width: 220, controller: _search, onChanged: (v) => setState(() => filter = v)),
                  const SizedBox(width: Gap.sm),
                ],
                InkIconButton(
                  icon: Icons.refresh_rounded,
                  tooltip: 'Refresh',
                  onPressed: news.loading ? null : () => news.refresh(force: true),
                ),
                const SizedBox(width: Gap.xs),
                InkButton(label: 'Add source', icon: Icons.add_rounded, onPressed: () => showAddNewsSource(context)),
              ]),
              bottom: feeds.isEmpty
                  ? null
                  : SizedBox(
                      height: 36,
                      child: ListView(scrollDirection: Axis.horizontal, children: [
                        _SourceChip(label: 'All', selected: source == null, onTap: () => setState(() => source = null)),
                        for (final f in feeds)
                          _SourceChip(
                            label: f.title,
                            selected: source == f.url,
                            busy: !news.loaded(f.url) && news.loading,
                            failed: news.errors.containsKey(f.url),
                            onTap: () => setState(() => source = f.url),
                            onMenu: (at) => _sourceMenu(f, at),
                          ),
                      ]),
                    ),
            ),
          ),
          if (failed.isNotEmpty)
            SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.fromLTRB(Gap.page, Gap.sm, Gap.page, 0),
                child: Text(
                  [for (final f in failed) '${f.title}: ${news.errors[f.url]}'].join('\n'),
                  style: InkType.caption(p.inkFaint).copyWith(height: 1.5),
                ),
              ),
            ),
          if (feeds.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: Notice(
                icon: Icons.newspaper_rounded,
                title: 'Follow some news sites',
                body: 'Add any site that has a feed: paste its address and Ink finds the feed.',
                action: InkButton(label: 'Add source', style: InkButtonStyle.primary, onPressed: () => showAddNewsSource(context)),
              ),
            )
          else if (all.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: news.loading
                  ? const Center(child: EnsoSpinner(size: 40, label: 'Getting the latest stories'))
                  : Notice(title: q.isNotEmpty ? 'No stories match “$filter”' : 'No stories yet', body: q.isEmpty ? 'Try Refresh, or check the sources above.' : null),
            )
          else ...[
            SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.fromLTRB(Gap.page, Gap.lg, Gap.page, 0),
                child: _TopStory(item: all.first, wide: width > 1000, onTap: () => _open(all.first)),
              ),
            ),
            SliverPadding(
              padding: EdgeInsets.fromLTRB(Gap.page, Gap.xl, Gap.page, Gap.page),
              sliver: isCompact(context)
                  ? SliverList.separated(
                      itemCount: all.length - 1,
                      separatorBuilder: (_, _) => Divider(color: context.ink.hairline, height: 1),
                      itemBuilder: (context, i) => _StoryCard(item: all[i + 1], compact: true, onTap: () => _open(all[i + 1])),
                    )
                  : SliverGrid.builder(
                gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: 380, mainAxisSpacing: 26, crossAxisSpacing: 20, mainAxisExtent: 330),
                itemCount: all.length - 1,
                itemBuilder: (context, i) => _StoryCard(item: all[i + 1], onTap: () => _open(all[i + 1])),
              ),
            ),
          ],
        ]);
      },
    );
  }

  Future<void> _sourceMenu(FeedSubscription f, Offset at) async {
    final v = await showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(at.dx, at.dy, at.dx, at.dy),
      items: const [
        PopupMenuItem(value: 'rename', child: Text('Rename')),
        PopupMenuItem(value: 'copy', child: Text('Copy feed address')),
        PopupMenuItem(value: 'remove', child: Text('Remove')),
      ],
    );
    if (!mounted) return;
    switch (v) {
      case 'rename':
        final c = TextEditingController(text: f.title);
        final name = await showDialog<String>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Rename source'),
            content: TextField(controller: c, autofocus: true, onSubmitted: (s) => Navigator.pop(context, s)),
            actions: [
              TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
              FilledButton(onPressed: () => Navigator.pop(context, c.text), child: const Text('Rename')),
            ],
          ),
        );
        if (name != null && name.trim().isNotEmpty) App.feeds.rename(f, name.trim());
      case 'copy':
        await Clipboard.setData(ClipboardData(text: f.url));
        if (mounted) toast(context, 'Copied');
      case 'remove':
        _remove(f);
    }
  }
}

class _SourceChip extends StatelessWidget {
  const _SourceChip({required this.label, required this.selected, required this.onTap, this.onMenu, this.busy = false, this.failed = false});
  final String label;
  final bool selected, busy, failed;
  final VoidCallback onTap;
  final void Function(Offset at)? onMenu;

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: Hover(
        onTap: onTap,
        onMenu: onMenu,
        ring: 99,
        cursor: SystemMouseCursors.click,
        builder: (context, h) => GestureDetector(
          onTap: onTap,
          onSecondaryTapUp: onMenu == null ? null : (d) => onMenu!(d.globalPosition),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            padding: const EdgeInsets.symmetric(horizontal: 14),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: selected ? p.ink : p.ink.withValues(alpha: h ? .1 : .05),
              borderRadius: BorderRadius.circular(99),
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              if (busy) ...[SizedBox(width: 10, height: 10, child: CircularProgressIndicator(strokeWidth: 1.5, color: selected ? p.canvas : p.inkFaint)), const SizedBox(width: 7)],
              if (failed && !busy) ...[Icon(Icons.error_outline_rounded, size: 13, color: selected ? p.canvas : p.inkFaint), const SizedBox(width: 6)],
              Text(label, style: InkType.label(selected ? p.canvas : p.inkMuted).copyWith(fontWeight: FontWeight.w600)),
            ]),
          ),
        ),
      ),
    );
  }
}

/// A story's picture, from its feed or else from its page.
class _ItemImage extends StatelessWidget {
  const _ItemImage({required this.item, this.radius = 12});
  final NewsItem item;
  final double radius;
  @override
  Widget build(BuildContext context) => item.entry.cover != null
      ? _StoryImage(url: item.entry.cover, radius: radius)
      : FutureBuilder<String?>(
          future: NewsService.instance.pictureFor(item),
          builder: (context, snap) => _StoryImage(url: snap.data, radius: radius),
        );
}

class _StoryImage extends StatelessWidget {
  const _StoryImage({required this.url, this.radius = 12});
  final String? url;
  final double radius;
  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    final empty = Container(color: p.ink.withValues(alpha: .05), child: Center(child: Icon(Icons.newspaper_rounded, color: p.inkFaint, size: 28)));
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: url == null
          ? empty
          : Image.network(
              App.http.imageUrl(url!, const {}),
              fit: BoxFit.cover,
              gaplessPlayback: true,
              cacheWidth: 900,
              errorBuilder: (_, _, _) => empty,
              frameBuilder: (context, child, frame, sync) => sync || frame != null ? child : empty,
            ),
    );
  }
}

class _Meta extends StatelessWidget {
  const _Meta(this.item);
  final NewsItem item;
  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    return Text.rich(
      TextSpan(children: [
        TextSpan(text: item.source.title, style: InkType.caption(p.seal).copyWith(fontWeight: FontWeight.w700)),
        if (item.when != null) TextSpan(text: '  ·  ${timeAgo(item.when)}', style: InkType.caption(p.inkFaint)),
      ]),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
  }
}

class _TopStory extends StatelessWidget {
  const _TopStory({required this.item, required this.wide, required this.onTap});
  final NewsItem item;
  final bool wide;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    final text = Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.center, children: [
      _Meta(item),
      const SizedBox(height: 10),
      Text(item.title, maxLines: 4, overflow: TextOverflow.ellipsis, style: InkType.hero(p.ink, size: wide ? 34 : 26).copyWith(height: 1.15)),
      if (item.summary != null) ...[
        const SizedBox(height: 12),
        Text(item.summary!, maxLines: 4, overflow: TextOverflow.ellipsis, style: InkType.body(p.inkMuted).copyWith(fontSize: 15, height: 1.5)),
      ],
    ]);
    return Hover(
      onTap: onTap,
      autofocus: true,
      ring: 16,
      cursor: SystemMouseCursors.click,
      builder: (context, h) => GestureDetector(
        onTap: onTap,
        child: AnimatedOpacity(
          duration: const Duration(milliseconds: 120),
          opacity: h ? .85 : 1,
          child: wide
              ? SizedBox(
                  height: 380,
                  child: Row(children: [
                    Expanded(flex: 3, child: _ItemImage(item: item, radius: 16)),
                    const SizedBox(width: 32),
                    Expanded(flex: 2, child: text),
                  ]),
                )
              : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  AspectRatio(aspectRatio: 16 / 9, child: _ItemImage(item: item, radius: 16)),
                  const SizedBox(height: 16),
                  text,
                ]),
        ),
      ),
    );
  }
}

class _StoryCard extends StatelessWidget {
  const _StoryCard({required this.item, required this.onTap, this.compact = false});

  /// A phone's list: the words, with a small picture beside them.
  final bool compact;
  final NewsItem item;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    if (compact) {
      return Hover(
        onTap: onTap,
        ring: 12,
        builder: (context, h) => GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  _Meta(item),
                  const SizedBox(height: 5),
                  Text(item.title, maxLines: 4, overflow: TextOverflow.ellipsis, style: InkType.title(p.ink).copyWith(fontSize: 15.5, height: 1.3, fontWeight: FontWeight.w700)),
                ]),
              ),
              const SizedBox(width: 14),
              SizedBox(width: 112, child: AspectRatio(aspectRatio: 4 / 3, child: _ItemImage(item: item))),
            ]),
          ),
        ),
      );
    }
    return Hover(
      onTap: onTap,
      ring: 14,
      cursor: SystemMouseCursors.click,
      builder: (context, h) => GestureDetector(
        onTap: onTap,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          AspectRatio(
            aspectRatio: 16 / 9,
            child: AnimatedScale(scale: h ? 1.02 : 1, duration: const Duration(milliseconds: 160), child: _ItemImage(item: item)),
          ),
          const SizedBox(height: 12),
          _Meta(item),
          const SizedBox(height: 6),
          Text(item.title, maxLines: 3, overflow: TextOverflow.ellipsis, style: InkType.title(h ? p.seal : p.ink).copyWith(fontSize: 17, height: 1.3, fontWeight: FontWeight.w700)),
          if (item.summary != null) ...[
            const SizedBox(height: 6),
            Expanded(child: Text(item.summary!, maxLines: 2, overflow: TextOverflow.ellipsis, style: InkType.caption(p.inkMuted).copyWith(height: 1.45))),
          ],
        ]),
      ),
    );
  }
}

// ------------------------------------------------------------------ reading

/// A story, read inside Ink: its words and pictures without the site around them.
class ArticleScreen extends StatefulWidget {
  const ArticleScreen({super.key, required this.item});
  final NewsItem item;
  @override
  State<ArticleScreen> createState() => _ArticleScreenState();
}

class _ArticleScreenState extends State<ArticleScreen> {
  late final Future<Article> _article = NewsService.instance.article(widget.item);
  double size = 19;

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    final it = widget.item;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.equal, control: true): () => setState(() => size = (size + 1).clamp(14, 28)),
        const SingleActivator(LogicalKeyboardKey.minus, control: true): () => setState(() => size = (size - 1).clamp(14, 28)),
      },
      child: Focus(
        autofocus: true,
        child: FutureBuilder<Article>(
          future: _article,
          builder: (context, snap) {
            final a = snap.data;
            return CustomScrollView(slivers: [
              SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.fromLTRB(Gap.page, Gap.lg, Gap.page, 0),
                  child: Row(children: [
                    InkButton(label: 'News', icon: Icons.arrow_back_rounded, style: InkButtonStyle.ghost, onPressed: () => Navigator.of(context).maybePop()),
                    const Spacer(),
                    InkIconButton(icon: Icons.text_decrease_rounded, tooltip: 'Smaller text (Ctrl+−)', onPressed: () => setState(() => size = (size - 1).clamp(14, 28))),
                    InkIconButton(icon: Icons.text_increase_rounded, tooltip: 'Larger text (Ctrl+=)', onPressed: () => setState(() => size = (size + 1).clamp(14, 28))),
                    if (it.link != null) ...[
                      const SizedBox(width: Gap.sm),
                      InkButton(label: webBrowserSupported ? 'Open in Web' : 'Open in browser', icon: Icons.public_rounded, onPressed: () => openOnSite(context, it.link!)),
                    ],
                  ]),
                ),
              ),
              SliverToBoxAdapter(
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 760),
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(Gap.page, Gap.xl, Gap.page, Gap.page * 2),
                      child: SelectionArea(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                          Text.rich(TextSpan(children: [
                            TextSpan(text: it.source.title, style: InkType.caption(p.seal).copyWith(fontWeight: FontWeight.w700)),
                            if ((a?.published ?? it.when) != null) TextSpan(text: '  ·  ${timeAgo(a?.published ?? it.when)}', style: InkType.caption(p.inkFaint)),
                            if (a?.byline != null) TextSpan(text: '  ·  ${a!.byline}', style: InkType.caption(p.inkFaint)),
                          ])),
                          const SizedBox(height: 12),
                          Text(a?.title ?? it.title, style: InkType.hero(p.ink, size: 36).copyWith(height: 1.15)),
                          const SizedBox(height: Gap.lg),
                          if (snap.connectionState != ConnectionState.done)
                            const Padding(padding: EdgeInsets.symmetric(vertical: 60), child: Center(child: EnsoSpinner(size: 36, label: 'Getting the story')))
                          else if (a != null) ..._body(context, a)
                          else
                            Notice(title: 'This story couldn’t be loaded', body: '${snap.error ?? ''}'),
                        ]),
                      ),
                    ),
                  ),
                ),
              ),
            ]);
          },
        ),
      ),
    );
  }

  List<Widget> _body(BuildContext context, Article a) {
    final p = context.ink;
    final prose = InkType.prose(p.ink.withValues(alpha: .9), size: size);
    final it = widget.item;
    final short = a.textLength < 600;
    return [
      // Pages often repeat the main picture as their first one; show it once.
      if (a.image != null && a.blocks.firstOrNull is! ArticleImage) ...[
        ClipRRect(borderRadius: BorderRadius.circular(12), child: _ArticleImage(url: a.image!)),
        const SizedBox(height: Gap.xl),
      ],
      for (final b in a.blocks)
        switch (b) {
          ArticleText(kind: TextKind.heading) => Padding(
              padding: const EdgeInsets.only(top: 18, bottom: 10),
              child: Text(b.text, style: InkType.heading(p.ink, size: size + 4)),
            ),
          ArticleText(kind: TextKind.quote) => Container(
              margin: const EdgeInsets.symmetric(vertical: 10),
              padding: const EdgeInsets.only(left: 18),
              decoration: BoxDecoration(border: Border(left: BorderSide(color: p.seal, width: 3))),
              child: Text(b.text, style: prose.copyWith(fontStyle: FontStyle.italic, color: p.inkMuted)),
            ),
          ArticleText(kind: TextKind.bullet) => Padding(
              padding: const EdgeInsets.only(bottom: 8, left: 6),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('•  ', style: prose),
                Expanded(child: Text(b.text, style: prose)),
              ]),
            ),
          ArticleText() => Padding(padding: const EdgeInsets.only(bottom: 18), child: Text(b.text, style: prose)),
          ArticleImage() => Padding(
              padding: const EdgeInsets.symmetric(vertical: 14),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                ClipRRect(borderRadius: BorderRadius.circular(10), child: _ArticleImage(url: b.url)),
                if (b.caption != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(b.caption!, style: InkType.caption(p.inkFaint).copyWith(height: 1.4))),
              ]),
            ),
        },
      if (it.link != null) ...[
        const SizedBox(height: Gap.lg),
        if (short) Text('This is a preview. The full story is on the site.', style: InkType.caption(p.inkFaint)),
        const SizedBox(height: Gap.sm),
        Align(
          alignment: Alignment.centerLeft,
          child: InkButton(
            label: short ? 'Read the full story' : 'Open on ${it.source.title}',
            icon: Icons.public_rounded,
            style: short ? InkButtonStyle.primary : InkButtonStyle.secondary,
            onPressed: () => openOnSite(context, it.link!),
          ),
        ),
      ],
    ];
  }
}

class _ArticleImage extends StatelessWidget {
  const _ArticleImage({required this.url});
  final String url;
  @override
  Widget build(BuildContext context) => Image.network(
        App.http.imageUrl(url, const {}),
        fit: BoxFit.fitWidth,
        cacheWidth: 1600,
        errorBuilder: (_, _, _) => const SizedBox.shrink(),
      );
}

// ------------------------------------------------------------------ sources

/// Add a news source: a starter one with a click, or any site's address.
Future<void> showAddNewsSource(BuildContext context) => showDialog<void>(context: context, builder: (_) => const _AddSourceDialog());

class _AddSourceDialog extends StatefulWidget {
  const _AddSourceDialog();
  @override
  State<_AddSourceDialog> createState() => _AddSourceDialogState();
}

class _AddSourceDialogState extends State<_AddSourceDialog> {
  final _url = TextEditingController();
  bool checking = false;
  String? error;

  @override
  void dispose() {
    _url.dispose();
    super.dispose();
  }

  Future<void> _add() async {
    final u = _url.text.trim();
    if (u.isEmpty) return;
    setState(() {
      checking = true;
      error = null;
    });
    try {
      final d = await App.feeds.fetch(u);
      App.feeds.subscribe(d, title: _niceTitle(d.title));
      unawaited(NewsService.instance.refresh());
      if (mounted) {
        Navigator.pop(context);
        toast(context, 'Following ${_niceTitle(d.title)}');
      }
    } catch (e) {
      if (mounted) setState(() => error = e is InkException ? [e.message, ?e.hint].join(' ') : '$e');
    } finally {
      if (mounted) setState(() => checking = false);
    }
  }

  /// Feed titles are often "Site - Latest News" or "Site RSS Feed".
  static String _niceTitle(String t) => t.replaceFirst(RegExp(r'\s*([-–|:]\s*(latest|top|all|news|stories|rss|feed).*|\s+rss( feed)?)$', caseSensitive: false), '').trim();

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    return ListenableBuilder(
      listenable: App.feeds,
      builder: (context, _) {
        final following = {for (final f in App.feeds.feeds) f.url};
        return AlertDialog(
          title: const Text('Add a news source'),
          content: SizedBox(
            width: 520,
            child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text('Paste a site’s address (or its RSS feed). Ink finds the feed the site offers.', style: InkType.caption(p.inkMuted).copyWith(height: 1.4)),
              const SizedBox(height: Gap.sm),
              Row(children: [
                Expanded(child: InkTextField(controller: _url, hint: 'polygon.com', onSubmitted: (_) => _add())),
                const SizedBox(width: Gap.sm),
                InkButton(label: 'Add', style: InkButtonStyle.primary, busy: checking, onPressed: _add),
              ]),
              if (error != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(error!, style: InkType.caption(p.seal).copyWith(height: 1.4))),
              const SizedBox(height: Gap.lg),
              Text('Suggestions', style: InkType.label(p.ink)),
              const SizedBox(height: 4),
              for (final s in starterSources)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(children: [
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(s.name, style: InkType.label(p.ink).copyWith(fontWeight: FontWeight.w600)),
                        Text(s.about, style: InkType.caption(p.inkFaint)),
                      ]),
                    ),
                    following.contains(s.url)
                        ? Text('Following', style: InkType.caption(p.inkFaint))
                        : InkButton(
                            label: 'Follow',
                            dense: true,
                            onPressed: () {
                              App.feeds.subscribeUrl(s.url, s.name);
                              NewsService.instance.refresh();
                            },
                          ),
                  ]),
                ),
            ])),
          ),
          actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Done'))],
        );
      },
    );
  }
}
