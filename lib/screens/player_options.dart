import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';

import '../core/models.dart';
import '../core/services.dart';
import '../platform/platform.dart' show pickTypes;
import '../theme/ink_theme.dart';
import '../ui/primitives.dart';

/// What you chose in the player last time, applied to the next video.
class PlayerPrefs {
  PlayerPrefs._();
  static final instance = PlayerPrefs._();

  /// A subtitle language or name you picked ("English", "eng"), 'off', or null for the default.
  String? subtitle;
  String? audio;
  double subScale = 1, speed = 1, volume = 100;

  /// Subtitle timing for the video playing now (not remembered).
  double subDelay = 0;
  bool _loaded = false;

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    final j = await App.store.readJson('player-prefs');
    if (j is! Map) return;
    subtitle = j['subtitle'] as String?;
    audio = j['audio'] as String?;
    subScale = (j['subScale'] as num?)?.toDouble() ?? 1;
    speed = (j['speed'] as num?)?.toDouble() ?? 1;
    volume = ((j['volume'] as num?)?.toDouble() ?? 100).clamp(5, 100).toDouble();
  }

  void save() => App.store.writeLater('player-prefs', () => {'subtitle': subtitle, 'audio': audio, 'subScale': subScale, 'speed': speed, 'volume': volume});
}

/// Whether a track's name or language matches a remembered choice.
bool prefMatches(String? pref, String? title, String? language) {
  if (pref == null || pref.isEmpty) return false;
  final p = pref.toLowerCase();
  bool m(String? s) => s != null && s.isNotEmpty && (s.toLowerCase() == p || s.toLowerCase().startsWith(p) || p.startsWith(s.toLowerCase()));
  return m(language) || m(title);
}

String trackName(String id, String? title, String? language) {
  final parts = [if (title != null && title.isNotEmpty) title, if (language != null && language.isNotEmpty) language.toUpperCase()];
  return parts.isEmpty ? 'Track $id' : parts.join(' · ');
}

/// The panel beside the video: quality, subtitles, audio, subtitle size and timing, speed.
class PlayerOptions extends StatelessWidget {
  const PlayerOptions({
    super.key,
    required this.player,
    required this.streams,
    required this.stream,
    required this.onStream,
    required this.onClose,
  });
  final Player player;
  final List<VideoStream> streams;
  final VideoStream? stream;
  final ValueChanged<VideoStream> onStream;
  final VoidCallback onClose;

  PlayerPrefs get prefs => PlayerPrefs.instance;

  Future<void> _setProp(String name, String value) async {
    final pl = player.platform;
    // mpv settings; the web player has none.
    if (!kIsWeb && pl is NativePlayer) await (pl as dynamic).setProperty(name, value);
  }

  Future<void> _loadSubtitleFile(BuildContext context) async {
    final f = await openFile(acceptedTypeGroups: pickTypes('Subtitles', const ['srt', 'ass', 'ssa', 'vtt', 'sub']) ?? const []);
    if (f == null) return;
    final name = f.name.replaceAll(RegExp(r'\.[^.]+$'), '');
    await player.setSubtitleTrack(SubtitleTrack.uri(Uri.file(f.path).toString(), title: name));
  }

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    final s = stream;
    return StreamBuilder<Tracks>(
      stream: player.stream.tracks,
      initialData: player.state.tracks,
      builder: (context, _) => StreamBuilder<Track>(
        stream: player.stream.track,
        initialData: player.state.track,
        builder: (context, _) {
          final tracks = player.state.tracks, cur = player.state.track;
          bool real(String id) => id != 'auto' && id != 'no';
          final extSubs = s?.subtitles ?? const <MediaTrack>[];
          final extAudio = s?.audio ?? const <MediaTrack>[];
          final extSubNames = {for (final t in extSubs) t.label};
          final extAudioNames = {for (final t in extAudio) t.label};
          final videos = [for (final t in tracks.video) if (real(t.id) && t.albumart != true && t.image != true) t];
          final subs = [for (final t in tracks.subtitle) if (real(t.id) && !extSubNames.contains(t.title)) t];
          final audios = [for (final t in tracks.audio) if (real(t.id) && !extAudioNames.contains(t.title)) t];
          final subOff = cur.subtitle.id == 'no' || (!real(cur.subtitle.id) && subs.isEmpty);

          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 18, 8, 6),
              child: Row(children: [
                Text('Player', style: InkType.heading(p.ink)),
                const Spacer(),
                InkIconButton(icon: Icons.close_rounded, tooltip: 'Close', onPressed: onClose),
              ]),
            ),
            Expanded(
              child: ListView(padding: const EdgeInsets.only(bottom: 24), children: [
                // ------------------------------------------------ quality
                const _Heading('Quality'),
                if (streams.length > 1)
                  for (final v in streams)
                    _Choice(label: v.quality.isEmpty ? 'Default' : v.quality, selected: v == s, onTap: () => onStream(v)),
                if (videos.length > 1) ...[
                  if (streams.length > 1) const _Heading('Resolution', small: true),
                  _Choice(label: 'Auto', selected: cur.video.id == 'auto', onTap: () => player.setVideoTrack(VideoTrack.auto())),
                  for (final t in videos..sort((a, b) => (b.h ?? 0).compareTo(a.h ?? 0)))
                    _Choice(
                      label: t.h != null ? '${t.h}p' : trackName(t.id, t.title, t.language),
                      detail: t.bitrate != null && t.bitrate! > 0 ? '${(t.bitrate! / 1e6).toStringAsFixed(1)} Mb/s' : null,
                      selected: cur.video.id == t.id,
                      onTap: () => player.setVideoTrack(t),
                    ),
                ],
                if (streams.length <= 1 && videos.length <= 1)
                  _Note(s == null ? 'Nothing playing yet.' : 'This source offers one quality${s.quality.isNotEmpty ? ': ${s.quality}' : ''}.'),

                // ------------------------------------------------ subtitles
                const _Heading('Subtitles'),
                _Choice(
                  label: 'Off',
                  selected: subOff,
                  onTap: () {
                    player.setSubtitleTrack(SubtitleTrack.no());
                    prefs
                      ..subtitle = 'off'
                      ..save();
                  },
                ),
                for (final t in subs)
                  _Choice(
                    label: trackName(t.id, t.title, t.language),
                    detail: t.codec,
                    selected: cur.subtitle.id == t.id,
                    onTap: () {
                      player.setSubtitleTrack(t);
                      prefs
                        ..subtitle = t.language ?? t.title
                        ..save();
                    },
                  ),
                for (final t in extSubs)
                  _Choice(
                    label: t.label.isEmpty ? 'Subtitles' : t.label,
                    selected: cur.subtitle.title == t.label && !subOff,
                    onTap: () {
                      player.setSubtitleTrack(SubtitleTrack.uri(t.url, title: t.label));
                      prefs
                        ..subtitle = t.label
                        ..save();
                    },
                  ),
                _Action(icon: Icons.file_open_outlined, label: 'Load a subtitle file…', onTap: () => _loadSubtitleFile(context)),
                const SizedBox(height: 6),
                _Slider(
                  label: 'Size',
                  value: prefs.subScale,
                  min: .5,
                  max: 2,
                  text: '${(prefs.subScale * 100).round()}%',
                  onChanged: (v) {
                    prefs.subScale = (v * 20).round() / 20;
                    _setProp('sub-scale', '${prefs.subScale}');
                    prefs.save();
                    (context as Element).markNeedsBuild();
                  },
                ),
                _SubDelay(player: player, setProp: _setProp),

                // ------------------------------------------------ audio
                if (audios.length + extAudio.length > 1) ...[
                  const _Heading('Audio'),
                  for (final t in audios)
                    _Choice(
                      label: trackName(t.id, t.title, t.language),
                      detail: [if (t.codec != null) t.codec!, if (t.channels != null) t.channels!].join(' · '),
                      selected: cur.audio.id == t.id || (cur.audio.id == 'auto' && audios.first == t && extAudio.isEmpty),
                      onTap: () {
                        player.setAudioTrack(t);
                        prefs
                          ..audio = t.language ?? t.title
                          ..save();
                      },
                    ),
                  for (final t in extAudio)
                    _Choice(
                      label: t.label,
                      selected: cur.audio.title == t.label,
                      onTap: () {
                        player.setAudioTrack(AudioTrack.uri(t.url, title: t.label));
                        prefs
                          ..audio = t.label
                          ..save();
                      },
                    ),
                ],

                // ------------------------------------------------ speed
                const _Heading('Speed'),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  child: StreamBuilder<double>(
                    stream: player.stream.rate,
                    initialData: player.state.rate,
                    builder: (context, snap) => Wrap(spacing: 6, runSpacing: 6, children: [
                      for (final r in const [.5, .75, 1.0, 1.25, 1.5, 1.75, 2.0])
                        ChoiceChip(
                          label: Text(r == 1 ? 'Normal' : '${r}x'),
                          selected: ((snap.data ?? 1) - r).abs() < .01,
                          onSelected: (_) {
                            player.setRate(r);
                            prefs
                              ..speed = r
                              ..save();
                          },
                        ),
                    ]),
                  ),
                ),
              ]),
            ),
          ]);
        },
      ),
    );
  }
}

class _SubDelay extends StatefulWidget {
  const _SubDelay({required this.player, required this.setProp});
  final Player player;
  final Future<void> Function(String, String) setProp;
  @override
  State<_SubDelay> createState() => _SubDelayState();
}

class _SubDelayState extends State<_SubDelay> {
  double get delay => PlayerPrefs.instance.subDelay;

  void _set(double v) {
    setState(() => PlayerPrefs.instance.subDelay = (v * 10).round() / 10);
    widget.setProp('sub-delay', '$delay');
  }

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 2, 10, 2),
      child: Row(children: [
        SizedBox(width: 56, child: Text('Timing', style: InkType.caption(p.inkMuted))),
        InkIconButton(icon: Icons.remove_rounded, tooltip: 'Show subtitles earlier (0.1 s)', size: 30, onPressed: () => _set(delay - .1)),
        Expanded(
          child: Text(
            delay == 0 ? 'In sync' : '${delay > 0 ? '+' : ''}${delay.toStringAsFixed(1)} s',
            textAlign: TextAlign.center,
            style: InkType.numeric(p.ink, size: 13),
          ),
        ),
        InkIconButton(icon: Icons.add_rounded, tooltip: 'Show subtitles later (0.1 s)', size: 30, onPressed: () => _set(delay + .1)),
        InkIconButton(icon: Icons.restart_alt_rounded, tooltip: 'Reset', size: 30, onPressed: delay == 0 ? null : () => _set(0)),
      ]),
    );
  }
}

class _Heading extends StatelessWidget {
  const _Heading(this.text, {this.small = false});
  final String text;
  final bool small;
  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    return Padding(
      padding: EdgeInsets.fromLTRB(18, small ? 10 : 18, 18, 6),
      child: Text(small ? text : text.toUpperCase(), style: InkType.caption(small ? p.inkMuted : p.inkFaint).copyWith(letterSpacing: small ? 0 : 1.2, fontWeight: FontWeight.w700)),
    );
  }
}

class _Choice extends StatelessWidget {
  const _Choice({required this.label, required this.selected, required this.onTap, this.detail});
  final String label;
  final String? detail;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    return Hover(
      onTap: onTap,
      cursor: SystemMouseCursors.click,
      builder: (context, h) => GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 9),
          color: selected ? p.sealSoft : (h ? p.raised : Colors.transparent),
          child: Row(children: [
            SizedBox(width: 26, child: selected ? Icon(Icons.check_rounded, size: 16, color: p.seal) : null),
            Expanded(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: InkType.label(selected ? p.ink : p.inkMuted))),
            if (detail != null && detail!.isNotEmpty) Text(detail!, style: InkType.caption(p.inkFaint)),
          ]),
        ),
      ),
    );
  }
}

class _Action extends StatelessWidget {
  const _Action({required this.icon, required this.label, required this.onTap});
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    return Hover(
      onTap: onTap,
      cursor: SystemMouseCursors.click,
      builder: (context, h) => GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 9),
          color: h ? p.raised : Colors.transparent,
          child: Row(children: [
            SizedBox(width: 26, child: Icon(icon, size: 16, color: p.inkFaint)),
            Text(label, style: InkType.label(p.inkMuted)),
          ]),
        ),
      ),
    );
  }
}

class _Note extends StatelessWidget {
  const _Note(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 4),
        child: Text(text, style: InkType.caption(context.ink.inkFaint).copyWith(height: 1.4)),
      );
}

class _Slider extends StatelessWidget {
  const _Slider({required this.label, required this.value, required this.min, required this.max, required this.text, required this.onChanged});
  final String label, text;
  final double value, min, max;
  final ValueChanged<double> onChanged;
  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 0, 14, 0),
      child: Row(children: [
        SizedBox(width: 56, child: Text(label, style: InkType.caption(p.inkMuted))),
        Expanded(child: Slider(value: value.clamp(min, max), min: min, max: max, divisions: ((max - min) * 20).round(), onChanged: onChanged)),
        SizedBox(width: 44, child: Text(text, textAlign: TextAlign.right, style: InkType.numeric(p.ink, size: 12))),
      ]),
    );
  }
}
