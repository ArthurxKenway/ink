import 'package:flutter/material.dart';
import 'package:window_manager/window_manager.dart';

import '../core/services.dart';
import '../platform/form_factor.dart';
import '../theme/ink_theme.dart';
import '../ui/primitives.dart';
import 'music_service.dart';
import 'music_widgets.dart';

/// The mini player: Ink's window shrinks to a small player that stays on top of
/// other windows, with the controls showing when you point at it. It can fold
/// into a slim bar. Ink keeps running underneath; "Back to Ink" restores the window.
class MiniPlayer {
  MiniPlayer._();

  static final active = ValueNotifier<bool>(false);
  static final slim = ValueNotifier<bool>(false);
  static Rect? _bounds;
  static bool _wasMaximized = false;

  static const _square = Size(320, 320);
  static const _bar = Size(440, 88);

  static Future<void> enter() async {
    if (!hasWindowChrome || active.value) return;
    try {
      if (await windowManager.isFullScreen()) await windowManager.setFullScreen(false);
      _wasMaximized = await windowManager.isMaximized();
      if (_wasMaximized) await windowManager.unmaximize();
      _bounds = await windowManager.getBounds();
      active.value = true;
      await windowManager.setMinimumSize(const Size(260, 80));
      await windowManager.setAlwaysOnTop(true);
      await windowManager.setSize(slim.value ? _bar : _square);
    } catch (e) {
      debugPrint('Mini player: $e');
    }
  }

  static Future<void> setSlim(bool on) async {
    slim.value = on;
    if (active.value) await windowManager.setSize(on ? _bar : _square);
  }

  static Future<void> exit() async {
    if (!active.value) return;
    active.value = false;
    try {
      await windowManager.setAlwaysOnTop(false);
      await windowManager.setMinimumSize(const Size(960, 620));
      final b = _bounds;
      if (b != null) await windowManager.setBounds(b);
      if (_wasMaximized) await windowManager.maximize();
      await windowManager.focus();
    } catch (e) {
      debugPrint('Mini player: $e');
    }
  }
}

/// What the window shows while it's the mini player.
class MiniPlayerView extends StatefulWidget {
  const MiniPlayerView({super.key});
  @override
  State<MiniPlayerView> createState() => _MiniPlayerViewState();
}

class _MiniPlayerViewState extends State<MiniPlayerView> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    final m = App.music;
    return Material(
      color: Colors.black,
      child: MouseRegion(
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: ListenableBuilder(
          listenable: Listenable.merge([m, MiniPlayer.slim]),
          builder: (context, _) {
            final t = m.current;
            final liked = t != null && m.isLiked(t);
            Widget button(IconData icon, String tip, VoidCallback? onTap, {double size = 34, Color? color}) =>
                InkIconButton(icon: icon, tooltip: tip, size: size, color: color ?? Colors.white, onPressed: onTap);
            final controls = [
              button(Icons.skip_previous_rounded, 'Previous', t == null ? null : m.previous),
              PlayCircle(onTap: t == null ? null : m.toggle, playing: m.playing, busy: m.loading, size: 42),
              button(Icons.skip_next_rounded, 'Next', t == null ? null : m.next),
            ];
            if (MiniPlayer.slim.value) {
              return DragToMoveArea(
                child: Container(
                  padding: const EdgeInsets.all(10),
                  color: p.surface,
                  child: Row(children: [
                    SizedBox.square(dimension: 68, child: MusicArt(url: t?.art, radius: 6)),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(t?.title ?? 'Nothing playing', style: InkType.label(p.ink).copyWith(fontWeight: FontWeight.w700), maxLines: 1, overflow: TextOverflow.ellipsis),
                        Text(t?.artist ?? '', style: InkType.caption(p.inkMuted), maxLines: 1, overflow: TextOverflow.ellipsis),
                      ]),
                    ),
                    if (t != null)
                      button(liked ? Icons.favorite_rounded : Icons.favorite_border_rounded, 'Like', () => m.toggleLike(t), size: 30, color: liked ? p.seal : p.inkMuted),
                    ...controls,
                    button(Icons.crop_square_rounded, 'Bigger', () => MiniPlayer.setSlim(false), size: 28, color: p.inkMuted),
                    button(Icons.open_in_full_rounded, 'Back to Ink', MiniPlayer.exit, size: 28, color: p.inkMuted),
                  ]),
                ),
              );
            }
            return DragToMoveArea(
              child: Stack(fit: StackFit.expand, children: [
                MusicArt(url: t?.art, radius: 0),
                AnimatedOpacity(
                  opacity: _hover ? 1 : 0,
                  duration: const Duration(milliseconds: 160),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [Colors.black.withValues(alpha: .55), Colors.black.withValues(alpha: .2), Colors.black.withValues(alpha: .8)],
                      ),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(10),
                      child: Column(children: [
                        Row(children: [
                          const Spacer(),
                          button(Icons.view_stream_rounded, 'Slim bar', () => MiniPlayer.setSlim(true), size: 30),
                          button(Icons.open_in_full_rounded, 'Back to Ink', MiniPlayer.exit, size: 30),
                        ]),
                        const Spacer(),
                        Text(t?.title ?? 'Nothing playing', style: InkType.label(Colors.white).copyWith(fontWeight: FontWeight.w700, fontSize: 15), maxLines: 1, overflow: TextOverflow.ellipsis),
                        Text(t?.artist ?? '', style: InkType.caption(Colors.white70), maxLines: 1, overflow: TextOverflow.ellipsis),
                        const SizedBox(height: 6),
                        ValueListenableBuilder(
                          valueListenable: m.position,
                          builder: (context, pos, _) {
                            final len = m.length.value.inMilliseconds;
                            return ClipRRect(
                              borderRadius: BorderRadius.circular(2),
                              child: LinearProgressIndicator(
                                value: len <= 0 ? 0 : (pos.inMilliseconds / len).clamp(0, 1),
                                minHeight: 3,
                                color: Colors.white,
                                backgroundColor: Colors.white24,
                              ),
                            );
                          },
                        ),
                        const SizedBox(height: 4),
                        Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                          if (t != null) button(liked ? Icons.favorite_rounded : Icons.favorite_border_rounded, 'Like', () => m.toggleLike(t), size: 30, color: liked ? p.seal : Colors.white),
                          ...controls,
                          button(
                            m.repeat == MusicRepeat.one ? Icons.repeat_one_rounded : Icons.repeat_rounded,
                            'Repeat',
                            m.cycleRepeat,
                            size: 30,
                            color: m.repeat == MusicRepeat.off ? Colors.white : p.seal,
                          ),
                        ]),
                      ]),
                    ),
                  ),
                ),
              ]),
            );
          },
        ),
      ),
    );
  }
}
