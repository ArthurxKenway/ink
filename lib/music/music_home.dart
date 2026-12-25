part of 'music_screen.dart';

// ---------------------------------------------------------------------------- home

class _Home extends StatelessWidget {
  const _Home({required this.onSearch, required this.onSpecial, required this.onHistory, required this.onPage});
  final ValueChanged<MusicPage> onPage;
  final ValueChanged<String> onSearch;
  final ValueChanged<String> onSpecial;
  final VoidCallback onHistory;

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
    final lists = [...m.playlists, ...m.savedAlbums]..sort((a, b) => (b.played ?? b.saved).compareTo(a.played ?? a.saved));
    final phone = isCompact(context);
    Widget icon(IconData i, Color c) => ColoredBox(color: Color.lerp(c, Colors.black, .35)!, child: Icon(i, color: Colors.white, size: 24));
    final shortcuts = <Widget>[
      _Shortcut(art: const LikedArt(radius: 0), title: 'Liked Songs', onTap: () => onSpecial('liked'), onPlay: m.liked.isEmpty ? null : () => m.playList(m.liked, from: 'Liked Songs')),
      // On a phone there's no sidebar to list these.
      if (phone) ...[
        _Shortcut(art: icon(Icons.download_done_rounded, const Color(0xFFD9573F)), title: 'Downloads', onTap: () => onPage(const _DownloadsPage())),
        if (m.localSupported) _Shortcut(art: icon(Icons.folder_special_rounded, const Color(0xFF2F9AA8)), title: 'Local Music', onTap: () => onPage(const _LocalPage())),
        _Shortcut(art: icon(Icons.insights_rounded, const Color(0xFF7A66D9)), title: 'Replay', onTap: () => onPage(const _ReplayPage())),
      ],
      if (m.topTracks.length >= 5)
        _Shortcut(
          art: MusicArt(url: m.topTracks.first.art, radius: 0),
          title: 'Your top songs',
          onTap: () => onSpecial('top'),
          onPlay: () => m.playList(m.topTracks, from: 'Your top songs'),
        ),
      for (final l in lists.take(6))
        _Shortcut(
          art: ListArt(list: l, radius: 0),
          title: l.title,
          onTap: () => MusicNav.openList(l),
          onPlay: l.tracks.isEmpty ? null : () => m.playList(l.tracks, list: l),
        ),
    ];
    final topArtists = m.topArtists;
    // Radio from the artists you've played, one per artist.
    final radios = {for (final t in m.recent) if (t.mainArtist.isNotEmpty) t.mainArtist: t}.values.take(10).toList();
    return ListView(padding: const EdgeInsets.fromLTRB(Gap.xl, Gap.md, Gap.xl, Gap.xxl), children: [
      Text(_greeting(), style: InkType.heading(p.ink, size: 30).copyWith(fontWeight: FontWeight.w700)),
      const SizedBox(height: Gap.lg),
      LayoutBuilder(builder: (context, c) {
        final cols = c.maxWidth > 900 ? 4 : 2;
        final w = (c.maxWidth - (cols - 1) * Gap.md) / cols;
        return Wrap(spacing: Gap.md, runSpacing: Gap.md, children: [for (final s in shortcuts) SizedBox(width: w, child: s)]);
      }),
      if (m.recent.isNotEmpty) ...[
        const SizedBox(height: Gap.xxl),
        RowTitle('Jump back in', trailing: 'Show all', onTap: onHistory),
        CardRow(children: [
          for (final (i, t) in m.recent.take(16).indexed)
            MusicCard(
              art: MusicArt(url: t.art),
              title: t.title,
              subtitle: t.artist,
              onTap: () => m.playList(m.recent, start: i, from: 'Recently played'),
              onPlay: () => m.playList(m.recent, start: i, from: 'Recently played'),
              onMenu: (at) => showTrackMenu(context, at, t),
            ),
        ]),
      ],
      if (topArtists.isNotEmpty) ...[
        const SizedBox(height: Gap.xl),
        const RowTitle('Your top mixes'),
        CardRow(children: [
          for (final (i, a) in topArtists.take(8).indexed)
            MusicCard(
              art: Stack(fit: StackFit.expand, children: [
                MusicArt(url: a.art),
                Positioned(left: 8, bottom: 8, child: _Badge('MIX ${i + 1}')),
              ]),
              title: '${a.name} Mix',
              subtitle: 'With ${a.name} and more like them',
              onTap: () => startArtistRadio(context, a),
              onPlay: () => startArtistRadio(context, a),
            ),
        ]),
        const SizedBox(height: Gap.xl),
        const RowTitle('Your top artists'),
        CardRow(children: [for (final a in topArtists.take(12)) ArtistCard(artist: a)]),
      ],
      if (m.followed.isNotEmpty) ...[
        const SizedBox(height: Gap.xl),
        const RowTitle('Artists you follow'),
        CardRow(children: [for (final a in m.followed) ArtistCard(artist: a)]),
      ],
      if (radios.isNotEmpty) ...[
        const SizedBox(height: Gap.xl),
        const RowTitle('Radio for you'),
        CardRow(children: [
          for (final t in radios)
            MusicCard(
              art: Stack(fit: StackFit.expand, children: [
                MusicArt(url: t.art),
                Positioned(left: 8, bottom: 8, child: _Badge('RADIO')),
              ]),
              title: '${t.mainArtist} Radio',
              subtitle: 'Songs like ${t.title}',
              onTap: () => startRadio(context, t),
              onPlay: () => startRadio(context, t),
            ),
        ]),
      ],
      if (m.savedAlbums.isNotEmpty) ...[
        const SizedBox(height: Gap.xl),
        const RowTitle('From your library'),
        CardRow(children: [for (final l in m.savedAlbums.take(12)) ListCard(list: l)]),
      ],
      const SizedBox(height: Gap.xxl),
      RowTitle(m.recent.isEmpty ? 'Start listening' : 'Browse all'),
      const SizedBox(height: Gap.md),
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

/// Searches to start from.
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
    ('Chill', 0xFF2E5A6B),
    ('Focus', 0xFF3A3A6B),
    ('Party', 0xFF8A2E5A),
    ('Sleep', 0xFF2A3550),
    ('Bollywood', 0xFF8A5A2E),
    ('Latin', 0xFF8A3A3A),
    ('Country', 0xFF6B5A2E),
    ('Metal', 0xFF3A3A3A),
    ('Soundtracks', 0xFF4A2E6B),
    ('Video game music', 0xFF2E6B3A),
    ('2000s hits', 0xFF6B2E4A),
    ('90s hits', 0xFF2E4A6B),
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
          height: isCompact(context) ? 54 : 64,
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(color: h ? p.raised : p.raised.withValues(alpha: .6), borderRadius: BorderRadius.circular(6)),
          child: Row(children: [
            SizedBox.square(dimension: isCompact(context) ? 54 : 64, child: art),
            SizedBox(width: isCompact(context) ? 10 : Gap.md),
            Expanded(child: Text(title, style: InkType.label(p.ink).copyWith(fontWeight: FontWeight.w700), maxLines: 2, overflow: TextOverflow.ellipsis)),
            // Two to a row on a phone leaves no room for it; the page it opens has one.
            if (onPlay != null && !isCompact(context))
              AnimatedOpacity(
                opacity: h || touchUi ? 1 : 0,
                duration: const Duration(milliseconds: 120),
                child: Padding(padding: const EdgeInsets.only(right: Gap.sm), child: PlayCircle(onTap: onPlay, size: 38)),
              ),
          ]),
        ),
      ),
    );
  }
}

/// Everything you've played lately.
class _History extends StatelessWidget {
  const _History();
  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    final m = App.music;
    return ListView(padding: const EdgeInsets.fromLTRB(Gap.xl, Gap.md, Gap.xl, Gap.xxl), children: [
      Text('Recently played', style: InkType.heading(p.ink, size: 28).copyWith(fontWeight: FontWeight.w700)),
      const SizedBox(height: Gap.lg),
      if (m.recent.isEmpty) Text('Songs you play show here.', style: InkType.body(p.inkMuted)),
      for (final (i, t) in m.recent.indexed)
        TrackRow(t: t, index: i, showAlbum: true, onPlay: () => m.playList(m.recent, start: i, from: 'Recently played')),
    ]);
  }
}
