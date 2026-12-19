import 'package:flutter/material.dart';

import '../core/services.dart';
import '../theme/ink_theme.dart';
import '../ui/brand.dart' show EnsoSpinner;
import '../ui/primitives.dart';
import 'music_models.dart';
import 'music_service.dart';
import 'music_widgets.dart';

/// A page inside the Music tab.
sealed class MusicPage {
  const MusicPage();
}

class _HomePage extends MusicPage {
  const _HomePage();
}

class _SearchPage extends MusicPage {
  const _SearchPage();
}

class _QueuePage extends MusicPage {
  const _QueuePage();
}

class _LikedPage extends MusicPage {
  const _LikedPage();
}

class _ListPage extends MusicPage {
  const _ListPage(this.list);
  final TrackList list;
}

/// Music: songs from YouTube Music through yt-dlp, laid out like a desktop music
/// player — your library on the left, pages on the right, the player along the bottom.
class MusicScreen extends StatefulWidget {
  const MusicScreen({super.key});

  /// Set by the player bar's queue button.
  static final openQueue = ValueNotifier<int>(0);

  @override
  State<MusicScreen> createState() => _MusicScreenState();
}

class _MusicScreenState extends State<MusicScreen> {
  final List<MusicPage> _stack = [const _HomePage()];
  final _query = TextEditingController();
  final _queryFocus = FocusNode();
  MusicService get m => App.music;

  MusicPage get _page => _stack.last;

  @override
  void initState() {
    super.initState();
    m.open();
    MusicScreen.openQueue.addListener(_showQueue);
  }

  @override
  void dispose() {
    MusicScreen.openQueue.removeListener(_showQueue);
    _query.dispose();
    _queryFocus.dispose();
    super.dispose();
  }

  void _showQueue() => _go(const _QueuePage());

  void _go(MusicPage page, {bool root = false}) {
    setState(() {
      if (root) _stack.clear();
      if (_stack.isEmpty || _stack.last.runtimeType != page.runtimeType || page is _ListPage) _stack.add(page);
    });
  }

  void _back() {
    if (_stack.length > 1) setState(_stack.removeLast);
  }

  void _search(String q) {
    if (q.trim().isEmpty) return;
    _query.text = q;
    _go(const _SearchPage());
    m.search(q);
  }

  Future<void> _openList(TrackList l) async {
    _go(_ListPage(l));
    if (!l.loaded) {
      try {
        final full = await m.album(l);
        if (!mounted) return;
        setState(() => _stack[_stack.length - 1] = _ListPage(full));
      } catch (e) {
        if (mounted) toast(context, '$e');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: m,
      builder: (context, _) {
        if (m.setup != MusicSetup.ready) return _Setup(m: m);
        final wide = MediaQuery.sizeOf(context).width >= 820;
        final main = _Panel(
          child: KeyedSubtree(key: ValueKey(_page), child: _body()),
        );
        if (!wide) {
          return Column(children: [
            _CompactTabs(page: _page, onSelect: (p) => _go(p, root: true)),
            Expanded(child: main),
          ]);
        }
        return Padding(
          padding: const EdgeInsets.fromLTRB(Gap.sm, Gap.sm, Gap.sm, Gap.sm),
          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            SizedBox(
              width: 280,
              child: _Sidebar(
                page: _page,
                onHome: () => _go(const _HomePage(), root: true),
                onSearch: () {
                  _go(const _SearchPage(), root: true);
                  _queryFocus.requestFocus();
                },
                onLiked: () => _go(const _LikedPage(), root: true),
                onList: (l) {
                  _stack
                    ..clear()
                    ..add(const _HomePage());
                  _openList(l);
                },
                onNewPlaylist: _newPlaylist,
              ),
            ),
            const SizedBox(width: Gap.sm),
            Expanded(child: main),
          ]),
        );
      },
    );
  }

  Future<void> _newPlaylist() async {
    final name = await askName(context, title: 'New playlist', initial: 'My playlist ${m.playlists.length + 1}', action: 'Create');
    if (name == null || !mounted) return;
    _openList(m.createPlaylist(name));
  }

  Widget _body() {
    final back = _stack.length > 1 ? _back : null;
    return switch (_page) {
      _HomePage() => _Home(onSearch: _search, onOpen: _openList, onLiked: () => _go(const _LikedPage())),
      _SearchPage() => _Search(controller: _query, focus: _queryFocus, onSearch: _search, onOpen: _openList, onBack: back),
      _QueuePage() => _Queue(onBack: back, onSearch: _search),
      _LikedPage() => _ListView(
          list: TrackList(id: 'liked', title: 'Liked Songs', kind: TrackListKind.playlist, tracks: m.liked),
          liked: true,
          onBack: back,
          onSearch: _search,
          onOpen: _openList,
        ),
      _ListPage(:final list) => _ListView(list: list, onBack: back, onSearch: _search, onOpen: _openList, onDeleted: _back),
    };
  }
}

// ---------------------------------------------------------------------------- frame

/// The rounded panel pages sit in.
class _Panel extends StatelessWidget {
  const _Panel({required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: p.surface.withValues(alpha: .82),
        borderRadius: BorderRadius.circular(Gap.compact ? 0 : 10),
      ),
      child: child,
    );
  }
}

class _Sidebar extends StatelessWidget {
  const _Sidebar({
    required this.page,
    required this.onHome,
    required this.onSearch,
    required this.onLiked,
    required this.onList,
    required this.onNewPlaylist,
  });
  final MusicPage page;
  final VoidCallback onHome, onSearch, onLiked, onNewPlaylist;
  final ValueChanged<TrackList> onList;

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    final m = App.music;
    final playing = m.playingFrom;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _Panel(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: Gap.sm),
          child: Column(children: [
            _NavRow(icon: Icons.home_rounded, label: 'Home', active: page is _HomePage, onTap: onHome),
            _NavRow(icon: Icons.search_rounded, label: 'Search', active: page is _SearchPage, onTap: onSearch),
          ]),
        ),
      ),
      const SizedBox(height: Gap.sm),
      Expanded(
        child: _Panel(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(Gap.lg, Gap.md, Gap.sm, Gap.sm),
              child: Row(children: [
                Icon(Icons.library_music_rounded, color: p.inkMuted, size: 22),
                const SizedBox(width: Gap.md),
                Expanded(child: Text('Your Library', style: InkType.label(p.inkMuted).copyWith(fontWeight: FontWeight.w700))),
                InkIconButton(icon: Icons.add_rounded, tooltip: 'New playlist', size: 32, onPressed: onNewPlaylist),
              ]),
            ),
            Expanded(
              child: ListView(padding: const EdgeInsets.fromLTRB(Gap.sm, 0, Gap.sm, Gap.sm), children: [
                _LibraryRow(
                  art: const LikedArt(size: 46, radius: 4),
                  title: 'Liked Songs',
                  subtitle: 'Playlist · ${_songs(m.liked.length)}',
                  active: page is _LikedPage,
                  playing: playing == 'Liked Songs',
                  onTap: onLiked,
                ),
                for (final l in m.playlists)
                  _LibraryRow(
                    art: MusicArt(url: l.art ?? l.tracks.firstOrNull?.art, size: 46, radius: 4, icon: Icons.queue_music_rounded),
                    title: l.title,
                    subtitle: 'Playlist · ${_songs(l.tracks.length)}',
                    active: page is _ListPage && (page as _ListPage).list.id == l.id,
                    playing: playing == l.title,
                    onTap: () => onList(l),
                  ),
                for (final a in m.savedAlbums)
                  _LibraryRow(
                    art: MusicArt(url: a.art, size: 46, radius: 4, icon: Icons.album_rounded),
                    title: a.title,
                    subtitle: 'Album · ${a.subtitle}',
                    active: page is _ListPage && (page as _ListPage).list.id == a.id,
                    playing: playing == a.title,
                    onTap: () => onList(a),
                  ),
                if (m.playlists.isEmpty && m.savedAlbums.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(Gap.md),
                    child: Text('Playlists you make and albums you save show here.', style: InkType.caption(p.inkFaint)),
                  ),
              ]),
            ),
          ]),
        ),
      ),
    ]);
  }
}

String _songs(int n) => n == 1 ? '1 song' : '$n songs';

class _NavRow extends StatelessWidget {
  const _NavRow({required this.icon, required this.label, required this.active, required this.onTap});
  final IconData icon;
  final String label;
  final bool active;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    return Hover(
      onTap: onTap,
      ring: 8,
      cursor: SystemMouseCursors.click,
      builder: (context, h) => GestureDetector(
        onTap: onTap,
        child: Container(
          height: 42,
          padding: const EdgeInsets.symmetric(horizontal: Gap.lg),
          color: Colors.transparent,
          child: Row(children: [
            Icon(icon, color: active || h ? p.ink : p.inkMuted, size: 24),
            const SizedBox(width: Gap.lg),
            Text(label, style: InkType.label(active || h ? p.ink : p.inkMuted).copyWith(fontWeight: FontWeight.w700, fontSize: 15)),
          ]),
        ),
      ),
    );
  }
}

class _LibraryRow extends StatelessWidget {
  const _LibraryRow({required this.art, required this.title, required this.subtitle, required this.onTap, this.active = false, this.playing = false});
  final Widget art;
  final String title, subtitle;
  final VoidCallback onTap;
  final bool active, playing;
  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    return Hover(
      onTap: onTap,
      ring: 6,
      cursor: SystemMouseCursors.click,
      builder: (context, h) => GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(6),
          decoration: BoxDecoration(color: active ? p.raised : (h ? p.raised.withValues(alpha: .6) : null), borderRadius: BorderRadius.circular(6)),
          child: Row(children: [
            art,
            const SizedBox(width: Gap.md),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, style: InkType.label(playing ? p.seal : p.ink), maxLines: 1, overflow: TextOverflow.ellipsis),
                const SizedBox(height: 2),
                Text(subtitle, style: InkType.caption(p.inkMuted), maxLines: 1, overflow: TextOverflow.ellipsis),
              ]),
            ),
            if (playing) Icon(Icons.volume_up_rounded, size: 16, color: p.seal),
          ]),
        ),
      ),
    );
  }
}

/// On a narrow window: Home · Search · Library across the top instead of the sidebar.
class _CompactTabs extends StatelessWidget {
  const _CompactTabs({required this.page, required this.onSelect});
  final MusicPage page;
  final ValueChanged<MusicPage> onSelect;
  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    Widget tab(String label, bool on, MusicPage to) => Padding(
          padding: const EdgeInsets.only(right: Gap.sm),
          child: Hover(
            onTap: () => onSelect(to),
            ring: 16,
            cursor: SystemMouseCursors.click,
            builder: (context, h) => GestureDetector(
              onTap: () => onSelect(to),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                decoration: BoxDecoration(color: on ? p.ink : p.raised, borderRadius: BorderRadius.circular(16)),
                child: Text(label, style: InkType.label(on ? p.canvas : p.ink)),
              ),
            ),
          ),
        );
    return Padding(
      padding: const EdgeInsets.fromLTRB(Gap.lg, Gap.sm, Gap.lg, Gap.sm),
      child: Row(children: [
        tab('Home', page is _HomePage, const _HomePage()),
        tab('Search', page is _SearchPage, const _SearchPage()),
        tab('Liked Songs', page is _LikedPage, const _LikedPage()),
        tab('Queue', page is _QueuePage, const _QueuePage()),
      ]),
    );
  }
}

/// A page's top row: back, then whatever the page puts there.
class _TopRow extends StatelessWidget {
  const _TopRow({this.onBack, this.child});
  final VoidCallback? onBack;
  final Widget? child;
  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(Gap.lg, Gap.md, Gap.lg, Gap.sm),
      child: Row(children: [
        if (onBack != null) ...[
          InkIconButton(icon: Icons.chevron_left_rounded, tooltip: 'Back', size: 34, onPressed: onBack),
          const SizedBox(width: Gap.sm),
        ],
        if (child != null) Expanded(child: child!) else const Spacer(),
      ]),
    );
  }
}

// ---------------------------------------------------------------------------- setup

class _Setup extends StatelessWidget {
  const _Setup({required this.m});
  final MusicService m;
  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    final body = switch (m.setup) {
      MusicSetup.checking => const Center(child: EnsoSpinner()),
      MusicSetup.unsupported => Text('Music needs the desktop app (Windows or Linux).', style: InkType.body(p.inkMuted)),
      _ => Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          const LikedArt(size: 72, radius: 10),
          const SizedBox(height: Gap.xl),
          Text('Music', style: InkType.hero(p.ink, size: 36)),
          const SizedBox(height: Gap.md),
          Text(
            'Search and play songs, albums and radio from YouTube Music. Ink uses yt-dlp, a free, open-source '
            'tool, to find them. It downloads yt-dlp (about 25 MB) from yt-dlp’s own GitHub releases, checks it '
            'against the published checksum, and keeps it up to date.',
            style: InkType.body(p.inkMuted),
          ),
          const SizedBox(height: Gap.xl),
          if (m.setup == MusicSetup.installing) ...[
            ClipRRect(
              borderRadius: BorderRadius.circular(3),
              child: LinearProgressIndicator(value: m.setupProgress == 0 ? null : m.setupProgress, minHeight: 5, color: p.seal, backgroundColor: p.raised),
            ),
            const SizedBox(height: Gap.sm),
            Text('Downloading yt-dlp… ${(m.setupProgress * 100).round()}%', style: InkType.caption(p.inkMuted)),
          ] else ...[
            if (m.setupError != null) ...[
              Text(m.setupError!, style: InkType.caption(p.danger)),
              const SizedBox(height: Gap.md),
            ],
            InkButton(
              label: m.setup == MusicSetup.failed ? 'Try again' : 'Download yt-dlp',
              icon: Icons.download_rounded,
              style: InkButtonStyle.primary,
              large: true,
              onPressed: m.install,
            ),
          ],
        ]),
    };
    return Center(
      child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 520), child: Padding(padding: const EdgeInsets.all(Gap.xxl), child: body)),
    );
  }
}

// ---------------------------------------------------------------------------- home

class _Home extends StatelessWidget {
  const _Home({required this.onSearch, required this.onOpen, required this.onLiked});
  final ValueChanged<String> onSearch;
  final ValueChanged<TrackList> onOpen;
  final VoidCallback onLiked;

  static String _greeting() {
    final h = DateTime.now().hour;
    if (h < 5) return 'Good night';
    if (h < 12) return 'Good morning';
    if (h < 18) return 'Good afternoon';
    return 'Good evening';
  }

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    final m = App.music;
    final shortcuts = <Widget>[
      _Shortcut(art: const LikedArt(radius: 0), title: 'Liked Songs', onTap: onLiked, onPlay: m.liked.isEmpty ? null : () => m.playList(m.liked, from: 'Liked Songs')),
      for (final l in [...m.playlists, ...m.savedAlbums].take(7))
        _Shortcut(
          art: MusicArt(url: l.art ?? l.tracks.firstOrNull?.art, radius: 0, icon: Icons.queue_music_rounded),
          title: l.title,
          onTap: () => onOpen(l),
          onPlay: l.tracks.isEmpty ? null : () => m.playList(l.tracks, from: l.title),
        ),
    ];
    return ListView(padding: const EdgeInsets.fromLTRB(Gap.xl, Gap.xl, Gap.xl, Gap.xxl), children: [
      Text(_greeting(), style: InkType.heading(p.ink, size: 30).copyWith(fontWeight: FontWeight.w700)),
      const SizedBox(height: Gap.lg),
      LayoutBuilder(builder: (context, c) {
        final cols = c.maxWidth > 900 ? 4 : (c.maxWidth > 560 ? 2 : 1);
        final w = (c.maxWidth - (cols - 1) * Gap.md) / cols;
        return Wrap(spacing: Gap.md, runSpacing: Gap.md, children: [for (final s in shortcuts) SizedBox(width: w, child: s)]);
      }),
      if (m.recent.isNotEmpty) ...[
        const SizedBox(height: Gap.xxl),
        _RowTitle('Recently played'),
        _CardRow(children: [
          for (final t in m.recent.take(16))
            _Card(
              art: MusicArt(url: t.art),
              title: t.title,
              subtitle: t.artist,
              onTap: () => m.playList(m.recent, start: m.recent.indexOf(t), from: 'Recently played'),
              onPlay: () => m.playList(m.recent, start: m.recent.indexOf(t), from: 'Recently played'),
              onMenu: (at) => showTrackMenu(context, at, t),
            ),
        ]),
      ],
      if (m.recent.isNotEmpty) ...[
        const SizedBox(height: Gap.xl),
        _RowTitle('Radio for you'),
        _CardRow(children: [
          for (final t in {for (final t in m.recent) t.artist: t}.values.where((t) => t.artist.isNotEmpty).take(8))
            _Card(
              art: Stack(fit: StackFit.passthrough, children: [
                MusicArt(url: t.art),
                Positioned(left: 8, bottom: 8, child: _Badge('RADIO')),
              ]),
              title: '${t.artist.split(',').first} radio',
              subtitle: 'Songs like ${t.title}',
              onTap: () => startRadio(context, t),
              onPlay: () => startRadio(context, t),
            ),
        ]),
      ],
      const SizedBox(height: Gap.xxl),
      _RowTitle(m.recent.isEmpty ? 'Start listening' : 'Browse'),
      const SizedBox(height: Gap.sm),
      _Genres(onSearch: onSearch),
    ]);
  }
}

class _Badge extends StatelessWidget {
  const _Badge(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(color: Colors.black.withValues(alpha: .65), borderRadius: BorderRadius.circular(3)),
        child: Text(text, style: InkType.caps(Colors.white, size: 10)),
      );
}

/// Searches to start from. Colours come from Ink's own palette and hues.
class _Genres extends StatelessWidget {
  const _Genres({required this.onSearch});
  final ValueChanged<String> onSearch;
  static const _all = [
    ('Pop', 0xFFB5496B),
    ('Hip-hop', 0xFF8A5A2B),
    ('Rock', 0xFF6B3A3A),
    ('Electronic', 0xFF2E5E7A),
    ('Lo-fi beats', 0xFF4C5A3A),
    ('Anime songs', 0xFF7A3A6B),
    ('K-pop', 0xFF3A4C7A),
    ('Jazz', 0xFF7A6A2E),
    ('Classical', 0xFF4A4A5E),
    ('Indie', 0xFF2E6B5A),
    ('R&B', 0xFF5E2E5E),
    ('Workout', 0xFF8A3A2E),
  ];
  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, c) {
      final cols = (c.maxWidth / 190).floor().clamp(2, 6);
      final w = (c.maxWidth - (cols - 1) * Gap.md) / cols;
      return Wrap(spacing: Gap.md, runSpacing: Gap.md, children: [
        for (final (name, color) in _all)
          SizedBox(
            width: w,
            child: Hover(
              onTap: () => onSearch(name),
              ring: 8,
              cursor: SystemMouseCursors.click,
              builder: (context, h) => GestureDetector(
                onTap: () => onSearch(name),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 120),
                  height: 92,
                  padding: const EdgeInsets.all(Gap.md),
                  decoration: BoxDecoration(
                    color: Color.lerp(Color(color), Colors.white, h ? .08 : 0),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  alignment: Alignment.topLeft,
                  child: Text(name, style: InkType.heading(Colors.white, size: 18).copyWith(fontWeight: FontWeight.w700)),
                ),
              ),
            ),
          ),
      ]);
    });
  }
}

class _RowTitle extends StatelessWidget {
  const _RowTitle(this.text);
  final String text;
  @override
  Widget build(BuildContext context) =>
      Text(text, style: InkType.heading(context.ink.ink, size: 22).copyWith(fontWeight: FontWeight.w700));
}

/// A wide tile with the art on the left (the grid at the top of Home).
class _Shortcut extends StatelessWidget {
  const _Shortcut({required this.art, required this.title, required this.onTap, this.onPlay});
  final Widget art;
  final String title;
  final VoidCallback onTap;
  final VoidCallback? onPlay;
  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    return Hover(
      onTap: onTap,
      ring: 6,
      cursor: SystemMouseCursors.click,
      builder: (context, h) => GestureDetector(
        onTap: onTap,
        child: Container(
          height: 64,
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(color: h ? p.raised : p.raised.withValues(alpha: .6), borderRadius: BorderRadius.circular(6)),
          child: Row(children: [
            SizedBox.square(dimension: 64, child: art),
            const SizedBox(width: Gap.md),
            Expanded(child: Text(title, style: InkType.label(p.ink).copyWith(fontWeight: FontWeight.w700), maxLines: 2, overflow: TextOverflow.ellipsis)),
            if (onPlay != null)
              AnimatedOpacity(
                opacity: h ? 1 : 0,
                duration: const Duration(milliseconds: 120),
                child: Padding(padding: const EdgeInsets.only(right: Gap.sm), child: PlayCircle(onTap: onPlay, size: 38)),
              ),
          ]),
        ),
      ),
    );
  }
}

/// A sideways-scrolling row of cards.
class _CardRow extends StatelessWidget {
  const _CardRow({required this.children});
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => SizedBox(
        height: 250,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.only(top: Gap.md),
          itemCount: children.length,
          separatorBuilder: (_, _) => const SizedBox(width: Gap.sm),
          itemBuilder: (_, i) => children[i],
        ),
      );
}

/// A cover with a title under it; the play button rises on hover.
class _Card extends StatelessWidget {
  const _Card({required this.art, required this.title, required this.subtitle, required this.onTap, this.onPlay, this.onMenu});
  final Widget art;
  final String title, subtitle;
  final VoidCallback onTap;
  final VoidCallback? onPlay;
  final void Function(Offset at)? onMenu;
  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    return Hover(
      onTap: onTap,
      onMenu: onMenu,
      ring: 8,
      cursor: SystemMouseCursors.click,
      builder: (context, h) => GestureDetector(
        onTap: onTap,
        onSecondaryTapUp: onMenu == null ? null : (d) => onMenu!(d.globalPosition),
        child: Container(
          width: 176,
          padding: const EdgeInsets.all(Gap.md),
          decoration: BoxDecoration(color: h ? p.raised : null, borderRadius: BorderRadius.circular(8)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Stack(children: [
              SizedBox.square(dimension: 152, child: art),
              if (onPlay != null)
                Positioned(
                  right: 8,
                  bottom: 8,
                  child: AnimatedSlide(
                    offset: h ? Offset.zero : const Offset(0, .25),
                    duration: const Duration(milliseconds: 150),
                    child: AnimatedOpacity(opacity: h ? 1 : 0, duration: const Duration(milliseconds: 150), child: PlayCircle(onTap: onPlay, size: 44)),
                  ),
                ),
            ]),
            const SizedBox(height: Gap.sm),
            Text(title, style: InkType.label(p.ink).copyWith(fontWeight: FontWeight.w600), maxLines: 1, overflow: TextOverflow.ellipsis),
            const SizedBox(height: 3),
            Text(subtitle, style: InkType.caption(p.inkMuted), maxLines: 2, overflow: TextOverflow.ellipsis),
          ]),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------- search

class _Search extends StatelessWidget {
  const _Search({required this.controller, required this.focus, required this.onSearch, required this.onOpen, this.onBack});
  final TextEditingController controller;
  final FocusNode focus;
  final ValueChanged<String> onSearch;
  final ValueChanged<TrackList> onOpen;
  final VoidCallback? onBack;

  @override
  Widget build(BuildContext context) {
    final m = App.music;
    final r = m.results;
    final showing = r != null && r.query == controller.text.trim();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _TopRow(
        onBack: onBack,
        child: Align(
          alignment: Alignment.centerLeft,
          child: InkSearchField(
            hint: 'What do you want to play?',
            controller: controller,
            focusNode: focus,
            autofocus: r == null,
            width: 420,
            onSubmitted: onSearch,
          ),
        ),
      ),
      Expanded(
        child: !showing
            ? ListView(padding: const EdgeInsets.fromLTRB(Gap.xl, Gap.md, Gap.xl, Gap.xxl), children: [
                if (m.recentSearches.isNotEmpty) ...[
                  _RowTitle('Recent searches'),
                  const SizedBox(height: Gap.md),
                  Wrap(spacing: Gap.sm, runSpacing: Gap.sm, children: [
                    for (final s in m.recentSearches) InkButton(label: s, icon: Icons.history_rounded, style: InkButtonStyle.secondary, dense: true, onPressed: () => onSearch(s)),
                  ]),
                  const SizedBox(height: Gap.xxl),
                ],
                _RowTitle('Browse all'),
                const SizedBox(height: Gap.md),
                _Genres(onSearch: onSearch),
              ])
            : _Results(r: r, searching: m.searching, error: m.searchError, onOpen: onOpen, onSearch: onSearch),
      ),
    ]);
  }
}

class _Results extends StatelessWidget {
  const _Results({required this.r, required this.searching, required this.error, required this.onOpen, required this.onSearch});
  final MusicResults r;
  final bool searching;
  final String? error;
  final ValueChanged<TrackList> onOpen;
  final ValueChanged<String> onSearch;

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    final m = App.music;
    if (searching && r.songs.isEmpty) {
      return ListView(padding: const EdgeInsets.all(Gap.xl), children: [
        for (var i = 0; i < 6; i++)
          const Padding(padding: EdgeInsets.only(bottom: Gap.md), child: Skeleton(height: 48)),
      ]);
    }
    if (error != null && r.songs.isEmpty) {
      return Center(child: Padding(padding: const EdgeInsets.all(Gap.xl), child: Text(error!, style: InkType.body(p.danger), textAlign: TextAlign.center)));
    }
    if (r.isEmpty) {
      return Center(child: Text('Nothing found for “${r.query}”.', style: InkType.body(p.inkMuted)));
    }
    final top = r.songs.firstOrNull;
    final from = 'Search: ${r.query}';
    return ListView(padding: const EdgeInsets.fromLTRB(Gap.xl, Gap.md, Gap.xl, Gap.xxl), children: [
      LayoutBuilder(builder: (context, c) {
        final topCard = top == null ? const SizedBox.shrink() : _TopResult(t: top, onPlay: () => m.playList(r.songs, from: from), onArtist: onSearch);
        final firstSongs = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          _RowTitle('Songs'),
          const SizedBox(height: Gap.sm),
          for (final (i, t) in r.songs.take(4).indexed)
            TrackRow(t: t, index: i, compact: true, onPlay: () => m.playList(r.songs, start: i, from: from), onArtist: onSearch),
        ]);
        if (c.maxWidth < 760) return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [topCard, const SizedBox(height: Gap.xl), firstSongs]);
        return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(width: c.maxWidth * .4, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [_RowTitle('Top result'), const SizedBox(height: Gap.sm), topCard])),
          const SizedBox(width: Gap.xl),
          Expanded(child: firstSongs),
        ]);
      }),
      if (r.albums.isNotEmpty) ...[
        const SizedBox(height: Gap.xxl),
        _RowTitle('Albums'),
        _CardRow(children: [
          for (final a in r.albums)
            _Card(
              art: MusicArt(url: a.art, icon: Icons.album_rounded),
              title: a.title,
              subtitle: a.subtitle.isEmpty ? 'Album' : 'Album · ${a.subtitle}',
              onTap: () => onOpen(a),
              onPlay: () => m.playList(a.tracks, from: a.title),
            ),
        ]),
      ] else if (searching || r.songs.isNotEmpty) ...[
        const SizedBox(height: Gap.xxl),
        Text('Looking for albums…', style: InkType.caption(p.inkFaint)),
      ],
      if (r.songs.length > 4) ...[
        const SizedBox(height: Gap.xl),
        _RowTitle('More songs'),
        const SizedBox(height: Gap.sm),
        for (final (i, t) in r.songs.indexed.skip(4))
          TrackRow(t: t, index: i, onPlay: () {
            m.fillDetails(r.songs.skip(i), limit: 6);
            m.playList(r.songs, start: i, from: from);
          }, onArtist: onSearch),
      ],
    ]);
  }
}

class _TopResult extends StatelessWidget {
  const _TopResult({required this.t, required this.onPlay, required this.onArtist});
  final Track t;
  final VoidCallback onPlay;
  final ValueChanged<String> onArtist;
  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    return Hover(
      onTap: onPlay,
      onMenu: (at) => showTrackMenu(context, at, t),
      ring: 8,
      cursor: SystemMouseCursors.click,
      builder: (context, h) => GestureDetector(
        onTap: onPlay,
        onSecondaryTapUp: (d) => showTrackMenu(context, d.globalPosition, t),
        child: Container(
          padding: const EdgeInsets.all(Gap.lg),
          decoration: BoxDecoration(color: h ? p.raised : p.raised.withValues(alpha: .55), borderRadius: BorderRadius.circular(8)),
          child: Stack(children: [
            Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              MusicArt(url: t.art, size: 96, radius: 6),
              const SizedBox(height: Gap.lg),
              Text(t.title, style: InkType.heading(p.ink, size: 26).copyWith(fontWeight: FontWeight.w700), maxLines: 2, overflow: TextOverflow.ellipsis),
              const SizedBox(height: Gap.xs),
              Row(children: [
                Text('Song', style: InkType.caption(p.inkMuted)),
                if (t.artist.isNotEmpty) ...[
                  Text('  ·  ', style: InkType.caption(p.inkMuted)),
                  Flexible(child: _ArtistLink(t.artist, onArtist: onArtist, style: InkType.label(p.ink))),
                ],
              ]),
            ]),
            Positioned(
              right: 0,
              bottom: 0,
              child: AnimatedOpacity(opacity: h ? 1 : 0, duration: const Duration(milliseconds: 150), child: PlayCircle(onTap: onPlay, size: 50)),
            ),
          ]),
        ),
      ),
    );
  }
}

/// Artist names; tapping one searches for it (yt-dlp can't open artist pages).
class _ArtistLink extends StatelessWidget {
  const _ArtistLink(this.artists, {required this.onArtist, required this.style});
  final String artists;
  final ValueChanged<String> onArtist;
  final TextStyle style;
  @override
  Widget build(BuildContext context) {
    final names = artists.split(', ');
    return Text.rich(
      TextSpan(children: [
        for (final (i, n) in names.indexed) ...[
          if (i > 0) const TextSpan(text: ', '),
          WidgetSpan(
            alignment: PlaceholderAlignment.baseline,
            baseline: TextBaseline.alphabetic,
            child: _Link(text: n, style: style, onTap: () => onArtist(n)),
          ),
        ],
      ]),
      style: style,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
  }
}

class _Link extends StatefulWidget {
  const _Link({required this.text, required this.style, required this.onTap});
  final String text;
  final TextStyle style;
  final VoidCallback onTap;
  @override
  State<_Link> createState() => _LinkState();
}

class _LinkState extends State<_Link> {
  bool _h = false;
  @override
  Widget build(BuildContext context) => MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _h = true),
        onExit: (_) => setState(() => _h = false),
        child: GestureDetector(
          onTap: widget.onTap,
          child: Text(widget.text, style: widget.style.copyWith(decoration: _h ? TextDecoration.underline : null, color: _h ? context.ink.ink : null)),
        ),
      );
}

// ---------------------------------------------------------------------------- song rows

/// A song in a list: number (a play button on hover), art, title and artists,
/// album, a heart, the length, and the menu.
class TrackRow extends StatelessWidget {
  const TrackRow({super.key, required this.t, required this.index, required this.onPlay, this.compact = false, this.showAlbum = false, this.inList, this.onArtist, this.showArt = true});
  final Track t;
  final int index;
  final VoidCallback onPlay;
  final bool compact, showAlbum, showArt;
  final TrackList? inList;
  final ValueChanged<String>? onArtist;

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    final m = App.music;
    final isCurrent = m.current == t;
    final liked = m.isLiked(t);
    return Hover(
      onTap: onPlay,
      onMenu: (at) => showTrackMenu(context, at, t, inPlaylist: inList),
      ring: 6,
      cursor: SystemMouseCursors.basic,
      builder: (context, h) => GestureDetector(
        onDoubleTap: onPlay,
        onSecondaryTapUp: (d) => showTrackMenu(context, d.globalPosition, t, inPlaylist: inList),
        child: Container(
          height: 56,
          padding: const EdgeInsets.symmetric(horizontal: Gap.md),
          decoration: BoxDecoration(color: h ? p.raised : null, borderRadius: BorderRadius.circular(6)),
          child: Row(children: [
            if (!compact)
              SizedBox(
                width: 32,
                child: h
                    ? GestureDetector(
                        onTap: isCurrent ? m.toggle : onPlay,
                        child: Icon(isCurrent && m.playing ? Icons.pause_rounded : Icons.play_arrow_rounded, color: p.ink, size: 20),
                      )
                    : (isCurrent && m.playing
                        ? Icon(Icons.graphic_eq_rounded, color: p.seal, size: 18)
                        : Text('${index + 1}', style: InkType.numeric(isCurrent ? p.seal : p.inkMuted, size: 14), textAlign: TextAlign.center)),
              ),
            if (!compact) const SizedBox(width: Gap.sm),
            if (showArt) ...[
              Stack(children: [
                MusicArt(url: t.art, size: 40, radius: 4),
                if (compact && h)
                  Positioned.fill(
                    child: GestureDetector(
                      onTap: isCurrent ? m.toggle : onPlay,
                      child: Container(
                        decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(4)),
                        child: Icon(isCurrent && m.playing ? Icons.pause_rounded : Icons.play_arrow_rounded, color: Colors.white, size: 22),
                      ),
                    ),
                  ),
              ]),
              const SizedBox(width: Gap.md),
            ],
            Expanded(
              flex: 5,
              child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(t.title, style: InkType.label(isCurrent ? p.seal : p.ink), maxLines: 1, overflow: TextOverflow.ellipsis),
                const SizedBox(height: 2),
                t.artist.isEmpty
                    ? const Skeleton(width: 90, height: 10, radius: 3)
                    : (onArtist == null
                        ? Text(t.artist, style: InkType.caption(p.inkMuted), maxLines: 1, overflow: TextOverflow.ellipsis)
                        : _ArtistLink(t.artist, onArtist: onArtist!, style: InkType.caption(p.inkMuted))),
              ]),
            ),
            if (showAlbum && !compact)
              Expanded(flex: 4, child: Text(t.album ?? '', style: InkType.caption(p.inkMuted), maxLines: 1, overflow: TextOverflow.ellipsis)),
            SizedBox(
              width: 36,
              child: (h || liked)
                  ? InkIconButton(
                      icon: liked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                      tooltip: liked ? 'Remove from Liked Songs' : 'Save to Liked Songs',
                      color: liked ? p.seal : null,
                      size: 30,
                      onPressed: () => m.toggleLike(t),
                    )
                  : null,
            ),
            SizedBox(width: 52, child: Text(formatDuration(t.duration), style: InkType.numeric(p.inkMuted, size: 13), textAlign: TextAlign.right)),
            SizedBox(
              width: 36,
              child: h
                  ? Builder(
                      builder: (context) => InkIconButton(
                        icon: Icons.more_horiz_rounded,
                        tooltip: 'More',
                        size: 30,
                        onPressed: () {
                          final box = context.findRenderObject() as RenderBox;
                          showTrackMenu(context, box.localToGlobal(box.size.bottomLeft(Offset.zero)), t, inPlaylist: inList);
                        },
                      ),
                    )
                  : null,
            ),
          ]),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------- album / playlist

class _ListView extends StatelessWidget {
  const _ListView({required this.list, required this.onSearch, required this.onOpen, this.onBack, this.liked = false, this.onDeleted});
  final TrackList list;
  final bool liked;
  final VoidCallback? onBack, onDeleted;
  final ValueChanged<String> onSearch;
  final ValueChanged<TrackList> onOpen;

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    final m = App.music;
    final tracks = list.tracks;
    final mine = list.kind == TrackListKind.playlist && !liked;
    final kind = liked || mine ? 'Playlist' : (list.kind == TrackListKind.mix ? 'Radio' : 'Album');
    final from = list.title;
    final playingThis = m.playingFrom == from && m.current != null;
    m.fillDetails(tracks.where((t) => !t.detailed), limit: 6);
    final len = list.length;
    final meta = [
      if (list.subtitle.isNotEmpty) list.subtitle,
      _songs(tracks.length),
      if (len > Duration.zero) _longLength(len),
    ].join(' · ');
    return CustomScrollView(slivers: [
      SliverToBoxAdapter(
        child: Container(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color.lerp(p.seal, p.surface, .55)!, p.surface.withValues(alpha: 0)],
            ),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            _TopRow(onBack: onBack),
            Padding(
              padding: const EdgeInsets.fromLTRB(Gap.xl, Gap.sm, Gap.xl, Gap.xl),
              child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                liked
                    ? const LikedArt(size: 200, radius: 6)
                    : DecoratedBox(
                        decoration: BoxDecoration(boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: .4), blurRadius: 30, offset: const Offset(0, 8))]),
                        child: MusicArt(url: list.art ?? tracks.firstOrNull?.art, size: 200, radius: 6, icon: mine ? Icons.queue_music_rounded : Icons.album_rounded),
                      ),
                const SizedBox(width: Gap.xl),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(kind, style: InkType.label(p.ink)),
                    const SizedBox(height: Gap.sm),
                    Text(list.title, style: InkType.display(p.ink, size: list.title.length > 24 ? 40 : 60).copyWith(fontWeight: FontWeight.w800), maxLines: 2, overflow: TextOverflow.ellipsis),
                    const SizedBox(height: Gap.md),
                    Text(meta, style: InkType.label(p.inkMuted)),
                  ]),
                ),
              ]),
            ),
          ]),
        ),
      ),
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(Gap.xl, 0, Gap.xl, Gap.md),
          child: Row(children: [
            PlayCircle(
              size: 56,
              playing: playingThis && m.playing,
              onTap: tracks.isEmpty ? null : (playingThis ? m.toggle : () => m.playList(tracks, from: from)),
            ),
            const SizedBox(width: Gap.lg),
            InkIconButton(
              icon: Icons.shuffle_rounded,
              tooltip: 'Shuffle play',
              size: 40,
              onPressed: tracks.isEmpty
                  ? null
                  : () {
                      if (!m.shuffle) m.toggleShuffle();
                      m.playList(tracks, start: DateTime.now().microsecond % tracks.length, from: from);
                    },
            ),
            if (!liked && !mine && list.kind == TrackListKind.album)
              InkIconButton(
                icon: m.isSaved(list) ? Icons.check_circle_rounded : Icons.add_circle_outline_rounded,
                tooltip: m.isSaved(list) ? 'Remove from Your Library' : 'Save to Your Library',
                color: m.isSaved(list) ? p.seal : null,
                size: 40,
                onPressed: () => m.toggleSaved(list),
              ),
            if (mine)
              Builder(
                builder: (context) => InkIconButton(
                  icon: Icons.more_horiz_rounded,
                  tooltip: 'More',
                  size: 40,
                  onPressed: () async {
                    final box = context.findRenderObject() as RenderBox;
                    final at = box.localToGlobal(box.size.bottomLeft(Offset.zero));
                    final r = await showMenu<String>(
                      context: context,
                      position: RelativeRect.fromLTRB(at.dx, at.dy, at.dx, at.dy),
                      items: const [
                        PopupMenuItem(value: 'rename', child: Text('Rename')),
                        PopupMenuItem(value: 'delete', child: Text('Delete')),
                      ],
                    );
                    if (!context.mounted) return;
                    if (r == 'rename') {
                      final name = await askName(context, title: 'Rename playlist', initial: list.title);
                      if (name != null) m.renamePlaylist(list, name);
                    } else if (r == 'delete') {
                      final ok = await confirm(context, title: 'Delete ${list.title}?', body: 'The playlist is removed from Your Library. The songs stay on YouTube Music.', action: 'Delete');
                      if (ok) {
                        m.deletePlaylist(list);
                        onDeleted?.call();
                      }
                    }
                  },
                ),
              ),
          ]),
        ),
      ),
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: Gap.xl),
          child: Container(
            height: 34,
            padding: const EdgeInsets.symmetric(horizontal: Gap.md),
            decoration: BoxDecoration(border: Border(bottom: BorderSide(color: p.hairline))),
            child: Row(children: [
              SizedBox(width: 32, child: Text('#', style: InkType.caption(p.inkMuted), textAlign: TextAlign.center)),
              const SizedBox(width: Gap.sm),
              Expanded(flex: 5, child: Text('Title', style: InkType.caption(p.inkMuted))),
              if (list.kind != TrackListKind.album) Expanded(flex: 4, child: Text('Album', style: InkType.caption(p.inkMuted))),
              const SizedBox(width: 36),
              SizedBox(width: 52, child: Icon(Icons.schedule_rounded, size: 16, color: p.inkMuted)),
              const SizedBox(width: 36),
            ]),
          ),
        ),
      ),
      if (tracks.isEmpty)
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.all(Gap.xxl),
            child: Text(
              liked ? 'Songs you like show here. Tap the heart on any song.' : (mine ? 'Add songs from search with “Add to playlist”.' : 'Loading…'),
              style: InkType.body(p.inkMuted),
            ),
          ),
        )
      else
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(Gap.xl, Gap.sm, Gap.xl, Gap.xxl),
          sliver: SliverList.builder(
            itemCount: tracks.length,
            itemBuilder: (context, i) => TrackRow(
              t: tracks[i],
              index: i,
              showAlbum: list.kind != TrackListKind.album,
              showArt: list.kind != TrackListKind.album,
              inList: list,
              onArtist: onSearch,
              onPlay: () => m.playList(tracks, start: i, from: from),
            ),
          ),
        ),
    ]);
  }
}

String _longLength(Duration d) {
  final h = d.inHours, m = d.inMinutes % 60;
  if (h > 0) return '$h hr $m min';
  return '${d.inMinutes} min ${d.inSeconds % 60} sec';
}

// ---------------------------------------------------------------------------- queue

class _Queue extends StatelessWidget {
  const _Queue({this.onBack, required this.onSearch});
  final VoidCallback? onBack;
  final ValueChanged<String> onSearch;
  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    final m = App.music;
    final c = m.current;
    final next = m.upNext;
    return ListView(padding: const EdgeInsets.only(bottom: Gap.xxl), children: [
      _TopRow(onBack: onBack, child: Text('Queue', style: InkType.heading(p.ink, size: 26).copyWith(fontWeight: FontWeight.w700))),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: Gap.xl),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (c == null)
            Padding(padding: const EdgeInsets.symmetric(vertical: Gap.xl), child: Text('Nothing is playing.', style: InkType.body(p.inkMuted)))
          else ...[
            const SizedBox(height: Gap.md),
            Text('Now playing', style: InkType.label(p.inkMuted).copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: Gap.sm),
            TrackRow(t: c, index: m.index, showAlbum: true, onPlay: m.toggle, onArtist: onSearch),
            const SizedBox(height: Gap.xl),
            Row(children: [
              Expanded(
                child: Text(
                  m.playingFrom == null ? 'Next up' : 'Next from: ${m.playingFrom}',
                  style: InkType.label(p.inkMuted).copyWith(fontWeight: FontWeight.w700),
                ),
              ),
              Text('Autoplay', style: InkType.caption(p.inkMuted)),
              const SizedBox(width: Gap.sm),
              InkSwitch(value: m.autoplay, onChanged: m.setAutoplay),
            ]),
            const SizedBox(height: Gap.sm),
            if (next.isEmpty)
              Text(m.autoplay ? 'When the queue ends, similar songs keep playing.' : 'Nothing after this song.', style: InkType.caption(p.inkFaint)),
            for (final (i, t) in next.indexed)
              Row(children: [
                Expanded(
                  child: TrackRow(t: t, index: m.index + 1 + i, showAlbum: true, onPlay: () => m.jumpTo(m.index + 1 + i), onArtist: onSearch),
                ),
                InkIconButton(icon: Icons.close_rounded, tooltip: 'Remove from queue', size: 30, onPressed: () => m.removeFromQueue(m.index + 1 + i)),
              ]),
          ],
        ]),
      ),
    ]);
  }
}
