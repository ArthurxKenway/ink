import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../ui/phone_full_screen.dart';
import '../platform/android_native.dart';
import '../addons/local_stream_engine.dart';
import '../core/models.dart';
import '../core/services.dart';
import '../sources/source.dart';
import '../sources/subtitled.dart';
import '../theme/ink_theme.dart';
import '../ui/brand.dart';
import '../ui/primitives.dart';
import 'player_options.dart';

/// Full-window anime player (mpv via media_kit).
class PlayerScreen extends StatefulWidget {
  const PlayerScreen({super.key, required this.entry, required this.units, required this.start, this.direct, this.resolve});
  final Entry entry;
  final List<Unit> units;
  final Unit start;

  /// A stream to play for [start] instead of asking the source (picked from an addon).
  final VideoStream? direct;

  /// Finds streams for an episode instead of the extension (addon titles).
  /// Its order is kept: the first one plays.
  final Future<List<VideoStream>> Function(Unit unit)? resolve;

  @override
  State<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends State<PlayerScreen> {
  late final Player player = Player();
  late final VideoController controller = VideoController(player);
  late int index = widget.units.indexWhere((u) => u.path == widget.start.path).clamp(0, widget.units.length - 1);
  List<VideoStream> streams = [];
  VideoStream? stream;
  Object? error;
  bool loading = true;
  /// The panel beside the video: 'episodes', 'options' or null.
  String? panel;
  StreamSubscription<Tracks>? _prefSub;
  Timer? _saveTimer;
  StreamSubscription<bool>? _completedSub;
  AnimeSource? _source;
  bool _usedDirect = false;

  /// A torrent stream is starting: live peer and buffer numbers from the engine.
  bool torrentStarting = false;
  TorrentStatus? torrent;
  Timer? _torrentPoll;

  /// The torrent this player asked the engine for; dropped when it's no longer needed.
  String? _torrentHash;
  StreamSubscription<Duration>? _posSub;

  Unit get unit => widget.units[index];

  @override
  void initState() {
    super.initState();
    _completedSub = player.stream.completed.listen((done) {
      if (done) {
        App.library.setProgress(widget.entry, unit, read: true);
        if (index + 1 < widget.units.length) _load(index + 1);
      }
    });
    _saveTimer = Timer.periodic(const Duration(seconds: 5), (_) => _save());
    // The torrent overlay stays until the video actually moves.
    _posSub = player.stream.position.listen((pos) {
      if (torrentStarting && pos > Duration.zero) _stopTorrentWatch();
    });
    _load(index, resume: true);
  }

  @override
  void dispose() {
    _save();
    _saveTimer?.cancel();
    _completedSub?.cancel();
    _posSub?.cancel();
    _prefSub?.cancel();
    _torrentPoll?.cancel();
    // Free the engine's peers and memory straight away instead of after its idle timeout.
    if (_torrentHash != null) App.engine.drop(_torrentHash!);
    player.dispose();
    super.dispose();
  }

  void _save() {
    final pos = player.state.position.inSeconds.toDouble();
    final dur = player.state.duration.inSeconds;
    if (pos <= 0 || stream == null) return;
    App.library.setProgress(widget.entry, unit, position: pos, read: dur > 0 && pos / dur > .9 ? true : null);
  }

  Future<void> _load(int i, {bool resume = false}) async {
    _save();
    setState(() {
      index = i;
      loading = true;
      error = null;
      streams = [];
      stream = null;
    });
    App.library.markOpened(widget.entry, unit, widget.units);
    try {
      // An addon stream picked for the first episode; later ones come from the source.
      final direct = widget.direct != null && unit.path == widget.start.path && streams.isEmpty && !_usedDirect ? widget.direct : null;
      if (direct != null) _usedDirect = true;
      final List<VideoStream> list;
      if (direct != null) {
        list = [direct];
      } else if (widget.resolve != null) {
        list = await widget.resolve!(unit);
      } else {
        final s = _source ??= await App.extensions.source(widget.entry.sourceId) as AnimeSource;
        list = await s.videos(unit);
      }
      if (!mounted || i != index) return;
      if (list.isEmpty) throw InkException('No playable videos for this episode.');
      if (widget.resolve == null) {
        // Kept to subtitled videos in this source: start with that version, if there is one.
        final subs = App.settings.sourceSubtitles[widget.entry.sourceId];
        int subbed(VideoStream v) => subs != null && hasSubtitles(subtitlesNamed(v.quality), subs) ? 1 : 0;
        list.sort((a, b) => subbed(a) != subbed(b) ? subbed(b) - subbed(a) : _q(b.quality).compareTo(_q(a.quality)));
      }
      final saved = App.library[widget.entry.key]?.progress[unit.path];
      setState(() {
        streams = list;
        loading = false;
      });
      await _play(list.first, at: resume && saved != null && !saved.read ? Duration(seconds: saved.position.round()) : null);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        error = e;
        loading = false;
      });
    }
  }

  static int _q(String quality) => int.tryParse(RegExp(r'(\d{3,4})p').firstMatch(quality)?.group(1) ?? '') ?? 0;

  void _watchTorrent(String hash) {
    _torrentPoll?.cancel();
    setState(() {
      torrentStarting = true;
      torrent = null;
    });
    Future<void> poll() async {
      final st = await App.engine.status(hash);
      if (mounted && torrentStarting) setState(() => torrent = st);
    }

    poll();
    _torrentPoll = Timer.periodic(const Duration(milliseconds: 500), (_) => poll());
  }

  void _stopTorrentWatch() {
    _torrentPoll?.cancel();
    _torrentPoll = null;
    if (mounted && torrentStarting) setState(() => torrentStarting = false);
  }

  Future<void> _play(VideoStream s, {Duration? at}) async {
    final keep = at ?? (stream != null ? player.state.position : null);
    setState(() => stream = s);
    var url = s.url;
    final t = LocalStreamEngine.parseStreamUrl(url);
    // Switching away from a torrent: let the engine drop it.
    if (_torrentHash != null && _torrentHash != t?.hash) {
      App.engine.drop(_torrentHash!);
      _torrentHash = null;
    }
    if (t != null) {
      // Add the torrent, get its file list, start the preload and wait for the first
      // megabytes; only then does the player open it, so it never waits on an empty stream.
      _torrentHash = t.hash;
      _watchTorrent(t.hash);
      try {
        url = await App.engine.prepare(url, title: '${widget.entry.title} · ${unit.name}', onStatus: (st) {
          if (mounted && torrentStarting) setState(() => torrent = st);
        });
      } catch (_) {
        _stopTorrentWatch();
        rethrow;
      }
      if (!mounted || stream != s) return;
    } else {
      _stopTorrentWatch();
    }
    final prefs = PlayerPrefs.instance;
    await prefs.load();
    _prefSub?.cancel();
    final platform = player.platform;
    if (!kIsWeb && platform is NativePlayer) await (platform as dynamic).setProperty('http-proxy', await App.mediaProxy(url));
    await player.open(Media(url, httpHeaders: s.headers, start: keep));
    // What you chose last time: speed, subtitle size and language, audio language.
    prefs.subDelay = 0;
    final native = player.platform;
    if (!kIsWeb && native is NativePlayer) {
      final mpv = native as dynamic;
      await mpv.setProperty('sub-scale', '${prefs.subScale}');
      await mpv.setProperty('sub-delay', '0');
    }
    if (player.state.rate != prefs.speed) await player.setRate(prefs.speed);
    var subDone = prefs.subtitle == 'off';
    if (subDone) {
      await player.setSubtitleTrack(SubtitleTrack.no());
    } else if (s.subtitles.isNotEmpty) {
      final pick = s.subtitles.where((t) => prefMatches(prefs.subtitle, t.label, null)).firstOrNull;
      if (pick != null || prefs.subtitle == null) {
        final t = pick ?? s.subtitles.firstWhere((t) => t.label.toLowerCase().startsWith('en'), orElse: () => s.subtitles.first);
        await player.setSubtitleTrack(SubtitleTrack.uri(t.url, title: t.label));
        subDone = true;
      }
    }
    var audioDone = prefs.audio == null;
    if (!audioDone && s.audio.isNotEmpty) {
      final pick = s.audio.where((t) => prefMatches(prefs.audio, t.label, null)).firstOrNull;
      if (pick != null) {
        await player.setAudioTrack(AudioTrack.uri(pick.url, title: pick.label));
        audioDone = true;
      }
    }
    // Tracks inside the video are only known once it has loaded.
    if (subDone && audioDone) return;
    _prefSub = player.stream.tracks.listen((tr) {
      if (!subDone) {
        final t = tr.subtitle.where((t) => t.id != 'auto' && t.id != 'no' && prefMatches(prefs.subtitle, t.title, t.language)).firstOrNull;
        if (t != null) {
          subDone = true;
          player.setSubtitleTrack(t);
        }
      }
      if (!audioDone) {
        final t = tr.audio.where((t) => t.id != 'auto' && t.id != 'no' && prefMatches(prefs.audio, t.title, t.language)).firstOrNull;
        if (t != null) {
          audioDone = true;
          player.setAudioTrack(t);
        }
      }
      if (subDone && audioDone) _prefSub?.cancel();
    });
  }

  @override
  Widget build(BuildContext context) {
    final look = InkType.look;
    final p = look.dark ? look.palette : InkPalette.night;
    return Theme(
      data: buildInkTheme(look, palette: p),
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): () => Navigator.of(context).maybePop(),
          const SingleActivator(LogicalKeyboardKey.keyN, shift: true): () {
            if (index + 1 < widget.units.length) _load(index + 1);
          },
          const SingleActivator(LogicalKeyboardKey.keyP, shift: true): () {
            if (index > 0) _load(index - 1);
          },
        },
        child: Focus(
          autofocus: true,
          child: PhoneFullScreen(landscape: true, child: Scaffold(
            backgroundColor: Colors.black,
            body: Row(
              children: [
                Expanded(
                  child: Stack(
                    children: [
                      Positioned.fill(
                        child: onAndroid ? _touchVideo(p) : MaterialDesktopVideoControlsTheme(
                          normal: MaterialDesktopVideoControlsThemeData(
                            seekBarPositionColor: p.seal,
                            seekBarThumbColor: p.seal,
                            seekBarBufferColor: Colors.white24,
                            seekBarColor: Colors.white12,
                            buttonBarButtonColor: Colors.white,
                            topButtonBar: [
                              ..._topButtons(),
                            ],
                          ),
                          fullscreen: const MaterialDesktopVideoControlsThemeData(),
                          child: Video(controller: controller, controls: MaterialDesktopVideoControls),
                        ),
                      ),
                      if (torrentStarting && !loading && error == null)
                        Positioned.fill(
                          child: ColoredBox(
                            color: Colors.black,
                            child: Stack(children: [
                              Center(child: _TorrentProgress(status: torrent)),
                              Positioned(
                                top: 12,
                                left: 12,
                                child: InkIconButton(icon: Icons.arrow_back_rounded, tooltip: 'Back', color: Colors.white, onPressed: () => Navigator.of(context).maybePop()),
                              ),
                            ]),
                          ),
                        ),
                      if (loading || error != null)
                        Positioned.fill(
                          child: ColoredBox(
                            color: Colors.black,
                            child: loading
                                ? Center(child: EnsoSpinner(size: 44, color: Colors.white70, label: 'Finding streams for ${unit.name}'))
                                : Stack(children: [
                                    ErrorNotice(error: error!, title: 'This episode won’t play', onRetry: () => _load(index)),
                                    Positioned(
                                      top: 12,
                                      left: 12,
                                      child: InkIconButton(icon: Icons.arrow_back_rounded, tooltip: 'Back', color: Colors.white, onPressed: () => Navigator.of(context).maybePop()),
                                    ),
                                  ]),
                          ),
                        ),
                    ],
                  ),
                ),
                AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  curve: Curves.easeOutCubic,
                  width: panel != null ? 320 : 0,
                  color: p.surface,
                  child: switch (panel) {
                    'episodes' => _episodes(p),
                    'options' => PlayerOptions(
                        player: player,
                        streams: streams,
                        stream: stream,
                        onStream: _play,
                        onClose: () => setState(() => panel = null),
                      ),
                    _ => null,
                  },
                ),
              ],
            ),
          )),
        ),
      ),
    );
  }

  Widget _barButton(IconData icon, VoidCallback onPressed) => onAndroid
      ? MaterialCustomButton(icon: Icon(icon), onPressed: onPressed)
      : MaterialDesktopCustomButton(icon: Icon(icon), onPressed: onPressed);

  /// Across the top of the video: back, what's playing, options and episodes.
  List<Widget> _topButtons() => [
        _barButton(Icons.arrow_back_rounded, () => Navigator.of(context).maybePop()),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(widget.entry.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: InkType.caption(Colors.white70)),
              Text(unit.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: InkType.title(Colors.white)),
            ],
          ),
        ),
        if (stream != null && stream!.quality.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(right: 6),
            child: Text(stream!.quality, style: InkType.caption(Colors.white70)),
          ),
        Tooltip(
          message: 'Quality, subtitles, audio, speed',
          child: _barButton(Icons.tune_rounded, () => setState(() => panel = panel == 'options' ? null : 'options')),
        ),
        Tooltip(
          message: 'Episodes',
          child: _barButton(Icons.format_list_bulleted_rounded, () => setState(() => panel = panel == 'episodes' ? null : 'episodes')),
        ),
      ];

  /// Touch controls: tap to show them, double-tap the sides to skip, slide up and down
  /// for brightness (left) and volume (right), hold for double speed.
  Widget _touchVideo(InkPalette p) {
    final theme = MaterialVideoControlsThemeData(
      seekBarPositionColor: p.seal,
      seekBarThumbColor: p.seal,
      seekBarBufferColor: Colors.white24,
      seekBarColor: Colors.white12,
      seekBarMargin: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      bottomButtonBarMargin: const EdgeInsets.fromLTRB(16, 0, 16, 34),
      volumeGesture: true,
      brightnessGesture: true,
      seekGesture: true,
      seekOnDoubleTap: true,
      speedUpOnLongPress: true,
      visibleOnMount: true,
      topButtonBar: _topButtons(),
      primaryButtonBar: [
        const Spacer(flex: 2),
        MaterialCustomButton(icon: const Icon(Icons.skip_previous_rounded), iconSize: 34, onPressed: index > 0 ? () => _load(index - 1) : () {}),
        const Spacer(),
        const MaterialPlayOrPauseButton(iconSize: 52),
        const Spacer(),
        MaterialCustomButton(icon: const Icon(Icons.skip_next_rounded), iconSize: 34, onPressed: index + 1 < widget.units.length ? () => _load(index + 1) : () {}),
        const Spacer(flex: 2),
      ],
      bottomButtonBar: const [MaterialPositionIndicator()],
    );
    return MaterialVideoControlsTheme(normal: theme, fullscreen: theme, child: Video(controller: controller, controls: MaterialVideoControls));
  }

  Widget _episodes(InkPalette p) {
    final progress = App.library[widget.entry.key]?.progress ?? const {};
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 18, 8, 10),
          child: Row(children: [
            Text('Episodes', style: InkType.heading(p.ink)),
            const Spacer(),
            InkIconButton(icon: Icons.close_rounded, tooltip: 'Close', onPressed: () => setState(() => panel = null)),
          ]),
        ),
        Expanded(
          child: ListView.builder(
            itemCount: widget.units.length,
            itemBuilder: (context, i) {
              final u = widget.units[i];
              final cur = i == index;
              final read = progress[u.path]?.read ?? false;
              return Hover(
                onTap: () => _load(i),
                cursor: SystemMouseCursors.click,
                builder: (context, h) => GestureDetector(
                  onTap: () => _load(i),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                    color: cur ? p.sealSoft : (h ? p.raised : Colors.transparent),
                    child: Row(children: [
                      SizedBox(width: 36, child: Text('${i + 1}', style: InkType.numeric(cur ? p.seal : p.inkFaint))),
                      Expanded(child: Text(u.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: InkType.label(read && !cur ? p.inkFaint : p.ink))),
                    ]),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _TorrentProgress extends StatelessWidget {
  const _TorrentProgress({required this.status});
  final TorrentStatus? status;

  static String _speed(double bps) => bps >= 1 << 20 ? '${(bps / (1 << 20)).toStringAsFixed(1)} MB/s' : '${(bps / 1024).round()} KB/s';

  @override
  Widget build(BuildContext context) {
    final st = status;
    final String headline;
    final String detail;
    double? value;
    if (st == null || !st.hasFiles) {
      headline = 'Connecting to peers…';
      detail = st == null || st.totalPeers == 0 ? 'Looking for people sharing this torrent' : 'Found ${st.totalPeers} peers · getting the file list';
    } else {
      value = st.preload;
      headline = st.preload < 1 ? 'Preloading ${(st.preload * 100).round()}%' : 'Starting playback…';
      detail = [
        '${st.activePeers} active peer${st.activePeers == 1 ? '' : 's'}',
        if (st.totalPeers > 0) 'of ${st.totalPeers}',
        if (st.speed > 0) '· ${_speed(st.speed)}',
      ].join(' ');
    }
    return SizedBox(
      width: 320,
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        EnsoSpinner(size: 44, color: Colors.white70),
        const SizedBox(height: 22),
        Text(headline, style: InkType.title(Colors.white)),
        const SizedBox(height: 6),
        Text(detail, textAlign: TextAlign.center, style: InkType.caption(Colors.white60)),
        const SizedBox(height: 16),
        ClipRRect(
          borderRadius: BorderRadius.circular(3),
          child: LinearProgressIndicator(value: value, minHeight: 4, backgroundColor: Colors.white12, color: Colors.white70),
        ),
      ]),
    );
  }
}
