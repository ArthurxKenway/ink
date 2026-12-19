import 'package:flutter/material.dart';

import '../core/services.dart';
import '../theme/ink_theme.dart';
import '../ui/cover.dart' show decodeWidth;
import '../ui/primitives.dart';
import 'music_models.dart';

/// Cover art, cropped square, with a quiet fallback.
class MusicArt extends StatelessWidget {
  const MusicArt({super.key, required this.url, this.size, this.radius = 6, this.icon = Icons.music_note_rounded});
  final String? url;
  final double? size;
  final double radius;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    final fallback = Container(
      color: p.raised,
      alignment: Alignment.center,
      child: Icon(icon, color: p.inkFaint, size: (size ?? 48) * .4),
    );
    final img = url == null
        ? fallback
        : LayoutBuilder(
            builder: (context, box) => Image.network(
              url!,
              fit: BoxFit.cover,
              gaplessPlayback: true,
              cacheWidth: decodeWidth(box.maxWidth.isFinite ? box.maxWidth * 16 / 9 : (size ?? 160) * 16 / 9, MediaQuery.devicePixelRatioOf(context)),
              errorBuilder: (_, _, _) => fallback,
              frameBuilder: (context, child, frame, sync) => sync || frame != null ? child : fallback,
            ),
          );
    return SizedBox.square(
      dimension: size,
      child: AspectRatio(aspectRatio: 1, child: ClipRRect(borderRadius: BorderRadius.circular(radius), child: img)),
    );
  }
}

/// The art for "Liked Songs": a wash in Ink's seal colour with a heart.
class LikedArt extends StatelessWidget {
  const LikedArt({super.key, this.size, this.radius = 6});
  final double? size;
  final double radius;
  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    return SizedBox.square(
      dimension: size,
      child: AspectRatio(
        aspectRatio: 1,
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(radius),
            gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [p.seal, Color.lerp(p.seal, p.gold, .55)!]),
          ),
          alignment: Alignment.center,
          child: LayoutBuilder(builder: (_, c) => Icon(Icons.favorite_rounded, color: Colors.white, size: c.maxWidth * .38)),
        ),
      ),
    );
  }
}

/// A round play button in the seal colour.
class PlayCircle extends StatelessWidget {
  const PlayCircle({super.key, required this.onTap, this.size = 48, this.playing = false, this.busy = false, this.tooltip});
  final VoidCallback? onTap;
  final double size;
  final bool playing, busy;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    return Tooltip(
      message: tooltip ?? (playing ? 'Pause' : 'Play'),
      child: Hover(
        onTap: onTap,
        ring: size / 2,
        cursor: SystemMouseCursors.click,
        builder: (context, h) => GestureDetector(
          onTap: onTap,
          child: AnimatedScale(
            scale: h ? 1.06 : 1,
            duration: const Duration(milliseconds: 120),
            child: Container(
              width: size,
              height: size,
              decoration: BoxDecoration(
                color: h ? Color.lerp(p.seal, Colors.white, .1) : p.seal,
                shape: BoxShape.circle,
                boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: .3), blurRadius: 12, offset: const Offset(0, 4))],
              ),
              alignment: Alignment.center,
              child: busy
                  ? SizedBox.square(dimension: size * .38, child: const CircularProgressIndicator(strokeWidth: 2.2, color: Colors.white))
                  : Icon(playing ? Icons.pause_rounded : Icons.play_arrow_rounded, color: Colors.white, size: size * .56),
            ),
          ),
        ),
      ),
    );
  }
}

/// The right-click / "…" menu for a song.
Future<void> showTrackMenu(BuildContext context, Offset at, Track t, {TrackList? inPlaylist, VoidCallback? onOpenAlbum}) async {
  final m = App.music;
  final r = await showMenu<String>(
    context: context,
    position: RelativeRect.fromLTRB(at.dx, at.dy, at.dx, at.dy),
    items: [
      const PopupMenuItem(value: 'next', child: Text('Play next')),
      const PopupMenuItem(value: 'queue', child: Text('Add to queue')),
      const PopupMenuItem(value: 'radio', child: Text('Start radio')),
      const PopupMenuDivider(),
      PopupMenuItem(value: 'like', child: Text(m.isLiked(t) ? 'Remove from Liked Songs' : 'Save to Liked Songs')),
      const PopupMenuItem(value: 'playlist', child: Text('Add to playlist…')),
      if (inPlaylist != null && inPlaylist.kind == TrackListKind.playlist)
        PopupMenuItem(value: 'remove', child: Text('Remove from ${inPlaylist.title}')),
      if (onOpenAlbum != null && t.albumId != null) const PopupMenuItem(value: 'album', child: Text('Go to album')),
    ],
  );
  if (!context.mounted) return;
  switch (r) {
    case 'next':
      m.playNext(t);
      toast(context, 'Plays next: ${t.title}');
    case 'queue':
      m.addToQueue(t);
      toast(context, 'Added to queue: ${t.title}');
    case 'radio':
      await startRadio(context, t);
    case 'like':
      m.toggleLike(t);
    case 'playlist':
      await addToPlaylistDialog(context, t);
    case 'remove':
      m.removeFromPlaylist(inPlaylist!, t);
    case 'album':
      onOpenAlbum!();
  }
}

Future<void> startRadio(BuildContext context, Track t) async {
  toast(context, 'Starting radio from ${t.title}…');
  try {
    final r = await App.music.radio(t);
    await App.music.playList(r.tracks, from: r.title);
  } catch (e) {
    if (context.mounted) toast(context, '$e');
  }
}

Future<void> addToPlaylistDialog(BuildContext context, Track t) async {
  final m = App.music;
  final picked = await showDialog<Object>(
    context: context,
    barrierColor: Colors.black.withValues(alpha: .6),
    builder: (context) {
      final p = context.ink;
      return Dialog(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 380, maxHeight: 460),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(22, 22, 22, 14),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text('Add to playlist', style: InkType.heading(p.ink, size: 20)),
              const SizedBox(height: Gap.md),
              _DialogRow(icon: Icons.add_rounded, label: 'New playlist', onTap: () => Navigator.of(context).pop('new')),
              Flexible(
                child: ListView(shrinkWrap: true, children: [
                  for (final pl in m.playlists)
                    _DialogRow(art: pl.tracks.firstOrNull?.art, label: pl.title, onTap: () => Navigator.of(context).pop(pl)),
                ]),
              ),
            ]),
          ),
        ),
      );
    },
  );
  if (!context.mounted || picked == null) return;
  if (picked == 'new') {
    final name = await askName(context, title: 'New playlist', initial: 'My playlist ${m.playlists.length + 1}');
    if (name == null || !context.mounted) return;
    final pl = m.createPlaylist(name, tracks: [t]);
    toast(context, 'Added to ${pl.title}');
  } else if (picked is TrackList) {
    toast(context, m.addToPlaylist(picked, t) ? 'Added to ${picked.title}' : 'Already in ${picked.title}');
  }
}

class _DialogRow extends StatelessWidget {
  const _DialogRow({required this.label, required this.onTap, this.icon, this.art});
  final String label;
  final VoidCallback onTap;
  final IconData? icon;
  final String? art;
  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    return Hover(
      onTap: onTap,
      ring: 6,
      cursor: SystemMouseCursors.click,
      builder: (context, h) => GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          decoration: BoxDecoration(color: h ? p.raised : null, borderRadius: BorderRadius.circular(6)),
          child: Row(children: [
            icon != null
                ? Container(width: 40, height: 40, decoration: BoxDecoration(color: p.raised, borderRadius: BorderRadius.circular(4)), child: Icon(icon, color: p.ink))
                : MusicArt(url: art, size: 40, radius: 4, icon: Icons.queue_music_rounded),
            const SizedBox(width: Gap.md),
            Expanded(child: Text(label, style: InkType.label(p.ink), overflow: TextOverflow.ellipsis)),
          ]),
        ),
      ),
    );
  }
}

/// Asks for a name (new or renamed playlist). Null if cancelled.
Future<String?> askName(BuildContext context, {required String title, String initial = '', String action = 'Save'}) {
  final c = TextEditingController(text: initial)..selection = TextSelection(baseOffset: 0, extentOffset: initial.length);
  return showDialog<String>(
    context: context,
    barrierColor: Colors.black.withValues(alpha: .6),
    builder: (context) {
      final p = context.ink;
      return Dialog(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(26, 24, 26, 20),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: InkType.heading(p.ink, size: 20)),
              const SizedBox(height: Gap.lg),
              InkTextField(controller: c, autofocus: true, onSubmitted: (v) => Navigator.of(context).pop(v)),
              const SizedBox(height: 22),
              Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                InkButton(label: 'Cancel', style: InkButtonStyle.ghost, onPressed: () => Navigator.of(context).pop()),
                const SizedBox(width: Gap.sm),
                InkButton(label: action, style: InkButtonStyle.primary, onPressed: () => Navigator.of(context).pop(c.text)),
              ]),
            ]),
          ),
        ),
      );
    },
  );
}
