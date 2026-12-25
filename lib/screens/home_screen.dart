import 'dart:async';

import 'package:flutter/material.dart';

import '../core/models.dart';
import '../core/services.dart';
import '../games/games.dart';
import '../platform/android_native.dart' show onAndroid;
import '../theme/ink_theme.dart';
import '../ui/art.dart';
import '../ui/cover.dart';
import '../ui/places.dart';
import '../ui/primitives.dart';
import '../ui/shell.dart';
import 'game_screen.dart';
import 'games_screen.dart';
import 'pc_games.dart' show playPcGame;
import 'unit_opener.dart';

/// One thing on the home screen: a title you watch or read, or a game.
class _Item {
  _Item.title(LibraryItem this.item)
      : game = null,
        key = item.entry.key,
        when = item.lastOpenedAt ?? item.addedAt;
  _Item.game(Game this.game)
      : item = null,
        key = game.id,
        when = game.lastPlayed ?? game.addedAt;

  final LibraryItem? item;
  final Game? game;
  final String key;
  final DateTime when;

  String get name => item?.entry.title ?? game!.title;

  String get kindLabel => game != null
      ? 'GAME'
      : item!.entry.isAddon
          ? (item!.entry.path.startsWith('movie/') ? 'MOVIE' : 'SHOW')
          : item!.entry.kind.adjective.toUpperCase();

  String get detail {
    if (game != null) {
      final g = game!;
      return [
        g.playtimeLabel ?? 'Not played yet',
        if (g.lastPlayed != null) 'Last played ${GameScreen.ago(g.lastPlayed!)}',
        g.source.label,
      ].join('  ·  ');
    }
    final it = item!;
    final u = it.nextUnit;
    final movie = it.entry.isAddon && it.units.length <= 1;
    return [
      it.listStatus.label(it.entry.kind),
      if (!movie && (it.totalCount != null || it.doneCount > 0)) '${it.doneCount} of ${it.totalCount ?? '?'} ${it.entry.kind == MediaKind.anime ? 'episodes' : 'chapters'}',
      if (!movie && u != null && it.lastUnitPath != null) 'Next: ${u.extra['label'] != null ? '${u.extra['label']} ' : ''}${u.name}',
    ].join('  ·  ');
  }

  /// Puts this item's art behind the screen: a game's wide hero crisp, a cover as a soft wash.
  void spotlight({bool now = false}) {
    final g = game;
    if (g == null) return Spotlight.show(item!.entry.cover, headers: item!.entry.coverHeaders, now: now);
    final wide = g.heroArt ?? g.header;
    if (wide != null) return Spotlight.show(wide, wide: true, now: now);
    Spotlight.show(g.coverArt, now: now);
  }

  void open(BuildContext context) {
    if (game != null) {
      openGame(context, game!);
    } else {
      App.library.clearFresh(item!.entry.key);
      AppShell.of(context).openEntry(item!.entry);
    }
  }
}

/// The big-screen home: a hero for whatever you're on, the row of everything you've
/// been on lately beneath it, then shelves of the rest.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  static _HomeScreenState? _live;

  /// Puts Home's selection back behind the screen (when you return to Home).
  static void restoreSpotlight() => _live?._spotlightSelected();

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  String? _sel;
  List<_Item> _recent = const [];
  Timer? _dwell;

  @override
  void initState() {
    super.initState();
    HomeScreen._live = this;
    WidgetsBinding.instance.addPostFrameCallback((_) => _spotlightSelected(now: true));
  }

  @override
  void dispose() {
    if (HomeScreen._live == this) HomeScreen._live = null;
    _dwell?.cancel();
    super.dispose();
  }

  _Item? get _selected => _recent.where((i) => i.key == _sel).firstOrNull ?? _recent.firstOrNull;

  void _spotlightSelected({bool now = false}) => _selected?.spotlight(now: now);

  /// Focus (keys, controller) selects at once; the pointer only after it rests a moment,
  /// so sweeping across the row doesn't flick the hero through every card.
  void _select(_Item x, {required bool immediate}) {
    _dwell?.cancel();
    void apply() {
      if (!mounted) return;
      if (_sel != x.key) setState(() => _sel = x.key);
      x.spotlight(now: true);
    }

    if (immediate) {
      apply();
    } else {
      _dwell = Timer(const Duration(milliseconds: 170), apply);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([App.library, App.games, App.settings]),
      builder: (context, _) {
        final lib = App.library;
        final titles = lib.history().where((i) => i.inLibrary || i.lastOpenedAt != null);
        final played = App.games.all().where((g) => g.lastPlayed != null);
        final recent = [for (final t in titles) _Item.title(t), for (final g in played) _Item.game(g)]..sort((a, b) => b.when.compareTo(a.when));
        _recent = recent.take(14).toList();
        final keep = _recent.map((i) => i.key).toSet();
        final all = lib.all();
        final sel = _selected;

        List<LibraryItem> take(Iterable<LibraryItem> l) => l.where((i) => !keep.contains(i.entry.key)).take(20).toList();
        final games = App.games.all();

        final shelves = <(String, List<Widget Function(BuildContext)>)>[
          ('Continue', [for (final i in take(titles.where((i) => i.listStatus == ListStatus.current || i.listStatus == ListStatus.repeating))) _titleTile(i)]),
          ('New episodes & chapters', [for (final i in take(all.where((i) => (lib.freshUnits[i.entry.key] ?? 0) > 0))) _titleTile(i)]),
          ('Your games', [for (final g in games.where((g) => !keep.contains(g.id) && g.installed).take(20)) _gameTile(g)]),
          ('Plan to watch', [for (final i in take(all.where((i) => i.listStatus == ListStatus.planned && i.entry.kind == MediaKind.anime))) _titleTile(i)]),
          ('Plan to read', [for (final i in take(all.where((i) => i.listStatus == ListStatus.planned && i.entry.kind.reads))) _titleTile(i)]),
          ('Game backlog', [for (final g in games.where((g) => g.status == GameStatus.backlog && !keep.contains(g.id)).take(20)) _gameTile(g)]),
          ('On hold', [for (final i in take(all.where((i) => i.listStatus == ListStatus.paused))) _titleTile(i)]),
          ('Recently added', [for (final i in take([...all]..sort((a, b) => b.addedAt.compareTo(a.addedAt)))) _titleTile(i)]),
          ('Completed', [for (final i in take(all.where((i) => i.listStatus == ListStatus.completed))) _titleTile(i)]),
        ].where((s) => s.$2.isNotEmpty).toList();

        return ListView(
          padding: EdgeInsets.only(bottom: Gap.page),
          children: [
            if (sel == null)
              const _Welcome()
            else ...[
              _Hero(item: sel),
              _RecentRow(items: _recent, selected: sel.key, onSelect: _select),
            ],
            if (Gap.compact) const PlaceGrid(),
            for (final (title, tiles) in shelves) _Shelf(title: title, tiles: tiles),
            if (all.isNotEmpty || games.isNotEmpty) _Stats(items: all, games: games),
          ],
        );
      },
    );
  }

  static Widget Function(BuildContext) _titleTile(LibraryItem it) => (context) => CoverTile(
        entry: it.entry,
        fresh: App.library.freshUnits[it.entry.key] ?? 0,
        progress: it.doneCount == 0 ? null : it.completion,
        subtitle: [
          if (it.totalCount != null || it.doneCount > 0) '${it.doneCount}/${it.totalCount ?? '?'}',
          if (it.tracking.score != null) '★ ${it.tracking.score}',
        ].join('  ·  '),
        onTap: () {
          App.library.clearFresh(it.entry.key);
          AppShell.of(context).openEntry(it.entry);
        },
      );

  static Widget Function(BuildContext) _gameTile(Game g) => (context) => Padding(
        padding: const EdgeInsets.all(6),
        child: GameTile(game: g, onTap: () => openGame(context, g)),
      );
}

/// The top of Home: what the selected card is, and the one thing to do with it.
/// The picture itself is the screen's backdrop (see the shell), so it runs edge to edge.
class _Hero extends StatelessWidget {
  const _Hero({required this.item});
  final _Item item;

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final compact = Gap.compact;
    // Shorter on a phone, so what's below it shows without scrolling.
    final h = (size.height * (compact ? .33 : .42)).clamp(compact ? 220.0 : 280.0, 470.0);
    return SizedBox(
      height: h,
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 280),
        switchInCurve: Curves.easeOutCubic,
        switchOutCurve: Curves.easeIn,
        transitionBuilder: (child, a) => FadeTransition(
          opacity: a,
          child: SlideTransition(position: Tween(begin: const Offset(.015, 0), end: Offset.zero).animate(a), child: child),
        ),
        layoutBuilder: (cur, prev) => Stack(fit: StackFit.expand, children: [...prev, ?cur]),
        child: _HeroContent(key: ValueKey(item.key), item: item, height: h),
      ),
    );
  }
}

class _HeroContent extends StatelessWidget {
  const _HeroContent({super.key, required this.item, required this.height});
  final _Item item;
  final double height;

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    final compact = Gap.compact;
    final wideWindow = MediaQuery.sizeOf(context).width >= 1000;
    final g = item.game;
    final it = item.item;
    final next = it?.nextUnit;
    final shadow = [Shadow(color: Colors.black.withValues(alpha: .6), blurRadius: 18)];

    final title = Text(
      item.name,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: InkType.display(p.ink, size: compact ? 28 : (item.name.length > 34 ? 36 : 46))
          .copyWith(fontWeight: FontWeight.w800, height: 1.05, letterSpacing: -.5, shadows: shadow),
    );

    final Widget primary;
    if (g != null) {
      final running = App.games.running?.id == g.id;
      final pc = g.source == GameSource.pc && onAndroid;
      primary = InkButton(
        label: running ? (pc ? 'Back to the game' : 'Playing') : (g.installed ? 'Play' : 'Not installed'),
        icon: running ? Icons.sports_esports_rounded : Icons.play_arrow_rounded,
        style: InkButtonStyle.primary,
        large: true,
        onPressed: g.installed && (pc || !running)
            ? () async {
                if (pc) return playPcGame(context, g);
                try {
                  await App.games.play(g);
                  if (context.mounted) toast(context, 'Starting ${g.title}…');
                } catch (e) {
                  if (context.mounted) toast(context, '$e');
                }
              }
            : null,
      );
    } else if (next != null && !it!.entry.isListOnly) {
      primary = InkButton(
        label: it.lastUnitPath == null ? (it.entry.kind.reads ? 'Start reading' : 'Start watching') : 'Resume',
        icon: it.entry.kind.reads ? Icons.menu_book_rounded : Icons.play_arrow_rounded,
        style: InkButtonStyle.primary,
        large: true,
        onPressed: () => openUnit(context, it.entry, next, it.units),
      );
    } else {
      primary = InkButton(label: 'Open', icon: Icons.arrow_forward_rounded, style: InkButtonStyle.primary, large: true, onPressed: () => item.open(context));
    }

    final info = Column(
      mainAxisAlignment: MainAxisAlignment.end,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(mainAxisSize: MainAxisSize.min, children: [
          Container(width: 8, height: 8, decoration: BoxDecoration(color: p.seal, shape: BoxShape.circle)),
          const SizedBox(width: 8),
          Text(item.kindLabel, style: InkType.label(p.ink).copyWith(fontSize: 12, fontWeight: FontWeight.w800, letterSpacing: 1.8, shadows: shadow)),
        ]),
        SizedBox(height: compact ? 8 : 12),
        // A game's logo art reads better than its name set in type.
        if (g?.logo != null)
          ConstrainedBox(
            constraints: BoxConstraints(maxWidth: compact ? 280 : 440, maxHeight: height * .34),
            child: ArtImage(sources: [g!.logo], fit: BoxFit.contain, alignment: Alignment.bottomLeft, fallback: title),
          )
        else
          title,
        SizedBox(height: compact ? 8 : 12),
        Text(item.detail,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: InkType.body(p.ink.withValues(alpha: .82)).copyWith(fontSize: compact ? 13.5 : 15.5, shadows: shadow)),
        if (it != null && it.entry.genres.isNotEmpty && !compact) ...[
          const SizedBox(height: 12),
          Wrap(spacing: 6, runSpacing: 6, children: [for (final x in it.entry.genres.take(4)) TagChip(x)]),
        ],
        SizedBox(height: compact ? 14 : 22),
        Wrap(spacing: 12, runSpacing: 10, crossAxisAlignment: WrapCrossAlignment.center, children: [
          primary,
          InkButton(label: 'Details', icon: Icons.info_outline_rounded, onPressed: () => item.open(context)),
          if (it != null && it.doneCount > 0 && it.totalCount != null && !compact)
            SizedBox(
              width: 160,
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${(it.completion * 100).round()}% done', style: InkType.caption(p.inkMuted)),
                const SizedBox(height: 6),
                ProgressLine(it.completion, height: 4),
              ]),
            ),
        ]),
      ],
    );

    return Padding(
      padding: EdgeInsets.fromLTRB(Gap.page, 12, Gap.page, compact ? 12 : 20),
      child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
        Expanded(child: info),
        // Titles have no wide art: their cover stands at the right, over its own colours.
        if (it != null && wideWindow) ...[
          const SizedBox(width: 40),
          Container(
            height: height * .86,
            margin: const EdgeInsets.only(right: 24),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: .55), blurRadius: 40, offset: const Offset(0, 18))],
            ),
            child: AspectRatio(aspectRatio: 2 / 3, child: CoverImage(entry: it.entry, radius: 14)),
          ),
        ],
      ]),
    );
  }
}

/// Everything you've been on lately. Every card is the same size, so moving along the
/// row never shifts it; the selected one is marked and the hero above follows it.
class _RecentRow extends StatelessWidget {
  const _RecentRow({required this.items, required this.selected, required this.onSelect});
  final List<_Item> items;
  final String selected;
  final void Function(_Item item, {required bool immediate}) onSelect;

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    final compact = Gap.compact;
    final h = compact ? 150.0 : 210.0;
    final w = h * 2 / 3;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Padding(
        padding: EdgeInsets.fromLTRB(Gap.page, compact ? 10 : 22, Gap.page, 0),
        child: Text('Recent', style: InkType.heading(p.ink, size: 18).copyWith(fontWeight: FontWeight.w700)),
      ),
      SizedBox(
        height: h + 40,
        child: FocusTraversalGroup(
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            clipBehavior: Clip.none,
            padding: EdgeInsets.fromLTRB(Gap.page, 14, Gap.page, 12),
            itemCount: items.length,
            separatorBuilder: (_, _) => const SizedBox(width: 16),
            itemBuilder: (context, i) {
              final x = items[i];
              return _RecentCard(
                item: x,
                width: w,
                height: h,
                selected: x.key == selected,
                autofocus: i == 0,
                onFocus: () => onSelect(x, immediate: true),
                onHover: (on) {
                  if (on) onSelect(x, immediate: false);
                },
                onTap: () => x.open(context),
              );
            },
          ),
        ),
      ),
    ]);
  }
}

class _RecentCard extends StatelessWidget {
  const _RecentCard({
    required this.item,
    required this.width,
    required this.height,
    required this.selected,
    required this.onFocus,
    required this.onHover,
    required this.onTap,
    this.autofocus = false,
  });
  final _Item item;
  final double width;
  final double height;
  final bool selected;
  final VoidCallback onFocus;
  final ValueChanged<bool> onHover;
  final VoidCallback onTap;
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    final g = item.game;
    final it = item.item;
    final playing = g != null && App.games.running?.id == g.id;
    return SizedBox(
      width: width,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SizedBox(
          height: height,
          child: Hover(
            onTap: onTap,
            autofocus: autofocus,
            zoom: true,
            ring: 12,
            onFocus: onFocus,
            onHover: onHover,
            cursor: SystemMouseCursors.click,
            builder: (context, h) => GestureDetector(
              onTap: onTap,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(12),
                  boxShadow: [
                    BoxShadow(color: Colors.black.withValues(alpha: h || selected ? .55 : .35), blurRadius: h ? 30 : 14, offset: Offset(0, h ? 14 : 6)),
                  ],
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: Stack(fit: StackFit.expand, children: [
                    if (g != null) GameCover(game: g) else CoverImage(entry: it!.entry, radius: 0),
                    if (it != null && it.doneCount > 0)
                      Positioned(left: 8, right: 8, bottom: 8, child: ProgressLine(it.completion, height: 4, track: Colors.black54)),
                    if (playing)
                      Positioned(
                        left: 8,
                        top: 8,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                          decoration: BoxDecoration(color: const Color(0xFF3FBF5F), borderRadius: BorderRadius.circular(99)),
                          child: Text('Playing', style: InkType.label(Colors.white).copyWith(fontSize: 11.5, fontWeight: FontWeight.w700)),
                        ),
                      ),
                    // The rest of the row steps back a little so the selected card reads first.
                    IgnorePointer(
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 220),
                        color: p.canvas.withValues(alpha: selected || h ? 0 : .28),
                      ),
                    ),
                  ]),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 10),
        Center(
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            width: selected ? width * .4 : 0,
            height: 4,
            decoration: BoxDecoration(color: p.seal, borderRadius: BorderRadius.circular(99)),
          ),
        ),
      ]),
    );
  }
}

class _Welcome extends StatelessWidget {
  const _Welcome();
  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    return Padding(
      padding: EdgeInsets.fromLTRB(Gap.page, 80, Gap.page, 40),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(App.settings.userName == null ? 'Welcome to Ink' : 'Welcome, ${App.settings.userName}', style: InkType.display(p.ink, size: 52).copyWith(fontWeight: FontWeight.w800, letterSpacing: -.8)),
        const SizedBox(height: 12),
        Text('Anime, novels and your games, with your whole list in one place.', style: InkType.body(p.inkMuted).copyWith(fontSize: 17)),
        const SizedBox(height: 30),
        Wrap(spacing: 12, runSpacing: 10, children: [
          InkButton(
            label: 'Browse sources',
            icon: Icons.explore_rounded,
            style: InkButtonStyle.primary,
            large: true,
            autofocus: true,
            onPressed: () => AppShell.of(context).go(Destination.browse),
          ),
          if (App.games.supported)
            InkButton(label: 'Your games', icon: Icons.sports_esports_rounded, onPressed: () => AppShell.of(context).go(Destination.games)),
          InkButton(label: 'Import from MyAnimeList', icon: Icons.upload_rounded, onPressed: () => AppShell.of(context).go(Destination.settings)),
        ]),
      ]),
    );
  }
}

/// Your list in numbers.
class _Stats extends StatelessWidget {
  const _Stats({required this.items, required this.games});
  final List<LibraryItem> items;
  final List<Game> games;

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    final eps = items.where((i) => i.entry.kind == MediaKind.anime).fold<int>(0, (n, i) => n + i.doneCount);
    final chs = items.where((i) => i.entry.kind.reads).fold<int>(0, (n, i) => n + i.doneCount);
    final done = items.where((i) => i.listStatus == ListStatus.completed).length;
    final scored = items.where((i) => i.tracking.score != null).toList();
    final mean = scored.isEmpty ? null : scored.fold<int>(0, (n, i) => n + i.tracking.score!) / scored.length;
    // About 23 minutes an episode, the usual TV length.
    final days = eps * 23 / 60 / 24;
    final hours = games.fold<int>(0, (n, g) => n + g.minutes) / 60;
    final stats = [
      if (items.isNotEmpty) ('${items.length}', items.length == 1 ? 'title' : 'titles'),
      if (done > 0) ('$done', 'completed'),
      if (eps > 0) ('$eps', 'episodes'),
      if (eps > 0) (days.toStringAsFixed(days < 10 ? 1 : 0), 'days watched'),
      if (chs > 0) ('$chs', 'chapters'),
      if (mean != null) (mean.toStringAsFixed(1), 'mean score'),
      if (games.isNotEmpty) ('${games.length}', games.length == 1 ? 'game' : 'games'),
      if (hours >= 1) (hours.round().toString(), 'hours played'),
    ];
    if (stats.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: EdgeInsets.fromLTRB(Gap.page, 38, Gap.page, 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const SectionLabel('Your stats'),
        const SizedBox(height: 14),
        Wrap(spacing: 12, runSpacing: 12, children: [
          for (final (v, l) in stats)
            Container(
              width: 156,
              padding: const EdgeInsets.fromLTRB(18, 16, 18, 14),
              decoration: BoxDecoration(color: p.surface.withValues(alpha: .7), borderRadius: BorderRadius.circular(14), border: Border.all(color: p.hairline)),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(v, style: InkType.display(p.ink, size: 28).copyWith(fontWeight: FontWeight.w800)),
                const SizedBox(height: 4),
                Text(l, style: InkType.caption(p.inkMuted)),
              ]),
            ),
        ]),
      ]),
    );
  }
}

/// A titled row of covers that scrolls sideways.
class _Shelf extends StatelessWidget {
  const _Shelf({required this.title, required this.tiles});
  final String title;
  final List<Widget Function(BuildContext)> tiles;

  @override
  Widget build(BuildContext context) {
    final w = Gap.compact ? 118.0 : 160.0;
    return Padding(
      padding: const EdgeInsets.only(top: 28),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(padding: EdgeInsets.symmetric(horizontal: Gap.page), child: SectionLabel(title, count: tiles.length)),
        const SizedBox(height: 8),
        SizedBox(
          height: w * 1.5 + 64,
          child: FocusTraversalGroup(
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              clipBehavior: Clip.none,
              padding: EdgeInsets.symmetric(horizontal: Gap.page - 6, vertical: 6),
              itemCount: tiles.length,
              separatorBuilder: (_, _) => const SizedBox(width: 10),
              itemBuilder: (context, i) => SizedBox(width: w, child: tiles[i](context)),
            ),
          ),
        ),
      ]),
    );
  }
}
