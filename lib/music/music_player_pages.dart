part of 'music_screen.dart';

// ---------------------------------------------------------------------------- queue

class _Queue extends StatelessWidget {
  const _Queue();
  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    final m = App.music;
    final c = m.current;
    final next = m.upNext;
    return CustomScrollView(slivers: [
      SliverPadding(
        padding: const EdgeInsets.fromLTRB(Gap.xl, Gap.md, Gap.xl, 0),
        sliver: SliverList.list(children: [
          Row(children: [
            Expanded(child: Text('Queue', style: InkType.heading(p.ink, size: 28).copyWith(fontWeight: FontWeight.w700))),
            Builder(
              builder: (context) => InkButton(
                label: m.sleepAt != null ? 'Sleep ${TimeOfDay.fromDateTime(m.sleepAt!).format(context)}' : (m.sleepAfterSong ? 'Sleep after song' : 'Sleep timer'),
                icon: Icons.bedtime_outlined,
                style: m.sleepSet ? InkButtonStyle.secondary : InkButtonStyle.ghost,
                dense: true,
                onPressed: () {
                  final box = context.findRenderObject() as RenderBox;
                  sleepTimerMenu(context, box.localToGlobal(box.size.bottomLeft(Offset.zero)));
                },
              ),
            ),
          ]),
          if (c == null)
            Padding(padding: const EdgeInsets.symmetric(vertical: Gap.xl), child: Text('Nothing is playing.', style: InkType.body(p.inkMuted)))
          else ...[
            const SizedBox(height: Gap.lg),
            Text('Now playing', style: InkType.label(p.inkMuted).copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: Gap.sm),
            TrackRow(t: c, index: m.index, showAlbum: true, onPlay: m.toggle),
            const SizedBox(height: Gap.xl),
            Row(children: [
              Expanded(
                child: Text(
                  m.playingFrom == null ? 'Next up' : 'Next from: ${m.playingFrom}',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: InkType.label(p.inkMuted).copyWith(fontWeight: FontWeight.w700),
                ),
              ),
              if (next.isNotEmpty) InkButton(label: isCompact(context) ? 'Clear' : 'Clear queue', style: InkButtonStyle.ghost, dense: true, onPressed: m.clearQueue),
              const SizedBox(width: Gap.md),
              Text('Autoplay', style: InkType.caption(p.inkMuted)),
              const SizedBox(width: Gap.sm),
              InkSwitch(value: m.autoplay, onChanged: m.setAutoplay),
            ]),
            const SizedBox(height: Gap.sm),
            if (next.isEmpty)
              Text(m.autoplay ? 'When the queue ends, similar songs keep playing.' : 'Nothing after this song.', style: InkType.caption(p.inkFaint)),
          ],
        ]),
      ),
      if (c != null && next.isNotEmpty)
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(Gap.xl, 0, Gap.xl, Gap.xxl),
          sliver: SliverReorderableList(
            itemCount: next.length,
            onReorderItem: m.moveInQueue,
            itemBuilder: (context, i) => ReorderableDelayedDragStartListener(
              key: ValueKey('${next[i].id}-$i'),
              index: i,
              child: TrackRow(
                t: next[i],
                index: m.index + 1 + i,
                showAlbum: true,
                onPlay: () => m.jumpTo(m.index + 1 + i),
                dragHandle: ReorderableDragStartListener(
                  index: i,
                  child: MouseRegion(cursor: SystemMouseCursors.grab, child: Icon(Icons.drag_indicator_rounded, size: 20, color: p.inkMuted)),
                ),
                trailing: InkIconButton(icon: Icons.close_rounded, tooltip: 'Remove from queue', size: 30, onPressed: () => m.removeFromQueue(m.index + 1 + i)),
              ),
            ),
          ),
        ),
    ]);
  }
}

// ---------------------------------------------------------------------------- lyrics

class _Lyrics extends StatefulWidget {
  const _Lyrics();
  @override
  State<_Lyrics> createState() => _LyricsState();
}

class _LyricsState extends State<_Lyrics> {
  String? _for;
  List<LyricLine>? _lines;
  bool _loading = false;
  int _active = -1;
  Duration _pos = Duration.zero;
  final Map<int, GlobalKey> _keys = {};
  MusicService get m => App.music;

  @override
  void initState() {
    super.initState();
    m.addListener(_check);
    m.position.addListener(_tick);
    _check();
  }

  @override
  void dispose() {
    m.removeListener(_check);
    m.position.removeListener(_tick);
    super.dispose();
  }

  void _check() {
    final t = m.current;
    if (t == null || t.id == _for) return;
    // Wait for the song's details: the lyrics search needs its artist.
    if (t.artist.isEmpty) return;
    _for = t.id;
    _keys.clear();
    _active = -1;
    setState(() {
      _loading = true;
      _lines = null;
    });
    m.lyrics(t).then((l) {
      if (!mounted || _for != t.id) return;
      setState(() {
        _lines = l;
        _loading = false;
      });
    });
  }

  void _tick() {
    final l = _lines;
    final t = m.current;
    if (l == null || l.isEmpty || l.first.at == null || t == null) return;
    final pos = m.position.value + const Duration(milliseconds: 250) - m.lyricsOffset(t);
    var i = -1;
    for (var k = 0; k < l.length; k++) {
      if (l[k].at! <= pos) i = k;
    }
    final words = i >= 0 && l[i].words != null;
    if (i == _active) {
      // Word-synced lines light up word by word.
      if (words) setState(() => _pos = pos);
      return;
    }
    setState(() {
      _active = i;
      _pos = pos;
    });
    final ctx = _keys[i]?.currentContext;
    if (ctx != null) Scrollable.ensureVisible(ctx, alignment: .35, duration: const Duration(milliseconds: 350), curve: Curves.easeOutCubic);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    final t = m.current;
    final l = _lines;
    Widget note(String s, {Widget? action}) => Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(Gap.xxl),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Text(s, style: InkType.heading(p.ink, size: 22), textAlign: TextAlign.center),
              if (action != null) ...[const SizedBox(height: Gap.lg), action],
            ]),
          ),
        );
    if (t == null) return note('Play a song to see its lyrics.');
    if (m.lyricsSource.isEmpty) {
      return note(
        'Lyrics need a lyrics source.',
        action: Column(children: [
          Text('Add one in Music settings: any address that returns lyrics for an artist and title.', style: InkType.body(p.inkMuted), textAlign: TextAlign.center),
          const SizedBox(height: Gap.md),
          InkButton(label: 'Open Music settings', style: InkButtonStyle.primary, onPressed: () => MusicNav.settings?.call()),
        ]),
      );
    }
    if (_loading || t.artist.isEmpty) return const Center(child: EnsoSpinner());
    if (l == null) return note('No lyrics found for “${t.title}”.');
    final synced = l.first.at != null;
    final offset = m.lyricsOffset(t).inMilliseconds;
    final from = m.lyricsFrom[t.id];
    Widget lineText(int i, LyricLine line, TextStyle style) {
      final w = line.words;
      if (w == null || i != _active) return Text(line.text.isEmpty ? '♪' : line.text, style: style);
      return Text.rich(TextSpan(children: [
        for (final word in w)
          TextSpan(text: word.text, style: style.copyWith(color: word.at <= _pos ? Colors.white : Colors.white.withValues(alpha: .45))),
      ]));
    }

    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color.lerp(p.seal, p.surface, .35)!, Color.lerp(p.seal, p.surface, .75)!]),
      ),
      child: ListView(padding: const EdgeInsets.fromLTRB(Gap.xxl, Gap.lg, Gap.xxl, 200), children: [
        Row(children: [
          Expanded(
            child: Text(
              [
                if (from != null) 'Lyrics from $from',
                switch (lyricTiming(l)) {
                  LyricTiming.words => 'synced word by word',
                  LyricTiming.lines => 'synced line by line',
                  LyricTiming.none => 'not synced to the song',
                },
              ].join(' · '),
              style: InkType.caption(Colors.white70),
            ),
          ),
          if (synced) ...[
            InkIconButton(icon: Icons.remove_rounded, tooltip: 'Show lyrics earlier', size: 28, color: Colors.white, onPressed: () => m.nudgeLyrics(t, -500)),
            GestureDetector(
              onTap: offset == 0 ? null : () => m.nudgeLyrics(t, 0),
              child: Tooltip(
                message: offset == 0 ? 'Timing' : 'Put the timing back',
                child: Text(offset == 0 ? 'Timing' : '${offset > 0 ? '+' : ''}${(offset / 1000).toStringAsFixed(1)} s', style: InkType.numeric(Colors.white70)),
              ),
            ),
            InkIconButton(icon: Icons.add_rounded, tooltip: 'Show lyrics later', size: 28, color: Colors.white, onPressed: () => m.nudgeLyrics(t, 500)),
          ],
        ]),
        const SizedBox(height: Gap.md),
        for (final (i, line) in l.indexed)
          Padding(
            key: _keys.putIfAbsent(i, GlobalKey.new),
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: MouseRegion(
              cursor: synced ? SystemMouseCursors.click : MouseCursor.defer,
              child: GestureDetector(
                onTap: synced ? () => m.seek(line.at! + m.lyricsOffset(t)) : null,
                child: lineText(
                  i,
                  line,
                  InkType.heading(
                    !synced || i == _active ? Colors.white : (i < _active ? Colors.white.withValues(alpha: .75) : Colors.black.withValues(alpha: .55)),
                    size: 30,
                  ).copyWith(fontWeight: FontWeight.w800, height: 1.3),
                ),
              ),
            ),
          ),
      ]),
    );
  }
}

// ---------------------------------------------------------------------------- settings

class _Settings extends StatefulWidget {
  const _Settings();
  @override
  State<_Settings> createState() => _SettingsState();
}

class _SettingsState extends State<_Settings> {
  late final _lyrics = TextEditingController(text: App.music.lyricsSource);
  bool _updating = false;
  Future<List<(String, String)>>? _devices;

  @override
  void dispose() {
    _lyrics.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    final m = App.music;
    Widget section(String title) => Padding(padding: const EdgeInsets.only(top: Gap.xl, bottom: Gap.md), child: Text(title, style: InkType.heading(p.ink, size: 20).copyWith(fontWeight: FontWeight.w700)));
    Widget row(String title, String help, Widget control) => Padding(
          padding: const EdgeInsets.symmetric(vertical: Gap.sm),
          child: Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, style: InkType.label(p.ink)),
                const SizedBox(height: 2),
                Text(help, style: InkType.caption(p.inkMuted)),
              ]),
            ),
            const SizedBox(width: Gap.lg),
            // A wide control (a list) shares the row on a phone instead of squeezing the words.
            if (isCompact(context) && control is! InkSwitch) Expanded(child: Align(alignment: Alignment.centerRight, child: control)) else control,
          ]),
        );
    return ListView(padding: const EdgeInsets.fromLTRB(Gap.xl, Gap.md, Gap.xl, Gap.xxl), children: [
      Text('Music settings', style: InkType.heading(p.ink, size: 28).copyWith(fontWeight: FontWeight.w700)),
      section('Audio quality'),
      for (final q in AudioQuality.values)
        Hover(
          onTap: () => m.setQuality(q),
          ring: 6,
          cursor: SystemMouseCursors.click,
          builder: (context, h) => GestureDetector(
            onTap: () => m.setQuality(q),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: Gap.sm, vertical: Gap.sm),
              decoration: BoxDecoration(color: h ? p.raised : null, borderRadius: BorderRadius.circular(6)),
              child: Row(children: [
                Icon(m.quality == q ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded, color: m.quality == q ? p.seal : p.inkMuted, size: 20),
                const SizedBox(width: Gap.md),
                Text(q.label, style: InkType.label(p.ink)),
                const SizedBox(width: Gap.sm),
                Flexible(child: Text(q.detail, style: InkType.caption(p.inkMuted))),
              ]),
            ),
          ),
        ),
      row('Normalize volume', 'Plays every song at about the same loudness.', InkSwitch(value: m.normalize, onChanged: m.setNormalize)),
      row('Skip silence', 'Cuts the quiet at the start and end of songs, and long gaps in them.', InkSwitch(value: m.skipSilence, onChanged: m.setSkipSilence)),
      // Android picks the speaker or headphones itself.
      if (!onAndroid) row(
        'Sound output',
        'Where the music plays: speakers, headphones…',
        FutureBuilder<List<(String, String)>>(
          future: _devices ??= m.outputDevices(),
          builder: (context, snap) {
            final list = snap.data?.isNotEmpty == true ? snap.data! : [(m.outputDevice, m.outputDevice == 'auto' ? 'System default' : m.outputDevice)];
            final value = list.any((d) => d.$1 == m.outputDevice) ? m.outputDevice : list.first.$1;
            return ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 260),
              child: DropdownButton<String>(
                value: value,
                isExpanded: true,
                underline: const SizedBox.shrink(),
                dropdownColor: p.raised,
                style: InkType.label(p.ink),
                items: [for (final (id, name) in list) DropdownMenuItem(value: id, child: Text(name, overflow: TextOverflow.ellipsis))],
                onChanged: (v) {
                  if (v != null) m.setOutputDevice(v);
                },
              ),
            );
          },
        ),
      ),
      if (discordAvailable)
        row(
          'Show on Discord',
          'Puts the song, artist and cover on your Discord profile while music plays. Discord has to be open on this computer.',
          ListenableBuilder(
            listenable: App.settings,
            builder: (context, _) => InkSwitch(value: App.settings.discordMusic, onChanged: (v) => App.settings.update((s) => s.discordMusic = v)),
          ),
        ),
      section('Equalizer'),
      row('Equalizer', 'Shape the sound with presets or your own settings.', InkSwitch(value: m.eqOn, onChanged: (v) => m.setEq(on: v))),
      AnimatedOpacity(
        opacity: m.eqOn ? 1 : .4,
        duration: const Duration(milliseconds: 150),
        child: IgnorePointer(
          ignoring: !m.eqOn,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const SizedBox(height: Gap.sm),
            Wrap(spacing: Gap.sm, runSpacing: Gap.sm, children: [
              for (final name in eqPresets.keys) MusicChip(label: name, on: m.eqPreset == name, onTap: () => m.setEq(preset: name)),
              if (m.eqPreset == 'Custom') MusicChip(label: 'Custom', on: true, onTap: () {}),
            ]),
            const SizedBox(height: Gap.lg),
            SizedBox(
              height: 200,
              child: Row(children: [
                for (final (i, f) in eqBands.indexed)
                  Expanded(
                    child: Column(children: [
                      Text('${m.eqGains[i] > 0 ? '+' : ''}${m.eqGains[i].toStringAsFixed(0)} dB', style: InkType.numeric(p.inkMuted, size: 11)),
                      Expanded(
                        child: RotatedBox(
                          quarterTurns: 3,
                          child: SliderTheme(
                            data: SliderThemeData(
                              trackHeight: 4,
                              activeTrackColor: p.seal,
                              inactiveTrackColor: p.ink.withValues(alpha: .18),
                              thumbColor: p.ink,
                              overlayShape: SliderComponentShape.noOverlay,
                              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
                            ),
                            child: Slider(
                              value: m.eqGains[i],
                              min: -12,
                              max: 12,
                              divisions: 24,
                              onChanged: (v) => m.setEq(gains: [...m.eqGains]..[i] = v),
                            ),
                          ),
                        ),
                      ),
                      Text(f >= 1000 ? '${f ~/ 1000}${f % 1000 == 0 ? '' : '.${(f % 1000) ~/ 100}'}k' : '$f', style: InkType.numeric(p.inkMuted, size: 11)),
                    ]),
                  ),
              ]),
            ),
          ]),
        ),
      ),
      section('Playback'),
      row('Autoplay', 'When your music ends, similar songs keep playing.', InkSwitch(value: m.autoplay, onChanged: m.setAutoplay)),
      row(
        'Crossfade',
        m.crossfade == 0 ? 'Off: each song plays to its end before the next.' : 'The next song fades in over the last ${m.crossfade} seconds.',
        SizedBox(
          width: 240,
          child: Row(children: [
            Expanded(
              child: Slider(value: m.crossfade.toDouble(), max: 12, divisions: 12, activeColor: p.seal, onChanged: (v) => m.setCrossfade(v.round())),
            ),
            SizedBox(width: 34, child: Text(m.crossfade == 0 ? 'Off' : '${m.crossfade} s', style: InkType.numeric(p.inkMuted))),
          ]),
        ),
      ),
      row(
        'Playback speed',
        'Faster or slower without changing the pitch.',
        SizedBox(
          width: 240,
          child: Row(children: [
            Expanded(
              child: Slider(value: m.speed, min: .5, max: 2, divisions: 30, activeColor: p.seal, onChanged: m.setSpeed),
            ),
            GestureDetector(
              onTap: () => m.setSpeed(1),
              child: SizedBox(width: 42, child: Text('${m.speed.toStringAsFixed(2).replaceFirst(RegExp(r'0$'), '')}×', style: InkType.numeric(m.speed == 1 ? p.inkMuted : p.seal))),
            ),
          ]),
        ),
      ),
      row(
        'Smart Shuffle',
        'With shuffle on, slips in songs that fit what you’re playing. Tap the shuffle button twice to turn it on.',
        InkSwitch(value: m.smartShuffle, onChanged: (_) => m.cycleShuffle()),
      ),
      section('Lyrics'),
      Text(
        'Ink doesn’t come with a lyrics service. Add the address of one you choose, with {artist}, {title}, {album} and '
        '{duration} where those go. It can answer with LRC lyrics, plain text, or JSON with syncedLyrics or plainLyrics '
        '(as LRCLIB-style services do).',
        style: InkType.caption(p.inkMuted),
      ),
      const SizedBox(height: Gap.xs),
      Text('Add more than one, one on each line: Ink asks them all and picks the lyrics with the best timing.', style: InkType.caption(p.inkMuted)),
      const SizedBox(height: Gap.md),
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(
          child: TextField(
            controller: _lyrics,
            minLines: 1,
            maxLines: 5,
            style: InkType.code(p.ink),
            decoration: InputDecoration(
              isDense: true,
              hintText: 'https://…?artist={artist}&title={title}&duration={duration}',
              hintStyle: InkType.code(p.inkFaint),
              filled: true,
              fillColor: p.raised,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide.none),
            ),
          ),
        ),
        const SizedBox(width: Gap.sm),
        InkButton(
          label: 'Save',
          style: InkButtonStyle.primary,
          onPressed: () {
            m.setLyricsSource(_lyrics.text);
            toast(context, _lyrics.text.trim().isEmpty ? 'Lyrics turned off' : 'Lyrics source saved');
          },
        ),
      ]),
      section('Downloads'),
      Wrap(spacing: Gap.sm, runSpacing: Gap.sm, children: [
        for (final q in AudioQuality.values)
          MusicChip(label: 'Download: ${q.label}', on: m.downloadQuality == q, onTap: () => m.setDownloadQuality(q)),
      ]),
      const SizedBox(height: Gap.sm),
      FutureBuilder<String>(
        future: m.downloadFolder(),
        builder: (context, snap) => row(
          'Download folder',
          snap.data ?? '',
          onAndroid ? const SizedBox.shrink() : Row(mainAxisSize: MainAxisSize.min, children: [
            if (m.downloadDir.isNotEmpty)
              InkButton(label: 'Use Ink’s folder', style: InkButtonStyle.ghost, dense: true, onPressed: () => setState(() => m.setDownloadDir(''))),
            InkButton(
              label: 'Change',
              style: InkButtonStyle.secondary,
              dense: true,
              onPressed: () async {
                final dir = await local.pickMusicFolder();
                if (dir != null) setState(() => m.setDownloadDir(dir));
              },
            ),
            const SizedBox(width: Gap.sm),
            InkButton(label: 'Open', style: InkButtonStyle.ghost, dense: true, onPressed: () async => local.revealFolder(await m.downloadFolder())),
          ]),
        ),
      ),
      section('Storage'),
      row(
        'Downloaded songs',
        m.downloads.isEmpty ? 'Nothing downloaded yet.' : '${songCount(m.downloads.length)} play without a connection.',
        InkButton(
          label: 'Remove all',
          style: InkButtonStyle.secondary,
          dense: true,
          onPressed: m.downloads.isEmpty
              ? null
              : () async {
                  final ok = await confirm(context, title: 'Remove all downloads?', body: 'The ${songCount(m.downloads.length)} you downloaded are deleted from this device. They stay in your library.', action: 'Remove');
                  if (ok) await m.removeDownloads(m.downloadedTracks);
                },
        ),
      ),
      row('Search history', 'Your recent searches on the Search page.', InkButton(label: 'Clear', style: InkButtonStyle.secondary, dense: true, onPressed: m.recentSearches.isEmpty ? null : m.clearRecentSearches)),
      row(
        'yt-dlp',
        'Finds music on YouTube. Ink updates it once a day.',
        InkButton(
          label: 'Update now',
          style: InkButtonStyle.secondary,
          dense: true,
          busy: _updating,
          onPressed: () async {
            setState(() => _updating = true);
            final exe = await m.yt.find();
            final ok = exe != null && await m.yt.host.update(exe);
            if (!mounted) return;
            setState(() => _updating = false);
            toast(this.context, ok ? 'yt-dlp is up to date' : 'Couldn’t update yt-dlp');
          },
        ),
      ),
    ]);
  }
}

// ---------------------------------------------------------------------------- now playing (right)

class _NowPlayingPanel extends StatelessWidget {
  const _NowPlayingPanel();
  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    final m = App.music;
    final t = m.current;
    if (t == null) return const SizedBox.shrink();
    final next = m.upNext.firstOrNull;
    final liked = m.isLiked(t);
    return _Panel(
      child: ListView(padding: const EdgeInsets.all(Gap.lg), children: [
        Row(children: [
          Expanded(child: Text(m.playingFrom ?? 'Now playing', style: InkType.label(p.ink).copyWith(fontWeight: FontWeight.w700), maxLines: 1, overflow: TextOverflow.ellipsis)),
          Builder(
            builder: (context) => InkIconButton(
              icon: Icons.more_horiz_rounded,
              tooltip: 'More options',
              size: 30,
              onPressed: () {
                final box = context.findRenderObject() as RenderBox;
                showTrackMenu(context, box.localToGlobal(box.size.bottomLeft(Offset.zero)), t);
              },
            ),
          ),
          InkIconButton(icon: Icons.close_rounded, tooltip: 'Hide Now Playing', size: 30, onPressed: () => MusicScreen.nowPlaying.value = false),
        ]),
        const SizedBox(height: Gap.md),
        MusicArt(url: t.art, radius: 8),
        const SizedBox(height: Gap.lg),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(t.title, style: InkType.heading(p.ink, size: 22).copyWith(fontWeight: FontWeight.w700), maxLines: 2, overflow: TextOverflow.ellipsis),
              const SizedBox(height: 4),
              if (t.artist.isNotEmpty) ArtistLinks(t.artist, style: InkType.label(p.inkMuted)),
            ]),
          ),
          InkIconButton(
            icon: liked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
            tooltip: liked ? 'Remove from Liked Songs' : 'Save to Liked Songs',
            color: liked ? p.seal : null,
            size: 34,
            onPressed: () => m.toggleLike(t),
          ),
        ]),
        const SizedBox(height: Gap.lg),
        _Box(
          title: 'Credits',
          trailing: 'Show all',
          onTrailing: () => showCredits(context, t),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            for (final (i, a) in t.artists.take(3).indexed)
              Padding(
                padding: const EdgeInsets.only(bottom: Gap.sm),
                child: Row(children: [
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      MusicLink(text: a, style: InkType.label(p.ink), onTap: () => MusicNav.openArtist(a)),
                      Text(i == 0 ? 'Main artist' : 'Artist', style: InkType.caption(p.inkMuted)),
                    ]),
                  ),
                  InkButton(
                    label: m.isFollowing(a) ? 'Following' : 'Follow',
                    style: InkButtonStyle.secondary,
                    dense: true,
                    onPressed: () => m.toggleFollow(Artist(a, art: t.art)),
                  ),
                ]),
              ),
            if (t.album != null)
              Padding(
                padding: const EdgeInsets.only(bottom: Gap.xs),
                child: Row(children: [
                  Icon(Icons.album_rounded, size: 16, color: p.inkMuted),
                  const SizedBox(width: Gap.sm),
                  Flexible(child: MusicLink(text: t.album!, style: InkType.caption(p.inkMuted), onTap: () => goToAlbum(context, t))),
                  if (t.year != null) Text(' · ${t.year}', style: InkType.caption(p.inkMuted)),
                ]),
              ),
          ]),
        ),
        const SizedBox(height: Gap.md),
        _Box(
          title: 'Next in queue',
          trailing: 'Open queue',
          onTrailing: () => MusicNav.queue?.call(),
          child: next == null
              ? Text(m.autoplay ? 'Autoplay picks similar songs.' : 'Nothing next.', style: InkType.caption(p.inkMuted))
              : TrackRow(t: next, index: m.index + 1, compact: true, onPlay: () => m.jumpTo(m.index + 1)),
        ),
        const SizedBox(height: Gap.md),
        _Box(
          title: 'Lyrics',
          trailing: 'Show lyrics',
          onTrailing: () => MusicNav.lyrics?.call(),
          child: Text(m.lyricsSource.isEmpty ? 'Add a lyrics source in Music settings.' : 'See the words, synced to the song when the source has timings.', style: InkType.caption(p.inkMuted)),
        ),
      ]),
    );
  }
}

class _Box extends StatelessWidget {
  const _Box({required this.title, required this.child, this.trailing, this.onTrailing});
  final String title;
  final Widget child;
  final String? trailing;
  final VoidCallback? onTrailing;
  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    return Container(
      padding: const EdgeInsets.all(Gap.md),
      decoration: BoxDecoration(color: p.raised.withValues(alpha: .7), borderRadius: BorderRadius.circular(8)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: Text(title, style: InkType.label(p.ink).copyWith(fontWeight: FontWeight.w700))),
          if (trailing != null) MusicLink(text: trailing!, style: InkType.caption(p.inkMuted).copyWith(fontWeight: FontWeight.w700), onTap: onTrailing ?? () {}),
        ]),
        const SizedBox(height: Gap.md),
        child,
      ]),
    );
  }
}

/// The full-screen player: big art on colours taken from it, a visualizer, and the
/// lyrics or the queue alongside.
class FullScreenPlayer extends StatefulWidget {
  const FullScreenPlayer({super.key});

  static Future<void> open(BuildContext context) => Navigator.of(context, rootNavigator: true).push(
        PageRouteBuilder<void>(
          opaque: true,
          pageBuilder: (_, _, _) => const FullScreenPlayer(),
          transitionsBuilder: (_, a, _, child) => FadeTransition(opacity: a, child: child),
        ),
      );

  @override
  State<FullScreenPlayer> createState() => _FullScreenPlayerState();
}

enum _Side { none, lyrics, queue }

class _FullScreenPlayerState extends State<FullScreenPlayer> {
  @override
  void initState() {
    super.initState();
    MusicNav.leavePlayer = _leave;
  }

  @override
  void dispose() {
    if (MusicNav.leavePlayer == _leave) MusicNav.leavePlayer = null;
    super.dispose();
  }

  /// An artist or album was picked here: show it, in the Music tab underneath.
  void _leave() {
    if (!mounted) return;
    MusicNav.leavePlayer = null;
    Navigator.of(context).popUntil((r) => r.isFirst);
    MusicNav.show?.call();
  }

  _Side _side = _Side.none;
  String? _tintFor;
  Color _tint = const Color(0xFF1E1A2A);

  void _toggle(_Side s) => setState(() => _side = _side == s ? _Side.none : s);

  void _loadTint(Track t) {
    if (_tintFor == t.id) return;
    _tintFor = t.id;
    artColor(t.art).then((c) {
      if (mounted && c != null && _tintFor == t.id) setState(() => _tint = c);
    });
  }

  @override
  Widget build(BuildContext context) {
    final m = App.music;
    final phone = isCompact(context);
    // Held sideways: the art goes beside the title, not above it.
    final flat = MediaQuery.sizeOf(context).height < 520;
    return Scaffold(
      backgroundColor: Colors.black,
      body: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): () => Navigator.of(context).pop(),
          const SingleActivator(LogicalKeyboardKey.keyN): () => Navigator.of(context).pop(),
          const SingleActivator(LogicalKeyboardKey.space): m.toggle,
          const SingleActivator(LogicalKeyboardKey.keyL): () => _toggle(_Side.lyrics),
          const SingleActivator(LogicalKeyboardKey.keyQ): () => _toggle(_Side.queue),
          const SingleActivator(LogicalKeyboardKey.keyM): m.toggleMute,
          const SingleActivator(LogicalKeyboardKey.arrowRight, control: true): m.next,
          const SingleActivator(LogicalKeyboardKey.arrowLeft, control: true): m.previous,
        },
        child: Focus(
          autofocus: true,
          child: ListenableBuilder(
            listenable: m,
            builder: (context, _) {
              final t = m.current;
              if (t == null) {
                return Center(child: InkButton(label: 'Close', onPressed: () => Navigator.of(context).pop()));
              }
              _loadTint(t);
              final dark = Color.lerp(_tint, Colors.black, .55)!;
              return AnimatedContainer(
                duration: const Duration(milliseconds: 700),
                decoration: BoxDecoration(
                  gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [_tint, dark, Colors.black]),
                ),
                child: Stack(fit: StackFit.expand, children: [
                  ImageFiltered(
                    imageFilter: ui.ImageFilter.blur(sigmaX: 80, sigmaY: 80),
                    child: Opacity(opacity: .25, child: MusicArt(url: t.art, radius: 0)),
                  ),
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    height: 220,
                    child: IgnorePointer(child: _Visualizer(playing: m.playing, color: Color.lerp(_tint, Colors.white, .35)!)),
                  ),
                  SafeArea(
                    child: Padding(
                      padding: phone ? const EdgeInsets.fromLTRB(20, 12, 20, 20) : const EdgeInsets.fromLTRB(48, 32, 48, 40),
                      child: Column(children: [
                        if (phone)
                          Row(children: [
                            InkIconButton(icon: Icons.keyboard_arrow_down_rounded, tooltip: 'Close', size: 44, color: Colors.white, onPressed: () => Navigator.of(context).pop()),
                            Expanded(
                              child: Text(m.playingFrom == null ? 'Now playing' : 'Playing from ${m.playingFrom}',
                                  maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center, style: InkType.label(Colors.white70)),
                            ),
                            Builder(
                              builder: (context) => InkIconButton(
                                icon: Icons.more_vert_rounded,
                                tooltip: 'More for this song',
                                size: 44,
                                color: Colors.white,
                                onPressed: () => showTrackMenu(context, (context.findRenderObject() as RenderBox).localToGlobal(const Offset(0, 40)), t),
                              ),
                            ),
                          ])
                        else Row(children: [
                          Expanded(child: Text(m.playingFrom == null ? 'Now playing' : 'Playing from ${m.playingFrom}', maxLines: 1, overflow: TextOverflow.ellipsis, style: InkType.label(Colors.white70))),
                          InkIconButton(
                            icon: Icons.lyrics_outlined,
                            tooltip: 'Lyrics · L',
                            color: _side == _Side.lyrics ? Colors.white : Colors.white60,
                            active: _side == _Side.lyrics,
                            onPressed: () => _toggle(_Side.lyrics),
                          ),
                          InkIconButton(
                            icon: Icons.queue_music_rounded,
                            tooltip: 'Queue · Q',
                            color: _side == _Side.queue ? Colors.white : Colors.white60,
                            active: _side == _Side.queue,
                            onPressed: () => _toggle(_Side.queue),
                          ),
                          InkIconButton(icon: Icons.close_fullscreen_rounded, tooltip: 'Exit full screen · Esc', color: Colors.white, onPressed: () => Navigator.of(context).pop()),
                        ]),
                        const SizedBox(height: Gap.lg),
                        Expanded(
                          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                            // On a phone the lyrics or queue take the art's place.
                            if (!phone || _side == _Side.none) Expanded(
                              child: LayoutBuilder(builder: (context, c) {
                                final art = flat
                                    ? c.maxHeight
                                    : phone
                                    ? math.min(c.maxWidth, math.max(80.0, c.maxHeight - 145))
                                    : (_side == _Side.none ? c.maxHeight * .72 : c.maxWidth * .55).clamp(160.0, 520.0);
                                final cover = DecoratedBox(
                                      decoration: BoxDecoration(boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: .5), blurRadius: 50, offset: const Offset(0, 16))]),
                                      child: MusicArt(url: t.art, size: art, radius: 10),
                                    );
                                final words = [
                                    Text(t.title, style: InkType.display(Colors.white, size: flat ? 22 : (phone ? 28 : 48)).copyWith(fontWeight: FontWeight.w800), maxLines: 2, overflow: TextOverflow.ellipsis),
                                    const SizedBox(height: Gap.sm),
                                    Text(
                                      [t.artist, if (t.album != null) t.album].join(' · '),
                                      style: InkType.heading(Colors.white70, size: phone ? 16 : 22),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                ];
                                if (flat) {
                                  return Row(children: [
                                    cover,
                                    const SizedBox(width: 24),
                                    Expanded(child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: words)),
                                  ]);
                                }
                                return Column(
                                  mainAxisAlignment: MainAxisAlignment.end,
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [cover, const SizedBox(height: 28), ...words],
                                );
                              }),
                            ),
                            if (_side != _Side.none) ...[
                              if (!phone) const SizedBox(width: 40),
                              Flexible(
                                flex: phone ? 1 : 0,
                                child: SizedBox(
                                width: phone ? double.infinity : 460,
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(14),
                                  child: ColoredBox(
                                    color: Colors.black.withValues(alpha: .35),
                                    child: _side == _Side.lyrics ? const _Lyrics() : const _Queue(),
                                  ),
                                ),
                              ),
                              ),
                            ],
                          ]),
                        ),
                        SizedBox(height: flat ? 8 : 32),
                        if (phone && m.playError != null && !m.loading)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: Text(m.playError!, maxLines: 2, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center, style: InkType.caption(const Color(0xFFFF9A85))),
                          ),
                        const FullScreenControls(),
                        if (phone) ...[SizedBox(height: flat ? 4 : 18), _PhoneActions(t: t, side: _side, onSide: _toggle, labels: !flat)],
                      ]),
                    ),
                  ),
                ]),
              );
            },
          ),
        ),
      ),
    );
  }
}

/// Bars that move with the music while it plays. They follow the beat of the
/// animation, not the sound itself: mpv doesn't hand the audio to Ink.
class _Visualizer extends StatefulWidget {
  const _Visualizer({required this.playing, required this.color});
  final bool playing;
  final Color color;
  @override
  State<_Visualizer> createState() => _VisualizerState();
}

class _VisualizerState extends State<_Visualizer> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: const Duration(seconds: 6))..repeat();
  double _level = 0;

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _c,
      builder: (context, _) {
        // Ease in when playing starts, and settle when it pauses.
        _level += ((widget.playing ? 1.0 : 0.0) - _level) * .06;
        return CustomPaint(painter: _BarsPainter(t: _c.value, level: _level, color: widget.color), size: Size.infinite);
      },
    );
  }
}

class _BarsPainter extends CustomPainter {
  _BarsPainter({required this.t, required this.level, required this.color});
  final double t, level;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    const n = 64;
    final w = size.width / n;
    final paint = Paint();
    for (var i = 0; i < n; i++) {
      final x = i / n;
      final a = t * 2 * 3.14159265;
      final v = (.5 + .5 * math.sin(a * 3 + x * 9)) * .45 + (.5 + .5 * math.sin(a * 7 - x * 23)) * .35 + (.5 + .5 * math.sin(a * 13 + x * 41)) * .2;
      final shape = math.sin(x * 3.14159265); // taller in the middle
      final h = size.height * (.08 + .92 * v * shape) * level;
      paint.color = color.withValues(alpha: .10 + .18 * v * level);
      canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTWH(i * w + w * .18, size.height - h, w * .64, h), const Radius.circular(3)),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_BarsPainter old) => old.t != t || old.level != level || old.color != color;
}

/// The seek bar and buttons in the full-screen player.
/// What you can do with the song, named, along the bottom of a phone's player.
class _PhoneActions extends StatelessWidget {
  const _PhoneActions({required this.t, required this.side, required this.onSide, required this.labels});
  final Track t;
  final _Side side;
  final ValueChanged<_Side> onSide;
  final bool labels;

  @override
  Widget build(BuildContext context) {
    final m = App.music;
    final p = context.ink;
    final liked = m.isLiked(t), saved = m.isDownloaded(t), getting = m.downloading[t.id];
    Widget action(IconData icon, String label, bool on, void Function(BuildContext context) onTap) => Expanded(
          child: Builder(
            builder: (context) => Tooltip(
              message: label,
              child: Hover(
                onTap: () => onTap(context),
                ring: 10,
                cursor: SystemMouseCursors.click,
                builder: (context, h) => GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => onTap(context),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      Icon(icon, size: 24, color: on ? p.seal : Colors.white),
                      if (labels) ...[
                        const SizedBox(height: 5),
                        FittedBox(fit: BoxFit.scaleDown, child: Text(label, style: InkType.label(on ? p.seal : Colors.white).copyWith(fontSize: 11))),
                      ],
                    ]),
                  ),
                ),
              ),
            ),
          ),
        );
    return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      action(liked ? Icons.favorite_rounded : Icons.favorite_border_rounded, liked ? 'Liked' : 'Like', liked, (_) => m.toggleLike(t)),
      action(Icons.playlist_add_rounded, 'Add', false, (context) => addToPlaylistDialog(context, [t])),
      if (!t.isLocal)
        action(
          saved ? Icons.download_done_rounded : (getting != null ? Icons.downloading_rounded : Icons.download_rounded),
          saved ? 'Saved' : (getting != null ? '${(getting * 100).round()}%' : 'Download'),
          saved,
          (_) {
            if (!saved && getting == null) m.download([t]);
          },
        ),
      action(Icons.lyrics_outlined, 'Lyrics', side == _Side.lyrics, (_) => onSide(_Side.lyrics)),
      action(Icons.queue_music_rounded, 'Queue', side == _Side.queue, (_) => onSide(_Side.queue)),
      action(m.sleepSet ? Icons.bedtime_rounded : Icons.bedtime_outlined, 'Sleep', m.sleepSet,
          (context) => sleepTimerMenu(context, (context.findRenderObject() as RenderBox).localToGlobal(const Offset(0, -330)))),
    ]);
  }
}

class FullScreenControls extends StatelessWidget {
  const FullScreenControls({super.key});
  @override
  Widget build(BuildContext context) {
    final m = App.music;
    final p = context.ink;
    return Column(children: [
      ListenableBuilder(
        listenable: Listenable.merge([m.position, m.length]),
        builder: (context, _) {
          final len = m.length.value.inMilliseconds;
          final total = len <= 0 ? 1.0 : len.toDouble();
          final at = m.position.value.inMilliseconds.clamp(0, total).toDouble();
          return Row(children: [
            Text(formatDuration(m.position.value), style: InkType.numeric(Colors.white70)),
            Expanded(
              child: SliderTheme(
                data: SliderThemeData(
                  trackHeight: 4,
                  activeTrackColor: Colors.white,
                  inactiveTrackColor: Colors.white24,
                  thumbColor: Colors.white,
                  overlayShape: SliderComponentShape.noOverlay,
                ),
                child: Slider(value: at, max: total, onChanged: len > 0 ? (v) => m.seek(Duration(milliseconds: v.round())) : null),
              ),
            ),
            Text(formatDuration(m.length.value), style: InkType.numeric(Colors.white70)),
          ]);
        },
      ),
      const SizedBox(height: Gap.md),
      FittedBox(fit: BoxFit.scaleDown, child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        InkIconButton(
          icon: m.smartShuffle ? Icons.auto_awesome_rounded : Icons.shuffle_rounded,
          tooltip: 'Shuffle',
          color: m.shuffle ? p.seal : Colors.white,
          size: 44,
          onPressed: m.cycleShuffle,
        ),
        const SizedBox(width: Gap.lg),
        InkIconButton(icon: Icons.skip_previous_rounded, tooltip: 'Previous', color: Colors.white, size: 52, onPressed: m.previous),
        const SizedBox(width: Gap.lg),
        PlayCircle(onTap: m.toggle, playing: m.playing, busy: m.loading, size: 68),
        const SizedBox(width: Gap.lg),
        InkIconButton(icon: Icons.skip_next_rounded, tooltip: 'Next', color: Colors.white, size: 52, onPressed: m.next),
        const SizedBox(width: Gap.lg),
        InkIconButton(
          icon: m.repeat == MusicRepeat.one ? Icons.repeat_one_rounded : Icons.repeat_rounded,
          tooltip: 'Repeat',
          color: m.repeat != MusicRepeat.off ? p.seal : Colors.white,
          size: 44,
          onPressed: m.cycleRepeat,
        ),
      ])),
    ]);
  }
}
