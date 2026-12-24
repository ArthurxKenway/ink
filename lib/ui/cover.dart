import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../core/models.dart';
import '../core/services.dart';
import '../theme/ink_theme.dart';
import 'art.dart';
import 'primitives.dart';

/// A cover image with a typographic fallback (never a grey box with a broken icon).
class CoverImage extends StatelessWidget {
  const CoverImage({super.key, required this.entry, this.radius = 1.5, this.soft = false, this.fade});
  final Entry entry;
  final double radius;

  /// Decode the picture tiny and stretch it smoothly: a blur that costs nothing
  /// per frame, for washes and backdrops.
  final bool soft;

  /// Draw the picture at this opacity by modulating its colour (no layer).
  final double? fade;

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    final url = entry.cover;
    final fallback = _Fallback(title: entry.title);
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(radius),
          border: soft ? null : Border.all(color: p.ink.withValues(alpha: .06)),
        ),
        child: url == null || url.isEmpty
            ? fallback
            : LayoutBuilder(builder: (context, box) => Image.network(
                App.http.imageUrl(url, entry.coverHeaders),
                headers: App.http.imageHeadersSupported && entry.coverHeaders.isNotEmpty ? entry.coverHeaders : null,
                fit: BoxFit.cover,
                gaplessPlayback: true,
                // Decoded at about the size it's shown, not the full picture: big
                // covers decoded whole make grids stutter and drop out of memory.
                cacheWidth: soft ? 24 : decodeWidth(box.maxWidth, MediaQuery.devicePixelRatioOf(context)),
                color: fade == null ? null : Colors.white.withValues(alpha: fade!),
                colorBlendMode: fade == null ? null : BlendMode.modulate,
                filterQuality: soft ? FilterQuality.high : FilterQuality.medium,
                frameBuilder: (context, child, frame, sync) => sync
                    ? child
                    : AnimatedOpacity(
                        opacity: frame == null ? 0 : 1,
                        duration: const Duration(milliseconds: 220),
                        child: frame == null ? fallback : child,
                      ),
                errorBuilder: (context, _, _) => fallback,
              )),
      ),
    );
  }
}

/// A decode width for a picture shown [shown] pixels wide, in steps so the same
/// cover at nearby sizes shares one decoded copy. Null when there's no limit.
int? decodeWidth(double shown, double dpr) {
  if (!shown.isFinite || shown <= 0) return null;
  const step = 160;
  final px = (shown * dpr).ceil();
  return ((px + step - 1) ~/ step * step).clamp(step, 1600);
}

class _Fallback extends StatelessWidget {
  const _Fallback({required this.title});
  final String title;

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    // A missing cover becomes a card in a stable colour per title, with the name on it.
    final hue = (title.hashCode % 360).abs().toDouble();
    final dark = p.brightness == Brightness.dark;
    final cloth = HSLColor.fromAHSL(1, hue, .32, dark ? .2 : .78).toColor();
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color.lerp(cloth, Colors.white, .05)!, Color.lerp(cloth, Colors.black, .25)!],
        ),
      ),
      // Too small for the title (a row in History): just its first letter.
      child: LayoutBuilder(builder: (context, box) => box.maxWidth < 80 ? Center(
        child: Text(title.isEmpty ? '?' : title.characters.first.toUpperCase(), style: InkType.heading(p.ink.withValues(alpha: .9), size: 20).copyWith(fontWeight: FontWeight.w800)),
      ) : Padding(
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          Text(
            title,
            maxLines: 4,
            overflow: TextOverflow.ellipsis,
            style: InkType.heading(p.ink.withValues(alpha: .9), size: 17).copyWith(fontWeight: FontWeight.w800, height: 1.15),
          ),
        ],
      ))),
    );
  }
}

/// Grid tile: cover, title, one line of metadata. Lifts slightly on hover.
class CoverTile extends StatelessWidget {
  const CoverTile({
    super.key,
    required this.entry,
    required this.onTap,
    this.subtitle,
    this.badge,
    this.progress,
    this.inLibrary = false,
    this.onSecondaryTap,
    this.selected = false,
    this.selecting = false,
    this.onSelect,
    this.fresh = 0,
  });

  final Entry entry;
  final VoidCallback onTap;
  final String? subtitle;
  final String? badge;
  final double? progress;
  final bool inLibrary;
  final void Function(Offset globalPosition)? onSecondaryTap;

  /// Multi-select: [selecting] means a click toggles instead of opening.
  final bool selected;
  final bool selecting;
  final VoidCallback? onSelect;

  /// New chapters/episodes found by the last update check.
  final int fresh;

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    return Hover(
      onTap: selecting && onSelect != null ? onSelect : onTap,
      onMenu: onSecondaryTap,
      zoom: true,
      ring: 8,
      onFocus: () => Spotlight.entry(entry),
      cursor: SystemMouseCursors.click,
      builder: (context, h) => GestureDetector(
        onTap: selecting && onSelect != null ? onSelect : onTap,
        onSecondaryTapUp: onSecondaryTap == null ? null : (d) => onSecondaryTap!(d.globalPosition),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Padding(
                padding: const EdgeInsets.all(6),
                child: AnimatedContainer(
                      duration: const Duration(milliseconds: 260),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(8),
                        border: selected ? Border.all(color: p.seal, width: 2.5) : null,
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: h ? .55 : .3),
                            blurRadius: h ? 30 : 12,
                            offset: Offset(0, h ? 14 : 5),
                          ),
                        ],
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: Stack(
                        fit: StackFit.expand,
                        children: [
                          CoverImage(entry: entry),
                          // Varnish: a soft sheen from the top, a little shadow at the foot.
                          IgnorePointer(
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.topCenter,
                                  end: Alignment.bottomCenter,
                                  colors: [Colors.white.withValues(alpha: h ? .07 : .03), Colors.transparent, Colors.black.withValues(alpha: .35)],
                                  stops: const [0, .45, 1],
                                ),
                              ),
                            ),
                          ),
                          if (selected) ColoredBox(color: p.seal.withValues(alpha: .16)),
                          if (fresh > 0)
                            Positioned(top: 8, right: 8, child: _Badge('+$fresh', color: p.seal))
                          else if (badge != null)
                            Positioned(top: 8, right: 8, child: _Badge(badge!, color: Colors.black.withValues(alpha: .7))),
                          // Titles already in your library.
                          if (inLibrary)
                            Positioned(
                              right: 8,
                              bottom: 8,
                              child: Container(
                                width: 26,
                                height: 26,
                                decoration: BoxDecoration(
                                  color: p.seal,
                                  shape: BoxShape.circle,
                                  boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: .4), blurRadius: 6)],
                                ),
                                child: const Icon(Icons.bookmark_rounded, size: 15, color: Colors.white),
                              ),
                            ),
                          if (onSelect != null && (selecting || h))
                            Positioned(
                              top: 7,
                              left: 7,
                              child: GestureDetector(
                                onTap: onSelect,
                                child: Tooltip(
                                  message: selected ? 'Deselect' : 'Select',
                                  child: Container(
                                    width: 20,
                                    height: 20,
                                    decoration: BoxDecoration(
                                      color: selected ? p.seal : Colors.black.withValues(alpha: .5),
                                      shape: BoxShape.circle,
                                      border: Border.all(color: selected ? p.seal : const Color(0xFFEDE5D3).withValues(alpha: .8), width: 1.2),
                                    ),
                                    child: selected ? const Icon(Icons.check_rounded, size: 13, color: Colors.white) : null,
                                  ),
                                ),
                              ),
                            ),
                          if (progress != null && progress! > 0)
                            Positioned(left: 8, right: inLibrary ? 40 : 8, bottom: 8, child: ProgressLine(progress!, height: 4, track: Colors.black54)),
                        ],
                      ),
                      ),
                    ),
              ),
            ),
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: Text(
                entry.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: InkType.title(h ? p.ink : p.ink.withValues(alpha: .88)).copyWith(fontSize: 14, height: 1.25),
              ),
            ),
            if (subtitle != null) ...[
              const SizedBox(height: 2),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: Text(subtitle!, maxLines: 1, overflow: TextOverflow.ellipsis, style: InkType.caption(p.inkFaint)),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// A small count on a cover's corner.
class _Badge extends StatelessWidget {
  const _Badge(this.text, {required this.color});
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(99)),
        child: Text(text, style: InkType.numeric(Colors.white, size: 12).copyWith(fontWeight: FontWeight.w700)),
      );
}

/// Responsive cover grid delegate: covers keep a 2:3 ratio plus room for two text lines.
SliverGridDelegate coverGridDelegate({double maxWidth = 176}) => SliverGridDelegateWithMaxCrossAxisExtent(
      maxCrossAxisExtent: maxWidth,
      mainAxisSpacing: 22,
      crossAxisSpacing: 16,
      childAspectRatio: .54,
    );


/// A cover reduced to colour and light: decoded tiny, stretched smoothly, and
/// painted in thin bands whose opacity falls away toward one edge. No masks or
/// layers, so it costs nothing to keep under an animating window.
class CoverWash extends StatefulWidget {
  const CoverWash({super.key, required this.entry, this.opacity = .4, this.fadeTo = Alignment.bottomCenter, this.alignment = Alignment.topCenter});
  final Entry entry;

  /// Opacity at the strong edge.
  final double opacity;

  /// The edge it fades out toward: bottomCenter or centerLeft.
  final Alignment fadeTo;
  final Alignment alignment;

  @override
  State<CoverWash> createState() => _CoverWashState();
}

class _CoverWashState extends State<CoverWash> {
  ImageStream? _stream;
  late final _listener = ImageStreamListener((info, _) {
    if (mounted) setState(() => _image = info.image);
  }, onError: (_, _) {});
  ui.Image? _image;
  String? _url;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _resolve();
  }

  @override
  void didUpdateWidget(CoverWash old) {
    super.didUpdateWidget(old);
    _resolve();
  }

  void _resolve() {
    final e = widget.entry;
    final url = e.cover;
    if (url == _url) return;
    _url = url;
    _stream?.removeListener(_listener);
    _image = null;
    if (url == null || url.isEmpty) return;
    final provider = ResizeImage(
      NetworkImage(App.http.imageUrl(url, e.coverHeaders), headers: App.http.imageHeadersSupported && e.coverHeaders.isNotEmpty ? e.coverHeaders : null),
      width: 24,
    );
    _stream = provider.resolve(createLocalImageConfiguration(context))..addListener(_listener);
  }

  @override
  void dispose() {
    _stream?.removeListener(_listener);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => IgnorePointer(
        child: CustomPaint(
          size: Size.infinite,
          painter: _image == null ? null : _WashPainter(_image!, widget.opacity, widget.fadeTo, widget.alignment),
        ),
      );
}

class _WashPainter extends CustomPainter {
  _WashPainter(this.image, this.opacity, this.fadeTo, this.alignment);
  final ui.Image image;
  final double opacity;
  final Alignment fadeTo;
  final Alignment alignment;

  @override
  void paint(Canvas canvas, Size size) {
    // Cover-fit the image into the box.
    final iw = image.width.toDouble(), ih = image.height.toDouble();
    final scale = (size.width / iw) > (size.height / ih) ? size.width / iw : size.height / ih;
    final dst = alignment.inscribe(Size(iw * scale, ih * scale), Offset.zero & size);
    final vertical = fadeTo.y > 0;
    const bands = 40;
    final paint = Paint()
      ..filterQuality = FilterQuality.high
      ..isAntiAlias = false;
    for (var i = 0; i < bands; i++) {
      final t0 = i / bands, t1 = (i + 1) / bands;
      // Strong at the far side, easing to nothing at [fadeTo].
      final pos = (t0 + t1) / 2;
      final strength = vertical ? 1 - pos : pos;
      final a = opacity * strength * strength * (3 - 2 * strength);
      if (a <= .002) continue;
      final band = vertical
          ? Rect.fromLTRB(0, (size.height * t0).roundToDouble(), size.width, (size.height * t1).roundToDouble())
          : Rect.fromLTRB((size.width * t0).roundToDouble(), 0, (size.width * t1).roundToDouble(), size.height);
      final src = Rect.fromLTRB(
        (band.left - dst.left) / scale,
        (band.top - dst.top) / scale,
        (band.right - dst.left) / scale,
        (band.bottom - dst.top) / scale,
      );
      paint.color = Color.fromRGBO(255, 255, 255, a);
      canvas.drawImageRect(image, src, band, paint);
    }
  }

  @override
  bool shouldRepaint(_WashPainter o) => o.image != image || o.opacity != opacity || o.fadeTo != fadeTo;
}
