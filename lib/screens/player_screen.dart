import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:window_manager/window_manager.dart';

import '../ui/phone_full_screen.dart';
import '../platform/android_native.dart';
import '../platform/form_factor.dart';
import '../addons/local_stream_engine.dart';
import '../core/models.dart';
import '../core/services.dart';
import '../sources/source.dart';
import '../sources/subtitled.dart';
import '../theme/ink_theme.dart';
import '../ui/brand.dart';
import '../ui/primitives.dart';
import 'player_controls.dart';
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

class _PlayerScreenState extends State<PlayerScreen> with WindowListener implements PlayerActions {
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
  StreamSubscription<String>? _errorSub;
  StreamSubscription<double>? _volumeSub;

  /// Goes up with every episode asked for, so a slow answer for an earlier one is dropped.
  int _ticket = 0;

  /// The video on screen is [stream]'s: until then the position belongs to the one before.
  bool _opened = false;

  /// Where [stream] was asked to start, to go back to if it never plays.
  Duration? _startAt;

  /// The whole screen is the player's, and whether the player made it so.
  bool fullScreen = false;
  bool _wentFullScreen = false;

  final _focus = FocusScopeNode(debugLabel: 'player');
  final _videoFocus = FocusNode(debugLabel: 'video');
  final _seek = SeekSteps();
  double _volumeBeforeMute = 100;
  (IconData, String)? _hint;
  Timer? _hintTimer;

  /// Tells the bars over the video to redraw: media_kit keeps the first ones it was given.
  final _bars = ValueNotifier(0);

  @override
  void setState(VoidCallback fn) {
    super.setState(fn);
    _bars.value++;
  }

  Unit get unit => widget.units[index];

  @override
  void initState() {
    super.initState();
    _completedSub = player.stream.completed.listen((done) {
      if (done && _opened) {
        final pos = player.state.position, dur = player.state.duration;
        // The connection was cut partway: that isn't having watched it.
        if (dur > const Duration(minutes: 1) && pos < dur * .9) {
          _save();
          setState(() {
            _startAt = pos;
            error = InkException('The video stopped partway through.', hint: 'Try again to carry on from here, or pick another quality.');
          });
          return;
        }
        App.library.setProgress(widget.entry, unit, read: true);
        if (index + 1 < widget.units.length) _load(index + 1);
      }
    });
    _saveTimer = Timer.periodic(const Duration(seconds: 5), (_) => _save());
    // The torrent overlay stays until the video actually moves.
    _posSub = player.stream.position.listen((pos) {
      if (torrentStarting && pos > Duration.zero) _stopTorrentWatch();
    });
    _errorSub = player.stream.error.listen(_onPlayerError);
    _volumeSub = player.stream.volume.listen((v) {
      // Muted isn't a volume to come back to next time.
      if (v <= 0 || v == PlayerPrefs.instance.volume) return;
      PlayerPrefs.instance
        ..volume = v
        ..save();
    });
    if (hasWindowChrome) {
      windowManager.addListener(this);
      windowManager.isFullScreen().then((v) {
        if (mounted && v) setState(() => fullScreen = true);
      }, onError: (_) {});
    }
    _load(index, resume: true);
  }

  /// mpv couldn't open the video at all. Its other complaints don't stop playback.
  void _onPlayerError(String message) {
    if (!mounted || loading || stream == null || error != null) return;
    if (!message.startsWith('Failed to open') && !message.startsWith('Failed to recognize file format')) return;
    if (player.state.duration > Duration.zero) return;
    setState(() => error = InkException('This video couldn’t be opened.', hint: streams.length > 1 ? 'Try again, or pick another quality from the options at the top.' : 'The site may have moved it. Try again in a while.'));
  }

  @override
  void onWindowEnterFullScreen() => setState(() => fullScreen = true);

  @override
  void onWindowLeaveFullScreen() => setState(() {
        fullScreen = false;
        _wentFullScreen = false;
      });

  @override
  void dispose() {
    _save();
    _saveTimer?.cancel();
    _completedSub?.cancel();
    _posSub?.cancel();
    _errorSub?.cancel();
    _volumeSub?.cancel();
    _hintTimer?.cancel();
    if (hasWindowChrome) {
      windowManager.removeListener(this);
      if (_wentFullScreen) windowManager.setFullScreen(false);
    } else if (kIsWeb && fullScreen) {
      defaultExitNativeFullscreen();
    }
    _prefSub?.cancel();
    _torrentPoll?.cancel();
    // Free the engine's peers and memory straight away instead of after its idle timeout.
    if (_torrentHash != null) App.engine.drop(_torrentHash!);
    player.dispose();
    _videoFocus.dispose();
    _focus.dispose();
    _bars.dispose();
    super.dispose();
  }

  // ------------------------------------------------ what keys, clicks and buttons do

  void _show(IconData icon, String text) {
    _hintTimer?.cancel();
    setState(() => _hint = (icon, text));
    _hintTimer = Timer(const Duration(milliseconds: 900), () {
      if (mounted) setState(() => _hint = null);
    });
  }

  bool get _ready => _opened && error == null;

  @override
  void playPause() {
    if (!_ready) return;
    _show(player.state.playing ? Icons.pause_rounded : Icons.play_arrow_rounded, player.state.playing ? 'Paused' : 'Playing');
    player.playOrPause();
  }

  @override
  void play() {
    if (_ready) player.play();
  }

  @override
  void pause() {
    if (_ready) player.pause();
  }

  @override
  void seekBy(Duration by) {
    if (!_ready || player.state.duration == Duration.zero) return;
    final to = _seek.next(player.state.position, player.state.duration, by);
    player.seek(to);
    _show(by.isNegative ? Icons.fast_rewind_rounded : Icons.fast_forward_rounded, _clock(to));
  }

  static String _clock(Duration d) {
    String two(int n) => n.toString().padLeft(2, '0');
    final h = d.inHours, m = d.inMinutes % 60, s = d.inSeconds % 60;
    return h > 0 ? '$h:${two(m)}:${two(s)}' : '$m:${two(s)}';
  }

  @override
  void changeVolume(double by) => _setVolume((player.state.volume + by).clamp(0, 100).toDouble());

  void _setVolume(double v) {
    player.setVolume(v);
    _show(v == 0 ? Icons.volume_off_rounded : Icons.volume_up_rounded, v == 0 ? 'Muted' : 'Volume ${v.round()}%');
  }

  @override
  void toggleMute() {
    final v = player.state.volume;
    if (v > 0) _volumeBeforeMute = v;
    _setVolume(v > 0 ? 0 : _volumeBeforeMute);
  }

  /// The same screen fills the display, so everything over the video keeps working there.
  @override
  Future<void> toggleFullScreen() async {
    if (hasWindowChrome) {
      final on = !await windowManager.isFullScreen();
      if (!mounted) return;
      _wentFullScreen = on;
      setState(() => fullScreen = on);
      await windowManager.setFullScreen(on);
    } else if (kIsWeb) {
      setState(() => fullScreen = !fullScreen);
      await (fullScreen ? defaultEnterNativeFullscreen() : defaultExitNativeFullscreen());
    }
  }

  @override
  void nextEpisode() {
    if (index + 1 < widget.units.length) _load(index + 1);
  }

  @override
  void previousEpisode() {
    if (index > 0) _load(index - 1);
  }

  @override
  void back() {
    if (panel != null) {
      _togglePanel(panel!);
    } else if (_wentFullScreen || (kIsWeb && fullScreen)) {
      toggleFullScreen();
    } else {
      Navigator.of(context).maybePop();
    }
  }

  /// Takes focus back from the panel's buttons and sliders, so keys act on the video.
  void _focusVideo() => _focus.requestFocus(_videoFocus);

  void _togglePanel(String name) {
    setState(() => panel = panel == name ? null : name);
    _focusVideo();
  }

  /// Another quality, picked from the options.
  Future<void> _switch(VideoStream s) async {
    final ticket = _ticket;
    setState(() => error = null);
    try {
      await _play(s);
    } catch (e) {
      if (!mounted || ticket != _ticket || stream != s) return;
      player.stop();
      setState(() => error = e);
    }
  }

  void _save() {
    final pos = player.state.position.inSeconds.toDouble();
    final dur = player.state.duration.inSeconds;
    if (pos <= 0 || stream == null || !_opened) return;
    App.library.setProgress(widget.entry, unit, position: pos, read: dur > 0 && pos / dur > .9 ? true : null);
  }

  Future<void> _load(int i, {bool resume = false}) async {
    _save();
    final ticket = ++_ticket;
    // Trying again after it stopped partway carries on from there.
    final again = i == index && error != null ? _startAt : null;
    if (_opened) player.stop();
    _opened = false;
    _startAt = null;
    _seek.reset();
    _prefSub?.cancel();
    _stopTorrentWatch();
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
      if (!mounted || ticket != _ticket) return;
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
      await _play(list.first, at: again ?? (resume && saved != null && !saved.read ? Duration(seconds: saved.position.round()) : null));
    } catch (e) {
      if (!mounted || ticket != _ticket) return;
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
    // Another quality carries on from here; one that never played, from where it should have.
    final keep = at ?? (_opened && player.state.position > Duration.zero ? player.state.position : _startAt);
    _save();
    _startAt = keep;
    _opened = false;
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
    // Closed, or something else was picked, while this one was getting ready.
    if (!mounted || stream != s) return;
    if (player.state.volume != prefs.volume && player.state.volume > 0) await player.setVolume(prefs.volume);
    if (!mounted || stream != s) return;
    await player.open(Media(url, httpHeaders: s.headers, start: keep));
    if (!mounted || stream != s) return;
    _opened = true;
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
        bindings: playerKeys(this),
        // A scope of its own: whatever had focus and goes away, the keys keep working.
        child: FocusScope(
          node: _focus,
          autofocus: true,
          child: PhoneFullScreen(landscape: true, child: Scaffold(
            backgroundColor: Colors.black,
            body: Row(
              children: [
                Expanded(
                  child: Stack(
                    children: [
                      Positioned.fill(child: Focus(focusNode: _videoFocus, autofocus: true, child: onAndroid ? _touchVideo(p) : _video(p))),
                      if (torrentStarting && !loading && error == null) _cover(Center(child: _TorrentProgress(status: torrent))),
                      if (loading) _cover(Center(child: EnsoSpinner(size: 44, color: Colors.white70, label: 'Finding streams for ${unit.name}'))),
                      if (!loading && error != null) _cover(ErrorNotice(error: error!, title: 'This episode won’t play', onRetry: () => _load(index, resume: true))),
                      if (_hint != null)
                        Positioned(top: 84, left: 0, right: 0, child: Center(child: PlayerHint(icon: _hint!.$1, text: _hint!.$2))),
                    ],
                  ),
                ),
                AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  curve: Curves.easeOutCubic,
                  width: panel != null ? 320 : 0,
                  color: p.surface,
                  child: panel == null ? null : _sidePanel(p),
                ),
              ],
            ),
          )),
        ),
      ),
    );
  }

  /// Black over the video while there's nothing to see, with the same bar on top.
  Widget _cover(Widget child) => Positioned.fill(
        child: ColoredBox(
          color: Colors.black,
          child: Stack(children: [
            Positioned.fill(child: child),
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: SizedBox(height: 56, child: Padding(padding: const EdgeInsets.only(left: 16), child: Row(children: _topButtons()))),
            ),
          ]),
        ),
      );

  Widget _sidePanel(InkPalette p) => ClipRect(
        child: OverflowBox(
          alignment: Alignment.centerLeft,
          minWidth: 320,
          maxWidth: 320,
          // The panel's own keys: arrows move through it instead of skipping the video.
          child: Shortcuts(
            shortcuts: const {
              SingleActivator(LogicalKeyboardKey.arrowUp): DirectionalFocusIntent(TraversalDirection.up),
              SingleActivator(LogicalKeyboardKey.arrowDown): DirectionalFocusIntent(TraversalDirection.down),
              SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
            },
            // After a click in it, the keys go back to the video.
            child: Listener(
              onPointerUp: (_) => _focusVideo(),
              child: Column(children: [
                if (hasWindowChrome && !fullScreen)
                  const SizedBox(
                    height: 40,
                    child: Row(children: [Expanded(child: PlayerDragArea(enabled: true, child: SizedBox.expand())), PlayerWindowButtons()]),
                  ),
                Expanded(
                  child: panel == 'episodes'
                      ? _episodes(p)
                      : PlayerOptions(player: player, streams: streams, stream: stream, onStream: _switch, onClose: () => _togglePanel('options')),
                ),
              ]),
            ),
          ),
        ),
      );

  Widget _video(InkPalette p) {
    final theme = MaterialDesktopVideoControlsThemeData(
      seekBarPositionColor: p.seal,
      seekBarThumbColor: p.seal,
      seekBarBufferColor: Colors.white24,
      seekBarColor: Colors.white12,
      buttonBarButtonColor: Colors.white,
      // Keys, clicks, the wheel and full screen are handled here, see [PlayerTapArea].
      keyboardShortcuts: const {},
      toggleFullscreenOnDoublePress: false,
      modifyVolumeOnScroll: false,
      hideMouseOnControlsRemoval: true,
      topButtonBarMargin: const EdgeInsets.only(left: 16),
      topButtonBar: [
        Expanded(child: ListenableBuilder(listenable: _bars, builder: (context, _) => Row(children: _topButtons()))),
      ],
      bottomButtonBar: [
        ListenableBuilder(
          listenable: _bars,
          builder: (context, _) => Row(mainAxisSize: MainAxisSize.min, children: [
            if (widget.units.length > 1) _barButton(Icons.skip_previous_rounded, 'Previous episode', index > 0 ? previousEpisode : null),
            const MaterialDesktopPlayOrPauseButton(),
            if (widget.units.length > 1) _barButton(Icons.skip_next_rounded, 'Next episode', index + 1 < widget.units.length ? nextEpisode : null),
          ]),
        ),
        const MaterialDesktopVolumeButton(),
        const MaterialDesktopPositionIndicator(),
        const Spacer(),
        ListenableBuilder(
          listenable: _bars,
          builder: (context, _) => _barButton(
            fullScreen ? Icons.fullscreen_exit_rounded : Icons.fullscreen_rounded,
            fullScreen ? 'Leave full screen (F)' : 'Full screen (F)',
            toggleFullScreen,
          ),
        ),
      ],
    );
    return MaterialDesktopVideoControlsTheme(
      normal: theme,
      fullscreen: theme,
      child: Video(
        controller: controller,
        controls: (state) => PlayerTapArea(
          onClick: () {
            _focusVideo();
            playPause();
          },
          onDoubleClick: toggleFullScreen,
          onWheel: (d) => changeVolume(d * 5),
          child: MaterialDesktopVideoControls(state),
        ),
      ),
    );
  }

  Widget _barButton(IconData icon, String tooltip, VoidCallback? onPressed) => onAndroid
      ? Tooltip(message: tooltip, child: MaterialCustomButton(icon: Icon(icon), onPressed: onPressed ?? () {}))
      : InkIconButton(icon: icon, tooltip: tooltip, size: 46, color: onPressed == null ? Colors.white30 : Colors.white, onPressed: onPressed);

  /// Across the top of the video: back, what's playing, options, episodes and the window's buttons.
  List<Widget> _topButtons() => [
        _barButton(Icons.arrow_back_rounded, 'Back', () => Navigator.of(context).maybePop()),
        const SizedBox(width: 10),
        Expanded(
          child: PlayerDragArea(
            enabled: !fullScreen,
            child: SizedBox(
              height: 56,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(widget.entry.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: InkType.caption(Colors.white70)),
                  Text(unit.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: InkType.title(Colors.white)),
                ],
              ),
            ),
          ),
        ),
        if (stream != null && stream!.quality.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(right: 6),
            child: Text(stream!.quality, style: InkType.caption(Colors.white70)),
          ),
        _barButton(Icons.tune_rounded, 'Quality, subtitles, audio, speed', () => _togglePanel('options')),
        _barButton(Icons.format_list_bulleted_rounded, 'Episodes', () => _togglePanel('episodes')),
        // With the panel open they sit in its corner, which is the window's.
        if (hasWindowChrome && !fullScreen && panel == null) ...[const SizedBox(width: 8), const PlayerWindowButtons()] else const SizedBox(width: 8),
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
            InkIconButton(icon: Icons.close_rounded, tooltip: 'Close', onPressed: () => _togglePanel('episodes')),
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
