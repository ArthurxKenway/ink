part of 'music_screen.dart';

enum _TrackSort {
  custom('Custom order'),
  title('Title'),
  artist('Artist'),
  album('Album'),
  added('Date added'),
  duration('Duration');

  const _TrackSort(this.label);
  final String label;
}

/// The big header on album, playlist and artist pages.
class _Header extends StatelessWidget {
  const _Header({required this.art, required this.kind, required this.title, required this.meta, this.description, this.round = false, this.onTitle});
  final Widget art;
  final String kind, title, meta;
  final String? description;
  final bool round;
  final VoidCallback? onTitle;
  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color.lerp(p.seal, p.surface, .55)!, p.surface.withValues(alpha: 0)],
        ),
      ),
      padding: const EdgeInsets.fromLTRB(Gap.xl, Gap.lg, Gap.xl, Gap.xl),
      child: LayoutBuilder(builder: (context, c) {
        final size = c.maxWidth < 600 ? 140.0 : 210.0;
        return Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          DecoratedBox(
            decoration: BoxDecoration(
              shape: round ? BoxShape.circle : BoxShape.rectangle,
              boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: .4), blurRadius: 30, offset: const Offset(0, 8))],
            ),
            child: SizedBox.square(dimension: size, child: art),
          ),
          const SizedBox(width: Gap.xl),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(kind, style: InkType.label(p.ink)),
              const SizedBox(height: Gap.sm),
              GestureDetector(
                onTap: onTitle,
                child: Text(
                  title,
                  style: InkType.display(p.ink, size: title.length > 28 ? 36 : (c.maxWidth < 700 ? 44 : 64)).copyWith(fontWeight: FontWeight.w800),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (description != null && description!.isNotEmpty) ...[
                const SizedBox(height: Gap.sm),
                Text(description!, style: InkType.label(p.inkMuted), maxLines: 2, overflow: TextOverflow.ellipsis),
              ],
              const SizedBox(height: Gap.md),
              Text(meta, style: InkType.label(p.inkMuted)),
            ]),
          ),
        ]);
      }),
    );
  }
}

// ---------------------------------------------------------------------------- album / playlist

class _ListView extends StatefulWidget {
  const _ListView({required this.list, this.special, this.onDeleted});
  final TrackList list;

  /// 'liked', 'downloads' or 'top' for lists made from your library.
  final String? special;
  final VoidCallback? onDeleted;

  @override
  State<_ListView> createState() => _ListViewState();
}

class _ListViewState extends State<_ListView> {
  final _find = TextEditingController();
  bool _finding = false;
  _TrackSort _sort = _TrackSort.custom;
  bool _asc = true;
  List<Track>? _recs;
  bool _recsLoading = false;

  TrackList get list => widget.list;
  bool get _canReorder => list.mine && widget.special == null && _sort == _TrackSort.custom && _find.text.isEmpty;

  @override
  void initState() {
    super.initState();
    if (widget.special == 'liked') {
      _sort = _TrackSort.added;
      _asc = false;
    }
    if (list.mine && widget.special == null) _loadRecs();
  }

  @override
  void dispose() {
    _find.dispose();
    super.dispose();
  }

  Future<void> _loadRecs() async {
    if (list.tracks.isEmpty) return;
    setState(() => _recsLoading = true);
    try {
      final r = await App.music.recommend(list);
      if (mounted) setState(() => _recs = r);
    } catch (_) {
      if (mounted) setState(() => _recs = const []);
    }
    if (mounted) setState(() => _recsLoading = false);
  }

  List<Track> _shown() {
    var tracks = [...list.tracks];
    final q = _find.text.trim().toLowerCase();
    if (q.isNotEmpty) {
      tracks = tracks.where((t) => t.title.toLowerCase().contains(q) || t.artist.toLowerCase().contains(q) || (t.album ?? '').toLowerCase().contains(q)).toList();
    }
    int cmp(Track a, Track b) => switch (_sort) {
          _TrackSort.custom => 0,
          _TrackSort.title => a.title.toLowerCase().compareTo(b.title.toLowerCase()),
          _TrackSort.artist => a.artist.toLowerCase().compareTo(b.artist.toLowerCase()),
          _TrackSort.album => (a.album ?? '').toLowerCase().compareTo((b.album ?? '').toLowerCase()),
          _TrackSort.added => (list.added[a.id] ?? 0).compareTo(list.added[b.id] ?? 0),
          _TrackSort.duration => (a.duration ?? Duration.zero).compareTo(b.duration ?? Duration.zero),
        };
    if (_sort != _TrackSort.custom) {
      tracks.sort(cmp);
      if (!_asc) tracks = tracks.reversed.toList();
    }
    return tracks;
  }

  Future<void> _sortMenu(BuildContext context) async {
    final box = context.findRenderObject() as RenderBox;
    final at = box.localToGlobal(box.size.bottomLeft(Offset.zero));
    final sorts = list.kind == TrackListKind.album ? [_TrackSort.custom, _TrackSort.title, _TrackSort.duration] : _TrackSort.values;
    final r = await showMenu<_TrackSort>(
      context: context,
      position: RelativeRect.fromLTRB(at.dx, at.dy, at.dx, at.dy),
      items: [
        const PopupMenuItem(enabled: false, height: 30, child: Text('Sort by')),
        for (final s in sorts)
          PopupMenuItem(
            value: s,
            height: 38,
            child: Row(children: [
              Expanded(child: Text(s == _TrackSort.custom && list.kind == TrackListKind.album ? 'Album order' : s.label)),
              if (s == _sort) Icon(s == _TrackSort.custom ? Icons.check_rounded : (_asc ? Icons.arrow_upward_rounded : Icons.arrow_downward_rounded), size: 18),
            ]),
          ),
      ],
    );
    if (r == null) return;
    setState(() {
      if (r == _sort && r != _TrackSort.custom) {
        _asc = !_asc;
      } else {
        _sort = r;
        _asc = r != _TrackSort.added;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    final m = App.music;
    final tracks = list.tracks;
    final shown = _shown();
    final mine = list.mine && widget.special == null;
    final kind = switch (list.kind) {
      _ when widget.special == 'top' => 'Playlist',
      TrackListKind.album => list.note?.split(' · ').first ?? 'Album',
      TrackListKind.mix => 'Radio',
      _ => 'Playlist',
    };
    final playingThis = (m.playingListId == list.id || m.playingFrom == list.title) && m.current != null;
    m.fillDetails(tracks.where((t) => !t.detailed), limit: 8);
    final len = list.length;
    final year = tracks.map((t) => t.year).whereType<int>().firstOrNull;
    final meta = [
      if (mine) 'You' else if (list.subtitle.isNotEmpty) list.subtitle,
      if (year != null && list.kind == TrackListKind.album) '$year',
      songCount(tracks.length),
      if (len > Duration.zero) longLength(len),
    ].join(' · ');
    final showAdded = list.added.isNotEmpty;
    final showAlbum = list.kind != TrackListKind.album;
    void play(int i) {
      final at = tracks.indexOf(shown[i]);
      m.playList(_sort == _TrackSort.custom ? tracks : shown, start: _sort == _TrackSort.custom ? at : i, list: list, from: list.title);
    }

    final downloaded = m.isListDownloaded(list);
    final downloadingAny = tracks.any((t) => m.downloading.containsKey(t.id));

    return CustomScrollView(slivers: [
      SliverToBoxAdapter(
        child: _Header(
          art: ListArt(list: list, size: 210),
          kind: kind,
          title: list.title,
          description: list.description,
          meta: meta,
          onTitle: mine ? () => editDetails(context, list) : null,
        ),
      ),
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(Gap.xl, 0, Gap.xl, Gap.md),
          child: Row(children: [
            PlayCircle(
              size: 56,
              playing: playingThis && m.playing,
              onTap: tracks.isEmpty ? null : (playingThis ? m.toggle : () => m.playList(tracks, list: list, from: list.title)),
            ),
            const SizedBox(width: Gap.lg),
            InkIconButton(
              icon: m.smartShuffle ? Icons.auto_awesome_rounded : Icons.shuffle_rounded,
              tooltip: m.shuffle ? (m.smartShuffle ? 'Smart Shuffle is on' : 'Shuffle is on') : 'Shuffle play',
              color: m.shuffle ? p.seal : null,
              size: 40,
              onPressed: tracks.isEmpty
                  ? null
                  : () {
                      if (!m.shuffle) m.toggleShuffle();
                      m.playList(tracks, start: DateTime.now().microsecond % tracks.length, list: list, from: list.title);
                    },
            ),
            if (!mine && widget.special == null && list.kind != TrackListKind.mix)
              InkIconButton(
                icon: m.isSaved(list) ? Icons.check_circle_rounded : Icons.add_circle_outline_rounded,
                tooltip: m.isSaved(list) ? 'Remove from Your Library' : 'Save to Your Library',
                color: m.isSaved(list) ? p.seal : null,
                size: 40,
                onPressed: () => m.toggleSaved(list),
              ),
            if (tracks.isNotEmpty && widget.special != 'downloads')
              InkIconButton(
                icon: downloaded ? Icons.arrow_circle_down_rounded : (downloadingAny ? Icons.downloading_rounded : Icons.download_for_offline_outlined),
                tooltip: downloaded ? 'Remove download' : (downloadingAny ? 'Downloading…' : 'Download'),
                color: downloaded || downloadingAny ? p.seal : null,
                size: 40,
                onPressed: () => downloaded ? m.removeDownloads(tracks) : m.download(tracks),
              ),
            Builder(
              builder: (context) => InkIconButton(
                icon: Icons.more_horiz_rounded,
                tooltip: 'More options for ${list.title}',
                size: 40,
                onPressed: () {
                  final box = context.findRenderObject() as RenderBox;
                  showListMenu(context, box.localToGlobal(box.size.bottomLeft(Offset.zero)), list, onDeleted: widget.onDeleted);
                },
              ),
            ),
            const Spacer(),
            if (_finding)
              SizedBox(
                width: 220,
                height: 34,
                child: TextField(
                  controller: _find,
                  autofocus: true,
                  style: InkType.label(p.ink),
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    isDense: true,
                    hintText: 'Search in ${list.kind == TrackListKind.album ? 'album' : 'playlist'}',
                    hintStyle: InkType.label(p.inkFaint),
                    prefixIcon: Icon(Icons.search_rounded, size: 18, color: p.inkMuted),
                    filled: true,
                    fillColor: p.raised,
                    contentPadding: EdgeInsets.zero,
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: BorderSide.none),
                  ),
                ),
              ),
            InkIconButton(
              icon: _finding ? Icons.close_rounded : Icons.search_rounded,
              tooltip: _finding ? 'Close search' : 'Search in this list',
              size: 34,
              onPressed: () => setState(() {
                _finding = !_finding;
                if (!_finding) _find.clear();
              }),
            ),
            Builder(
              builder: (context) => InkButton(
                label: _sort == _TrackSort.custom && list.kind == TrackListKind.album ? 'Album order' : _sort.label,
                icon: Icons.sort_rounded,
                style: InkButtonStyle.ghost,
                dense: true,
                onPressed: () => _sortMenu(context),
              ),
            ),
          ]),
        ),
      ),
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: Gap.xl),
          child: _TableHeader(album: showAlbum, added: showAdded),
        ),
      ),
      if (tracks.isEmpty)
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.all(Gap.xxl),
            child: Text(
              switch (widget.special) {
                'liked' => 'Songs you like show here. Tap the heart on any song.',
                'downloads' => 'Downloaded songs play without a connection. Download songs, albums or playlists from their menus.',
                'top' => 'Play some music: your most played songs show here.',
                _ => mine ? 'Find songs with search, then pick “Add to playlist”.' : 'Loading…',
              },
              style: InkType.body(p.inkMuted),
            ),
          ),
        )
      else if (_canReorder)
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(Gap.xl, 0, Gap.xl, Gap.lg),
          sliver: SliverReorderableList(
            itemCount: tracks.length,
            onReorderItem: (a, b) => m.movePlaylistTrack(list, a, b),
            itemBuilder: (context, i) => ReorderableDelayedDragStartListener(
              key: ValueKey(tracks[i].id),
              index: i,
              child: TrackRow(
                t: tracks[i],
                index: i,
                showAlbum: showAlbum,
                added: showAdded ? addedAgo(list.added[tracks[i].id]) : null,
                inList: list,
                onPlay: () => play(i),
                dragHandle: ReorderableDragStartListener(
                  index: i,
                  child: MouseRegion(cursor: SystemMouseCursors.grab, child: Icon(Icons.drag_indicator_rounded, size: 20, color: p.inkMuted)),
                ),
              ),
            ),
          ),
        )
      else
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(Gap.xl, 0, Gap.xl, Gap.lg),
          sliver: SliverList.builder(
            itemCount: shown.length,
            itemBuilder: (context, i) => TrackRow(
              t: shown[i],
              index: _sort == _TrackSort.custom ? tracks.indexOf(shown[i]) : i,
              showAlbum: showAlbum,
              showArt: list.kind != TrackListKind.album,
              added: showAdded ? addedAgo(list.added[shown[i].id]) : null,
              inList: list,
              onPlay: () => play(i),
            ),
          ),
        ),
      if (mine)
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(Gap.xl, Gap.xl, Gap.xl, Gap.xxl),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              RowTitle('Recommended', trailing: _recsLoading ? null : 'Refresh', onTap: _loadRecs),
              const SizedBox(height: 2),
              Text(tracks.isEmpty ? 'Add a song and Ink suggests more like it.' : 'Based on what’s in this playlist', style: InkType.caption(p.inkMuted)),
              const SizedBox(height: Gap.md),
              if (_recsLoading) for (var i = 0; i < 3; i++) const Padding(padding: EdgeInsets.only(bottom: Gap.sm), child: Skeleton(height: 48)),
              for (final (i, t) in (_recs ?? const <Track>[]).where((t) => !tracks.contains(t)).indexed)
                TrackRow(
                  t: t,
                  index: i,
                  compact: true,
                  showAlbum: true,
                  onPlay: () => m.playTrack(t),
                  trailing: Padding(
                    padding: const EdgeInsets.only(left: Gap.sm),
                    child: InkButton(label: 'Add', style: InkButtonStyle.secondary, dense: true, onPressed: () => setState(() => m.addToPlaylist(list, t))),
                  ),
                ),
            ]),
          ),
        ),
    ]);
  }
}

// ---------------------------------------------------------------------------- artist

class _ArtistView extends StatefulWidget {
  const _ArtistView({required this.name});
  final String name;
  @override
  State<_ArtistView> createState() => _ArtistViewState();
}

class _ArtistViewState extends State<_ArtistView> {
  bool _more = false;

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    final m = App.music;
    final info = m.artist(widget.name);
    if (info.page != null) return _YtmArtistView(key: ValueKey(info.artist.id), info: info);
    final a = info.artist;
    final popular = info.popular;
    final shown = popular.take(_more ? 10 : 5).toList();
    final following = m.isFollowing(a.name);
    final playingThis = m.playingFrom == a.name && m.current != null;
    final yourPlays = m.topTracks.where((t) => t.artists.any((x) => x.toLowerCase() == a.name.toLowerCase())).toList();
    final albums = info.albums.where((x) => x.tracks.length > 3).toList();
    final singles = info.albums.where((x) => x.tracks.length <= 3).toList();
    return CustomScrollView(slivers: [
      SliverToBoxAdapter(
        child: _Header(
          art: MusicArt(url: a.art, round: true, icon: Icons.person_rounded),
          round: true,
          kind: 'Artist',
          title: a.name,
          meta: [
            if (yourPlays.isNotEmpty) 'You’ve played ${songCount(yourPlays.length)} by ${a.name}',
            if (following) 'You follow this artist',
          ].join(' · '),
        ),
      ),
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(Gap.xl, 0, Gap.xl, Gap.md),
          child: Row(children: [
            PlayCircle(
              size: 56,
              playing: playingThis && m.playing,
              onTap: popular.isEmpty ? null : (playingThis ? m.toggle : () => m.playList(popular, from: a.name)),
            ),
            const SizedBox(width: Gap.lg),
            InkIconButton(
              icon: Icons.shuffle_rounded,
              tooltip: 'Shuffle play',
              size: 40,
              onPressed: popular.isEmpty
                  ? null
                  : () {
                      if (!m.shuffle) m.toggleShuffle();
                      m.playList(popular, start: DateTime.now().microsecond % popular.length, from: a.name);
                    },
            ),
            const SizedBox(width: Gap.sm),
            InkButton(
              label: following ? 'Following' : 'Follow',
              style: following ? InkButtonStyle.primary : InkButtonStyle.secondary,
              dense: true,
              onPressed: () => m.toggleFollow(Artist(a.name, art: a.art)),
            ),
            const SizedBox(width: Gap.sm),
            InkButton(label: 'Artist radio', icon: Icons.sensors_rounded, style: InkButtonStyle.ghost, dense: true, onPressed: () => startArtistRadio(context, a)),
            const SizedBox(width: Gap.sm),
            if (popular.isNotEmpty)
              InkIconButton(
                icon: Icons.download_for_offline_outlined,
                tooltip: 'Download popular songs',
                size: 36,
                onPressed: () {
                  m.download(popular.take(10));
                  toast(context, 'Downloading popular songs by ${a.name}');
                },
              ),
          ]),
        ),
      ),
      SliverPadding(
        padding: const EdgeInsets.fromLTRB(Gap.xl, Gap.sm, Gap.xl, Gap.xxl),
        sliver: SliverList.list(children: [
          const RowTitle('Popular'),
          const SizedBox(height: Gap.sm),
          if (info.loading && popular.isEmpty) for (var i = 0; i < 5; i++) const Padding(padding: EdgeInsets.only(bottom: Gap.sm), child: Skeleton(height: 48)),
          if (info.error != null) Text(info.error!, style: InkType.body(p.danger)),
          for (final (i, t) in shown.indexed) TrackRow(t: t, index: i, showAlbum: true, plays: m.plays(t), onPlay: () => m.playList(popular, start: i, from: a.name)),
          if (popular.length > 5)
            Padding(
              padding: const EdgeInsets.only(top: Gap.sm, left: Gap.md),
              child: MusicLink(text: _more ? 'Show less' : 'See more', style: InkType.label(p.inkMuted).copyWith(fontWeight: FontWeight.w700), onTap: () => setState(() => _more = !_more)),
            ),
          if (yourPlays.isNotEmpty) ...[
            const SizedBox(height: Gap.xl),
            const RowTitle('Your favourites'),
            const SizedBox(height: 2),
            Text('Your most played songs by ${a.name}', style: InkType.caption(p.inkMuted)),
            const SizedBox(height: Gap.sm),
            for (final (i, t) in yourPlays.take(5).indexed) TrackRow(t: t, index: i, showAlbum: true, plays: m.plays(t), onPlay: () => m.playList(yourPlays, start: i, from: a.name)),
          ],
          if (albums.isNotEmpty) ...[
            const SizedBox(height: Gap.xl),
            const RowTitle('Albums'),
            CardRow(children: [for (final l in albums) ListCard(list: l)]),
          ],
          if (singles.isNotEmpty) ...[
            const SizedBox(height: Gap.xl),
            const RowTitle('Singles and EPs'),
            CardRow(children: [for (final l in singles) ListCard(list: l)]),
          ],
          if (info.loading && info.albums.isEmpty) ...[
            const SizedBox(height: Gap.xl),
            Text('Looking for albums…', style: InkType.caption(p.inkFaint)),
          ],
          const SizedBox(height: Gap.xl),
          _AlsoLike(name: a.name),
        ]),
      ),
    ]);
  }
}

/// An artist's YouTube Music page: their picture across the top, top songs, then
/// each of the page's shelves (albums, singles, videos, playlists, similar artists).
class _YtmArtistView extends StatefulWidget {
  const _YtmArtistView({super.key, required this.info});
  final ArtistInfo info;
  @override
  State<_YtmArtistView> createState() => _YtmArtistViewState();
}

class _YtmArtistViewState extends State<_YtmArtistView> {
  bool _allSongs = false, _fullAbout = false;
  Color? _tint;

  @override
  void initState() {
    super.initState();
    final art = widget.info.artist.art;
    if (art != null) artColor(art).then((c) => mounted ? setState(() => _tint = c) : null);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    final m = App.music;
    final info = widget.info;
    final page = info.page!;
    final a = info.artist;
    final songs = info.songs;
    final shown = songs.take(_allSongs ? 50 : 5).toList();
    final following = m.isFollowing(a.name);
    final playingThis = m.playingFrom == a.name && m.current != null;
    final yourPlays = m.topTracks.where((t) => t.artists.any((x) => x.toLowerCase() == a.name.toLowerCase())).toList();
    final tint = _tint ?? p.raised;
    final stats = [
      if (page.audience != null) page.audience!,
      if (page.subscribers != null) '${page.subscribers} subscribers',
      if (yourPlays.isNotEmpty) 'You’ve played ${songCount(yourPlays.length)}',
    ].join(' · ');

    Widget hero(BoxConstraints c) {
      final h = (c.maxWidth * .36).clamp(260.0, 420.0);
      return SizedBox(
        height: h,
        child: Stack(fit: StackFit.expand, children: [
          if (page.banner != null)
            Image.network(page.banner!, fit: BoxFit.cover, alignment: const Alignment(0, -.4), cacheWidth: 1600, errorBuilder: (_, _, _) => ColoredBox(color: tint))
          else
            DecoratedBox(decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [tint, p.surface]))),
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                stops: const [0, .45, 1],
                colors: [Colors.black.withValues(alpha: .05), Colors.black.withValues(alpha: .25), p.surface],
              ),
            ),
          ),
          Positioned(
            left: Gap.xl,
            right: Gap.xl,
            bottom: Gap.lg,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Icon(Icons.verified_rounded, size: 18, color: Colors.lightBlueAccent.shade100),
                const SizedBox(width: 6),
                Text('Artist', style: InkType.label(Colors.white).copyWith(fontWeight: FontWeight.w600)),
              ]),
              const SizedBox(height: Gap.sm),
              Text(
                a.name,
                style: InkType.display(Colors.white, size: c.maxWidth < 700 ? 44 : (a.name.length > 20 ? 52 : 76)).copyWith(
                  fontWeight: FontWeight.w800,
                  letterSpacing: -1.5,
                  shadows: [Shadow(color: Colors.black.withValues(alpha: .4), blurRadius: 18)],
                ),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              if (stats.isNotEmpty) ...[
                const SizedBox(height: Gap.sm),
                Text(stats, style: InkType.label(Colors.white.withValues(alpha: .85))),
              ],
            ]),
          ),
        ]),
      );
    }

    Widget shelf(YtmShelf s) {
      final videos = s.items.whereType<Track>().toList();
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const SizedBox(height: Gap.xl),
        RowTitle(s.title),
        CardRow(
          height: videos.isNotEmpty && videos.length == s.items.length ? 262 : 252,
          children: [
            for (final i in s.items)
              switch (i) {
                final Track t => VideoCard(t: t, onPlay: () => m.playList(videos, start: videos.indexOf(t), from: a.name)),
                final TrackList l => ListCard(list: l),
                final Artist x => ArtistCard(artist: x),
                _ => const SizedBox.shrink(),
              },
          ],
        ),
      ]);
    }

    return CustomScrollView(slivers: [
      SliverToBoxAdapter(child: LayoutBuilder(builder: (context, c) => hero(c))),
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(Gap.xl, Gap.sm, Gap.xl, Gap.md),
          child: Row(children: [
            PlayCircle(
              size: 56,
              playing: playingThis && m.playing,
              onTap: songs.isEmpty ? null : (playingThis ? m.toggle : () => m.playList(songs, from: a.name)),
            ),
            const SizedBox(width: Gap.lg),
            InkIconButton(
              icon: Icons.shuffle_rounded,
              tooltip: 'Shuffle play',
              size: 40,
              onPressed: songs.isEmpty
                  ? null
                  : () {
                      if (!m.shuffle) m.toggleShuffle();
                      m.playList(songs, start: DateTime.now().microsecond % songs.length, from: a.name);
                    },
            ),
            const SizedBox(width: Gap.sm),
            InkButton(
              label: following ? 'Following' : 'Follow',
              style: following ? InkButtonStyle.primary : InkButtonStyle.secondary,
              dense: true,
              onPressed: () => m.toggleFollow(Artist(a.name, art: a.art, id: a.id)),
            ),
            const SizedBox(width: Gap.sm),
            InkButton(label: 'Artist radio', icon: Icons.sensors_rounded, style: InkButtonStyle.ghost, dense: true, onPressed: () => startArtistRadio(context, a)),
            const SizedBox(width: Gap.sm),
            if (songs.isNotEmpty)
              InkIconButton(
                icon: Icons.download_for_offline_outlined,
                tooltip: 'Download top songs',
                size: 36,
                onPressed: () {
                  m.download(songs.take(10));
                  toast(context, 'Downloading top songs by ${a.name}');
                },
              ),
          ]),
        ),
      ),
      SliverPadding(
        padding: const EdgeInsets.fromLTRB(Gap.xl, Gap.sm, Gap.xl, Gap.xxl),
        sliver: SliverList.list(children: [
          const RowTitle('Top songs'),
          const SizedBox(height: Gap.sm),
          for (final (i, t) in shown.indexed) TrackRow(t: t, index: i, showAlbum: true, showCount: true, onPlay: () => m.playList(songs, start: i, from: a.name)),
          if (songs.length > 5)
            Padding(
              padding: const EdgeInsets.only(top: Gap.sm, left: Gap.md),
              child: MusicLink(
                text: _allSongs ? 'Show less' : 'Show all ${songs.length > 50 ? '50' : songs.length} songs',
                style: InkType.label(p.inkMuted).copyWith(fontWeight: FontWeight.w700),
                onTap: () => setState(() => _allSongs = !_allSongs),
              ),
            ),
          if (yourPlays.isNotEmpty) ...[
            const SizedBox(height: Gap.xl),
            const RowTitle('Your favourites'),
            const SizedBox(height: 2),
            Text('Your most played songs by ${a.name}', style: InkType.caption(p.inkMuted)),
            const SizedBox(height: Gap.sm),
            for (final (i, t) in yourPlays.take(5).indexed) TrackRow(t: t, index: i, showAlbum: true, plays: m.plays(t), onPlay: () => m.playList(yourPlays, start: i, from: a.name)),
          ],
          for (final s in page.shelves) shelf(s),
          if (page.about.isNotEmpty) ...[
            const SizedBox(height: Gap.xxl),
            const RowTitle('About'),
            const SizedBox(height: Gap.md),
            Container(
              constraints: const BoxConstraints(maxWidth: 820),
              padding: const EdgeInsets.all(Gap.xl),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(16),
                gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color.lerp(p.raised, tint, .35)!, p.raised]),
              ),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                MusicArt(url: a.art, size: 96, round: true, icon: Icons.person_rounded),
                const SizedBox(width: Gap.xl),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    if (page.audience != null) Text(page.audience!, style: InkType.heading(p.ink, size: 18).copyWith(fontWeight: FontWeight.w700)),
                    const SizedBox(height: Gap.sm),
                    Text(page.about, style: InkType.body(p.inkMuted), maxLines: _fullAbout ? null : 4, overflow: _fullAbout ? null : TextOverflow.ellipsis),
                    if (page.about.length > 280) ...[
                      const SizedBox(height: Gap.sm),
                      MusicLink(text: _fullAbout ? 'Show less' : 'Read more', style: InkType.label(p.ink).copyWith(fontWeight: FontWeight.w700), onTap: () => setState(() => _fullAbout = !_fullAbout)),
                    ],
                  ]),
                ),
              ]),
            ),
          ],
        ]),
      ),
    ]);
  }
}

/// Artists who show up on the same radio (looked up once, when the page opens).
class _AlsoLike extends StatefulWidget {
  const _AlsoLike({required this.name});
  final String name;
  @override
  State<_AlsoLike> createState() => _AlsoLikeState();
}

class _AlsoLikeState extends State<_AlsoLike> {
  List<Artist>? _artists;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await App.music.artistRadio(Artist(widget.name));
      final out = <Artist>[];
      for (final t in r.tracks) {
        final n = t.mainArtist;
        if (n.isEmpty || n.toLowerCase() == widget.name.toLowerCase()) continue;
        final a = Artist(n, art: t.art);
        if (!out.contains(a)) out.add(a);
      }
      if (mounted) setState(() => _artists = out.take(10).toList());
    } catch (_) {
      if (mounted) setState(() => _artists = const []);
    }
  }

  @override
  Widget build(BuildContext context) {
    final a = _artists;
    if (a == null || a.isEmpty) return const SizedBox.shrink();
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const RowTitle('Fans also like'),
      CardRow(children: [for (final x in a) ArtistCard(artist: x)]),
    ]);
  }
}
