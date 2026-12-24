import 'package:flutter/material.dart';

import '../core/models.dart';
import '../core/services.dart';
import '../platform/form_factor.dart';
import '../theme/ink_theme.dart';
import '../ui/art.dart';
import '../ui/primitives.dart';
import 'addon_media.dart';
import 'stremio_addon_service.dart';

/// A movie or show from your addons: backdrop, details, seasons and episodes, Play.
class AddonTitleScreen extends StatefulWidget {
  const AddonTitleScreen({super.key, required this.entry});
  final Entry entry;
  @override
  State<AddonTitleScreen> createState() => _AddonTitleScreenState();
}

class _AddonTitleScreenState extends State<AddonTitleScreen> {
  late Entry entry = widget.entry;
  AddonMeta? meta;
  List<Unit> units = [];
  bool loading = true;
  int? season;

  @override
  void initState() {
    super.initState();
    units = App.library[entry.key]?.units ?? [];
    _load();
  }

  Future<void> _load() async {
    final (type, id) = addonRef(entry);
    AddonMeta? m;
    try {
      m = await App.addons.meta(type, id);
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      meta = m;
      loading = false;
      if (m != null) {
        entry = App.library[entry.key]?.entry.merge(entryFromMeta(m)) ?? entryFromMeta(m);
        units = unitsFromMeta(m);
        App.library.updateUnits(entry, units);
      } else if (units.isEmpty && type == 'movie') {
        units = [Unit(path: id, name: entry.title, number: 1)];
      }
      final last = App.library[entry.key]?.lastUnitPath;
      final lastUnit = units.where((u) => u.path == last).firstOrNull;
      season = (lastUnit?.extra['season'] as int?) ?? _seasons.where((s) => s != 0).firstOrNull ?? _seasons.firstOrNull;
    });
  }

  List<int> get _seasons {
    final s = {for (final u in units) u.extra['season'] as int? ?? 1}.toList()..sort();
    if (s.length > 1 && s.first == 0) s.add(s.removeAt(0));
    return s;
  }

  bool get isMovie => units.length == 1 && (meta?.isMovie ?? addonRef(entry).$1 == 'movie');

  /// What Play does: resume the last one, else the next unwatched, else the first.
  Unit? _next(LibraryItem? it) {
    if (units.isEmpty) return null;
    final last = it?.lastUnitPath == null ? -1 : units.indexWhere((u) => u.path == it!.lastUnitPath);
    if (last >= 0 && it!.progress[units[last].path]?.read != true) return units[last];
    for (var i = last + 1; i < units.length; i++) {
      final u = units[i];
      if (it?.progress[u.path]?.read != true && !_upcoming(u)) return u;
    }
    return last >= 0 ? units[last] : units.first;
  }

  static bool _upcoming(Unit u) => u.date != null && (DateTime.tryParse(u.date!)?.isAfter(DateTime.now()) ?? false);

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    final size = MediaQuery.sizeOf(context);
    final heroH = (size.height * .62).clamp(360.0, 640.0);
    return ListenableBuilder(
      listenable: App.library,
      builder: (context, _) {
        final it = App.library[entry.key];
        final inList = it?.inLibrary ?? false;
        final next = _next(it);
        final resuming = next != null && it?.lastUnitPath == next.path && (it?.progress[next.path]?.position ?? 0) > 0;
        final m = meta;
        final bg = entry.extra['background'] as String?;
        final logo = entry.extra['logo'] as String?;
        final facts = [
          m?.releaseInfo ?? entry.extra['year'] as String?,
          if (m?.runtime != null) m!.runtime,
          if (!isMovie && _seasons.isNotEmpty) '${_seasons.where((s) => s != 0).length} season${_seasons.where((s) => s != 0).length == 1 ? '' : 's'}',
          if (m?.rating != null) '★ ${m!.rating}',
        ].whereType<String>().toList();
        final shown = isMovie ? <Unit>[] : units.where((u) => (u.extra['season'] as int? ?? 1) == season).toList();

        return CustomScrollView(slivers: [
          SliverToBoxAdapter(
            child: SizedBox(
              height: heroH,
              child: Stack(fit: StackFit.expand, children: [
                ShaderMask(
                  blendMode: BlendMode.dstIn,
                  shaderCallback: (r) => const LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Colors.white, Colors.white, Colors.transparent],
                    stops: [0, .5, 1],
                  ).createShader(r),
                  child: Stack(fit: StackFit.expand, children: [
                    BlurArt(sources: [entry.cover], sigma: 30),
                    if (bg != null) ArtImage(sources: [bg], title: entry.title, alignment: Alignment.topCenter, fallback: const SizedBox()),
                    DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.centerLeft,
                          end: Alignment.centerRight,
                          colors: [Colors.black.withValues(alpha: .65), Colors.transparent],
                          stops: const [0, .7],
                        ),
                      ),
                    ),
                  ]),
                ),
                Positioned(left: Gap.page, top: 14, child: BackLink(onTap: () => Navigator.of(context).maybePop())),
                Positioned(
                  left: Gap.page,
                  right: Gap.page,
                  bottom: 8,
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: 520, maxHeight: heroH * .26),
                      child: logo != null
                          ? ArtImage(
                              sources: [logo],
                              fit: BoxFit.contain,
                              alignment: Alignment.bottomLeft,
                              fallback: _BigTitle(entry.title),
                            )
                          : _BigTitle(entry.title),
                    ),
                    const SizedBox(height: 14),
                    if (facts.isNotEmpty) Text(facts.join('   ·   '), style: InkType.label(Colors.white.withValues(alpha: .85)).copyWith(fontSize: 14)),
                    if (entry.genres.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(entry.genres.take(4).join(', '), style: InkType.caption(Colors.white.withValues(alpha: .6))),
                    ],
                    if ((entry.summary ?? '').isNotEmpty) ...[
                      const SizedBox(height: 12),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 680),
                        child: Text(entry.summary!, maxLines: isCompact(context) ? 3 : 4, overflow: TextOverflow.ellipsis, style: InkType.body(Colors.white.withValues(alpha: .8)).copyWith(height: 1.5)),
                      ),
                    ],
                    const SizedBox(height: 18),
                    Wrap(spacing: 10, runSpacing: 10, crossAxisAlignment: WrapCrossAlignment.center, children: [
                      InkButton(
                        label: loading && units.isEmpty
                            ? 'Loading…'
                            : next == null
                                ? 'Nothing to play'
                                : resuming
                                    ? 'Resume${isMovie ? '' : ' ${next.extra['label'] ?? ''}'}'
                                    : isMovie
                                        ? 'Play'
                                        : 'Play ${next.extra['label'] ?? next.name}',
                        icon: Icons.play_arrow_rounded,
                        style: InkButtonStyle.primary,
                        large: !isCompact(context),
                        autofocus: true,
                        onPressed: next == null ? null : () => playAddonUnit(context, entry, next, units),
                      ),
                      InkButton(
                        label: inList ? 'In your list' : 'Add to list',
                        icon: inList ? Icons.check_rounded : Icons.add_rounded,
                        large: !isCompact(context),
                        onPressed: () => App.library.setInLibrary(entry, !inList, units: units),
                      ),
                    ]),
                  ]),
                ),
              ]),
            ),
          ),
          if (loading && units.isEmpty)
            SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.all(Gap.page),
                child: Column(children: [for (var i = 0; i < 5; i++) const Padding(padding: EdgeInsets.only(top: 12), child: Skeleton(height: 56))]),
              ),
            )
          else if (!isMovie && units.isEmpty)
            SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.all(Gap.page),
                child: Notice(
                  title: 'No episode list',
                  body: App.addons.hasMetaAddon
                      ? 'None of your addons has details for this title.'
                      : 'To list episodes, add an addon that provides title details (the “meta” resource).',
                ),
              ),
            )
          else if (!isMovie) ...[
            if (_seasons.length > 1)
              SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.fromLTRB(Gap.page, Gap.lg, Gap.page, 4),
                  child: SizedBox(
                    height: 40,
                    child: FocusTraversalGroup(
                      child: ListView(scrollDirection: Axis.horizontal, children: [
                        for (final s in _seasons)
                          Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: ChoicePill(label: s == 0 ? 'Specials' : 'Season $s', selected: s == season, onTap: () => setState(() => season = s)),
                          ),
                      ]),
                    ),
                  ),
                ),
              ),
            SliverPadding(
              padding: EdgeInsets.fromLTRB(Gap.page - 8, Gap.md, Gap.page - 8, Gap.page),
              sliver: SliverList.builder(
                itemCount: shown.length,
                itemBuilder: (context, i) {
                  final u = shown[i];
                  return _EpisodeRow(
                    unit: u,
                    thumb: meta?.videos.where((v) => v.id == u.path).firstOrNull,
                    progress: it?.progress[u.path],
                    current: it?.lastUnitPath == u.path,
                    upcoming: _upcoming(u),
                    onPlay: () => playAddonUnit(context, entry, u, units),
                    onToggle: () => App.library.markRead(entry, [u], !(it?.progress[u.path]?.read ?? false)),
                    onBefore: () => App.library.markRead(entry, units.take(units.indexOf(u)), true),
                  );
                },
              ),
            ),
          ] else
            SliverToBoxAdapter(child: SizedBox(height: Gap.page)),
          if ((meta?.cast ?? const []).isNotEmpty)
            SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.fromLTRB(Gap.page, 0, Gap.page, Gap.page),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('Cast', style: InkType.label(p.inkMuted)),
                  const SizedBox(height: 6),
                  Text(meta!.cast.take(12).join(', '), style: InkType.body(p.ink.withValues(alpha: .85))),
                ]),
              ),
            ),
        ]);
      },
    );
  }
}

class _BigTitle extends StatelessWidget {
  const _BigTitle(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Align(
        alignment: Alignment.bottomLeft,
        child: Text(
          text,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: InkType.display(Colors.white, size: isCompact(context) ? 30 : 46).copyWith(fontWeight: FontWeight.w800, height: 1.05),
        ),
      );
}

class _EpisodeRow extends StatelessWidget {
  const _EpisodeRow({
    required this.unit,
    required this.thumb,
    required this.progress,
    required this.current,
    required this.upcoming,
    required this.onPlay,
    required this.onToggle,
    required this.onBefore,
  });
  final Unit unit;
  final AddonVideo? thumb;
  final UnitProgress? progress;
  final bool current, upcoming;
  final VoidCallback onPlay, onToggle, onBefore;

  Future<void> _menu(BuildContext context, Offset at) async {
    final read = progress?.read ?? false;
    final r = await showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(at.dx, at.dy, at.dx, at.dy),
      items: [
        PopupMenuItem(value: 'toggle', child: Text(read ? 'Mark as unwatched' : 'Mark as watched')),
        const PopupMenuItem(value: 'before', child: Text('Mark previous as watched')),
      ],
    );
    if (r == 'toggle') onToggle();
    if (r == 'before') onBefore();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    final read = progress?.read ?? false;
    final pos = progress?.position ?? 0;
    final t = thumb;
    final desc = t?.overview?.trim() ?? '';
    return Hover(
      onTap: onPlay,
      onMenu: (at) => _menu(context, at),
      ring: 12,
      cursor: SystemMouseCursors.click,
      builder: (context, h) => GestureDetector(
        onTap: onPlay,
        onSecondaryTapUp: (d) => _menu(context, d.globalPosition),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          margin: const EdgeInsets.symmetric(vertical: 3),
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(color: p.ink.withValues(alpha: h ? .08 : 0), borderRadius: BorderRadius.circular(12)),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SizedBox(
              width: isCompact(context) ? 124 : 168,
              child: AspectRatio(
                aspectRatio: 16 / 9,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: Stack(fit: StackFit.expand, children: [
                    Container(color: p.raised),
                    if (t?.thumbnail != null) ArtImage(sources: [t!.thumbnail], fallback: const SizedBox()),
                    if (read)
                      Container(
                        color: Colors.black.withValues(alpha: .55),
                        child: const Icon(Icons.check_circle_rounded, color: Colors.white70, size: 26),
                      ),
                    if (!read && pos > 0)
                      Align(
                        alignment: Alignment.bottomCenter,
                        child: Container(height: 3, color: p.seal),
                      ),
                  ]),
                ),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Text('${unit.extra['label'] ?? ''}', style: InkType.numeric(current ? p.seal : p.inkMuted, size: 12.5)),
                  if (unit.date != null) ...[
                    const SizedBox(width: 10),
                    Text(upcoming ? 'Airs ${unit.date}' : unit.date!, style: InkType.caption(upcoming ? p.seal : p.inkFaint)),
                  ],
                ]),
                const SizedBox(height: 3),
                Text(unit.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: InkType.label(read ? p.inkMuted : p.ink).copyWith(fontWeight: FontWeight.w600, fontSize: 15)),
                if (desc.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(desc, maxLines: 2, overflow: TextOverflow.ellipsis, style: InkType.caption(p.inkFaint).copyWith(height: 1.4)),
                ],
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}
