import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:window_manager/window_manager.dart';

import '../platform/form_factor.dart';
import '../theme/ink_theme.dart';
import '../ui/shell.dart' show WinButton;

/// What the keyboard can do in the player.
abstract class PlayerActions {
  void playPause();
  void play();
  void pause();
  void seekBy(Duration by);
  void changeVolume(double by);
  void toggleMute();
  void toggleFullScreen();
  void nextEpisode();
  void previousEpisode();

  /// Escape: closes the side panel, then leaves full screen, then leaves the player.
  void back();
}

const seekStep = Duration(seconds: 10);
const longSeekStep = Duration(minutes: 1);

Map<ShortcutActivator, VoidCallback> playerKeys(PlayerActions a) => {
      const SingleActivator(LogicalKeyboardKey.arrowLeft): () => a.seekBy(-seekStep),
      const SingleActivator(LogicalKeyboardKey.arrowRight): () => a.seekBy(seekStep),
      const SingleActivator(LogicalKeyboardKey.arrowLeft, shift: true): () => a.seekBy(-longSeekStep),
      const SingleActivator(LogicalKeyboardKey.arrowRight, shift: true): () => a.seekBy(longSeekStep),
      const SingleActivator(LogicalKeyboardKey.keyJ): () => a.seekBy(-seekStep),
      const SingleActivator(LogicalKeyboardKey.keyL): () => a.seekBy(seekStep),
      const SingleActivator(LogicalKeyboardKey.mediaRewind): () => a.seekBy(-seekStep),
      const SingleActivator(LogicalKeyboardKey.mediaFastForward): () => a.seekBy(seekStep),
      const SingleActivator(LogicalKeyboardKey.arrowUp): () => a.changeVolume(5),
      const SingleActivator(LogicalKeyboardKey.arrowDown): () => a.changeVolume(-5),
      // Holding one of these down must not flip it back and forth.
      const SingleActivator(LogicalKeyboardKey.space, includeRepeats: false): a.playPause,
      // Held down, it would otherwise go on to press the focused button.
      const SingleActivator(LogicalKeyboardKey.space): () {},
      const SingleActivator(LogicalKeyboardKey.keyK, includeRepeats: false): a.playPause,
      const SingleActivator(LogicalKeyboardKey.mediaPlayPause, includeRepeats: false): a.playPause,
      const SingleActivator(LogicalKeyboardKey.mediaPlay, includeRepeats: false): a.play,
      const SingleActivator(LogicalKeyboardKey.mediaPause, includeRepeats: false): a.pause,
      const SingleActivator(LogicalKeyboardKey.keyM, includeRepeats: false): a.toggleMute,
      const SingleActivator(LogicalKeyboardKey.keyF, includeRepeats: false): a.toggleFullScreen,
      const SingleActivator(LogicalKeyboardKey.f11, includeRepeats: false): a.toggleFullScreen,
      const SingleActivator(LogicalKeyboardKey.keyN, shift: true, includeRepeats: false): a.nextEpisode,
      const SingleActivator(LogicalKeyboardKey.keyP, shift: true, includeRepeats: false): a.previousEpisode,
      const SingleActivator(LogicalKeyboardKey.mediaTrackNext, includeRepeats: false): a.nextEpisode,
      const SingleActivator(LogicalKeyboardKey.mediaTrackPrevious, includeRepeats: false): a.previousEpisode,
      const SingleActivator(LogicalKeyboardKey.escape, includeRepeats: false): a.back,
    };

/// Where a skip lands. Skips that follow each other quickly add up: the player only
/// reports its new position a moment after each one.
class SeekSteps {
  Duration? _target;
  DateTime _at = DateTime(2000);

  Duration next(Duration position, Duration duration, Duration by) {
    final now = DateTime.now();
    final from = _target != null && now.difference(_at) < const Duration(milliseconds: 900) ? _target! : position;
    var to = from + by;
    if (to < Duration.zero) to = Duration.zero;
    // Just short of the end, so skipping never jumps to the next episode by accident.
    final last = duration - const Duration(seconds: 1);
    if (last > Duration.zero && to > last) to = from > last ? from : last;
    _at = now;
    return _target = to;
  }

  void reset() => _target = null;
}

/// The picture: a click plays or pauses, a double click changes full screen, the wheel
/// changes the volume. Buttons on top of it keep their own clicks.
class PlayerTapArea extends StatefulWidget {
  const PlayerTapArea({super.key, required this.onClick, required this.onDoubleClick, required this.onWheel, required this.child, this.controlsHeight = 84});
  final VoidCallback onClick;
  final VoidCallback onDoubleClick;

  /// 1 for up, -1 for down.
  final ValueChanged<int> onWheel;

  /// The bottom part, with the seek bar and the volume slider, where clicks are theirs.
  final double controlsHeight;
  final Widget child;

  @override
  State<PlayerTapArea> createState() => _PlayerTapAreaState();
}

class _PlayerTapAreaState extends State<PlayerTapArea> {
  DateTime _last = DateTime(2000);

  void _tap(TapUpDetails d) {
    if (d.localPosition.dy > context.size!.height - widget.controlsHeight) return;
    final now = DateTime.now();
    final second = now.difference(_last) < const Duration(milliseconds: 350);
    _last = second ? DateTime(2000) : now;
    // The first click acts at once; the second one undoes it and changes full screen.
    widget.onClick();
    if (second) widget.onDoubleClick();
  }

  @override
  Widget build(BuildContext context) => Listener(
        onPointerSignal: (e) {
          if (e is PointerScrollEvent && e.scrollDelta.dy != 0) widget.onWheel(e.scrollDelta.dy < 0 ? 1 : -1);
        },
        child: GestureDetector(behavior: HitTestBehavior.opaque, onTapUp: _tap, child: widget.child),
      );
}

Future<void> _toggleMaximized() async => await windowManager.isMaximized() ? windowManager.unmaximize() : windowManager.maximize();

/// Minimize, maximize and close, for a screen that covers Ink's own top bar.
class PlayerWindowButtons extends StatelessWidget {
  const PlayerWindowButtons({super.key});

  @override
  Widget build(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, children: [
        WinButton(icon: Icons.remove_rounded, onTap: () => windowManager.minimize()),
        WinButton(icon: Icons.crop_square_rounded, iconSize: 14, onTap: _toggleMaximized),
        WinButton(icon: Icons.close_rounded, onTap: () => windowManager.close(), danger: true),
      ]);
}

/// A part of the top bar you can pick the window up by. Double-click maximizes.
class PlayerDragArea extends StatelessWidget {
  const PlayerDragArea({super.key, required this.enabled, required this.child});
  final bool enabled;
  final Widget child;

  @override
  Widget build(BuildContext context) => !enabled || !hasWindowChrome
      ? child
      : GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {},
          onPanStart: (_) => windowManager.startDragging(),
          onDoubleTap: _toggleMaximized,
          child: child,
        );
}

/// What a key just did ("+10 s", "Volume 45%"), shown for a moment.
class PlayerHint extends StatelessWidget {
  const PlayerHint({super.key, required this.icon, required this.text});
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => IgnorePointer(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          decoration: BoxDecoration(color: Colors.black.withValues(alpha: .62), borderRadius: BorderRadius.circular(22)),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon, size: 20, color: Colors.white),
            const SizedBox(width: 8),
            Text(text, style: InkType.label(Colors.white)),
          ]),
        ),
      );
}
