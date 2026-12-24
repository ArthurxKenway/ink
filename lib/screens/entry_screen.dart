import 'package:flutter/material.dart';

import '../addons/stream_picker.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/models.dart';
import '../core/services.dart';
import '../sources/source.dart';
import '../platform/form_factor.dart';
import '../theme/ink_theme.dart';
import '../ui/art.dart';
import '../ui/cover.dart';
import '../ui/image_viewer.dart';
import '../ui/primitives.dart';
import '../ui/shell.dart';
import 'source_screen.dart';
import 'track_panel.dart';
import 'unit_opener.dart';

/// A novel or anime: details, actions and the full chapter / episode list.
class EntryScreen extends StatefulWidget {
  const EntryScreen({super.key, required this.entry});
  final Entry entry;

  @override
  State<EntryScreen> createState() => _EntryScreenState();
}

class _EntryScreenState extends State<EntryScreen> {
  late Entry entry = App.library[widget.entry.key]?.entry ?? widget.entry;
  late List<Unit> units = List.of(App.library[widget.entry.key]?.units ?? const []);
  bool loading = true;
  String? status;
  Object? error;
  bool newestFirst = false;
  bool hideRead = false;
  bool summaryOpen = false;
  InkSource? _source;

  /// A wide background and title logo from your addons, when one knows this title.
  ({String? background, String? logo})? _art;

  @override
  void initState() {
    super.initState();
    App.library.clearFresh(widget.entry.key);
    _load();
    _findArt();
  }

  Future<void> _findArt() async {
    if (entry.kind != MediaKind.anime) return;
    try {
      final a = await App.addons.showcase(entry.title);
      if (mounted && a != null) setState(() => _art = a);
    } catch (_) {}
  }

  void _menu(String v) {
    switch (v) {
      case 'read':
      case 'unread':
        App.library.markRead(entry, units, v == 'read');
      case 'reset':
        final snap = App.library.resetProgress(entry.key);
        toast(context, 'Progress reset', action: 'Undo', onAction: () => App.library.restore(snap));
      case 'history':
        final it = App.library[entry.key];
        if (it == null) return;
        final snap = App.library.snapshot([entry.key]);
        App.library.removeFromHistory(it);
        toast(context, 'Removed from history', action: 'Undo', onAction: () => App.library.restore(snap));
      case 'addonId':
        editAddonId(context, entry);
      case 'remove':
        final snap = App.library.removeMany([entry.key]);
        toast(context, 'Removed from library', action: 'Undo', onAction: () => App.library.restore(snap));
    }
  }

  Future<void> _load() async {
    if (entry.isListOnly) {
      setState(() => loading = false);
      return;
    }
    setState(() {
      loading = true;
      error = null;
      status = null;
    });
    try {
      final s = _source ??= await App.extensions.source(entry.sourceId);
      final (d, u) = await s.details(entry, onProgress: (m) {
        if (mounted) setState(() => status = m);
      });
      if (!mounted) return;
      setState(() {
        entry = entry.merge(d);
        units = u;
        loading = false;
      });
      App.library.updateUnits(entry, units);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        error = e;
        loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    final phone = isCompact(context);
    return ListenableBuilder(
      listenable: App.library,
      builder: (context, _) {
        final item = App.library[entry.key];
        final inLib = item?.inLibrary ?? false;
        final progress = item?.progress ?? const <String, UnitProgress>{};
        var shown = units.asMap().entries.toList();
        if (hideRead) shown = shown.where((e) => !(progress[e.value.path]?.read ?? false)).toList();
        if (newestFirst) shown = shown.reversed.toList();
        final next = item?.nextUnit ?? (units.isEmpty ? null : units.first);
        final started = item?.lastUnitPath != null;
        final readCount = units.where((u) => progress[u.path]?.read ?? false).length;

        return Stack(
          children: [
            // The cover, painted large into the canvas: a blurred wash across the
            // top and the picture itself bleeding in from the right edge.
            if (_art?.background != null)
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                height: 560,
                child: _Backdrop(url: _art!.background!),
              )
            else if (entry.cover != null) ...[
              // Plain paint only (no masks): this sits under every frame of the embers.
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                height: 520,
                child: CoverWash(entry: entry, opacity: .5),
              ),
            ],
            CustomScrollView(
              slivers: [
                SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(Gap.page, 14, Gap.page - 8, 0),
                    child: Row(children: [
                      BackLink(onTap: () => Navigator.of(context).maybePop()),
                      const Spacer(),
                      if (_source?.webUrl(entry) != null)
                        InkIconButton(icon: Icons.open_in_new_rounded, tooltip: 'Open in browser', onPressed: () => launchUrl(Uri.parse(_source!.webUrl(entry)!))),
                      InkIconButton(icon: Icons.refresh_rounded, tooltip: 'Refresh', onPressed: loading ? null : _load),
                    ]),
                  ),
                ),
                SliverToBoxAdapter(
                  child: Padding(
                    padding: phone ? EdgeInsets.fromLTRB(Gap.page, 16, Gap.page, 20) : EdgeInsets.fromLTRB(Gap.page + 8, 22, Gap.page, 36),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SizedBox(
                          width: phone ? 116 : 210,
                          child: AspectRatio(
                            aspectRatio: 2 / 3,
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(12),
                                boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: .6), blurRadius: 40, offset: const Offset(0, 20))],
                              ),
                              child: ViewableImage(
                                src: entry.cover,
                                headers: entry.coverHeaders,
                                title: entry.title,
                                child: ClipRRect(borderRadius: BorderRadius.circular(12), child: CoverImage(entry: entry)),
                              ),
                            ),
                          ),
                        ),
                        SizedBox(width: phone ? 16 : 44),
                        Expanded(
                          child: phone
                              ? _titles(context, true)
                              : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [_titles(context, false), _about(context, inLib, next, started)]),
                        ),
                      ],
                    ),
                    // On a phone everything below the title takes the full width.
                    if (phone) _about(context, inLib, next, started),
                    ]),
                  ),
                ),
                SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(Gap.page, Gap.md, Gap.page, 10),
                    child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                      if (units.isNotEmpty) ...[
                        Text('${units.length}', style: InkType.display(p.ink, size: 34).copyWith(fontWeight: FontWeight.w800)),
                        const SizedBox(width: 12),
                      ],
                      Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(entry.kind.unitsName, style: InkType.label(p.ink).copyWith(fontSize: 15, fontWeight: FontWeight.w700)),
                          const SizedBox(height: 3),
                          Text(
                            readCount > 0 ? '$readCount read  ·  ${units.length - readCount} to go' : (units.isEmpty ? ' ' : 'none read yet'),
                            style: InkType.caption(p.inkMuted),
                          ),
                        ]),
                      ),
                      if (loading && units.isNotEmpty) ...[
                        const SizedBox(width: Gap.lg),
                        Padding(padding: const EdgeInsets.only(bottom: 6), child: SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: p.inkFaint))),
                      ],
                      const Spacer(),
                      InkIconButton(
                        icon: Icons.visibility_off_outlined,
                        tooltip: hideRead ? 'Show read' : 'Hide read',
                        active: hideRead,
                        onPressed: () => setState(() => hideRead = !hideRead),
                      ),
                      InkIconButton(
                        icon: newestFirst ? Icons.arrow_upward_rounded : Icons.arrow_downward_rounded,
                        tooltip: newestFirst ? 'Newest first' : 'Oldest first',
                        onPressed: () => setState(() => newestFirst = !newestFirst),
                      ),
                      PopupMenuButton<String>(
                        tooltip: 'More',
                        position: PopupMenuPosition.under,
                        onSelected: _menu,
                        itemBuilder: (_) => [
                          const PopupMenuItem(value: 'read', child: Text('Mark all as read')),
                          const PopupMenuItem(value: 'unread', child: Text('Mark all as unread')),
                          if (item != null && (item.progress.isNotEmpty || item.lastUnitPath != null))
                            const PopupMenuItem(value: 'reset', child: Text('Reset progress')),
                          if (item?.lastOpenedAt != null) const PopupMenuItem(value: 'history', child: Text('Remove from history')),
                          if (entry.kind == MediaKind.anime && App.addons.addons.isNotEmpty)
                            PopupMenuItem(
                              value: 'addonId',
                              child: Text(item?.tracking.addonId == null ? 'Set addon ID…' : 'Addon ID: ${item!.tracking.addonId}'),
                            ),
                          if (inLib) ...[
                            const PopupMenuDivider(),
                            PopupMenuItem(value: 'remove', child: Text('Remove from library', style: InkType.label(p.danger))),
                          ],
                        ],
                        child: const IgnorePointer(child: InkIconButton(icon: Icons.more_horiz_rounded, tooltip: '', onPressed: _noop)),
                      ),
                    ]),
                  ),
                ),
                SliverToBoxAdapter(child: Padding(padding: EdgeInsets.symmetric(horizontal: Gap.page), child: Divider(color: p.hairline))),
                if (units.isEmpty && loading)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(Gap.page, Gap.lg, Gap.page, 0),
                      child: Column(children: [
                        if (status != null) Align(alignment: Alignment.centerLeft, child: Text(status!, style: InkType.caption(p.inkMuted))),
                        for (var i = 0; i < 6; i++) const Padding(padding: EdgeInsets.only(top: 14), child: Skeleton(height: 22)),
                      ]),
                    ),
                  )
                else if (units.isEmpty && error != null)
                  SliverToBoxAdapter(child: ErrorNotice(error: error!, onRetry: _load))
                else if (units.isEmpty)
                  SliverToBoxAdapter(child: Notice(title: 'No ${entry.kind.unitsName.toLowerCase()} yet', body: 'The source lists nothing for this title.'))
                else
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(Gap.page - 10, Gap.xs, Gap.page - 10, Gap.page),
                    sliver: SliverList.builder(
                      itemCount: shown.length,
                      itemBuilder: (context, i) {
                        final (idx, u) = (shown[i].key, shown[i].value);
                        return _UnitRow(
                          index: idx,
                          unit: u,
                          kind: entry.kind,
                          progress: progress[u.path],
                          current: item?.lastUnitPath == u.path,
                          onOpen: () => openUnit(context, entry, u, units),
                          onToggleRead: () => App.library.markRead(entry, [u], !(progress[u.path]?.read ?? false)),
                          onReadBefore: () => App.library.markRead(entry, units.take(idx), true),
                          onAddons: entry.kind == MediaKind.anime && App.addons.addons.isNotEmpty ? () => playFromAddons(context, entry, u, units) : null,
                        );
                      },
                    ),
                  ),
              ],
            ),
          ],
        );
      },
    );
  }

  static void _noop() {}

  /// Source, title and author.
  Widget _titles(BuildContext context, bool phone) {
    final p = context.ink;
    final src = App.extensions.refOf(entry.sourceId);
    final author = entry.author == null ? '' : tidyText(entry.author!);
    final over = [
      if (src != null) src.name,
      if (entry.status != EntryStatus.unknown) entry.status.label,
    ].join('  ·  ');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 6),
        if (over.isNotEmpty) ...[Text(over.toUpperCase(), maxLines: 2, overflow: TextOverflow.ellipsis, style: InkType.label(p.inkMuted).copyWith(fontSize: phone ? 10.5 : 12, fontWeight: FontWeight.w800, letterSpacing: phone ? 1 : 1.6)), SizedBox(height: phone ? 8 : 14)],
        if (_art?.logo != null)
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440, maxHeight: 150),
            child: ArtImage(
              sources: [_art!.logo],
              fit: BoxFit.contain,
              alignment: Alignment.centerLeft,
              fallback: SelectableText(entry.title, style: InkType.display(p.ink, size: phone ? 22 : 40).copyWith(fontWeight: FontWeight.w800, height: 1.08)),
            ),
          )
        else
        SelectableText(entry.title, style: InkType.display(p.ink, size: phone ? (entry.title.length > 60 ? 18 : (entry.title.length > 32 ? 21 : 26)) : (entry.title.length > 60 ? 30 : (entry.title.length > 32 ? 36 : 44))).copyWith(fontWeight: FontWeight.w800, height: 1.08, letterSpacing: -.4)),
        if (author.isNotEmpty) ...[
          const SizedBox(height: 10),
          Text.rich(
            TextSpan(children: [
              TextSpan(text: 'by ', style: InkType.caption(p.inkFaint).copyWith(fontSize: 15)),
              TextSpan(text: author, style: InkType.caption(p.inkMuted).copyWith(fontSize: 15)),
            ]),
          ),
        ],
      ],
    );
  }

  /// Genres, buttons, your list and the summary.
  Widget _about(BuildContext context, bool inLib, Unit? next, bool started) {
    final p = context.ink;
    final phone = isCompact(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (entry.genres.isNotEmpty) ...[
          const SizedBox(height: 18),
          Wrap(spacing: 6, runSpacing: 6, children: [for (final g in entry.genres.map(tidyText).where((g) => g.isNotEmpty).take(12)) TagChip(g)]),
        ],
        SizedBox(height: phone ? 20 : 28),
        Wrap(spacing: Gap.sm, runSpacing: 10, children: [
          InkButton(
            label: next == null
                ? (entry.kind.reads ? 'Start reading' : 'Start watching')
                : '${started ? 'Continue' : 'Start'} · ${_short(next.name, entry.kind)}',
            icon: entry.kind.reads ? Icons.menu_book_outlined : Icons.play_arrow_rounded,
            style: InkButtonStyle.primary,
            autofocus: !entry.isListOnly,
            onPressed: next == null ? null : () => openUnit(context, entry, next, units),
          ),
          InkButton(
            label: inLib ? 'In your library' : 'Add to library',
            icon: inLib ? Icons.check_circle_rounded : Icons.add_rounded,
            onPressed: () {
              if (inLib) {
                final snap = App.library.removeMany([entry.key]);
                toast(context, 'Removed from library', action: 'Undo', onAction: () => App.library.restore(snap));
              } else {
                App.library.setInLibrary(entry, true, units: units);
                toast(context, 'Kept in your library');
              }
            },
          ),
        ]),
        if (entry.isListOnly) ...[
          const SizedBox(height: Gap.lg),
          Text('On your list, but not linked to a source yet. Find it on a source and add it there: your status, score and dates move over.',
              style: InkType.caption(p.inkMuted)),
          const SizedBox(height: Gap.sm),
          InkButton(
            label: 'Find on a source',
            icon: Icons.search_rounded,
            autofocus: true,
            onPressed: () => Navigator.of(context).push(inkRoute(GlobalSearchScreen(kind: entry.kind, query: entry.title))),
          ),
        ],
        const SizedBox(height: Gap.xl),
        ConstrainedBox(constraints: const BoxConstraints(maxWidth: 760), child: TrackPanel(entry: entry, units: units)),
        if (entry.summary != null) ...[
          const SizedBox(height: Gap.xl),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: GestureDetector(
              onTap: () => setState(() => summaryOpen = !summaryOpen),
              child: MouseRegion(
                cursor: SystemMouseCursors.click,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    AnimatedSize(
                      duration: const Duration(milliseconds: 200),
                      alignment: Alignment.topCenter,
                      child: Text.rich(
                        TextSpan(children: [
                          TextSpan(text: entry.summary!.trim()),
                        ]),
                        maxLines: summaryOpen ? null : 4,
                        overflow: summaryOpen ? null : TextOverflow.fade,
                        style: InkType.prose(p.ink.withValues(alpha: .84), size: InkType.look.text == InkType.serif ? 16.5 : 14.5, height: 1.62, family: InkType.look.text),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(summaryOpen ? 'Show less' : 'Read more', style: InkType.label(p.seal).copyWith(fontSize: 13, fontWeight: FontWeight.w700)),
                  ],
                ),
              ),
            ),
          ),
        ] else if (loading) ...[
          const SizedBox(height: Gap.xl),
          const Skeleton(height: 14, width: 520),
          const SizedBox(height: 8),
          const Skeleton(height: 14, width: 460),
        ],
      ],
    );
  }

  String _short(String name, MediaKind kind) {
    final m = RegExp(r'(\d+(\.\d+)?)').firstMatch(name);
    if (m != null && name.length > 22) return '${kind.reads ? 'Ch.' : 'Ep.'} ${m.group(1)}';
    return name.length > 28 ? '${name.substring(0, 26)}…' : name;
  }
}

class _UnitRow extends StatelessWidget {
  const _UnitRow({
    required this.index,
    required this.unit,
    required this.kind,
    required this.progress,
    required this.current,
    required this.onOpen,
    required this.onToggleRead,
    required this.onReadBefore,
    this.onAddons,
  });

  final int index;
  final Unit unit;
  final MediaKind kind;
  final UnitProgress? progress;
  final bool current;
  final VoidCallback onOpen, onToggleRead, onReadBefore;

  /// Streams for this episode from your Stremio addons.
  final VoidCallback? onAddons;

  Future<void> _showMenu(BuildContext context, Offset at, bool read) async {
    final r = await showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(at.dx, at.dy, at.dx, at.dy),
      items: [
        if (onAddons != null) const PopupMenuItem(value: 'addons', child: Text('Streams from addons…')),
        PopupMenuItem(value: 'toggle', child: Text(read ? 'Mark as unread' : 'Mark as read')),
        const PopupMenuItem(value: 'before', child: Text('Mark previous as read')),
      ],
    );
    if (r == 'addons') onAddons?.call();
    if (r == 'toggle') onToggleRead();
    if (r == 'before') onReadBefore();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    final read = progress?.read ?? false;
    final phone = isCompact(context);
    final partial = !read && (progress?.position ?? 0) > 0;
    return Hover(
      onTap: onOpen,
      onMenu: (at) => _showMenu(context, at, read),
      ring: 6,
      cursor: SystemMouseCursors.click,
      builder: (context, h) => GestureDetector(
        onTap: onOpen,
        onSecondaryTapUp: (d) => _showMenu(context, d.globalPosition, read),
        child: SizedBox(
          height: 46,
          child: Stack(children: [
            Positioned.fill(
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 140),
                decoration: BoxDecoration(color: p.ink.withValues(alpha: h ? .08 : 0), borderRadius: BorderRadius.circular(10)),
              ),
            ),
            Positioned.fill(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Row(
                  children: [
                    SizedBox(
                      width: phone ? 38 : 64,
                      child: Text(
                        '${index + 1}',
                        style: InkType.numeric(read ? p.inkFaint : (current ? p.seal : p.inkMuted), size: 14),
                      ),
                    ),
                    if (current)
                      Padding(
                        padding: const EdgeInsets.only(right: 12),
                        child: Container(width: 8, height: 8, decoration: BoxDecoration(color: p.seal, shape: BoxShape.circle)),
                      ),
                    Expanded(
                      child: Text(
                        unit.name.isEmpty ? '${kind.unitName} ${index + 1}' : unit.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: InkType.body(read ? p.inkFaint : p.ink).copyWith(fontSize: 15),
                      ),
                    ),
                    if (partial)
                      Padding(
                        padding: const EdgeInsets.only(left: Gap.md),
                        child: Text(
                          kind.reads ? '${(progress!.position * 100).round()}%' : _time(progress!.position),
                          style: InkType.numeric(p.seal, size: 12),
                        ),
                      ),
                    if (unit.scanlator != null && !phone)
                      Padding(
                        padding: const EdgeInsets.only(left: Gap.lg),
                        child: Text(unit.scanlator!, maxLines: 1, style: InkType.caption(p.inkFaint)),
                      ),
                    if (unit.date != null)
                      Padding(
                        padding: const EdgeInsets.only(left: Gap.lg),
                        child: Text(_date(unit.date!), style: InkType.caption(p.inkFaint)),
                      ),
                    if (!phone || h || read) SizedBox(
                      width: phone ? 28 : 38,
                      child: h
                          ? InkIconButton(
                              icon: read ? Icons.check_circle_rounded : Icons.check_circle_outline_rounded,
                              tooltip: read ? 'Mark as unread' : 'Mark as read',
                              size: 28,
                              color: read ? p.seal : null,
                              onPressed: onToggleRead,
                            )
                          : (read ? Icon(Icons.check_rounded, size: 15, color: p.inkFaint) : null),
                    ),
                  ],
                ),
              ),
            ),
          ]),
        ),
      ),
    );
  }

  static String _time(double s) {
    final d = Duration(seconds: s.round());
    return '${d.inMinutes}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';
  }

  static String _date(String raw) {
    final t = DateTime.tryParse(raw);
    return t == null ? (raw.length > 16 ? raw.substring(0, 16) : raw) : relativeTime(t);
  }
}


/// The title's wide background across the top of the page, fading into it.
class _Backdrop extends StatelessWidget {
  const _Backdrop({required this.url});
  final String url;

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    return IgnorePointer(
      child: ShaderMask(
        blendMode: BlendMode.dstIn,
        shaderCallback: (r) => const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Colors.white, Colors.white, Colors.transparent],
          stops: [0, .5, 1],
        ).createShader(r),
        child: Stack(fit: StackFit.expand, children: [
          ArtImage(sources: [url], alignment: Alignment.topCenter, fallback: const SizedBox()),
          // Darker on the left, where the cover and words sit.
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: [p.canvas.withValues(alpha: .92), p.canvas.withValues(alpha: .55), p.canvas.withValues(alpha: .15)],
                stops: const [0, .45, 1],
              ),
            ),
          ),
        ]),
      ),
    );
  }
}
