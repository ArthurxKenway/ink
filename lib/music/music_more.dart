part of 'music_screen.dart';

// ---------------------------------------------------------------------------- a wall of covers

/// Many covers in a grid behind a page's header, fading into the page.
class _CoverWall extends StatelessWidget {
  const _CoverWall({required this.covers, required this.child});
  final List<String> covers;
  final Widget child;
  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    final art = covers.where((c) => c.isNotEmpty).toSet().toList();
    if (art.length < 4) return child;
    return Stack(children: [
      Positioned.fill(
        child: LayoutBuilder(builder: (context, c) {
          const tile = 110.0;
          final cols = (c.maxWidth / tile).ceil() + 1;
          final rows = (c.maxHeight / tile).ceil() + 1;
          return ClipRect(
            child: Opacity(
              opacity: .45,
              child: Wrap(children: [
                for (var i = 0; i < cols * rows; i++) SizedBox.square(dimension: tile, child: MusicArt(url: art[i % art.length], radius: 0)),
              ]),
            ),
          );
        }),
      ),
      Positioned.fill(
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [p.surface.withValues(alpha: .35), p.surface.withValues(alpha: .8), p.surface],
            ),
          ),
        ),
      ),
      child,
    ]);
  }
}

/// A page's own header: kind, big title and a line about it.
class _PageHeader extends StatelessWidget {
  const _PageHeader({required this.kind, required this.title, required this.meta, this.art});
  final String kind, title, meta;
  final Widget? art;
  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    final phone = isCompact(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(Gap.xl, Gap.xl, Gap.xl, Gap.lg),
      child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
        if (art != null) ...[SizedBox.square(dimension: phone ? 110 : 170, child: art), SizedBox(width: phone ? Gap.lg : Gap.xl)],
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(kind, style: InkType.label(p.ink)),
            const SizedBox(height: Gap.sm),
            Text(title, style: InkType.display(p.ink, size: phone ? 30 : 56).copyWith(fontWeight: FontWeight.w800), maxLines: 1, overflow: TextOverflow.ellipsis),
            const SizedBox(height: Gap.sm),
            Text(meta, style: InkType.label(p.inkMuted)),
          ]),
        ),
      ]),
    );
  }
}

// ---------------------------------------------------------------------------- explore

class _Explore extends StatelessWidget {
  const _Explore({required this.onPlaylists, required this.onSearch});

  /// Searches playlists (moods and moments).
  final ValueChanged<String> onPlaylists;
  final ValueChanged<String> onSearch;

  static const _moods = [
    ('Chill', 0xFF2E5A6B, Icons.spa_rounded),
    ('Focus', 0xFF3A3A6B, Icons.center_focus_strong_rounded),
    ('Workout', 0xFF8A3A2E, Icons.fitness_center_rounded),
    ('Party', 0xFF8A2E5A, Icons.celebration_rounded),
    ('Feel good', 0xFF8A6A2E, Icons.sentiment_very_satisfied_rounded),
    ('Sleep', 0xFF2A3550, Icons.bedtime_rounded),
    ('Romance', 0xFF8A2E3A, Icons.favorite_rounded),
    ('Sad', 0xFF3A4A5E, Icons.water_drop_rounded),
    ('Commute', 0xFF4A5E3A, Icons.directions_bus_rounded),
    ('Energize', 0xFF8A4A1E, Icons.bolt_rounded),
    ('Gaming', 0xFF2E6B3A, Icons.sports_esports_rounded),
    ('Study', 0xFF4C5A3A, Icons.menu_book_rounded),
  ];

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    return ListView(padding: const EdgeInsets.fromLTRB(Gap.xl, Gap.md, Gap.xl, Gap.xxl), children: [
      Text('Explore', style: InkType.heading(p.ink, size: 28).copyWith(fontWeight: FontWeight.w700)),
      const SizedBox(height: Gap.sm),
      Text('Playlists for a mood or a moment, and every genre.', style: InkType.label(p.inkMuted)),
      const RowTitle('Moods & moments'),
      const SizedBox(height: Gap.md),
      LayoutBuilder(builder: (context, c) {
        final cols = (c.maxWidth / 220).floor().clamp(2, 6);
        final w = (c.maxWidth - (cols - 1) * Gap.md) / cols;
        return Wrap(spacing: Gap.md, runSpacing: Gap.md, children: [
          for (final (name, color, icon) in _moods)
            SizedBox(
              width: w,
              child: Hover(
                onTap: () => onPlaylists('$name music'),
                ring: 8,
                cursor: SystemMouseCursors.click,
                builder: (context, h) => GestureDetector(
                  onTap: () => onPlaylists('$name music'),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 120),
                    height: 64,
                    padding: const EdgeInsets.symmetric(horizontal: Gap.md),
                    decoration: BoxDecoration(
                      color: Color.lerp(p.raised, Color(color), h ? .55 : .35),
                      borderRadius: BorderRadius.circular(8),
                      border: Border(left: BorderSide(color: Color(color), width: 5)),
                    ),
                    child: Row(children: [
                      Icon(icon, color: Colors.white, size: 22),
                      const SizedBox(width: Gap.md),
                      Expanded(child: Text(name, style: InkType.label(Colors.white).copyWith(fontWeight: FontWeight.w700, fontSize: 15))),
                    ]),
                  ),
                ),
              ),
            ),
        ]);
      }),
      const RowTitle('Genres'),
      const SizedBox(height: Gap.md),
      _Genres(onSearch: onSearch),
    ]);
  }
}

// ---------------------------------------------------------------------------- Replay

class _Replay extends StatefulWidget {
  const _Replay();
  @override
  State<_Replay> createState() => _ReplayState();
}

class _ReplayState extends State<_Replay> {
  ReplayPeriod _period = ReplayPeriod.month;

  static String hour(int h) => h == 0 ? '12 AM' : (h < 12 ? '$h AM' : (h == 12 ? '12 PM' : '${h - 12} PM'));

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    final m = App.music;
    final r = m.replay(_period);
    return ListView(padding: const EdgeInsets.fromLTRB(Gap.xl, Gap.md, Gap.xl, Gap.xxl), children: [
      Row(children: [
        Expanded(child: Text('Replay', style: InkType.heading(p.ink, size: 28).copyWith(fontWeight: FontWeight.w700))),
        InkButton(
          label: 'Share',
          icon: Icons.ios_share_rounded,
          style: InkButtonStyle.secondary,
          dense: true,
          onPressed: r.isEmpty ? null : () => _shareCard(context, r),
        ),
      ]),
      const SizedBox(height: Gap.sm),
      Text('What you’ve been listening to. It stays on this device.', style: InkType.label(p.inkMuted)),
      const SizedBox(height: Gap.lg),
      Wrap(spacing: Gap.sm, children: [
        for (final per in ReplayPeriod.values) MusicChip(label: per.label, on: per == _period, onTap: () => setState(() => _period = per)),
      ]),
      const SizedBox(height: Gap.xl),
      if (r.isEmpty)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: Gap.xxl),
          child: Text('Nothing yet. Play some music and your Replay fills in.', style: InkType.body(p.inkMuted)),
        )
      else ...[
        Wrap(spacing: Gap.md, runSpacing: Gap.md, children: [
          _StatTile(value: '${r.minutes}', label: 'minutes listened', icon: Icons.schedule_rounded),
          _StatTile(value: '${r.plays}', label: r.plays == 1 ? 'play' : 'plays', icon: Icons.play_circle_outline_rounded),
          _StatTile(value: '${r.streak}', label: r.streak == 1 ? 'day streak' : 'days in a row', icon: Icons.local_fire_department_rounded),
          _StatTile(value: '${r.days}', label: r.days == 1 ? 'day with music' : 'days with music', icon: Icons.calendar_month_rounded),
          if (r.peakHour != null) _StatTile(value: hour(r.peakHour!), label: 'when you listen most', icon: Icons.wb_twilight_rounded),
        ]),
        const SizedBox(height: Gap.xl),
        Text('Through the day', style: InkType.heading(p.ink, size: 20).copyWith(fontWeight: FontWeight.w700)),
        const SizedBox(height: Gap.md),
        _HourChart(minutes: r.byHour, peak: r.peakHour),
        if (r.topSongs.isNotEmpty) ...[
          const RowTitle('Top songs'),
          const SizedBox(height: Gap.sm),
          for (final (i, (t, n)) in r.topSongs.indexed)
            TrackRow(
              t: t,
              index: i,
              showAlbum: true,
              onPlay: () => m.playList([for (final (s, _) in r.topSongs) s], start: i, from: 'Replay'),
              trailing: Text(n == 1 ? '1 play' : '$n plays', style: InkType.caption(p.inkMuted)),
            ),
        ],
        if (r.topArtists.isNotEmpty) ...[
          const RowTitle('Top artists'),
          CardRow(children: [
            for (final (a, mins) in r.topArtists)
              MusicCard(
                art: MusicArt(url: a.art, round: true, icon: Icons.person_rounded),
                round: true,
                title: a.name,
                subtitle: '$mins min',
                onTap: () => MusicNav.openArtist(a.name),
              ),
          ]),
        ],
        if (r.topAlbums.isNotEmpty) ...[
          const RowTitle('Top albums'),
          CardRow(children: [
            for (final (album, artist, art, mins) in r.topAlbums)
              MusicCard(
                art: MusicArt(url: art),
                title: album,
                subtitle: '$artist · $mins min',
                onTap: () {
                  final t = m.topTracks.where((t) => t.album == album).firstOrNull ?? Track(id: '', title: '', album: album, artist: artist);
                  goToAlbum(context, t);
                },
              ),
          ]),
        ],
      ],
    ]);
  }

  Future<void> _shareCard(BuildContext context, ReplayStats r) async {
    final key = GlobalKey();
    await showDialog<void>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: .7),
      builder: (context) {
        final p = context.ink;
        return Dialog(
          child: Padding(
            padding: const EdgeInsets.all(Gap.lg),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              SizedBox(
                height: 480,
                width: 270,
                child: FittedBox(child: RepaintBoundary(key: key, child: _ReplayCard(r: r))),
              ),
              const SizedBox(height: Gap.lg),
              Row(mainAxisSize: MainAxisSize.min, children: [
                InkButton(label: 'Close', style: InkButtonStyle.ghost, onPressed: () => Navigator.of(context).pop()),
                const SizedBox(width: Gap.sm),
                InkButton(
                  label: 'Save image',
                  icon: Icons.image_outlined,
                  style: InkButtonStyle.primary,
                  onPressed: () async {
                    final box = key.currentContext?.findRenderObject();
                    if (box is! RenderRepaintBoundary) return;
                    final img = await box.toImage();
                    final png = await img.toByteData(format: ui.ImageByteFormat.png);
                    if (png == null || !context.mounted) return;
                    final path = await local.pickSaveFile('ink-replay-${r.period.name}.png', const ['png']);
                    if (path == null || !context.mounted) return;
                    final ok = await local.writeBytesFile(path, png.buffer.asUint8List());
                    if (context.mounted) toast(context, ok ? 'Saved your Replay card' : 'Couldn’t save it there.');
                  },
                ),
              ]),
              const SizedBox(height: Gap.xs),
              Text('1080 × 1920, the size of a story.', style: InkType.caption(p.inkFaint)),
            ]),
          ),
        );
      },
    );
  }
}

/// A story-sized card of your Replay, to save as a picture.
class _ReplayCard extends StatelessWidget {
  const _ReplayCard({required this.r});
  final ReplayStats r;
  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    final white = InkType.label(Colors.white);
    return SizedBox(
      width: 1080,
      height: 1920,
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color.lerp(p.seal, Colors.black, .2)!, const Color(0xFF14101C), Colors.black],
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(96, 120, 96, 96),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('My Replay', style: white.copyWith(fontSize: 44, color: Colors.white70)),
            Text(r.period.label, style: white.copyWith(fontSize: 92, fontWeight: FontWeight.w800, height: 1.05)),
            const SizedBox(height: 70),
            Text('${r.minutes}', style: white.copyWith(fontSize: 190, fontWeight: FontWeight.w800, height: 1)),
            Text('minutes listened', style: white.copyWith(fontSize: 48, color: Colors.white70)),
            const SizedBox(height: 70),
            Text('Top songs', style: white.copyWith(fontSize: 46, fontWeight: FontWeight.w700)),
            const SizedBox(height: 24),
            for (final (i, (t, _)) in r.topSongs.take(5).indexed)
              Padding(
                padding: const EdgeInsets.only(bottom: 22),
                child: Row(children: [
                  SizedBox(width: 70, child: Text('${i + 1}', style: white.copyWith(fontSize: 44, color: Colors.white54))),
                  SizedBox.square(dimension: 96, child: MusicArt(url: t.art, radius: 10)),
                  const SizedBox(width: 30),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(t.title, style: white.copyWith(fontSize: 40, fontWeight: FontWeight.w700), maxLines: 1, overflow: TextOverflow.ellipsis),
                      Text(t.artist, style: white.copyWith(fontSize: 32, color: Colors.white60), maxLines: 1, overflow: TextOverflow.ellipsis),
                    ]),
                  ),
                ]),
              ),
            const SizedBox(height: 40),
            Text('Top artists', style: white.copyWith(fontSize: 46, fontWeight: FontWeight.w700)),
            const SizedBox(height: 18),
            for (final (a, _) in r.topArtists.take(3))
              Text(a.name, style: white.copyWith(fontSize: 42, color: Colors.white70), maxLines: 1, overflow: TextOverflow.ellipsis),
            const Spacer(),
            Row(children: [
              Text('ink.', style: white.copyWith(fontSize: 54, fontWeight: FontWeight.w800)),
              const Spacer(),
              if (r.streak > 1) Text('${r.streak} days in a row', style: white.copyWith(fontSize: 36, color: Colors.white60)),
            ]),
          ]),
        ),
      ),
    );
  }
}

class _StatTile extends StatelessWidget {
  const _StatTile({required this.value, required this.label, required this.icon});
  final String value, label;
  final IconData icon;
  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    return Container(
      width: 190,
      padding: const EdgeInsets.all(Gap.lg),
      decoration: BoxDecoration(color: p.raised.withValues(alpha: .7), borderRadius: BorderRadius.circular(10)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(icon, color: p.seal, size: 22),
        const SizedBox(height: Gap.md),
        Text(value, style: InkType.display(p.ink, size: 34).copyWith(fontWeight: FontWeight.w800)),
        Text(label, style: InkType.caption(p.inkMuted)),
      ]),
    );
  }
}

/// Minutes listened in each hour of the day.
class _HourChart extends StatelessWidget {
  const _HourChart({required this.minutes, required this.peak});
  final List<int> minutes;
  final int? peak;
  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    final most = minutes.fold(1, (a, b) => b > a ? b : a);
    return SizedBox(
      height: 140,
      child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
        for (var h = 0; h < 24; h++)
          Expanded(
            child: Tooltip(
              message: '${_ReplayState.hour(h)}: ${minutes[h]} min',
              child: Column(mainAxisAlignment: MainAxisAlignment.end, children: [
                Container(
                  height: 4 + 100 * minutes[h] / most,
                  margin: const EdgeInsets.symmetric(horizontal: 2),
                  decoration: BoxDecoration(color: h == peak ? p.seal : p.ink.withValues(alpha: .25), borderRadius: BorderRadius.circular(3)),
                ),
                const SizedBox(height: 6),
                SizedBox(height: 16, child: h % 6 == 0 ? Text(_ReplayState.hour(h), style: InkType.caption(p.inkFaint).copyWith(fontSize: 10)) : null),
              ]),
            ),
          ),
      ]),
    );
  }
}

// ---------------------------------------------------------------------------- Local Music

enum _LocalTab { songs, albums, artists, folders }

class _LocalMusic extends StatefulWidget {
  const _LocalMusic();
  @override
  State<_LocalMusic> createState() => _LocalMusicState();
}

class _LocalMusicState extends State<_LocalMusic> {
  _LocalTab _tab = _LocalTab.songs;
  String? _artist;
  final _find = TextEditingController();

  @override
  void dispose() {
    _find.dispose();
    super.dispose();
  }

  /// Android: the phone's Music and Download folders.
  Future<void> _addUsual() async {
    final dirs = await local.usualMusicFolders();
    if (!mounted) return;
    if (dirs.isEmpty) return toast(context, 'Allow Music and audio for Ink in Android’s settings to play your files.');
    for (final d in dirs) {
      await App.music.addLocalFolder(d);
    }
  }

  Future<void> _addFolder() async {
    final dir = await local.pickMusicFolder();
    if (dir == null || !mounted) return;
    final ok = await App.music.addLocalFolder(dir);
    if (!mounted) return;
    if (!ok) toast(context, App.music.localFolders.contains(dir) ? 'That folder is already in Local Music.' : 'Local Music takes up to 200 folders.');
  }

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    final m = App.music;
    if (!m.localSupported) {
      return Center(child: Text('Local Music needs the Ink app.', style: InkType.body(p.inkMuted)));
    }
    final all = m.localSongs;
    final q = _find.text.trim().toLowerCase();
    var songs = all;
    if (_artist != null) songs = songs.where((t) => t.artists.contains(_artist)).toList();
    if (q.isNotEmpty) {
      songs = songs.where((t) => t.title.toLowerCase().contains(q) || t.artist.toLowerCase().contains(q) || (t.album ?? '').toLowerCase().contains(q)).toList();
    }
    final header = _CoverWall(
      covers: [for (final t in all.take(80)) if (t.hasArt) t.art],
      child: _PageHeader(
        kind: 'Your files',
        title: 'Local Music',
        meta: [
          songCount(all.length),
          m.localFolders.length == 1 ? '1 folder' : '${m.localFolders.length} folders',
          if (m.scanningLocal) 'Looking for music…',
        ].join(' · '),
      ),
    );
    if (m.localFolders.isEmpty) {
      return ListView(children: [
        header,
        Padding(
          padding: const EdgeInsets.all(Gap.xl),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Play the music on this device alongside everything else.', style: InkType.heading(p.ink, size: 20)),
            const SizedBox(height: Gap.sm),
            Text(
              'Add the folders your music is in. Ink reads MP3, M4A/AAC, FLAC, WAV, OGG and Opus files with their tags and covers, '
              'and keeps the list up to date when you open it. Your files stay where they are.',
              style: InkType.label(p.inkMuted),
            ),
            const SizedBox(height: Gap.lg),
            Wrap(spacing: Gap.sm, runSpacing: Gap.sm, children: [
              if (onAndroid) InkButton(label: 'Find my music', icon: Icons.library_music_rounded, style: InkButtonStyle.primary, onPressed: _addUsual),
              InkButton(label: 'Add a folder', icon: Icons.create_new_folder_outlined, style: onAndroid ? InkButtonStyle.ghost : InkButtonStyle.primary, onPressed: _addFolder),
            ]),
          ]),
        ),
      ]);
    }
    return CustomScrollView(slivers: [
      SliverToBoxAdapter(child: header),
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(Gap.xl, 0, Gap.xl, Gap.md),
          child: Row(children: [
            PlayCircle(size: 56, onTap: songs.isEmpty ? null : () => m.playList(songs, from: 'Local Music')),
            const SizedBox(width: Gap.lg),
            InkIconButton(
              icon: Icons.shuffle_rounded,
              tooltip: 'Shuffle play',
              size: 40,
              onPressed: songs.isEmpty
                  ? null
                  : () {
                      if (!m.shuffle) m.toggleShuffle();
                      m.playList(songs, start: DateTime.now().microsecond % songs.length, from: 'Local Music');
                    },
            ),
            InkIconButton(icon: Icons.create_new_folder_outlined, tooltip: 'Add a folder', size: 40, onPressed: _addFolder),
            InkIconButton(icon: Icons.refresh_rounded, tooltip: 'Look for new music', size: 40, onPressed: m.scanningLocal ? null : m.rescanLocal),
            if (m.scanningLocal) const Padding(padding: EdgeInsets.only(left: Gap.sm), child: SizedBox.square(dimension: 18, child: EnsoSpinner())),
            const SizedBox(width: Gap.sm),
            Expanded(
              child: Align(
              alignment: Alignment.centerRight,
              child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 220, maxHeight: 34),
              child: TextField(
                controller: _find,
                style: InkType.label(p.ink),
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  isDense: true,
                  hintText: 'Search your files',
                  hintStyle: InkType.label(p.inkFaint),
                  prefixIcon: Icon(Icons.search_rounded, size: 18, color: p.inkMuted),
                  filled: true,
                  fillColor: p.raised,
                  contentPadding: EdgeInsets.zero,
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: BorderSide.none),
                ),
              ),
              ),
              ),
            ),
          ]),
        ),
      ),
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(Gap.xl, 0, Gap.xl, Gap.md),
          child: Wrap(spacing: Gap.sm, runSpacing: Gap.sm, children: [
            for (final (t, label) in [(_LocalTab.songs, 'Songs'), (_LocalTab.albums, 'Albums'), (_LocalTab.artists, 'Artists'), (_LocalTab.folders, 'Folders')])
              MusicChip(label: label, on: _tab == t, onTap: () => setState(() => _tab = t)),
            if (_artist != null) MusicChip(label: _artist!, icon: Icons.close_rounded, on: true, onTap: () => setState(() => _artist = null)),
          ]),
        ),
      ),
      if (m.localError != null)
        SliverToBoxAdapter(child: Padding(padding: const EdgeInsets.symmetric(horizontal: Gap.xl), child: Text(m.localError!, style: InkType.caption(p.danger)))),
      ...switch (_tab) {
        _LocalTab.songs => [
            SliverToBoxAdapter(child: Padding(padding: const EdgeInsets.symmetric(horizontal: Gap.xl), child: _TableHeader(album: true))),
            if (songs.isEmpty)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.all(Gap.xl),
                  child: Text(m.scanningLocal ? 'Looking for music…' : 'No music files here yet.', style: InkType.label(p.inkMuted)),
                ),
              )
            else
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(Gap.xl, 0, Gap.xl, Gap.xxl),
                sliver: SliverList.builder(
                  itemCount: songs.length,
                  itemBuilder: (context, i) => TrackRow(t: songs[i], index: i, showAlbum: true, onPlay: () => m.playList(songs, start: i, from: 'Local Music')),
                ),
              ),
          ],
        _LocalTab.albums => [
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(Gap.md, 0, Gap.md, Gap.xxl),
              sliver: SliverToBoxAdapter(child: CardGrid(children: [for (final a in m.localAlbums) ListCard(list: a, width: null)])),
            ),
          ],
        _LocalTab.artists => [
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(Gap.md, 0, Gap.md, Gap.xxl),
              sliver: SliverToBoxAdapter(
                child: CardGrid(children: [
                  for (final (a, n) in m.localArtists)
                    MusicCard(
                      art: MusicArt(url: a.art, round: true, icon: Icons.person_rounded),
                      round: true,
                      width: null,
                      title: a.name,
                      subtitle: songCount(n),
                      onTap: () => setState(() {
                        _artist = a.name;
                        _tab = _LocalTab.songs;
                      }),
                    ),
                ]),
              ),
            ),
          ],
        _LocalTab.folders => [
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(Gap.xl, 0, Gap.xl, Gap.xxl),
              sliver: SliverList.list(children: [
                for (final f in m.localFolders)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(children: [
                      Icon(Icons.folder_rounded, color: p.inkMuted),
                      const SizedBox(width: Gap.md),
                      Expanded(child: Text(f, style: InkType.label(p.ink), maxLines: 1, overflow: TextOverflow.ellipsis)),
                      InkIconButton(icon: Icons.folder_open_rounded, tooltip: 'Open folder', size: 32, onPressed: () => local.revealFolder(f)),
                      InkIconButton(icon: Icons.close_rounded, tooltip: 'Remove from Local Music', size: 32, onPressed: () => m.removeLocalFolder(f)),
                    ]),
                  ),
                const SizedBox(height: Gap.md),
                Row(children: [
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('Hide short recordings', style: InkType.label(p.ink)),
                      Text('Leaves out voice notes and clips under 45 seconds.', style: InkType.caption(p.inkMuted)),
                    ]),
                  ),
                  InkSwitch(value: m.hideShortLocal, onChanged: m.setHideShortLocal),
                ]),
                const SizedBox(height: Gap.lg),
                Align(
                  alignment: Alignment.centerLeft,
                  child: InkButton(label: 'Add a folder', icon: Icons.create_new_folder_outlined, style: InkButtonStyle.secondary, onPressed: _addFolder),
                ),
              ]),
            ),
          ],
      },
    ]);
  }
}

// ---------------------------------------------------------------------------- Downloads

class _Downloads extends StatelessWidget {
  const _Downloads();
  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    final m = App.music;
    final done = m.downloadedTracks;
    final going = [for (final id in m.downloading.keys) m.known(id) ?? Track(id: id, title: 'Song')];
    return CustomScrollView(slivers: [
      SliverToBoxAdapter(
        child: _CoverWall(
          covers: [for (final t in done.take(80)) t.art],
          child: _PageHeader(
            kind: 'Playlist',
            title: 'Downloads',
            meta: [songCount(done.length), if (going.isNotEmpty) '${going.length} downloading'].join(' · '),
            art: const DownloadsArt(radius: 8),
          ),
        ),
      ),
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(Gap.xl, 0, Gap.xl, Gap.md),
          child: Wrap(crossAxisAlignment: WrapCrossAlignment.center, spacing: Gap.sm, runSpacing: Gap.sm, children: [
            Padding(
              padding: const EdgeInsets.only(right: Gap.sm),
              child: PlayCircle(size: 56, onTap: done.isEmpty ? null : () => m.playList(done, from: 'Downloads')),
            ),
            if (!onAndroid) InkButton(
              label: 'Open folder',
              icon: Icons.folder_open_rounded,
              style: InkButtonStyle.secondary,
              dense: true,
              onPressed: () async => local.revealFolder(await m.downloadFolder()),
            ),
            InkButton(label: 'Download settings', icon: Icons.tune_rounded, style: InkButtonStyle.ghost, dense: true, onPressed: () => MusicNav.settings?.call()),
          ]),
        ),
      ),
      if (going.isNotEmpty)
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(Gap.xl, 0, Gap.xl, Gap.lg),
          sliver: SliverList.list(children: [
            Text('Downloading', style: InkType.label(p.inkMuted).copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: Gap.sm),
            for (final t in going)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(children: [
                  SizedBox.square(dimension: 40, child: MusicArt(url: t.art, radius: 4)),
                  const SizedBox(width: Gap.md),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(t.title, style: InkType.label(p.ink), maxLines: 1, overflow: TextOverflow.ellipsis),
                      const SizedBox(height: 6),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(2),
                        child: LinearProgressIndicator(
                          value: (m.downloading[t.id] ?? 0) == 0 ? null : m.downloading[t.id],
                          minHeight: 4,
                          color: p.seal,
                          backgroundColor: p.raised,
                        ),
                      ),
                    ]),
                  ),
                  const SizedBox(width: Gap.md),
                  Text('${((m.downloading[t.id] ?? 0) * 100).round()}%', style: InkType.numeric(p.inkMuted)),
                  InkIconButton(icon: Icons.close_rounded, tooltip: 'Stop', size: 30, onPressed: () => m.removeDownloads([t])),
                ]),
              ),
          ]),
        ),
      SliverToBoxAdapter(child: Padding(padding: const EdgeInsets.symmetric(horizontal: Gap.xl), child: _TableHeader(album: true))),
      if (done.isEmpty)
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.all(Gap.xl),
            child: Text('Downloaded songs play without a connection. Download songs, albums or playlists from their menus.', style: InkType.label(p.inkMuted)),
          ),
        )
      else
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(Gap.xl, 0, Gap.xl, Gap.xxl),
          sliver: SliverList.builder(
            itemCount: done.length,
            itemBuilder: (context, i) => TrackRow(t: done[i], index: i, showAlbum: true, onPlay: () => m.playList(done, start: i, from: 'Downloads')),
          ),
        ),
    ]);
  }

}
