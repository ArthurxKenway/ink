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
          for (var i = 0; i < 8; i++) const Padding(padding: EdgeInsets.only(bottom: Gap.md), child: Skeleton(height: 52)),
        ]);
    Widget nothing(String what) => Center(child: Text('No $what found for “${r.query}”.', style: InkType.body(p.inkMuted)));
    const pad = EdgeInsets.fromLTRB(Gap.xl, Gap.md, Gap.xl, Gap.xxl);
    final busy = r.loading.contains(m.filter);
    final hasMore = r.more.containsKey(m.filter);

    // More results as you near the end of a list.
    Widget pages(List<Widget> children) => NotificationListener<ScrollNotification>(
          onNotification: (n) {
            if (n.metrics.axis == Axis.vertical && n.metrics.extentAfter < 900 && hasMore && !busy) m.loadMore();
            return false;
          },
          child: ListView(padding: pad, children: [
            ...children,
            if (busy) ...[
              const SizedBox(height: Gap.md),
              for (var i = 0; i < 3; i++) const Padding(padding: EdgeInsets.only(bottom: Gap.md), child: Skeleton(height: 52)),
            ] else if (hasMore)
              Padding(
                padding: const EdgeInsets.all(Gap.lg),
                child: Center(child: InkButton(label: 'Show more', style: InkButtonStyle.ghost, dense: true, onPressed: m.loadMore)),
              ),
          ]),
        );

    if (m.searching && r.isEmpty && r.top == null) return loading();
    if (m.searchError != null && r.isEmpty) {
      return Center(child: Padding(padding: const EdgeInsets.all(Gap.xl), child: Text(m.searchError!, style: InkType.body(p.danger), textAlign: TextAlign.center)));
    }

    switch (m.filter) {
      case MusicFilter.songs:
        if (r.songs.isEmpty) return busy || m.searching ? loading() : nothing('songs');
        return pages([
          _TableHeader(album: true, count: true),
          for (final (i, t) in r.songs.indexed) TrackRow(t: t, index: i, showAlbum: true, showCount: true, onPlay: () => m.playList(r.songs, start: i, from: from)),
        ]);
      case MusicFilter.albums:
        if (r.albums.isEmpty) return busy || !r.loaded.contains(MusicFilter.albums) ? loading() : nothing('albums');
        return pages([CardGrid(children: [for (final a in r.albums) ListCard(list: a, width: null)])]);
      case MusicFilter.playlists:
        if (r.playlists.isEmpty) return busy || !r.loaded.contains(MusicFilter.playlists) ? loading() : nothing('playlists');
        return pages([CardGrid(children: [for (final a in r.playlists) ListCard(list: a, width: null)])]);
      case MusicFilter.artists:
        final artists = r.artists;
        if (artists.isEmpty) return busy ? loading() : nothing('artists');
        return pages([CardGrid(children: [for (final a in artists) ArtistCard(artist: a, width: null)])]);
      case MusicFilter.videos:
        if (r.videos.isEmpty) return busy || !r.loaded.contains(MusicFilter.videos) ? loading() : nothing('videos');
        return pages([
          LayoutBuilder(builder: (context, c) {
            final cols = (c.maxWidth / 300).floor().clamp(1, 6);
            final w = c.maxWidth / cols;
            return Wrap(children: [
              for (final (i, t) in r.videos.indexed) SizedBox(width: w, child: VideoCard(t: t, width: null, onPlay: () => m.playList(r.videos, start: i, from: from))),
            ]);
          }),
        ]);
      case MusicFilter.all:
        break;
    }

    if (r.isEmpty && r.top == null && !m.searching && r.loading.isEmpty) return nothing('music');
    final artists = r.artists;
    final top = r.top ?? artists.where((a) => a.name.toLowerCase() == r.query.toLowerCase()).firstOrNull ?? r.songs.firstOrNull;
    final songs = r.songs.where((t) => t != top).toList();
    return ListView(padding: pad, children: [
      LayoutBuilder(builder: (context, c) {
        final topCard = top == null ? const SizedBox.shrink() : _TopCard(item: top, songs: r.songs, from: from);
        final firstSongs = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          RowTitle('Songs', trailing: 'Show all', onTap: () => m.setFilter(MusicFilter.songs)),
          const SizedBox(height: Gap.sm),
          if (songs.isEmpty && m.searching) for (var i = 0; i < 4; i++) const Padding(padding: EdgeInsets.only(bottom: Gap.sm), child: Skeleton(height: 48)),
          for (final (i, t) in songs.take(5).indexed) TrackRow(t: t, index: i, compact: true, onPlay: () => m.playList(songs, start: i, from: from)),
        ]);
        if (c.maxWidth < 820) return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [const RowTitle('Top result'), const SizedBox(height: Gap.sm), topCard, const SizedBox(height: Gap.xl), firstSongs]);
        return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(width: c.maxWidth * .42, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [const RowTitle('Top result'), const SizedBox(height: Gap.sm), topCard])),
          const SizedBox(width: Gap.xl),
          Expanded(child: firstSongs),
        ]);
      }),
      if (artists.where((a) => a != top).isNotEmpty) ...[
        const SizedBox(height: Gap.xxl),
        RowTitle('Artists', trailing: 'Show all', onTap: () => m.setFilter(MusicFilter.artists)),
        CardRow(children: [for (final a in artists.where((a) => a != top).take(10)) ArtistCard(artist: a)]),
      ],
      if (r.albums.isNotEmpty) ...[
        const SizedBox(height: Gap.xl),
        RowTitle('Albums', trailing: 'Show all', onTap: () => m.setFilter(MusicFilter.albums)),
        CardRow(children: [for (final a in r.albums) ListCard(list: a)]),
      ],
      if (r.videos.isNotEmpty) ...[
        const SizedBox(height: Gap.xl),
        RowTitle('Videos', trailing: 'Show all', onTap: () => m.setFilter(MusicFilter.videos)),
        CardRow(height: 262, children: [for (final (i, t) in r.videos.indexed) VideoCard(t: t, onPlay: () => m.playList(r.videos, start: i, from: from))]),
      ],
      if (r.playlists.isNotEmpty) ...[
        const SizedBox(height: Gap.xl),
        RowTitle('Playlists', trailing: 'Show all', onTap: () => m.setFilter(MusicFilter.playlists)),
        CardRow(children: [for (final a in r.playlists) ListCard(list: a)]),
      ],
      if (r.isEmpty && r.loading.isNotEmpty) ...[
        const SizedBox(height: Gap.xxl),
        Text('Searching…', style: InkType.caption(p.inkFaint)),
      ],
    ]);
  }
}

class _TableHeader extends StatelessWidget {
  const _TableHeader({this.album = false, this.added = false, this.count = false});
  final bool album, added, count;
  @override
  Widget build(BuildContext context) {
    // Phones show only the title and length: nothing to head.
    if (isCompact(context)) return const SizedBox.shrink();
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
        if (count) Expanded(flex: 2, child: Text('Plays', style: s)),
        if (album) Expanded(flex: 4, child: Text('Album', style: s)),
        if (added) Expanded(flex: 2, child: Text('Date added', style: s)),
        const SizedBox(width: 36),
        SizedBox(width: 52, child: Icon(Icons.schedule_rounded, size: 16, color: p.inkMuted)),
        const SizedBox(width: 36),
      ]),
    );
  }
}

/// The top result: a song, artist, album or playlist, washed in its cover's colour.
class _TopCard extends StatefulWidget {
  const _TopCard({required this.item, required this.songs, required this.from});
  final Object item;
  final List<Track> songs;
  final String from;
  @override
  State<_TopCard> createState() => _TopCardState();
}

class _TopCardState extends State<_TopCard> {
  Color? _tint;

  String? get _art => switch (widget.item) { final Track t => t.art, final Artist a => a.art, final TrackList l => l.art, _ => null };

  @override
  void initState() {
    super.initState();
    _loadTint();
  }

  @override
  void didUpdateWidget(_TopCard old) {
    super.didUpdateWidget(old);
    if (old.item != widget.item) _loadTint();
  }

  Future<void> _loadTint() async {
    final url = _art;
    final c = url == null ? null : await artColor(url);
    if (mounted) setState(() => _tint = c);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    final m = App.music;
    final item = widget.item;
    late final Widget art;
    late final String title, kind;
    late final List<String> meta;
    late final VoidCallback open, play;
    Widget? second;
    String? artistLine;
    switch (item) {
      case final Track t:
        art = MusicArt(url: t.art, size: 120, radius: 10);
        title = t.title;
        kind = t.video ? 'Video' : 'Song';
        artistLine = t.artist;
        meta = [if (t.duration != null) formatDuration(t.duration), ?t.plays];
        play = () {
          final list = [t, ...widget.songs.where((x) => x != t)];
          m.playList(list, from: widget.from);
        };
        open = play;
        second = InkButton(label: 'Radio', icon: Icons.sensors_rounded, dense: true, onPressed: () => startRadio(context, t));
      case final Artist a:
        art = MusicArt(url: a.art, size: 120, round: true, icon: Icons.person_rounded);
        title = a.name;
        kind = 'Artist';
        meta = [if (a.note != null) a.note!];
        open = () => MusicNav.openArtist(a.name);
        play = () => startArtistRadio(context, a);
        final following = m.isFollowing(a.name);
        second = InkButton(label: following ? 'Following' : 'Follow', dense: true, onPressed: () => m.toggleFollow(Artist(a.name, art: a.art, id: a.id)));
      case final TrackList l:
        art = ListArt(list: l, size: 120);
        title = l.title;
        kind = l.kind == TrackListKind.album ? (l.note?.split(' · ').first ?? 'Album') : 'Playlist';
        artistLine = l.kind == TrackListKind.album ? l.subtitle : null;
        meta = [if (l.kind != TrackListKind.album && l.subtitle.isNotEmpty) 'By ${l.subtitle}', ...?l.note?.split(' · ').skip(l.kind == TrackListKind.album ? 1 : 0)];
        open = () => MusicNav.openList(l);
        play = () async {
          try {
            final full = await m.album(l);
            await m.playList(full.tracks, list: full, from: full.title);
          } catch (e) {
            if (context.mounted) toast(context, '$e');
          }
        };
        second = InkButton(label: 'Open', dense: true, onPressed: open);
      default:
        return const SizedBox.shrink();
    }
    final tint = _tint ?? p.raised;
    final isCurrent = item is Track && m.current == item;
    return Hover(
      onTap: open,
      onMenu: item is Track ? (at) => showTrackMenu(context, at, item) : (item is TrackList ? (at) => showListMenu(context, at, item) : null),
      ring: 14,
      cursor: SystemMouseCursors.click,
      builder: (context, h) => GestureDetector(
        onTap: open,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          padding: const EdgeInsets.all(Gap.lg),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color.lerp(p.raised, tint, h ? .5 : .38)!, Color.lerp(p.raised, tint, h ? .18 : .1)!],
            ),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            DecoratedBox(
              decoration: BoxDecoration(
                shape: item is Artist ? BoxShape.circle : BoxShape.rectangle,
                borderRadius: item is Artist ? null : BorderRadius.circular(10),
                boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: .35), blurRadius: 24, offset: const Offset(0, 8))],
              ),
              child: art,
            ),
            const SizedBox(height: Gap.lg),
            Text(title, style: InkType.heading(isCurrent ? p.seal : p.ink, size: 28).copyWith(fontWeight: FontWeight.w800, letterSpacing: -.6), maxLines: 2, overflow: TextOverflow.ellipsis),
            const SizedBox(height: Gap.xs),
            Row(children: [
              if (item is Track && item.explicit) ...[const ExplicitBadge(), const SizedBox(width: 6)],
              Text(kind, style: InkType.caption(p.inkMuted)),
              if (artistLine != null && artistLine.isNotEmpty) ...[
                Text('  ·  ', style: InkType.caption(p.inkMuted)),
                Flexible(child: ArtistLinks(artistLine, style: InkType.label(p.ink))),
              ],
              for (final x in meta) ...[
                Text('  ·  ', style: InkType.caption(p.inkMuted)),
                Flexible(child: Text(x, style: InkType.caption(p.inkMuted), maxLines: 1, overflow: TextOverflow.ellipsis)),
              ],
            ]),
            const SizedBox(height: Gap.lg),
            Row(children: [
              InkButton(
                label: isCurrent && m.playing ? 'Pause' : 'Play',
                icon: isCurrent && m.playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                style: InkButtonStyle.primary,
                onPressed: isCurrent ? m.toggle : play,
              ),
              const SizedBox(width: Gap.sm),
              ?second,
            ]),
          ]),
        ),
      ),
    );
  }
}
