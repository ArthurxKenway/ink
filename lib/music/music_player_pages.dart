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
                  style: InkType.label(p.inkMuted).copyWith(fontWeight: FontWeight.w700),
                ),
              ),
              if (next.isNotEmpty) InkButton(label: 'Clear queue', style: InkButtonStyle.ghost, dense: true, onPressed: m.clearQueue),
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
    if (l == null || l.isEmpty || l.first.at == null) return;
    final pos = m.position.value + const Duration(milliseconds: 250);
    var i = -1;
    for (var k = 0; k < l.length; k++) {
      if (l[k].at! <= pos) i = k;
    }
    if (i == _active) return;
    setState(() => _active = i);
    final ctx = _keys[i]?.currentContext;
    if (ctx != null) Scrollable.ensureVisible(ctx, alignment: .35, duration: const Duration(milliseconds: 350), curve: Curves.easeOutCubic);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    final t = m.current;
    final l = _lines;
    Widget note(String s, {Widget? action}) => Center(
          child: Padding(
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
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color.lerp(p.seal, p.surface, .35)!, Color.lerp(p.seal, p.surface, .75)!]),
      ),
      child: ListView(padding: const EdgeInsets.fromLTRB(Gap.xxl, Gap.xl, Gap.xxl, 200), children: [
        if (!synced) Padding(padding: const EdgeInsets.only(bottom: Gap.lg), child: Text('These lyrics aren’t synced to the song yet.', style: InkType.caption(Colors.white70))),
        for (final (i, line) in l.indexed)
          Padding(
            key: _keys.putIfAbsent(i, GlobalKey.new),
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: MouseRegion(
              cursor: synced ? SystemMouseCursors.click : MouseCursor.defer,
              child: GestureDetector(
                onTap: synced ? () => m.seek(line.at!) : null,
                child: AnimatedDefaultTextStyle(
                  duration: const Duration(milliseconds: 200),
                  style: InkType.heading(
                    !synced || i == _active ? Colors.white : (i < _active ? Colors.white.withValues(alpha: .75) : Colors.black.withValues(alpha: .55)),
                    size: 30,
                  ).copyWith(fontWeight: FontWeight.w800, height: 1.3),
                  child: Text(line.text.isEmpty ? '♪' : line.text),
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
            control,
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
                Text(q.detail, style: InkType.caption(p.inkMuted)),
              ]),
            ),
          ),
        ),
      row('Normalize volume', 'Plays every song at about the same loudness.', InkSwitch(value: m.normalize, onChanged: m.setNormalize)),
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
      const SizedBox(height: Gap.md),
      Row(children: [
        Expanded(child: InkTextField(controller: _lyrics, mono: true, hint: 'https://…?artist={artist}&title={title}&duration={duration}')),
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
                  final ok = await confirm(context, title: 'Remove all downloads?', body: 'The ${songCount(m.downloads.length)} you downloaded are deleted from this computer. They stay in your library.', action: 'Remove');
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

/// The full-screen player: big art over a blurred copy of it, with the controls.
class FullScreenPlayer extends StatelessWidget {
  const FullScreenPlayer({super.key});

  static Future<void> open(BuildContext context) => Navigator.of(context, rootNavigator: true).push(
        PageRouteBuilder<void>(
          opaque: true,
          pageBuilder: (_, _, _) => const FullScreenPlayer(),
          transitionsBuilder: (_, a, _, child) => FadeTransition(opacity: a, child: child),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final m = App.music;
    return Scaffold(
      backgroundColor: Colors.black,
      body: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): () => Navigator.of(context).pop(),
          const SingleActivator(LogicalKeyboardKey.space): m.toggle,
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
              return Stack(fit: StackFit.expand, children: [
                ImageFiltered(
                  imageFilter: ui.ImageFilter.blur(sigmaX: 60, sigmaY: 60),
                  child: Opacity(opacity: .55, child: MusicArt(url: t.art, radius: 0)),
                ),
                Container(color: Colors.black.withValues(alpha: .35)),
                SafeArea(
                  child: Padding(
                    padding: const EdgeInsets.all(48),
                    child: Column(children: [
                      Row(children: [
                        Expanded(child: Text(m.playingFrom == null ? 'Now playing' : 'Playing from ${m.playingFrom}', style: InkType.label(Colors.white70))),
                        InkIconButton(icon: Icons.close_fullscreen_rounded, tooltip: 'Exit full screen · Esc', color: Colors.white, onPressed: () => Navigator.of(context).pop()),
                      ]),
                      const Spacer(),
                      LayoutBuilder(builder: (context, c) {
                        final art = (c.maxWidth * .3).clamp(160.0, 420.0);
                        return Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                          DecoratedBox(
                            decoration: BoxDecoration(boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: .5), blurRadius: 40, offset: const Offset(0, 12))]),
                            child: MusicArt(url: t.art, size: art, radius: 8),
                          ),
                          const SizedBox(width: 40),
                          Expanded(
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Text(t.title, style: InkType.display(Colors.white, size: 52).copyWith(fontWeight: FontWeight.w800), maxLines: 2, overflow: TextOverflow.ellipsis),
                              const SizedBox(height: Gap.sm),
                              Text(t.artist, style: InkType.heading(Colors.white70, size: 24), maxLines: 1, overflow: TextOverflow.ellipsis),
                            ]),
                          ),
                        ]);
                      }),
                      const SizedBox(height: 40),
                      Theme(
                        data: Theme.of(context),
                        child: const FullScreenControls(),
                      ),
                    ]),
                  ),
                ),
              ]);
            },
          ),
        ),
      ),
    );
  }
}

/// The seek bar and buttons in the full-screen player.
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
      Row(mainAxisAlignment: MainAxisAlignment.center, children: [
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
      ]),
    ]);
  }
}
