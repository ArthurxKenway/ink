import 'package:flutter/material.dart';

import '../core/services.dart';
import '../theme/ink_theme.dart';
import '../ui/primitives.dart';
import 'music_models.dart';
import 'music_service.dart';
import 'music_widgets.dart';

/// The player along the bottom of Ink while music is loaded: what's playing,
/// the controls and the seek bar, and volume and the queue on the right.
class NowPlayingBar extends StatelessWidget {
  const NowPlayingBar({super.key, this.onOpenQueue, this.onOpenMusic, this.compact = false});
  final VoidCallback? onOpenQueue;

  /// Tapping the song: go to the Music tab.
  final VoidCallback? onOpenMusic;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final m = App.music;
    return ListenableBuilder(
      listenable: m,
      builder: (context, _) {
        final t = m.current;
        if (t == null) return const SizedBox.shrink();
        final p = context.ink;
        return Container(
          height: compact ? 64 : 84,
          padding: EdgeInsets.symmetric(horizontal: compact ? 10 : 16),
          decoration: BoxDecoration(
            color: p.canvas.withValues(alpha: .96),
            border: Border(top: BorderSide(color: p.hairline)),
          ),
          child: Row(children: [
            Expanded(flex: compact ? 5 : 3, child: _Song(t: t, onOpen: onOpenMusic)),
            if (compact) ...[
              _Controls(m: m, compact: true),
            ] else ...[
              Expanded(flex: 4, child: _Controls(m: m)),
              Expanded(flex: 3, child: _Extras(m: m, onOpenQueue: onOpenQueue)),
            ],
          ]),
        );
      },
    );
  }
}

class _Song extends StatelessWidget {
  const _Song({required this.t, this.onOpen});
  final Track t;
  final VoidCallback? onOpen;
  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    final m = App.music;
    final liked = m.isLiked(t);
    return Row(children: [
      GestureDetector(onTap: onOpen, child: MusicArt(url: t.art, size: 54, radius: 4)),
      const SizedBox(width: Gap.md),
      Flexible(
        child: GestureDetector(
          onTap: onOpen,
          child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(t.title, style: InkType.label(p.ink).copyWith(fontWeight: FontWeight.w600), maxLines: 1, overflow: TextOverflow.ellipsis),
            const SizedBox(height: 2),
            Text(
              m.playError ?? (t.artist.isEmpty ? (m.loading ? 'Loading…' : ' ') : t.artist),
              style: InkType.caption(m.playError != null ? p.danger : p.inkMuted),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ]),
        ),
      ),
      const SizedBox(width: Gap.sm),
      InkIconButton(
        icon: liked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
        tooltip: liked ? 'Remove from Liked Songs' : 'Save to Liked Songs',
        color: liked ? p.seal : null,
        size: 32,
        onPressed: () => m.toggleLike(t),
      ),
    ]);
  }
}

class _Controls extends StatelessWidget {
  const _Controls({required this.m, this.compact = false});
  final MusicService m;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    final buttons = Row(mainAxisSize: MainAxisSize.min, children: [
      if (!compact)
        InkIconButton(
          icon: Icons.shuffle_rounded,
          tooltip: m.shuffle ? 'Shuffle is on' : 'Shuffle',
          active: m.shuffle,
          color: m.shuffle ? p.seal : null,
          size: 32,
          onPressed: m.toggleShuffle,
        ),
      InkIconButton(icon: Icons.skip_previous_rounded, tooltip: 'Previous', size: 34, onPressed: m.previous),
      const SizedBox(width: 6),
      _PlayPause(m: m),
      const SizedBox(width: 6),
      InkIconButton(icon: Icons.skip_next_rounded, tooltip: 'Next', size: 34, onPressed: m.hasNext ? m.next : null),
      if (!compact)
        InkIconButton(
          icon: m.repeat == MusicRepeat.one ? Icons.repeat_one_rounded : Icons.repeat_rounded,
          tooltip: switch (m.repeat) {
            MusicRepeat.off => 'Repeat',
            MusicRepeat.all => 'Repeating the queue',
            MusicRepeat.one => 'Repeating this song',
          },
          active: m.repeat != MusicRepeat.off,
          color: m.repeat != MusicRepeat.off ? p.seal : null,
          size: 32,
          onPressed: m.cycleRepeat,
        ),
    ]);
    if (compact) return buttons;
    return Column(mainAxisAlignment: MainAxisAlignment.center, children: [
      buttons,
      const SizedBox(height: 2),
      _SeekBar(m: m),
    ]);
  }
}

class _PlayPause extends StatelessWidget {
  const _PlayPause({required this.m});
  final MusicService m;
  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    return Tooltip(
      message: m.playing ? 'Pause' : 'Play',
      child: Hover(
        onTap: m.toggle,
        ring: 18,
        cursor: SystemMouseCursors.click,
        builder: (context, h) => GestureDetector(
          onTap: m.toggle,
          child: AnimatedScale(
            scale: h ? 1.06 : 1,
            duration: const Duration(milliseconds: 120),
            child: Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(color: p.ink, shape: BoxShape.circle),
              alignment: Alignment.center,
              child: m.loading
                  ? SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2, color: p.canvas))
                  : Icon(m.playing ? Icons.pause_rounded : Icons.play_arrow_rounded, color: p.canvas, size: 22),
            ),
          ),
        ),
      ),
    );
  }
}

/// Elapsed · seek bar · length. Only this redraws as the song plays.
class _SeekBar extends StatefulWidget {
  const _SeekBar({required this.m});
  final MusicService m;
  @override
  State<_SeekBar> createState() => _SeekBarState();
}

class _SeekBarState extends State<_SeekBar> {
  double? _drag;

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    final m = widget.m;
    return ListenableBuilder(
      listenable: Listenable.merge([m.position, m.length]),
      builder: (context, _) {
        final len = m.length.value;
        final total = len.inMilliseconds <= 0 ? 1.0 : len.inMilliseconds.toDouble();
        final at = _drag ?? m.position.value.inMilliseconds.clamp(0, total).toDouble();
        final time = InkType.numeric(p.inkMuted, size: 11.5);
        return Row(children: [
          SizedBox(width: 44, child: Text(formatDuration(Duration(milliseconds: at.round())), style: time, textAlign: TextAlign.right)),
          Expanded(
            child: SliderTheme(
              data: SliderThemeData(
                trackHeight: 4,
                activeTrackColor: p.ink,
                inactiveTrackColor: p.ink.withValues(alpha: .18),
                thumbColor: p.ink,
                overlayShape: SliderComponentShape.noOverlay,
                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
              ),
              child: Slider(
                value: at,
                max: total,
                onChanged: len > Duration.zero ? (v) => setState(() => _drag = v) : null,
                onChangeEnd: (v) {
                  setState(() => _drag = null);
                  m.seek(Duration(milliseconds: v.round()));
                },
              ),
            ),
          ),
          SizedBox(width: 44, child: Text(formatDuration(len), style: time)),
        ]);
      },
    );
  }
}

class _Extras extends StatelessWidget {
  const _Extras({required this.m, this.onOpenQueue});
  final MusicService m;
  final VoidCallback? onOpenQueue;
  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    return Row(mainAxisAlignment: MainAxisAlignment.end, children: [
      if (onOpenQueue != null) InkIconButton(icon: Icons.queue_music_rounded, tooltip: 'Queue', size: 32, onPressed: onOpenQueue),
      InkIconButton(
        icon: m.volume == 0 ? Icons.volume_off_rounded : (m.volume < 50 ? Icons.volume_down_rounded : Icons.volume_up_rounded),
        tooltip: m.volume == 0 ? 'Unmute' : 'Mute',
        size: 32,
        onPressed: () => m.setVolume(m.volume == 0 ? 70 : 0),
      ),
      SizedBox(
        width: 120,
        child: SliderTheme(
          data: SliderThemeData(
            trackHeight: 4,
            activeTrackColor: p.ink,
            inactiveTrackColor: p.ink.withValues(alpha: .18),
            thumbColor: p.ink,
            overlayShape: SliderComponentShape.noOverlay,
            thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
          ),
          child: Slider(value: m.volume, max: 100, onChanged: m.setVolume),
        ),
      ),
    ]);
  }
}
