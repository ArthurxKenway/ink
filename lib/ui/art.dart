import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../core/models.dart';
import '../core/services.dart';
import '../games/scan.dart';
import '../theme/ink_theme.dart';

/// A picture from a web address or a file on this PC.
ImageProvider? artProvider(String? src, {Map<String, String> headers = const {}}) {
  if (src == null || src.isEmpty) return null;
  if (src.startsWith('http://') || src.startsWith('https://')) {
    return NetworkImage(App.http.imageUrl(src, headers), headers: App.http.imageHeadersSupported && headers.isNotEmpty ? headers : null);
  }
  return localImage(src);
}

ImageProvider? entryArt(Entry e) => artProvider(e.cover, headers: e.coverHeaders);

/// Shows the first of [sources] that loads; a titled card when none does.
class ArtImage extends StatefulWidget {
  const ArtImage({super.key, required this.sources, this.title, this.fit = BoxFit.cover, this.alignment = Alignment.center, this.cacheWidth, this.fallback});
  final List<String?> sources;
  final String? title;
  final BoxFit fit;
  final Alignment alignment;
  final int? cacheWidth;
  final Widget? fallback;

  @override
  State<ArtImage> createState() => _ArtImageState();
}

class _ArtImageState extends State<ArtImage> {
  int _i = 0;
  late List<String> _srcs = _clean();

  List<String> _clean() => [for (final s in widget.sources) if (s != null && s.isNotEmpty) s];

  @override
  void didUpdateWidget(ArtImage old) {
    super.didUpdateWidget(old);
    final n = _clean();
    if (n.join('|') != _srcs.join('|')) {
      _srcs = n;
      _i = 0;
    }
  }

  @override
  Widget build(BuildContext context) {
    final fallback = widget.fallback ?? TitleCard(title: widget.title ?? '');
    while (_i < _srcs.length) {
      final prov = artProvider(_srcs[_i]);
      if (prov == null) {
        _i++;
        continue;
      }
      final idx = _i;
      return Image(
        key: ValueKey(_srcs[idx]),
        image: widget.cacheWidth == null ? prov : ResizeImage(prov, width: widget.cacheWidth, policy: ResizeImagePolicy.fit),
        fit: widget.fit,
        alignment: widget.alignment,
        gaplessPlayback: true,
        filterQuality: FilterQuality.medium,
        frameBuilder: (context, child, frame, sync) => sync
            ? child
            : AnimatedOpacity(opacity: frame == null ? 0 : 1, duration: const Duration(milliseconds: 220), child: frame == null ? const SizedBox.expand() : child),
        errorBuilder: (context, _, _) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && _i == idx) setState(() => _i++);
          });
          return const SizedBox.expand();
        },
      );
    }
    return fallback;
  }
}

/// A plain card with the name, for things without a picture.
class TitleCard extends StatelessWidget {
  const TitleCard({super.key, required this.title, this.icon});
  final String title;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    final hue = (title.hashCode % 360).abs().toDouble();
    final base = HSLColor.fromAHSL(1, hue, .35, .2).toColor();
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color.lerp(base, Colors.white, .08)!, Color.lerp(base, Colors.black, .4)!],
        ),
      ),
      padding: const EdgeInsets.all(14),
      alignment: Alignment.bottomLeft,
      child: Column(mainAxisAlignment: MainAxisAlignment.end, crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (icon != null) Icon(icon, color: Colors.white.withValues(alpha: .5), size: 26),
        if (icon != null) const SizedBox(height: 8),
        Flexible(
          child: Text(title,
              maxLines: 4,
              overflow: TextOverflow.ellipsis,
              style: InkType.heading(p.ink, size: 17).copyWith(fontWeight: FontWeight.w800, height: 1.15)),
        ),
      ]),
    );
  }
}

/// What the screen's backdrop shows: the picture of whatever you've settled on.
///
/// Changes are held back briefly, so sweeping the pointer or holding the D-pad across a
/// row doesn't flash every picture past; only where you stop shows.
class Spotlight {
  static final ValueNotifier<SpotlightArt?> source = ValueNotifier(null);
  static Timer? _pending;

  /// [wide]: landscape art drawn crisp across the top (a game's hero) rather than a soft blur.
  static void show(String? src, {Map<String, String> headers = const {}, bool wide = false, bool now = false}) {
    if (src == null || src.isEmpty) return;
    final next = SpotlightArt(src, headers: headers, wide: wide);
    _pending?.cancel();
    if (source.value == next) return;
    if (now) {
      source.value = next;
      return;
    }
    _pending = Timer(const Duration(milliseconds: 220), () => source.value = next);
  }

  static void entry(Entry e) => show(e.cover, headers: e.coverHeaders);

  /// Turns crisp hero art back into a soft wash (leaving Home for a page with its own content).
  static void soften() {
    _pending?.cancel();
    final v = source.value;
    if (v != null && v.wide) source.value = SpotlightArt(v.src, headers: v.headers);
  }
}

@immutable
class SpotlightArt {
  const SpotlightArt(this.src, {this.headers = const {}, this.wide = false});
  final String src;
  final Map<String, String> headers;
  final bool wide;

  @override
  bool operator ==(Object other) => other is SpotlightArt && other.src == src && other.wide == wide;
  @override
  int get hashCode => Object.hash(src, wide);
}

// A picture shrunk and blurred into soft colour: a cheap stand-in while big art loads.
class BlurArt extends StatelessWidget {
  const BlurArt({super.key, required this.sources, this.sigma = 18});
  final List<String?> sources;
  final double sigma;

  @override
  Widget build(BuildContext context) => ClipRect(
        child: ImageFiltered(
          imageFilter: ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma, tileMode: TileMode.clamp),
          child: ArtImage(sources: sources, cacheWidth: 48, fallback: const SizedBox()),
        ),
      );
}
