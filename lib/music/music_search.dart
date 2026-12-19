part of 'music_screen.dart';

// ---------------------------------------------------------------------------- search

class _Search extends StatelessWidget {
  const _Search({required this.query, required this.onSearch});
  final TextEditingController query;
  final ValueChanged<String> onSearch;

  @override
  Widget build(BuildContext context) {
    final m = App.music;
    final r = m.results;
    if (r == null) {
      return ListView(padding: const EdgeInsets.fromLTRB(Gap.xl, Gap.md, Gap.xl, Gap.xxl), children: [
        if (m.recentSearches.isNotEmpty) ...[
          RowTitle('Recent searches', trailing: 'Clear', onTap: m.clearRecentSearches),
          const SizedBox(height: Gap.md),
          Wrap(spacing: Gap.sm, runSpacing: Gap.sm, children: [
            for (final s in m.recentSearches) InkButton(label: s, icon: Icons.history_rounded, style: InkButtonStyle.secondary, dense: true, onPressed: () => onSearch(s)),
          ]),
          const SizedBox(height: Gap.xxl),
        ],
        const RowTitle('Browse all'),
        const SizedBox(height: Gap.md),
        _Genres(onSearch: onSearch),
      ]);
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SizedBox(
        height: 44,
        child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.fromLTRB(Gap.xl, Gap.xs, Gap.xl, Gap.xs), children: [
          for (final f in MusicFilter.values)
            Padding(padding: const EdgeInsets.only(right: Gap.sm), child: MusicChip(label: f.label, on: m.filter == f, onTap: () => m.setFilter(f))),
        ]),
      ),
      Expanded(child: _Results(r: r)),
    ]);
  }
}

class _Results extends StatelessWidget {
  const _Results({required this.r});
  final MusicResults r;

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    final m = App.music;
    final from = 'Search: ${r.query}';
    Widget loading() => ListView(padding: const EdgeInsets.all(Gap.xl), children: [
          for (var i = 0; i < 6; i++) const Padding(padding: EdgeInsets.only(bottom: Gap.md), child: Skeleton(height: 48)),
        ]);
    Widget nothing(String what) => Center(child: Text('No $what found for “${r.query}”.', style: InkType.body(p.inkMuted)));
    const pad = EdgeInsets.fromLTRB(Gap.xl, Gap.md, Gap.xl, Gap.xxl);

    if (m.searching && r.songs.isEmpty && m.filter != MusicFilter.albums && m.filter != MusicFilter.playlists) return loading();
    if (m.searchError != null && r.isEmpty) {
      return Center(child: Padding(padding: const EdgeInsets.all(Gap.xl), child: Text(m.searchError!, style: InkType.body(p.danger), textAlign: TextAlign.center)));
    }

    switch (m.filter) {
      case MusicFilter.songs:
        if (r.songs.isEmpty) return nothing('songs');
        return ListView(padding: pad, children: [
          _TableHeader(album: true),
          for (final (i, t) in r.songs.indexed) TrackRow(t: t, index: i, showAlbum: true, onPlay: () => m.playList(r.songs, start: i, from: from)),
        ]);
      case MusicFilter.albums:
        if (r.albums.isEmpty) return r.loading.contains(MusicFilter.albums) ? loading() : nothing('albums');
        return ListView(padding: pad, children: [CardGrid(children: [for (final a in r.albums) ListCard(list: a, width: null)])]);
      case MusicFilter.playlists:
        if (r.playlists.isEmpty) return r.loading.contains(MusicFilter.playlists) ? loading() : nothing('playlists');
        return ListView(padding: pad, children: [
          CardGrid(children: [for (final a in r.playlists) ListCard(list: a, width: null)]),
          if (r.loading.contains(MusicFilter.playlists)) Padding(padding: const EdgeInsets.all(Gap.lg), child: Text('Finding more playlists…', style: InkType.caption(p.inkFaint))),
        ]);
      case MusicFilter.artists:
        final artists = r.artists;
        if (artists.isEmpty) return nothing('artists');
        return ListView(padding: pad, children: [CardGrid(children: [for (final a in artists) ArtistCard(artist: a, width: null)])]);
      case MusicFilter.videos:
        if (r.videos.isEmpty) return r.loading.contains(MusicFilter.videos) || !r.loaded.contains(MusicFilter.videos) ? loading() : nothing('videos');
        return ListView(padding: pad, children: [
          CardGrid(children: [
            for (final (i, t) in r.videos.indexed)
              MusicCard(
                width: null,
                art: MusicArt(url: t.art, icon: Icons.music_video_rounded),
                title: t.title,
                subtitle: t.artist.isEmpty ? 'Video' : 'Video · ${t.artist}',
                onTap: () => m.playList(r.videos, start: i, from: from),
                onPlay: () => m.playList(r.videos, start: i, from: from),
                onMenu: (at) => showTrackMenu(context, at, t),
              ),
          ]),
        ]);
      case MusicFilter.all:
        break;
    }

    if (r.isEmpty && !m.searching && r.loading.isEmpty) return nothing('music');
    final top = r.songs.firstOrNull;
    final artists = r.artists;
    // The artist named exactly like the search is the top result, as it would be on a music app.
    final topArtist = artists.where((a) => a.name.toLowerCase() == r.query.toLowerCase()).firstOrNull;
    return ListView(padding: pad, children: [
      LayoutBuilder(builder: (context, c) {
        final topCard = topArtist != null
            ? _TopArtist(a: topArtist)
            : (top == null ? const SizedBox.shrink() : _TopResult(t: top, onPlay: () => m.playList(r.songs, from: from)));
        final firstSongs = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          RowTitle('Songs', trailing: 'Show all', onTap: () => m.setFilter(MusicFilter.songs)),
          const SizedBox(height: Gap.sm),
          for (final (i, t) in r.songs.take(4).indexed) TrackRow(t: t, index: i, compact: true, onPlay: () => m.playList(r.songs, start: i, from: from)),
        ]);
        if (c.maxWidth < 760) return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [topCard, const SizedBox(height: Gap.xl), firstSongs]);
        return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(width: c.maxWidth * .4, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [const RowTitle('Top result'), const SizedBox(height: Gap.sm), topCard])),
          const SizedBox(width: Gap.xl),
          Expanded(child: firstSongs),
        ]);
      }),
      if (artists.isNotEmpty) ...[
        const SizedBox(height: Gap.xxl),
        RowTitle('Artists', trailing: 'Show all', onTap: () => m.setFilter(MusicFilter.artists)),
        CardRow(children: [for (final a in artists.take(10)) ArtistCard(artist: a)]),
      ],
      if (r.albums.isNotEmpty) ...[
        const SizedBox(height: Gap.xl),
        RowTitle('Albums', trailing: 'Show all', onTap: () => m.setFilter(MusicFilter.albums)),
        CardRow(children: [for (final a in r.albums) ListCard(list: a)]),
      ] else if (r.loading.contains(MusicFilter.albums)) ...[
        const SizedBox(height: Gap.xxl),
        Text('Looking for albums…', style: InkType.caption(p.inkFaint)),
      ],
      if (r.playlists.isNotEmpty) ...[
        const SizedBox(height: Gap.xl),
        RowTitle('Playlists', trailing: 'Show all', onTap: () => m.setFilter(MusicFilter.playlists)),
        CardRow(children: [for (final a in r.playlists) ListCard(list: a)]),
      ],
    ]);
  }
}

class _TableHeader extends StatelessWidget {
  const _TableHeader({this.album = false, this.added = false});
  final bool album, added;
  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    final s = InkType.caption(p.inkMuted);
    return Container(
      height: 34,
      margin: const EdgeInsets.only(bottom: Gap.sm),
      padding: const EdgeInsets.symmetric(horizontal: Gap.md),
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: p.hairline))),
      child: Row(children: [
        SizedBox(width: 32, child: Text('#', style: s, textAlign: TextAlign.center)),
        const SizedBox(width: Gap.sm),
        Expanded(flex: 5, child: Text('Title', style: s)),
        if (album) Expanded(flex: 4, child: Text('Album', style: s)),
        if (added) Expanded(flex: 2, child: Text('Date added', style: s)),
        const SizedBox(width: 36),
        SizedBox(width: 52, child: Icon(Icons.schedule_rounded, size: 16, color: p.inkMuted)),
        const SizedBox(width: 36),
      ]),
    );
  }
}

class _TopResult extends StatelessWidget {
  const _TopResult({required this.t, required this.onPlay});
  final Track t;
  final VoidCallback onPlay;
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
                  Flexible(child: ArtistLinks(t.artist, style: InkType.label(p.ink))),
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

class _TopArtist extends StatelessWidget {
  const _TopArtist({required this.a});
  final Artist a;
  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    void open() => MusicNav.openArtist(a.name);
    return Hover(
      onTap: open,
      ring: 8,
      cursor: SystemMouseCursors.click,
      builder: (context, h) => GestureDetector(
        onTap: open,
        child: Container(
          padding: const EdgeInsets.all(Gap.lg),
          decoration: BoxDecoration(color: h ? p.raised : p.raised.withValues(alpha: .55), borderRadius: BorderRadius.circular(8)),
          child: Stack(children: [
            Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              MusicArt(url: a.art, size: 96, round: true, icon: Icons.person_rounded),
              const SizedBox(height: Gap.lg),
              Text(a.name, style: InkType.heading(p.ink, size: 28).copyWith(fontWeight: FontWeight.w700), maxLines: 1, overflow: TextOverflow.ellipsis),
              const SizedBox(height: Gap.xs),
              Text('Artist', style: InkType.caption(p.inkMuted)),
            ]),
            Positioned(
              right: 0,
              bottom: 0,
              child: AnimatedOpacity(opacity: h ? 1 : 0, duration: const Duration(milliseconds: 150), child: PlayCircle(onTap: () => startArtistRadio(context, a), size: 50)),
            ),
          ]),
        ),
      ),
    );
  }
}
