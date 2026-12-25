import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../platform/form_factor.dart';
import '../core/services.dart';
import '../theme/ink_theme.dart';
import '../ui/cover.dart' show decodeWidth;
import '../ui/primitives.dart';
import 'local_scan.dart' as local;
import 'music_models.dart';

/// Lets any song row or menu move the Music tab to a page. The Music screen fills these in.
class MusicNav {
  static void Function(String name)? artist;
  static void Function(TrackList list)? list;
  static void Function(String query)? search;
  static VoidCallback? queue;
  static VoidCallback? lyrics;
  static VoidCallback? settings;

  /// Shows the Music tab, and closes the full-screen player that covers it.
  static VoidCallback? show, leavePlayer;

  static void openArtist(String name) {
    leavePlayer?.call();
    artist?.call(name);
  }

  static void openList(TrackList l) {
    leavePlayer?.call();
    list?.call(l);
  }
}

/// Whether the keyboard is in a text field (so Space types a space, not play/pause).
/// The focused node sits inside the field, so this looks up from it.
bool isTyping() {
  final focused = FocusManager.instance.primaryFocus?.context;
  return focused != null && (focused.widget is EditableText || focused.findAncestorWidgetOfExactType<EditableText>() != null);
}

final Map<String, Color?> _artColors = {};

/// A colour from a cover, for backgrounds: its most vivid colours, kept dark
/// enough for white text. Null when the cover can't be read.
Future<Color?> artColor(String url) async {
  if (_artColors.containsKey(url)) return _artColors[url];
  final ImageProvider? base = url.isEmpty ? null : (url.startsWith('http') ? NetworkImage(url) : local.localCover(url));
  if (base == null) return null;
  final done = Completer<ui.Image?>();
  final stream = ResizeImage(base, width: 24, height: 24).resolve(ImageConfiguration.empty);
  late final ImageStreamListener l;
  l = ImageStreamListener((info, _) {
    if (!done.isCompleted) done.complete(info.image);
    stream.removeListener(l);
  }, onError: (_, _) {
    if (!done.isCompleted) done.complete(null);
    stream.removeListener(l);
  });
  stream.addListener(l);
  final img = await done.future.timeout(const Duration(seconds: 6), onTimeout: () => null);
  final data = await img?.toByteData(format: ui.ImageByteFormat.rawRgba);
  if (data == null) return _artColors[url] = null;
  double r = 0, g = 0, b = 0, total = 0;
  for (var i = 0; i + 3 < data.lengthInBytes; i += 4) {
    final c = Color.fromARGB(255, data.getUint8(i), data.getUint8(i + 1), data.getUint8(i + 2));
    final hsv = HSVColor.fromColor(c);
    final w = hsv.saturation * hsv.value + .03;
    r += data.getUint8(i) * w;
    g += data.getUint8(i + 1) * w;
    b += data.getUint8(i + 2) * w;
    total += w;
  }
  final avg = HSVColor.fromColor(Color.fromARGB(255, (r / total).round(), (g / total).round(), (b / total).round()));
  final out = avg.withSaturation(avg.saturation.clamp(.3, .85)).withValue(avg.value.clamp(.3, .55)).toColor();
  return _artColors[url] = out;
}

/// Cover art, cropped square, with a quiet fallback.
class MusicArt extends StatelessWidget {
  const MusicArt({super.key, required this.url, this.size, this.radius = 6, this.icon = Icons.music_note_rounded, this.round = false});
  final String? url;
  final double? size;
  final double radius;
  final IconData icon;

  /// A circle (artists).
  final bool round;

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    final fallback = Container(
      color: p.raised,
      alignment: Alignment.center,
      child: LayoutBuilder(builder: (_, c) => Icon(icon, color: p.inkFaint, size: (c.maxWidth.isFinite ? c.maxWidth : (size ?? 48)) * .4)),
    );
    final u = url;
    final file = u != null && u.isNotEmpty && !u.startsWith('http') ? local.localCover(u) : null;
    final img = u == null || u.isEmpty
        ? fallback
        : file != null
            ? Image(image: file, fit: BoxFit.cover, gaplessPlayback: true, errorBuilder: (_, _, _) => fallback)
            : !u.startsWith('http')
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
      child: AspectRatio(
        aspectRatio: 1,
        child: round ? ClipOval(child: img) : ClipRRect(borderRadius: BorderRadius.circular(radius), child: img),
      ),
    );
  }
}

/// A playlist's cover: its own art, or four covers from its songs.
class ListArt extends StatelessWidget {
  const ListArt({super.key, required this.list, this.size, this.radius = 6});
  final TrackList list;
  final double? size;
  final double radius;
  @override
  Widget build(BuildContext context) {
    if (list.id == 'liked') return LikedArt(size: size, radius: radius);
    if (list.id == 'downloads') return DownloadsArt(size: size, radius: radius);
    final m = list.mosaic;
    if (list.art != null || !list.mine || m.length < 4) {
      return MusicArt(url: list.art ?? m.firstOrNull, size: size, radius: radius, icon: list.mine ? Icons.queue_music_rounded : Icons.album_rounded);
    }
    return SizedBox.square(
      dimension: size,
      child: AspectRatio(
        aspectRatio: 1,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(radius),
          child: Column(children: [
            for (final row in [m.sublist(0, 2), m.sublist(2, 4)])
              Expanded(child: Row(children: [for (final u in row) Expanded(child: MusicArt(url: u, radius: 0))])),
          ]),
        ),
      ),
    );
  }
}

class _Wash extends StatelessWidget {
  const _Wash({this.size, this.radius = 6, required this.icon, required this.colors});
  final double? size;
  final double radius;
  final IconData icon;
  final List<Color> colors;
  @override
  Widget build(BuildContext context) => SizedBox.square(
        dimension: size,
        child: AspectRatio(
          aspectRatio: 1,
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(radius),
              gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: colors),
            ),
            alignment: Alignment.center,
            child: LayoutBuilder(builder: (_, c) => Icon(icon, color: Colors.white, size: c.maxWidth * .38)),
          ),
        ),
      );
}

/// The art for "Liked Songs": a wash in Ink's seal colour with a heart.
class LikedArt extends StatelessWidget {
  const LikedArt({super.key, this.size, this.radius = 6});
  final double? size;
  final double radius;
  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    return _Wash(size: size, radius: radius, icon: Icons.favorite_rounded, colors: [p.seal, Color.lerp(p.seal, p.gold, .55)!]);
  }
}

/// The art for "Downloaded".
class DownloadsArt extends StatelessWidget {
  const DownloadsArt({super.key, this.size, this.radius = 6});
  final double? size;
  final double radius;
  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    return _Wash(size: size, radius: radius, icon: Icons.download_rounded, colors: [Color.lerp(p.gold, Colors.black, .25)!, Color.lerp(p.seal, Colors.black, .35)!]);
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
                color: onTap == null ? p.raised : (h ? Color.lerp(p.seal, Colors.white, .1) : p.seal),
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

/// A pill, on or off (filters).
class MusicChip extends StatelessWidget {
  const MusicChip({super.key, required this.label, required this.on, required this.onTap, this.icon});
  final String label;
  final bool on;
  final VoidCallback onTap;
  final IconData? icon;
  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    return Hover(
      onTap: onTap,
      ring: 16,
      cursor: SystemMouseCursors.click,
      builder: (context, h) => GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          padding: EdgeInsets.symmetric(horizontal: icon == null ? 13 : 8, vertical: 6),
          decoration: BoxDecoration(
            color: on ? p.ink : (h ? Color.lerp(p.raised, p.ink, .1) : p.raised),
            borderRadius: BorderRadius.circular(16),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            if (icon != null) Icon(icon, size: 16, color: on ? p.canvas : p.ink),
            if (label.isNotEmpty) Text(label, style: InkType.label(on ? p.canvas : p.ink).copyWith(fontSize: 13)),
          ]),
        ),
      ),
    );
  }
}

class RowTitle extends StatelessWidget {
  const RowTitle(this.text, {super.key, this.trailing, this.onTap});
  final String text;
  final String? trailing;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    return Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
      Expanded(child: Text(text, style: InkType.heading(p.ink, size: 22).copyWith(fontWeight: FontWeight.w700))),
      if (trailing != null && onTap != null)
        Hover(
          onTap: onTap,
          ring: 4,
          cursor: SystemMouseCursors.click,
          builder: (context, h) => GestureDetector(
            onTap: onTap,
            child: Text(trailing!, style: InkType.label(h ? p.ink : p.inkMuted).copyWith(fontWeight: FontWeight.w700, decoration: h ? TextDecoration.underline : null)),
          ),
        ),
    ]);
  }
}

/// A sideways-scrolling row of cards.
class CardRow extends StatelessWidget {
  const CardRow({super.key, required this.children, this.height = 252});
  final List<Widget> children;
  final double height;
  @override
  Widget build(BuildContext context) => SizedBox(
        // Taller when the phone's text size is up.
        height: height + MediaQuery.textScalerOf(context).scale(60) - 60,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.only(top: Gap.md),
          itemCount: children.length,
          separatorBuilder: (_, _) => const SizedBox(width: Gap.xs),
          itemBuilder: (_, i) => children[i],
        ),
      );
}

/// Cards in a grid that fills the width.
class CardGrid extends StatelessWidget {
  const CardGrid({super.key, required this.children});
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, c) {
        final cols = (c.maxWidth / 186).floor().clamp(2, 8);
        final w = c.maxWidth / cols;
        return Wrap(children: [for (final ch in children) SizedBox(width: w, child: ch)]);
      });
}

/// A cover with a title under it; the play button rises on hover.
class MusicCard extends StatelessWidget {
  const MusicCard({super.key, required this.art, required this.title, required this.subtitle, required this.onTap, this.onPlay, this.onMenu, this.round = false, this.width = 176});
  final Widget art;
  final String title, subtitle;
  final VoidCallback onTap;
  final VoidCallback? onPlay;
  final void Function(Offset at)? onMenu;
  final bool round;
  final double? width;
  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    return Hover(
      onTap: onTap,
      onMenu: onMenu,
      ring: 8,
      cursor: SystemMouseCursors.click,
      builder: (context, h) => GestureDetector(
        onTap: onTap,
        onSecondaryTapUp: onMenu == null ? null : (d) => onMenu!(d.globalPosition),
        child: Container(
          width: width,
          padding: const EdgeInsets.all(Gap.md),
          decoration: BoxDecoration(color: h ? p.raised : null, borderRadius: BorderRadius.circular(8)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Stack(children: [
              AspectRatio(aspectRatio: 1, child: art),
              if (onPlay != null)
                Positioned(
                  right: 8,
                  bottom: 8,
                  child: AnimatedSlide(
                    offset: h || touchUi ? Offset.zero : const Offset(0, .25),
                    duration: const Duration(milliseconds: 150),
                    child: AnimatedOpacity(opacity: h || touchUi ? 1 : 0, duration: const Duration(milliseconds: 150), child: PlayCircle(onTap: onPlay, size: touchUi ? 38 : 44)),
                  ),
                ),
            ]),
            const SizedBox(height: Gap.sm),
            SizedBox(
              width: double.infinity,
              child: Text(title, style: InkType.label(p.ink).copyWith(fontWeight: FontWeight.w600), maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: round ? TextAlign.center : null),
            ),
            const SizedBox(height: 3),
            SizedBox(
              width: double.infinity,
              child: Text(subtitle, style: InkType.caption(p.inkMuted), maxLines: 2, overflow: TextOverflow.ellipsis, textAlign: round ? TextAlign.center : null),
            ),
          ]),
        ),
      ),
    );
  }
}

/// A card for an album or playlist.
class ListCard extends StatelessWidget {
  const ListCard({super.key, required this.list, this.width = 176});
  final TrackList list;
  final double? width;
  @override
  Widget build(BuildContext context) {
    final m = App.music;
    final kind = switch (list.kind) {
      TrackListKind.album => 'Album',
      TrackListKind.online || TrackListKind.playlist => 'Playlist',
      TrackListKind.mix => 'Radio',
    };
    final year = list.tracks.map((t) => t.year).whereType<int>().firstOrNull;
    return MusicCard(
      width: width,
      art: ListArt(list: list),
      title: list.title,
      subtitle: [
        if (list.note != null && list.note!.isNotEmpty) list.note! else if (year != null && list.kind == TrackListKind.album) '$year',
        list.subtitle.isEmpty ? (list.note == null ? kind : '') : (list.kind == TrackListKind.online ? 'By ${list.subtitle}' : list.subtitle),
      ].where((x) => x.isNotEmpty).join(' · '),
      onTap: () => MusicNav.openList(list),
      onPlay: list.tracks.isEmpty ? null : () => m.playList(list.tracks, list: list),
      onMenu: (at) => showListMenu(context, at, list),
    );
  }
}

/// The little "E" on explicit songs.
class ExplicitBadge extends StatelessWidget {
  const ExplicitBadge({super.key});
  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    return Tooltip(
      message: 'Explicit',
      child: Container(
        width: 15,
        height: 15,
        alignment: Alignment.center,
        decoration: BoxDecoration(color: p.inkMuted.withValues(alpha: .8), borderRadius: BorderRadius.circular(3)),
        child: Text('E', style: TextStyle(color: p.canvas, fontSize: 9.5, fontWeight: FontWeight.w800, height: 1)),
      ),
    );
  }
}

/// A wide card for a music video.
class VideoCard extends StatelessWidget {
  const VideoCard({super.key, required this.t, required this.onPlay, this.width = 300});
  final Track t;
  final VoidCallback onPlay;
  final double? width;
  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    final m = App.music;
    return Hover(
      onTap: onPlay,
      onMenu: (at) => showTrackMenu(context, at, t),
      ring: 8,
      cursor: SystemMouseCursors.click,
      builder: (context, h) => GestureDetector(
        onTap: onPlay,
        onSecondaryTapUp: (d) => showTrackMenu(context, d.globalPosition, t),
        child: Container(
          width: width,
          padding: const EdgeInsets.all(Gap.md),
          decoration: BoxDecoration(color: h ? p.raised : null, borderRadius: BorderRadius.circular(10)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            AspectRatio(
              aspectRatio: 16 / 9,
              child: Stack(fit: StackFit.expand, children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: Image.network(
                    'https://i.ytimg.com/vi/${t.id}/hqdefault.jpg',
                    fit: BoxFit.cover,
                    cacheWidth: 480,
                    errorBuilder: (_, _, _) => MusicArt(url: t.art, icon: Icons.music_video_rounded),
                  ),
                ),
                if (t.duration != null)
                  Positioned(
                    right: 6,
                    bottom: 6,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                      decoration: BoxDecoration(color: Colors.black.withValues(alpha: .75), borderRadius: BorderRadius.circular(4)),
                      child: Text(formatDuration(t.duration), style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w600)),
                    ),
                  ),
                Positioned(
                  left: 8,
                  bottom: 8,
                  child: AnimatedOpacity(
                    opacity: h || m.current == t ? 1 : 0,
                    duration: const Duration(milliseconds: 150),
                    child: PlayCircle(onTap: m.current == t ? m.toggle : onPlay, playing: m.current == t && m.playing, size: 40),
                  ),
                ),
              ]),
            ),
            const SizedBox(height: Gap.sm),
            Text(t.title, style: InkType.label(m.current == t ? p.seal : p.ink).copyWith(fontWeight: FontWeight.w600), maxLines: 1, overflow: TextOverflow.ellipsis),
            const SizedBox(height: 3),
            Text([if (t.artist.isNotEmpty) t.artist, ?t.plays].join(' · '), style: InkType.caption(p.inkMuted), maxLines: 1, overflow: TextOverflow.ellipsis),
          ]),
        ),
      ),
    );
  }
}

/// A round card for an artist.
class ArtistCard extends StatelessWidget {
  const ArtistCard({super.key, required this.artist, this.width = 176});
  final Artist artist;
  final double? width;
  @override
  Widget build(BuildContext context) => MusicCard(
        width: width,
        round: true,
        art: MusicArt(url: artist.art, round: true, icon: Icons.person_rounded),
        title: artist.name,
        subtitle: artist.note == null ? 'Artist' : 'Artist · ${artist.note!.replaceFirst(' monthly audience', ' listeners')}',
        onTap: () => MusicNav.openArtist(artist.name),
        onPlay: () => startArtistRadio(context, artist),
      );
}

/// Artist names; tapping one opens their page.
class ArtistLinks extends StatelessWidget {
  const ArtistLinks(this.artists, {super.key, required this.style, this.maxLines = 1});
  final String artists;
  final TextStyle style;
  final int maxLines;
  @override
  Widget build(BuildContext context) {
    final names = artists.split(', ');
    return Text.rich(
      TextSpan(children: [
        for (final (i, n) in names.indexed) ...[
          if (i > 0) const TextSpan(text: ', '),
          WidgetSpan(
            alignment: PlaceholderAlignment.baseline,
            baseline: TextBaseline.alphabetic,
            child: MusicLink(text: n, style: style, onTap: () => MusicNav.openArtist(n)),
          ),
        ],
      ]),
      style: style,
      maxLines: maxLines,
      overflow: TextOverflow.ellipsis,
    );
  }
}

/// Text that underlines on hover and does something when tapped.
class MusicLink extends StatefulWidget {
  const MusicLink({super.key, required this.text, required this.style, required this.onTap});
  final String text;
  final TextStyle style;
  final VoidCallback onTap;
  @override
  State<MusicLink> createState() => _MusicLinkState();
}

class _MusicLinkState extends State<MusicLink> {
  bool _h = false;
  @override
  Widget build(BuildContext context) => MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _h = true),
        onExit: (_) => setState(() => _h = false),
        child: GestureDetector(
          onTap: widget.onTap,
          child: Text(
            widget.text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: widget.style.copyWith(decoration: _h ? TextDecoration.underline : null, color: _h ? context.ink.ink : null),
          ),
        ),
      );
}

String songCount(int n) => n == 1 ? '1 song' : '$n songs';

String longLength(Duration d) {
  final h = d.inHours, m = d.inMinutes % 60;
  if (h > 0) return '$h hr $m min';
  return '${d.inMinutes} min ${d.inSeconds % 60} sec';
}

/// "3 days ago", "Mar 4, 2026".
String addedAgo(int? ms) {
  if (ms == null) return '';
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  final ago = DateTime.now().difference(d);
  if (ago.inMinutes < 1) return 'Just now';
  if (ago.inHours < 1) return '${ago.inMinutes} min ago';
  if (ago.inDays < 1) return '${ago.inHours} hr ago';
  if (ago.inDays < 7) return ago.inDays == 1 ? '1 day ago' : '${ago.inDays} days ago';
  if (ago.inDays < 28) return '${ago.inDays ~/ 7} wk ago';
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  return '${months[d.month - 1]} ${d.day}, ${d.year}';
}

// ---------------------------------------------------------------------------- song rows

/// A song in a list: number (a play button on hover), art, title and artists,
/// album, when it was added, a heart, the length, and the menu.
class TrackRow extends StatelessWidget {
  const TrackRow({
    super.key,
    required this.t,
    required this.index,
    required this.onPlay,
    this.compact = false,
    this.showAlbum = false,
    this.showArt = true,
    this.added,
    this.inList,
    this.dragHandle,
    this.trailing,
    this.plays,
    this.showCount = false,
  });
  final Track t;
  final int index;
  final VoidCallback onPlay;
  final bool compact, showAlbum, showArt;

  /// "Date added" column text; null hides the column.
  final String? added;
  final TrackList? inList;

  /// Shown at the end while hovered when the list can be reordered.
  final Widget? dragHandle;
  final Widget? trailing;

  /// Play count column (artist pages).
  final int? plays;

  /// YouTube Music's play count ("1.9B plays") in its own column.
  final bool showCount;

  @override
  Widget build(BuildContext context) {
    // The extra columns don't fit a phone.
    final compact = this.compact || isCompact(context);
    final p = context.ink;
    final m = App.music;
    final isCurrent = m.current == t;
    final liked = m.isLiked(t);
    final dl = m.downloading[t.id];
    final smart = m.recommended.contains(t.id);
    return Hover(
      onTap: onPlay,
      onMenu: (at) => showTrackMenu(context, at, t, inPlaylist: inList),
      ring: 6,
      cursor: SystemMouseCursors.basic,
      builder: (context, h) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: touchUi ? onPlay : null,
        onDoubleTap: touchUi ? null : onPlay,
        onSecondaryTapUp: (d) => showTrackMenu(context, d.globalPosition, t, inPlaylist: inList),
        child: Container(
          height: 56,
          padding: const EdgeInsets.symmetric(horizontal: Gap.md),
          decoration: BoxDecoration(color: h ? p.raised : null, borderRadius: BorderRadius.circular(6)),
          child: Row(children: [
            if (!compact)
              SizedBox(
                width: 32,
                child: h
                    ? GestureDetector(
                        onTap: isCurrent ? m.toggle : onPlay,
                        child: Icon(isCurrent && m.playing ? Icons.pause_rounded : Icons.play_arrow_rounded, color: p.ink, size: 20),
                      )
                    : (isCurrent && m.playing
                        ? Icon(Icons.graphic_eq_rounded, color: p.seal, size: 18)
                        : Text('${index + 1}', style: InkType.numeric(isCurrent ? p.seal : p.inkMuted, size: 14), textAlign: TextAlign.center)),
              ),
            if (!compact) const SizedBox(width: Gap.sm),
            if (showArt) ...[
              Stack(children: [
                MusicArt(url: t.art, size: 40, radius: 4),
                if (compact && h)
                  Positioned.fill(
                    child: GestureDetector(
                      onTap: isCurrent ? m.toggle : onPlay,
                      child: Container(
                        decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(4)),
                        child: Icon(isCurrent && m.playing ? Icons.pause_rounded : Icons.play_arrow_rounded, color: Colors.white, size: 22),
                      ),
                    ),
                  ),
              ]),
              const SizedBox(width: Gap.md),
            ],
            Expanded(
              flex: 5,
              child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  if (smart) ...[
                    Tooltip(message: 'Added by Smart Shuffle', child: Icon(Icons.auto_awesome_rounded, size: 14, color: p.seal)),
                    const SizedBox(width: 4),
                  ],
                  Flexible(child: Text(t.title, style: InkType.label(isCurrent ? p.seal : p.ink), maxLines: 1, overflow: TextOverflow.ellipsis)),
                ]),
                const SizedBox(height: 2),
                Row(children: [
                  if (t.explicit) ...[const ExplicitBadge(), const SizedBox(width: 5)],
                  if (m.isDownloaded(t)) ...[
                    Tooltip(message: 'Downloaded', child: Icon(Icons.arrow_circle_down_rounded, size: 14, color: p.seal)),
                    const SizedBox(width: 4),
                  ] else if (dl != null) ...[
                    SizedBox.square(dimension: 12, child: CircularProgressIndicator(value: dl == 0 ? null : dl, strokeWidth: 1.6, color: p.seal)),
                    const SizedBox(width: 5),
                  ],
                  Flexible(
                    child: t.artist.isEmpty
                        ? const Skeleton(width: 90, height: 10, radius: 3)
                        : ArtistLinks(t.artist, style: InkType.caption(p.inkMuted)),
                  ),
                ]),
              ]),
            ),
            if (showCount && plays == null && !compact)
              Expanded(flex: 2, child: Text(t.plays ?? '', style: InkType.caption(p.inkMuted), maxLines: 1, overflow: TextOverflow.ellipsis)),
            if (plays != null && !compact)
              Expanded(flex: 2, child: Text(plays == 0 ? '' : (plays == 1 ? '1 play' : '$plays plays'), style: InkType.caption(p.inkMuted))),
            if (showAlbum && !compact)
              Expanded(
                flex: 4,
                child: t.album == null
                    ? const SizedBox()
                    : Align(
                        alignment: Alignment.centerLeft,
                        child: MusicLink(text: t.album!, style: InkType.caption(p.inkMuted), onTap: () => goToAlbum(context, t)),
                      ),
              ),
            if (added != null && !compact) Expanded(flex: 2, child: Text(added!, style: InkType.caption(p.inkMuted), maxLines: 1)),
            if (!compact || liked || !touchUi) SizedBox(
              width: 36,
              child: (h || liked)
                  ? InkIconButton(
                      icon: liked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                      tooltip: liked ? 'Remove from Liked Songs' : 'Save to Liked Songs',
                      color: liked ? p.seal : null,
                      size: 30,
                      onPressed: () => m.toggleLike(t),
                    )
                  : null,
            ),
            // In a phone's queue the title needs the room more.
            if (!compact || dragHandle == null) SizedBox(width: 52, child: Text(formatDuration(t.duration), style: InkType.numeric(p.inkMuted, size: 13), textAlign: TextAlign.right)),
            SizedBox(
              width: 36,
              child: h || touchUi
                  ? Builder(
                      builder: (context) => InkIconButton(
                        icon: Icons.more_horiz_rounded,
                        tooltip: 'More options for ${t.title}',
                        size: 30,
                        onPressed: () {
                          final box = context.findRenderObject() as RenderBox;
                          showTrackMenu(context, box.localToGlobal(box.size.bottomLeft(Offset.zero)), t, inPlaylist: inList);
                        },
                      ),
                    )
                  : null,
            ),
            if (dragHandle != null) SizedBox(width: 30, child: h || touchUi ? dragHandle : null),
            ?trailing,
          ]),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------- menus and dialogs

Future<void> goToAlbum(BuildContext context, Track t) async {
  try {
    final a = await App.music.findAlbum(t);
    if (!context.mounted) return;
    if (a == null) {
      toast(context, 'Couldn’t find the album “${t.album}”.');
    } else {
      MusicNav.openList(a);
    }
  } catch (e) {
    if (context.mounted) toast(context, '$e');
  }
}

Future<void> copyLink(BuildContext context, String url) async {
  await Clipboard.setData(ClipboardData(text: url));
  if (context.mounted) toast(context, 'Link copied');
}

PopupMenuItem<String> _item(String value, IconData icon, String label) => PopupMenuItem(
      value: value,
      height: 40,
      child: Row(children: [Icon(icon, size: 18), const SizedBox(width: 12), Flexible(child: Text(label))]),
    );

/// The right-click / "…" menu for a song.
Future<void> showTrackMenu(BuildContext context, Offset at, Track t, {TrackList? inPlaylist}) async {
  final m = App.music;
  final r = await showMenu<String>(
    context: context,
    position: RelativeRect.fromLTRB(at.dx, at.dy, at.dx, at.dy),
    items: [
      _item('playlist', Icons.add_rounded, 'Add to playlist…'),
      if (inPlaylist != null && inPlaylist.mine) _item('remove', Icons.remove_circle_outline_rounded, 'Remove from this playlist'),
      _item('like', m.isLiked(t) ? Icons.favorite_rounded : Icons.favorite_border_rounded, m.isLiked(t) ? 'Remove from Liked Songs' : 'Save to Liked Songs'),
      _item('queue', Icons.queue_music_rounded, 'Add to queue'),
      _item('next', Icons.playlist_play_rounded, 'Play next'),
      const PopupMenuDivider(),
      _item('radio', Icons.sensors_rounded, 'Go to song radio'),
      for (final a in t.artists.take(3)) _item('artist:$a', Icons.person_outline_rounded, t.artists.length == 1 ? 'Go to artist' : 'Go to $a'),
      if (t.album != null) _item('album', Icons.album_outlined, 'Go to album'),
      _item('credits', Icons.info_outline_rounded, 'View credits'),
      const PopupMenuDivider(),
      if (t.isLocal)
        _item('folder', Icons.folder_open_rounded, 'Show in folder')
      else if (m.isDownloaded(t))
        _item('undownload', Icons.remove_circle_outline_rounded, 'Remove download')
      else if (!m.downloading.containsKey(t.id))
        _item('download', Icons.download_rounded, 'Download'),
      if (!t.isLocal) _item('share', Icons.link_rounded, 'Copy song link'),
    ],
  );
  if (!context.mounted || r == null) return;
  if (r.startsWith('artist:')) {
    MusicNav.openArtist(r.substring(7));
    return;
  }
  switch (r) {
    case 'next':
      m.playNext(t);
      toast(context, 'Plays next: ${t.title}');
    case 'queue':
      m.addToQueue(t);
      toast(context, 'Added to queue');
    case 'radio':
      await startRadio(context, t);
    case 'like':
      m.toggleLike(t);
      toast(context, m.isLiked(t) ? 'Added to Liked Songs' : 'Removed from Liked Songs');
    case 'playlist':
      await addToPlaylistDialog(context, [t]);
    case 'remove':
      m.removeFromPlaylist(inPlaylist!, t);
    case 'album':
      await goToAlbum(context, t);
    case 'credits':
      await showCredits(context, t);
    case 'download':
      m.download([t]);
      toast(context, 'Downloading ${t.title}');
    case 'undownload':
      await m.removeDownloads([t]);
    case 'share':
      await copyLink(context, t.pageUrl);
    case 'folder':
      final path = t.path!;
      final i = path.lastIndexOf(RegExp(r'[\\/]'));
      await local.revealFolder(i < 0 ? path : path.substring(0, i));
  }
}

/// Saves [l] as an .m3u8 playlist or an Ink playlist file.
Future<void> exportPlaylist(BuildContext context, TrackList l, {required bool json}) async {
  final name = l.title.replaceAll(RegExp(r'[<>:"/\\|?*]'), '_');
  final path = await local.pickSaveFile('$name.${json ? 'json' : 'm3u8'}', [json ? 'json' : 'm3u8']);
  if (path == null || !context.mounted) return;
  final ok = await local.writeTextFile(path, App.music.exportPlaylist(l, json: json));
  if (context.mounted) toast(context, ok ? 'Saved ${l.title}' : 'Couldn’t save the playlist there.');
}

/// Opens an .m3u/.m3u8 playlist, an Ink playlist (.json) or a list of songs (.txt, .csv).
Future<TrackList?> importPlaylistFile(BuildContext context) async {
  final path = await local.pickOpenFile(const ['m3u', 'm3u8', 'json', 'txt', 'csv']);
  if (path == null || !context.mounted) return null;
  final text = await local.readTextFile(path);
  if (!context.mounted) return null;
  if (text == null) {
    toast(context, 'Couldn’t read that file.');
    return null;
  }
  toast(context, 'Importing…');
  try {
    final pl = await App.music.importPlaylistFile(path, text);
    if (context.mounted) toast(context, 'Imported ${pl.title} (${songCount(pl.tracks.length)})');
    return pl;
  } catch (e) {
    if (context.mounted) toast(context, '$e');
    return null;
  }
}

/// Paste a list of songs ("Artist - Title" on each line, or a CSV) to make a playlist.
Future<TrackList?> importSongListDialog(BuildContext context) async {
  final name = TextEditingController(text: 'Imported playlist');
  final text = TextEditingController();
  final go = await showDialog<bool>(
    context: context,
    barrierColor: Colors.black.withValues(alpha: .6),
    builder: (context) {
      final p = context.ink;
      return Dialog(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(26, 24, 26, 20),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Import a list of songs', style: InkType.heading(p.ink, size: 22).copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(height: Gap.sm),
              Text(
                'Paste songs from another music app: one on each line, like “Daft Punk - Get Lucky”, or a CSV with track and '
                'artist columns (as playlist exporters make). Ink finds each one on YouTube Music.',
                style: InkType.caption(p.inkMuted),
              ),
              const SizedBox(height: Gap.lg),
              InkTextField(controller: name, hint: 'Playlist name'),
              const SizedBox(height: Gap.md),
              SizedBox(
                height: 220,
                child: TextField(
                  controller: text,
                  maxLines: null,
                  expands: true,
                  textAlignVertical: TextAlignVertical.top,
                  style: InkType.code(p.ink),
                  decoration: InputDecoration(
                    hintText: 'Daft Punk - Get Lucky\nFleetwood Mac - Dreams\n…',
                    hintStyle: InkType.code(p.inkFaint),
                    filled: true,
                    fillColor: p.raised,
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide.none),
                  ),
                ),
              ),
              const SizedBox(height: Gap.lg),
              Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                InkButton(label: 'Cancel', style: InkButtonStyle.ghost, onPressed: () => Navigator.of(context).pop(false)),
                const SizedBox(width: Gap.sm),
                InkButton(label: 'Import', style: InkButtonStyle.primary, onPressed: () => Navigator.of(context).pop(true)),
              ]),
            ]),
          ),
        ),
      );
    },
  );
  if (go != true || !context.mounted) return null;
  toast(context, 'Finding your songs…');
  try {
    final (pl, missing) = await App.music.importSongList(name.text.trim(), text.text);
    if (context.mounted) {
      toast(context, missing.isEmpty ? 'Imported ${songCount(pl.tracks.length)}' : 'Imported ${songCount(pl.tracks.length)}. Not on YouTube Music: ${missing.length}');
    }
    return pl;
  } catch (e) {
    if (context.mounted) toast(context, '$e');
    return null;
  }
}

/// The menu for an album or playlist.
Future<void> showListMenu(BuildContext context, Offset at, TrackList l, {VoidCallback? onDeleted}) async {
  final m = App.music;
  final saved = m.isSaved(l);
  final special = l.id == 'liked' || l.id == 'downloads';
  final r = await showMenu<String>(
    context: context,
    position: RelativeRect.fromLTRB(at.dx, at.dy, at.dx, at.dy),
    items: [
      if (l.tracks.isNotEmpty) _item('queue', Icons.queue_music_rounded, 'Add to queue'),
      if (l.tracks.isNotEmpty) _item('copy', Icons.playlist_add_rounded, 'Add to playlist…'),
      if (!l.mine && !special && l.kind != TrackListKind.mix)
        _item('save', saved ? Icons.check_circle_rounded : Icons.add_circle_outline_rounded, saved ? 'Remove from Your Library' : 'Save to Your Library'),
      if (l.mine) _item('edit', Icons.edit_outlined, 'Edit details'),
      if (l.mine || saved) _item('pin', Icons.push_pin_outlined, l.pinned ? 'Unpin' : 'Pin to the top'),
      if (l.tracks.isNotEmpty && l.id != 'downloads')
        m.isListDownloaded(l) ? _item('undownload', Icons.remove_circle_outline_rounded, 'Remove download') : _item('download', Icons.download_rounded, 'Download'),
      if ((l.kind == TrackListKind.online || l.kind == TrackListKind.album) && l.id.startsWith('http')) _item('share', Icons.link_rounded, 'Copy link'),
      if (l.tracks.isNotEmpty && local.localMusicSupported) _item('m3u', Icons.file_download_outlined, 'Export as .m3u8'),
      if (l.tracks.isNotEmpty && local.localMusicSupported) _item('json', Icons.data_object_rounded, 'Export as an Ink playlist (.json)'),
      if (l.mine) const PopupMenuDivider(),
      if (l.mine) _item('delete', Icons.delete_outline_rounded, 'Delete'),
    ],
  );
  if (!context.mounted || r == null) return;
  switch (r) {
    case 'queue':
      m.addAllToQueue(l.tracks);
      toast(context, 'Added to queue');
    case 'copy':
      await addToPlaylistDialog(context, l.tracks);
    case 'save':
      m.toggleSaved(l);
      toast(context, m.isSaved(l) ? 'Saved to Your Library' : 'Removed from Your Library');
    case 'edit':
      await editDetails(context, l);
    case 'pin':
      m.togglePin(l.mine ? l : m.savedAlbums.firstWhere((x) => x.id == l.id));
    case 'download':
      m.download(l.tracks);
      toast(context, 'Downloading ${songCount(l.tracks.where((t) => !m.isDownloaded(t)).length)}');
    case 'undownload':
      await m.removeDownloads(l.tracks);
    case 'share':
      await copyLink(context, l.id);
    case 'm3u':
      await exportPlaylist(context, l, json: false);
    case 'json':
      await exportPlaylist(context, l, json: true);
    case 'delete':
      final ok = await confirm(context, title: 'Delete from Your Library?', body: 'This deletes ${l.title}. The songs stay on YouTube Music.', action: 'Delete');
      if (ok) {
        m.deletePlaylist(l);
        onDeleted?.call();
      }
  }
}

Future<void> showCredits(BuildContext context, Track t) => showDialog<void>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: .6),
      builder: (context) {
        final p = context.ink;
        Widget row(String label, String value) => Padding(
              padding: const EdgeInsets.only(bottom: Gap.md),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(label, style: InkType.caption(p.inkMuted)),
                const SizedBox(height: 2),
                Text(value, style: InkType.label(p.ink)),
              ]),
            );
        return Dialog(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(26, 24, 26, 18),
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Credits', style: InkType.heading(p.ink, size: 22).copyWith(fontWeight: FontWeight.w700)),
                const SizedBox(height: Gap.lg),
                row('Title', t.title),
                for (final (i, a) in t.artists.indexed) row(i == 0 ? 'Main artist' : 'Artist', a),
                if (t.album != null) row('Album', t.album!),
                if (t.year != null) row('Released', '${t.year}'),
                if (t.duration != null) row('Length', formatDuration(t.duration)),
                row('Source', t.isLocal ? 'A file on this device' : 'YouTube Music'),
                if (t.isLocal) row('File', t.path!),
                Align(alignment: Alignment.centerRight, child: InkButton(label: 'Close', style: InkButtonStyle.ghost, onPressed: () => Navigator.of(context).pop())),
              ]),
            ),
          ),
        );
      },
    );

Future<void> startRadio(BuildContext context, Track t) async {
  toast(context, 'Starting radio from ${t.title}…');
  try {
    final r = await App.music.radio(t);
    await App.music.playList(r.tracks, list: r);
  } catch (e) {
    if (context.mounted) toast(context, '$e');
  }
}

Future<void> startArtistRadio(BuildContext context, Artist a) async {
  toast(context, 'Starting ${a.name} Radio…');
  try {
    final r = await App.music.artistRadio(a);
    await App.music.playList(r.tracks, list: r);
  } catch (e) {
    if (context.mounted) toast(context, '$e');
  }
}

Future<void> addToPlaylistDialog(BuildContext context, List<Track> tracks) async {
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
                  for (final pl in m.playlists) _DialogRow(list: pl, label: pl.title, onTap: () => Navigator.of(context).pop(pl)),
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
    final name = await askName(context, title: 'New playlist', initial: tracks.length == 1 ? tracks.first.title : 'My playlist ${m.playlists.length + 1}');
    if (name == null || !context.mounted) return;
    final pl = m.createPlaylist(name, tracks: tracks);
    toast(context, 'Added to ${pl.title}');
  } else if (picked is TrackList) {
    var n = 0;
    for (final t in tracks) {
      if (m.addToPlaylist(picked, t)) n++;
    }
    toast(context, n == 0 ? 'Already in ${picked.title}' : 'Added to ${picked.title}');
  }
}

class _DialogRow extends StatelessWidget {
  const _DialogRow({required this.label, required this.onTap, this.icon, this.list});
  final String label;
  final VoidCallback onTap;
  final IconData? icon;
  final TrackList? list;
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
            list == null
                ? Container(width: 40, height: 40, decoration: BoxDecoration(color: p.raised, borderRadius: BorderRadius.circular(4)), child: Icon(icon, color: p.ink))
                : ListArt(list: list!, size: 40, radius: 4),
            const SizedBox(width: Gap.md),
            Expanded(child: Text(label, style: InkType.label(p.ink), overflow: TextOverflow.ellipsis)),
          ]),
        ),
      ),
    );
  }
}

/// Asks for a name (new or renamed playlist). Null if cancelled.
Future<String?> askName(BuildContext context, {required String title, String initial = '', String action = 'Save', String? hint}) {
  final c = TextEditingController(text: initial)..selection = TextSelection(baseOffset: 0, extentOffset: initial.length);
  return showDialog<String>(
    context: context,
    barrierColor: Colors.black.withValues(alpha: .6),
    builder: (context) {
      final p = context.ink;
      return Dialog(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(26, 24, 26, 20),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: InkType.heading(p.ink, size: 20)),
              const SizedBox(height: Gap.lg),
              InkTextField(controller: c, hint: hint, autofocus: true, onSubmitted: (v) => Navigator.of(context).pop(v)),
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

/// Edits a playlist's name and description.
Future<void> editDetails(BuildContext context, TrackList l) async {
  final name = TextEditingController(text: l.title);
  final desc = TextEditingController(text: l.description);
  final ok = await showDialog<bool>(
    context: context,
    barrierColor: Colors.black.withValues(alpha: .6),
    builder: (context) {
      final p = context.ink;
      return Dialog(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(26, 24, 26, 20),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Edit details', style: InkType.heading(p.ink, size: 22).copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(height: Gap.lg),
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                ListArt(list: l, size: 150),
                const SizedBox(width: Gap.lg),
                Expanded(
                  child: Column(children: [
                    InkTextField(controller: name, hint: 'Name', autofocus: true),
                    const SizedBox(height: Gap.md),
                    TextField(
                      controller: desc,
                      maxLines: 4,
                      style: InkType.label(p.ink),
                      decoration: InputDecoration(
                        hintText: 'Add an optional description',
                        hintStyle: InkType.label(p.inkFaint),
                        filled: true,
                        fillColor: p.surface.withValues(alpha: .8),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: p.hairline)),
                      ),
                    ),
                  ]),
                ),
              ]),
              const SizedBox(height: 22),
              Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                InkButton(label: 'Cancel', style: InkButtonStyle.ghost, onPressed: () => Navigator.of(context).pop(false)),
                const SizedBox(width: Gap.sm),
                InkButton(label: 'Save', style: InkButtonStyle.primary, onPressed: () => Navigator.of(context).pop(true)),
              ]),
            ]),
          ),
        ),
      );
    },
  );
  if (ok == true) App.music.editPlaylist(l, name: name.text, description: desc.text);
}

/// Pick a sleep timer.
Future<void> sleepTimerMenu(BuildContext context, Offset at) async {
  final m = App.music;
  const options = [5, 10, 15, 30, 45, 60];
  final r = await showMenu<int>(
    context: context,
    position: RelativeRect.fromLTRB(at.dx, at.dy, at.dx, at.dy),
    items: [
      PopupMenuItem(
        enabled: false,
        height: 32,
        child: Text(m.sleepAt != null ? 'Stops at ${TimeOfDay.fromDateTime(m.sleepAt!).format(context)}' : (m.sleepAfterSong ? 'Stops after this song' : 'Sleep timer')),
      ),
      for (final o in options) PopupMenuItem(value: o, height: 38, child: Text(o == 60 ? '1 hour' : '$o minutes')),
      const PopupMenuItem(value: -1, height: 38, child: Text('End of song')),
      if (m.sleepSet) const PopupMenuItem(value: 0, height: 38, child: Text('Turn off timer')),
    ],
  );
  if (r == null) return;
  if (r == 0) {
    m.setSleepTimer(null);
  } else if (r == -1) {
    m.setSleepTimer(null, endOfSong: true);
  } else {
    m.setSleepTimer(Duration(minutes: r));
  }
  if (context.mounted) toast(context, r == 0 ? 'Sleep timer off' : (r == -1 ? 'Music stops after this song' : 'Music stops in ${r == 60 ? '1 hour' : '$r minutes'}'));
}
