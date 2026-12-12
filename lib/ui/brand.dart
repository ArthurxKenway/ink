import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../theme/ink_theme.dart';

/// Ink's two signature marks.
///
/// * [SealMark]: a square vermilion hanko stamped with 印 ("in": seal, print, mark).
///   It stands for "yours": the logo, things kept in the library, the current place.
/// * [Enso]: a single brush circle. It stands for "in progress" or "nothing here yet":
///   loading, empty shelves, the end of a chapter.
///
/// Both are drawn, not icons, so they keep the slightly uneven edge of something
/// made by hand.

/// A small carved seal. [size] is the outer edge in logical pixels.
class SealMark extends StatelessWidget {
  const SealMark({super.key, this.size = 16, this.color, this.glyph = '印'});
  final double size;
  final Color? color;
  final String glyph;

  @override
  Widget build(BuildContext context) {
    final c = color ?? context.ink.seal;
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _SealPainter(c),
        child: Center(
          child: Padding(
            padding: EdgeInsets.only(top: size * .04),
            child: Text(
              glyph,
              textScaler: TextScaler.noScaling,
              style: TextStyle(
                fontFamily: 'Yu Mincho',
                fontFamilyFallback: const ['MS Mincho', 'Noto Serif JP', 'Noto Serif CJK JP', 'SimSun', 'serif'],
                fontSize: size * .66,
                height: 1,
                fontWeight: FontWeight.w700,
                color: Colors.white.withValues(alpha: .94),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SealPainter extends CustomPainter {
  _SealPainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    // A rounded square whose edges wobble a little, like stamped ink.
    final w = size.width, h = size.height;
    final r = w * .14;
    final path = Path();
    const steps = 9;
    double j(int i, int side) => (math.sin(i * 2.3 + side * 1.7) * .5 + math.sin(i * 5.1 + side) * .5) * w * .018;
    path.moveTo(r, 0);
    for (var i = 1; i <= steps; i++) {
      path.lineTo(r + (w - 2 * r) * i / steps, j(i, 0));
    }
    path.quadraticBezierTo(w, 0, w, r);
    for (var i = 1; i <= steps; i++) {
      path.lineTo(w + j(i, 1), r + (h - 2 * r) * i / steps);
    }
    path.quadraticBezierTo(w, h, w - r, h);
    for (var i = 1; i <= steps; i++) {
      path.lineTo(w - r - (w - 2 * r) * i / steps, h + j(i, 2));
    }
    path.quadraticBezierTo(0, h, 0, h - r);
    for (var i = 1; i <= steps; i++) {
      path.lineTo(j(i, 3), h - r - (h - 2 * r) * i / steps);
    }
    path.quadraticBezierTo(0, 0, r, 0);
    canvas.drawPath(path, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_SealPainter old) => old.color != color;
}

/// A brush-drawn circle. [progress] 0..1 draws it from the first touch of the
/// brush to the lift; 1 is the finished stroke.
class Enso extends StatelessWidget {
  const Enso({super.key, this.size = 56, this.color, this.progress = 1, this.weight = 1});
  final double size;
  final Color? color;
  final double progress;

  /// Multiplies the stroke width.
  final double weight;

  @override
  Widget build(BuildContext context) => SizedBox(
        width: size,
        height: size,
        child: CustomPaint(painter: _EnsoPainter(color ?? context.ink.ink, progress, weight)),
      );
}

class _EnsoPainter extends CustomPainter {
  _EnsoPainter(this.color, this.progress, this.weight);
  final Color color;
  final double progress;
  final double weight;

  // The stroke starts at about 8 o'clock and runs clockwise, leaving a gap.
  static const _start = math.pi * .78;
  static const _sweep = math.pi * 1.86;

  @override
  void paint(Canvas canvas, Size size) {
    if (progress <= 0) return;
    final c = size.center(Offset.zero);
    final base = size.shortestSide / 2;
    final maxW = size.shortestSide * .15 * weight;
    final n = (90 * progress).ceil().clamp(2, 90);
    final outer = <Offset>[], inner = <Offset>[];
    for (var i = 0; i <= n; i++) {
      final t = i / 90; // position along the whole stroke
      final a = _start + _sweep * t;
      // Pressure: the brush lands hard, eases through the middle, and lifts to a dry tail.
      final land = t < .05 ? .7 + t / .05 * .3 : 1.0;
      final lift = t > .55 ? 1 - math.pow((t - .55) / .45, 1.6) * .9 : 1.0;
      final pulse = 1 + math.sin(t * 23 + .6) * .07 + math.sin(t * 9) * .05;
      final pressure = land * lift * pulse * (t < .3 ? 1 : .86 + .14 * math.cos((t - .3) * 6));
      final wob = math.sin(t * 17) * .012 + math.sin(t * 7 + 1) * .018;
      final rad = base - maxW * .7 + base * wob;
      final half = maxW * pressure / 2;
      final dir = Offset(math.cos(a), math.sin(a));
      outer.add(c + dir * (rad + half));
      inner.add(c + dir * (rad - half));
    }
    final path = Path()..moveTo(outer.first.dx, outer.first.dy);
    for (final p in outer.skip(1)) {
      path.lineTo(p.dx, p.dy);
    }
    for (final p in inner.reversed) {
      path.lineTo(p.dx, p.dy);
    }
    path.close();
    canvas.drawPath(path, Paint()..color = color..isAntiAlias = true);

    // Dry-brush streaks near the tail, where the ink runs out.
    if (progress > .75) {
      final streak = Paint()
        ..color = color.withValues(alpha: color.a * .35)
        ..style = PaintingStyle.stroke
        ..strokeWidth = maxW * .12
        ..strokeCap = StrokeCap.round;
      final tailFrom = _start + _sweep * .74;
      final tailTo = _start + _sweep * (.74 + .24 * ((progress - .75) / .25));
      for (final off in [-.28, .3]) {
        canvas.drawArc(Rect.fromCircle(center: c, radius: base - maxW * .7 + maxW * off), tailFrom, tailTo - tailFrom, false, streak);
      }
    }
  }

  @override
  bool shouldRepaint(_EnsoPainter old) => old.progress != progress || old.color != color || old.weight != weight;
}

/// Loading indicator: the ensō is drawn, held, then fades and is drawn again.
class EnsoSpinner extends StatefulWidget {
  const EnsoSpinner({super.key, this.size = 36, this.color, this.label});
  final double size;
  final Color? color;
  final String? label;

  @override
  State<EnsoSpinner> createState() => _EnsoSpinnerState();
}

class _EnsoSpinnerState extends State<EnsoSpinner> with SingleTickerProviderStateMixin {
  late final AnimationController _a = AnimationController(vsync: this, duration: const Duration(milliseconds: 1700))..repeat();

  @override
  void dispose() {
    _a.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    final color = widget.color ?? p.ink;
    final spinner = AnimatedBuilder(
      animation: _a,
      builder: (context, _) {
        final v = _a.value;
        final draw = Curves.easeInOutCubic.transform((v / .62).clamp(0, 1));
        final fade = v < .78 ? 1.0 : 1 - (v - .78) / .22;
        return Opacity(
          opacity: fade.clamp(0, 1),
          child: Enso(size: widget.size, color: color.withValues(alpha: .85), progress: draw),
        );
      },
    );
    if (widget.label == null) return spinner;
    return Column(mainAxisSize: MainAxisSize.min, children: [
      spinner,
      const SizedBox(height: Gap.lg),
      Text(widget.label!, textAlign: TextAlign.center, style: InkType.caption(p.inkMuted)),
    ]);
  }
}


// ─────────────────────────────────────────────────────────────────────────────
// The painted layer: brush strokes, gold leaf, the canvas itself.
// ─────────────────────────────────────────────────────────────────────────────

/// One horizontal stroke of paint: a ragged, bristled start, a body that swells
/// and thins with pressure, and a tail that lifts to a point. Laid behind a
/// selected word, under an active tab, beneath a primary action.
///
/// The current look may swap the brush for its own mark (a capsule, a slanted
/// sticker, a cut plate...): see [markPainter].
///
/// The same [seed] always paints the same stroke, so a word keeps its own mark.
/// [progress] 0..1 draws it left to right.
class BrushStroke extends StatelessWidget {
  const BrushStroke({super.key, this.color, this.seed = 1, this.progress = 1, this.child, this.dry = 1, this.tilt = -.012});
  final Color? color;
  final int seed;
  final double progress;
  final Widget? child;

  /// How much dry-brush texture shows through (0 = solid).
  final double dry;

  /// Rise across the stroke, as a fraction of its width.
  final double tilt;

  @override
  Widget build(BuildContext context) => CustomPaint(
        painter: markPainter(color: color ?? context.ink.stroke, seed: seed, progress: progress, dry: dry, tilt: tilt),
        child: child,
      );
}

/// The painter for a selection mark in the current look.
CustomPainter markPainter({required Color color, int seed = 1, double progress = 1, double dry = 1, double tilt = -.012, InkLook? look}) {
  look ??= InkType.look;
  final style = look.mark;
  if (style == MarkStyle.brush) return BrushPainter(color: color, seed: seed, progress: progress, dry: dry, tilt: tilt);
  return _MarkPainter(style, color, progress, look.palette.seal);
}

class _MarkPainter extends CustomPainter {
  _MarkPainter(this.style, this.color, this.progress, this.accent);
  final MarkStyle style;
  final Color color;
  final double progress;
  final Color accent;

  @override
  void paint(Canvas canvas, Size size) {
    if (progress <= 0 || size.isEmpty) return;
    final w = size.width, h = size.height;
    final reveal = Curves.easeOutCubic.transform(progress.clamp(0, 1));
    final fill = Paint()..color = color..isAntiAlias = true;
    switch (style) {
      case MarkStyle.pill:
        // Grows from its centre, like a capsule settling into place.
        final grow = .86 + .14 * reveal;
        final r = Rect.fromCenter(center: size.center(Offset.zero), width: w * grow, height: h * (.9 + .1 * reveal));
        fill.color = color.withValues(alpha: color.a * reveal);
        canvas.drawRRect(RRect.fromRectAndRadius(r, Radius.circular(r.height / 2)), fill);
      case MarkStyle.slant:
        final k = math.min(h * .34, 10.0);
        final right = w * reveal;
        canvas.drawPath(
            Path()
              ..moveTo(-k * .4, h)
              ..lineTo(k * .6, 0)
              ..lineTo(math.max(k * .6, right + k * .4), 0)
              ..lineTo(math.max(-k * .4, right - k * .6), h)
              ..close(),
            fill);
      case MarkStyle.bracket:
        final c = math.min(h * .32, 9.0);
        final right = w * reveal;
        canvas.save();
        canvas.clipRect(Rect.fromLTWH(0, -2, right, h + 4));
        canvas.drawPath(
            Path()
              ..moveTo(c, 0)
              ..lineTo(w, 0)
              ..lineTo(w, h - c)
              ..lineTo(w - c, h)
              ..lineTo(0, h)
              ..lineTo(0, c)
              ..close(),
            fill);
        // A notch of the second colour at the leading edge.
        canvas.drawRect(Rect.fromLTWH(-5, h * .2, 2.4, h * .6), Paint()..color = accent.withValues(alpha: color.a));
        canvas.restore();
      case MarkStyle.glow:
        final right = w * (.3 + .7 * reveal);
        canvas.drawRect(
            Rect.fromLTWH(0, 0, right, h),
            Paint()
              ..shader = ui.Gradient.linear(Offset.zero, Offset(right, 0),
                  [color.withValues(alpha: color.a * .95), color.withValues(alpha: color.a * .55), color.withValues(alpha: 0)], [0, .55, 1]));
        // A bright edge at the left and a hairline along the bottom.
        canvas.drawRect(Rect.fromLTWH(0, 0, 2, h), Paint()..color = Color.lerp(color, Colors.white, .35)!.withValues(alpha: color.a));
        canvas.drawRect(
            Rect.fromLTWH(0, h - 1, right, 1),
            Paint()
              ..shader = ui.Gradient.linear(Offset.zero, Offset(right, 0),
                  [Color.lerp(color, Colors.white, .3)!.withValues(alpha: color.a * .9), color.withValues(alpha: 0)]));
      case MarkStyle.frame:
        fill.color = color.withValues(alpha: color.a * reveal);
        canvas.drawRect(Offset.zero & size, fill);
        final t = Paint()
          ..color = color.withValues(alpha: color.a * reveal * .9)
          ..strokeWidth = 1
          ..style = PaintingStyle.stroke;
        final o = 3.5 + 2 * (1 - reveal);
        const l = 5.0;
        final r = Rect.fromLTRB(-o, -o, w + o, h + o);
        for (final (c, dx, dy) in [(r.topLeft, 1.0, 1.0), (r.topRight, -1.0, 1.0), (r.bottomLeft, 1.0, -1.0), (r.bottomRight, -1.0, -1.0)]) {
          canvas.drawPath(Path()..moveTo(c.dx + dx * l, c.dy)..lineTo(c.dx, c.dy)..lineTo(c.dx, c.dy + dy * l), t);
        }
      case MarkStyle.brush:
        break;
    }
  }

  @override
  bool shouldRepaint(_MarkPainter o) => o.style != style || o.color != color || o.progress != progress || o.accent != accent;
}

class BrushPainter extends CustomPainter {
  BrushPainter({required this.color, this.seed = 1, this.progress = 1, this.dry = 1, this.tilt = -.012});
  final Color color;
  final int seed;
  final double progress;
  final double dry;
  final double tilt;

  @override
  void paint(Canvas canvas, Size size) {
    if (progress <= 0 || size.isEmpty) return;
    final w = size.width, h = size.height;
    final r = math.Random(seed * 7919 + 13);
    double n() => r.nextDouble() * 2 - 1;

    // Smooth value noise along each edge, so no two strokes share a silhouette
    // but no edge looks like a saw.
    List<double> knots(int k) => [for (var i = 0; i <= k; i++) n()];
    double smooth(List<double> ks, double t) {
      final x = t * (ks.length - 1);
      final i = x.floor().clamp(0, ks.length - 2);
      final f = x - i;
      final e = (1 - math.cos(f * math.pi)) / 2;
      return ks[i] * (1 - e) + ks[i + 1] * e;
    }

    final topK = knots(7), botK = knots(7), fineT = knots(40), fineB = knots(40), midK = knots(3);
    final steps = (w / 4).clamp(24, 120).round();
    final top = <Offset>[], bottom = <Offset>[];
    for (var i = 0; i <= steps; i++) {
      final t = i / steps;
      // Pressure: lands blunt, swells a little, thins toward the lift.
      final land = t < .04 ? .8 + t / .04 * .2 : 1.0;
      final lift = t > .78 ? math.max(.1, 1 - math.pow((t - .78) / .22, 1.7) * .9) : 1.0;
      final half = h / 2 * land * lift * (1 + smooth(midK, t) * .05);
      final cy = h / 2 + smooth(midK, 1 - t) * h * .05 + tilt * w * (t - .5);
      top.add(Offset(t * w, cy - half + smooth(topK, t) * h * .07 + smooth(fineT, t) * h * .025));
      bottom.add(Offset(t * w, cy + half + smooth(botK, t) * h * .07 + smooth(fineB, t) * h * .025));
    }
    final path = Path()..moveTo(top.first.dx, top.first.dy);
    for (final p in top.skip(1)) {
      path.lineTo(p.dx, p.dy);
    }
    // The tail ends in a small flick.
    path.lineTo(w + h * .12, (top.last.dy + bottom.last.dy) / 2 - h * .06);
    for (final p in bottom.reversed) {
      path.lineTo(p.dx, p.dy);
    }
    // The start is ragged where the bristles first touched.
    const splits = 6;
    for (var i = 1; i < splits; i++) {
      final y = bottom.first.dy + (top.first.dy - bottom.first.dy) * i / splits;
      path.lineTo(-h * .04 + r.nextDouble() * h * .16, y);
    }
    path.close();

    canvas.save();
    canvas.clipRect(Rect.fromLTWH(-h, -h, (w + h * 1.4) * progress + h, h * 3));
    canvas.saveLayer(Rect.fromLTWH(-h, -h, w + h * 3, h * 3), Paint());
    canvas.drawPath(path, Paint()..color = color);

    // Dry brush: fine gaps where the bristles ran out of paint. They keep to the
    // edges of the stroke and its tail, so a word laid on it stays clean.
    if (dry > 0) {
      final gap = Paint()
        ..blendMode = BlendMode.dstOut
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round;
      final lines = (h / 4).clamp(3, 10).round();
      for (var i = 0; i < lines; i++) {
        final edge = r.nextBool();
        final band = edge ? (.1 + r.nextDouble() * .16) : (.74 + r.nextDouble() * .16);
        final y = h * band;
        final from = w * (.5 + r.nextDouble() * .38);
        final to = math.min(w * 1.05, from + w * (.12 + r.nextDouble() * .35));
        gap
          ..strokeWidth = .5 + r.nextDouble() * math.min(1.6, h * .035)
          ..color = Color.fromRGBO(0, 0, 0, (.35 + r.nextDouble() * .5) * dry);
        canvas.drawLine(Offset(from, y), Offset(to, y + tilt * (to - from)), gap);
      }
      // The tail breaks into a few bristle lines.
      for (var i = 0; i < 3; i++) {
        final y = h * (.3 + i * .2 + r.nextDouble() * .06);
        gap
          ..strokeWidth = .6 + r.nextDouble() * .8
          ..color = Color.fromRGBO(0, 0, 0, .7 * dry);
        canvas.drawLine(Offset(w * (.86 + r.nextDouble() * .06), y), Offset(w * 1.1, y), gap);
      }
    }
    canvas.restore();
    canvas.restore();
  }

  @override
  bool shouldRepaint(BrushPainter o) => o.color != color || o.seed != seed || o.progress != progress || o.dry != dry || o.tilt != tilt;
}

/// A stroke that paints itself in when [on] becomes true and fades when false.
class AnimatedBrush extends StatelessWidget {
  const AnimatedBrush({super.key, required this.on, this.color, this.seed = 1, this.child, this.duration = const Duration(milliseconds: 340), this.dry = 1});
  final bool on;
  final Color? color;
  final int seed;
  final Widget? child;
  final Duration duration;
  final double dry;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
        tween: Tween(end: on ? 1 : 0),
        duration: duration,
        curve: on ? Curves.easeOutCubic : Curves.easeIn,
        builder: (context, v, c) => CustomPaint(
          painter: v <= 0
              ? null
              : markPainter(
                  color: (color ?? context.ink.stroke).withValues(alpha: (color ?? context.ink.stroke).a * (on ? 1 : v)),
                  seed: seed,
                  progress: on ? v : 1,
                  dry: dry,
                ),
          child: c,
        ),
        child: child,
      );
}

/// A section rule in the current look's manner: gold leaf with a lozenge (Ink),
/// a hairline (Clarity), a star, a notch, segments, an open diamond.
class Flourish extends StatelessWidget {
  const Flourish({super.key, this.width, this.color, this.centered = true, this.look});
  final double? width;
  final Color? color;

  /// Draw in this look's manner rather than the current one (theme previews).
  final InkLook? look;

  /// false: the ornament sits at the left and the rule runs off to the right.
  final bool centered;

  @override
  Widget build(BuildContext context) => SizedBox(
        width: width ?? double.infinity,
        height: 9,
        child: CustomPaint(painter: _FlourishPainter(color ?? context.ink.gold, centered, (look ?? InkType.look).rule)),
      );
}

class _FlourishPainter extends CustomPainter {
  _FlourishPainter(this.color, this.centered, this.style);
  final Color color;
  final bool centered;
  final RuleStyle style;

  @override
  void paint(Canvas canvas, Size size) {
    final cy = size.height / 2;
    final cx = centered ? size.width / 2 : 5.0;
    final fill = Paint()..color = color.withValues(alpha: .85);

    // The line itself: faded at its ends, broken around the ornament.
    void line(double gap, {double alpha = .55, double weight = .8}) {
      final p = Paint()..strokeWidth = weight;
      if (centered) {
        p.shader = ui.Gradient.linear(Offset(0, cy), Offset(size.width, cy),
            [color.withValues(alpha: 0), color.withValues(alpha: alpha), color.withValues(alpha: alpha), color.withValues(alpha: 0)], [0, .4, .6, 1]);
        if (gap > 0) canvas.drawLine(Offset(0, cy), Offset(cx - gap, cy), p);
        canvas.drawLine(Offset(gap > 0 ? cx + gap : 0, cy), Offset(size.width, cy), p);
      } else {
        p.shader = ui.Gradient.linear(Offset(cx, cy), Offset(size.width, cy), [color.withValues(alpha: alpha * .9), color.withValues(alpha: 0)]);
        canvas.drawLine(Offset(gap > 0 ? cx + gap : 0, cy), Offset(size.width, cy), p);
      }
    }

    switch (style) {
      case RuleStyle.flourish:
        line(9);
        canvas.drawPath(
            Path()
              ..moveTo(cx, cy - 3.6)
              ..lineTo(cx + 3.6, cy)
              ..lineTo(cx, cy + 3.6)
              ..lineTo(cx - 3.6, cy)
              ..close(),
            fill);
        canvas.drawCircle(Offset(cx - 6.5, cy), .9, fill);
        canvas.drawCircle(Offset(cx + 6.5, cy), .9, fill);
      case RuleStyle.plain:
        final p = Paint()..color = color.withValues(alpha: .45)..strokeWidth = 1;
        canvas.drawLine(Offset(0, cy), Offset(size.width, cy), p);
      case RuleStyle.star:
        line(11, alpha: .5);
        // A four-point star with a little shine either side.
        const a = 4.6, b = 1.2;
        canvas.drawPath(
            Path()
              ..moveTo(cx, cy - a)
              ..quadraticBezierTo(cx + b * .4, cy - b * .4, cx + a, cy)
              ..quadraticBezierTo(cx + b * .4, cy + b * .4, cx, cy + a)
              ..quadraticBezierTo(cx - b * .4, cy + b * .4, cx - a, cy)
              ..quadraticBezierTo(cx - b * .4, cy - b * .4, cx, cy - a)
              ..close(),
            Paint()..color = color);
        for (final d in [-8.0, 8.0]) {
          canvas.drawCircle(Offset(cx + d, cy), 1.1, fill);
        }
      case RuleStyle.notch:
        line(12, alpha: .5);
        // Two short blades meeting at a point, like a sword guard.
        final p = Paint()..color = color.withValues(alpha: .9);
        canvas.drawPath(Path()..moveTo(cx - 10, cy - .7)..lineTo(cx - 2, cy)..lineTo(cx - 10, cy + .7)..close(), p);
        canvas.drawPath(Path()..moveTo(cx + 10, cy - .7)..lineTo(cx + 2, cy)..lineTo(cx + 10, cy + .7)..close(), p);
        canvas.drawRect(Rect.fromCenter(center: Offset(cx, cy), width: 1.6, height: 7), p);
      case RuleStyle.segments:
        // A thick lead block, a run of ticks, then a thin line off to the edge.
        final p = Paint()..color = color.withValues(alpha: .9);
        final x0 = centered ? cx - 24 : 0.0;
        canvas.drawRect(Rect.fromLTWH(x0, cy - 1.5, 14, 3), p);
        for (var i = 0; i < 4; i++) {
          canvas.drawRect(Rect.fromLTWH(x0 + 18 + i * 5, cy - 1.5, 2, 3), Paint()..color = color.withValues(alpha: .6 - i * .1));
        }
        final lp = Paint()..color = color.withValues(alpha: .28)..strokeWidth = 1;
        canvas.drawLine(Offset(x0 + 40, cy), Offset(centered ? size.width - (x0 + 40) + x0 : size.width, cy), lp);
        if (centered) canvas.drawLine(Offset(0, cy), Offset(x0 - 4, cy), lp);
      case RuleStyle.diamond:
        line(8, alpha: .4, weight: .7);
        final p = Paint()
          ..color = color.withValues(alpha: .9)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1;
        canvas.drawPath(
            Path()
              ..moveTo(cx, cy - 4)
              ..lineTo(cx + 4, cy)
              ..lineTo(cx, cy + 4)
              ..lineTo(cx - 4, cy)
              ..close(),
            p);
        canvas.drawCircle(Offset(cx, cy), 1, fill);
    }
  }

  @override
  bool shouldRepaint(_FlourishPainter o) => o.color != color || o.centered != centered || o.style != style;
}

/// What a framed picture gets around it when hovered or chosen, in the current
/// look's manner: gilded corner brackets, a rounded outline, a cut-cornered edge,
/// fine ticks. Draws outside the child by [inset].
class FrameCorners extends StatelessWidget {
  const FrameCorners({super.key, required this.child, this.visible = true, this.color, this.inset = 5, this.length = 12});
  final Widget child;
  final bool visible;
  final Color? color;
  final double inset, length;

  @override
  Widget build(BuildContext context) {
    final look = InkType.look;
    if (look.frame == FrameStyle.none) return child;
    final base = look.frame == FrameStyle.rounded || look.frame == FrameStyle.cut ? context.ink.seal : (color ?? context.ink.gold);
    return TweenAnimationBuilder<double>(
      tween: Tween(end: visible ? 1 : 0),
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      builder: (context, v, c) => CustomPaint(
        foregroundPainter: v == 0
            ? null
            : _CornersPainter(look.frame, base.withValues(alpha: base.a * v), inset * (1.6 - .6 * v), length * (.6 + .4 * v), look.radius),
        child: c,
      ),
      child: child,
    );
  }
}

class _CornersPainter extends CustomPainter {
  _CornersPainter(this.style, this.color, this.inset, this.length, this.radius);
  final FrameStyle style;
  final Color color;
  final double inset, length, radius;

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = color
      ..strokeWidth = 1
      ..style = PaintingStyle.stroke;
    switch (style) {
      case FrameStyle.rounded:
        final o = inset * .6;
        p.strokeWidth = 2;
        canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTRB(-o, -o, size.width + o, size.height + o), Radius.circular(radius + o)), p);
      case FrameStyle.cut:
        final o = inset * .7;
        final r = Rect.fromLTRB(-o, -o, size.width + o, size.height + o);
        const c = 12.0;
        p.strokeWidth = 1.5;
        canvas.drawPath(
            Path()
              ..moveTo(r.left + c, r.top)
              ..lineTo(r.right, r.top)
              ..lineTo(r.right, r.bottom - c)
              ..lineTo(r.right - c, r.bottom)
              ..lineTo(r.left, r.bottom)
              ..lineTo(r.left, r.top + c)
              ..close(),
            p);
        canvas.drawRect(Rect.fromLTWH(r.left + c + 4, r.top - 3, 18, 3), Paint()..color = color);
      case FrameStyle.ticks:
        final r = Rect.fromLTRB(-inset, -inset, size.width + inset, size.height + inset);
        canvas.drawRect(r, Paint()..color = color.withValues(alpha: color.a * .25)..style = PaintingStyle.stroke..strokeWidth = .8);
        final l = length * .6;
        p.strokeWidth = 1.4;
        for (final (c, dx, dy) in [(r.topLeft, 1.0, 1.0), (r.topRight, -1.0, 1.0), (r.bottomLeft, 1.0, -1.0), (r.bottomRight, -1.0, -1.0)]) {
          canvas.drawPath(Path()..moveTo(c.dx + dx * l, c.dy)..lineTo(c.dx, c.dy)..lineTo(c.dx, c.dy + dy * l), p);
        }
      case FrameStyle.corners:
        final r = Rect.fromLTRB(-inset, -inset, size.width + inset, size.height + inset);
        for (final (c, dx, dy) in [(r.topLeft, 1.0, 1.0), (r.topRight, -1.0, 1.0), (r.bottomLeft, 1.0, -1.0), (r.bottomRight, -1.0, -1.0)]) {
          canvas.drawPath(
              Path()
                ..moveTo(c.dx + dx * length, c.dy)
                ..lineTo(c.dx, c.dy)
                ..lineTo(c.dx, c.dy + dy * length),
              p);
          canvas.drawCircle(c + Offset(dx * 3, dy * 3), .9, Paint()..color = color);
        }
      case FrameStyle.none:
        break;
    }
  }

  @override
  bool shouldRepaint(_CornersPainter o) => o.color != color || o.inset != inset || o.length != length || o.style != style || o.radius != radius;
}

/// What the window is painted on, in the current look's manner: a primed canvas
/// by lamplight (Ink), plain grey (Clarity), a starry sky, halftone and hazard
/// stripes, weathered leather, a neon grid, ripples on still water.
class CanvasBackdrop extends StatefulWidget {
  const CanvasBackdrop({super.key, this.child, this.under});
  final Widget? child;

  /// Painted on the bare canvas, beneath the grain and the light.
  final Widget? under;

  @override
  State<CanvasBackdrop> createState() => _CanvasBackdropState();
}

class _CanvasBackdropState extends State<CanvasBackdrop> {
  // One small texture per look, rendered once off-screen and tiled.
  static final Map<String, Future<ui.Image?>> _tiles = {};
  ui.Image? _tile;
  String? _for;

  static Future<ui.Image?> _render(BackdropStyle style, bool dark, InkPalette p) {
    const s = 220.0;
    final rec = ui.PictureRecorder();
    final c = Canvas(rec);
    final r = math.Random(33);
    final lightC = dark ? const Color(0xFFFFF4DD) : const Color(0xFFFFFFFF);
    final darkC = dark ? const Color(0xFF000000) : const Color(0xFF5A4A30);
    switch (style) {
      case BackdropStyle.flat:
      case BackdropStyle.ripple:
        return Future.value(null);
      case BackdropStyle.canvas:
      case BackdropStyle.grunge:
        // Canvas weave: faint threads both ways.
        final weave = style == BackdropStyle.canvas ? 1.0 : .5;
        for (var i = 0; i < 70; i++) {
          final y = r.nextDouble() * s;
          c.drawLine(Offset(0, y), Offset(s, y + r.nextDouble() * 2 - 1),
              Paint()..color = (r.nextBool() ? lightC : darkC).withValues(alpha: (.012 + r.nextDouble() * .02) * weave)..strokeWidth = .7);
          final x = r.nextDouble() * s;
          c.drawLine(Offset(x, 0), Offset(x + r.nextDouble() * 2 - 1, s),
              Paint()..color = (r.nextBool() ? lightC : darkC).withValues(alpha: (.01 + r.nextDouble() * .016) * weave)..strokeWidth = .7);
        }
        // Grain and pigment specks; leather gets more of both.
        final grain = style == BackdropStyle.canvas ? 2600 : 4200;
        for (var i = 0; i < grain; i++) {
          c.drawRect(Rect.fromLTWH(r.nextDouble() * s, r.nextDouble() * s, 1, 1),
              Paint()..color = (r.nextBool() ? lightC : darkC).withValues(alpha: .025 + r.nextDouble() * .045));
        }
        // Soft mottling, as primer laid with a wide brush (or a scuffed hide).
        for (var i = 0; i < (style == BackdropStyle.canvas ? 16 : 28); i++) {
          // Drawn wrapped around the tile edges so the repeat leaves no seams.
          final o = Offset(r.nextDouble() * s, r.nextDouble() * s);
          final rad = 18 + r.nextDouble() * 40;
          final paint = Paint()
            ..color = (r.nextBool() ? lightC : darkC).withValues(alpha: style == BackdropStyle.canvas ? .012 : .016)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 18);
          for (final dx in [-s, 0.0, s]) {
            for (final dy in [-s, 0.0, s]) {
              c.drawCircle(o + Offset(dx, dy), rad, paint);
            }
          }
        }
        if (style == BackdropStyle.grunge) {
          // A few scratches.
          for (var i = 0; i < 7; i++) {
            final a = Offset(r.nextDouble() * s, r.nextDouble() * s);
            c.drawLine(a, a + Offset(r.nextDouble() * 40 - 20, r.nextDouble() * 12 - 6),
                Paint()..color = lightC.withValues(alpha: .018 + r.nextDouble() * .02)..strokeWidth = .6);
          }
        }
      case BackdropStyle.sky:
        // Stars: most faint pinpricks, a few brighter with a soft halo.
        const t = 300.0;
        for (var i = 0; i < 70; i++) {
          final o = Offset(r.nextDouble() * t, r.nextDouble() * t);
          final big = r.nextDouble() < .1;
          if (big) {
            c.drawCircle(o, 3.2, Paint()..color = p.stroke.withValues(alpha: .06)..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.5));
          }
          c.drawCircle(o, big ? 1.1 : .45 + r.nextDouble() * .5, Paint()..color = p.stroke.withValues(alpha: big ? .7 : .12 + r.nextDouble() * .3));
        }
        final pic = rec.endRecording();
        return pic.toImage(t.toInt(), t.toInt()).whenComplete(pic.dispose);
      case BackdropStyle.halftone:
        // A diagonal halftone grid; the gradient over it is painted per frame.
        const step = 11.0;
        const t = 22.0 * 10;
        for (var y = 0.0; y < t; y += step) {
          for (var x = (y / step).floor().isOdd ? step / 2 : 0.0; x < t; x += step) {
            c.drawCircle(Offset(x, y), 1.25, Paint()..color = const Color(0xFFFFFFFF).withValues(alpha: .045));
          }
        }
        final pic = rec.endRecording();
        return pic.toImage(t.toInt(), t.toInt()).whenComplete(pic.dispose);
      case BackdropStyle.grid:
        // A fine grid with a brighter line every fourth, and scanlines.
        const t = 160.0;
        for (var i = 0; i < 4; i++) {
          final a = i == 0 ? .07 : .028;
          final paint = Paint()..color = p.gold.withValues(alpha: a)..strokeWidth = 1;
          c.drawLine(Offset(i * 40.0 + .5, 0), Offset(i * 40.0 + .5, t), paint);
          c.drawLine(Offset(0, i * 40.0 + .5), Offset(t, i * 40.0 + .5), paint);
        }
        for (var y = 0.0; y < t; y += 4) {
          c.drawRect(Rect.fromLTWH(0, y, t, 1.5), Paint()..color = const Color(0xFF000000).withValues(alpha: .22));
        }
        c.drawRect(const Rect.fromLTWH(38, 38, 5, 5), Paint()..color = p.gold.withValues(alpha: .18));
        final pic = rec.endRecording();
        return pic.toImage(t.toInt(), t.toInt()).whenComplete(pic.dispose);
    }
    final pic = rec.endRecording();
    return pic.toImage(s.toInt(), s.toInt()).whenComplete(pic.dispose);
  }

  void _ensure(InkLook look) {
    final key = '${look.backdrop.name}/${look.id}';
    if (_for == key) return;
    _for = key;
    _tile = null;
    _tiles.putIfAbsent(key, () => _render(look.backdrop, look.dark, look.palette)).then((img) {
      if (mounted && _for == key) setState(() => _tile = img);
    });
  }

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    final look = InkType.look;
    _ensure(look);
    return Stack(fit: StackFit.expand, children: [
      RepaintBoundary(
        child: Stack(fit: StackFit.expand, children: [
          ColoredBox(color: p.canvas),
          if (look.ambient) ?widget.under,
          CustomPaint(painter: _CanvasPainter(p, _tile, look.backdrop)),
        ]),
      ),
      ?widget.child,
    ]);
  }
}

/// A look's backdrop without its texture, for theme previews.
class BackdropPreview extends StatelessWidget {
  const BackdropPreview(this.look, {super.key});
  final InkLook look;

  @override
  Widget build(BuildContext context) => CustomPaint(
        painter: _CanvasPainter(look.palette, null, look.backdrop, preview: true),
        child: const SizedBox.expand(),
      );
}

class _CanvasPainter extends CustomPainter {
  _CanvasPainter(this.p, this.tile, this.style, {this.preview = false});
  final InkPalette p;
  final ui.Image? tile;
  final BackdropStyle style;

  /// Drawn small: scale the fixed-size details (stripes, rings) down.
  final bool preview;

  void _tiled(Canvas canvas, Rect rect) {
    if (tile != null) {
      canvas.drawRect(rect, Paint()..shader = ImageShader(tile!, TileMode.repeated, TileMode.repeated, Matrix4.identity().storage));
    }
  }

  void _glow(Canvas canvas, Rect rect, Offset at, double radius, Color c, double a) => canvas.drawRect(
      rect, Paint()..shader = ui.Gradient.radial(at, radius, [c.withValues(alpha: a), c.withValues(alpha: 0)]));

  void _vignette(Canvas canvas, Size size, double a) => canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..shader = ui.Gradient.radial(size.center(Offset.zero), size.longestSide * .72,
            [Colors.transparent, Colors.black.withValues(alpha: a)], [.45, 1]));

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final dark = p.brightness == Brightness.dark;
    final w = size.width, h = size.height;
    switch (style) {
      case BackdropStyle.flat:
        break;
      case BackdropStyle.canvas:
        _tiled(canvas, rect);
        _glow(canvas, rect, Offset(w * .18, h * .02), size.longestSide * .75, p.gold, dark ? .075 : .10);
        _vignette(canvas, size, dark ? .5 : .16);
      case BackdropStyle.sky:
        // Deep at the zenith, warmer and lighter toward the horizon.
        canvas.drawRect(
            rect,
            Paint()
              ..shader = ui.Gradient.linear(Offset.zero, Offset(0, h), [
                Color.lerp(p.canvas, Colors.black, .35)!,
                p.canvas,
                Color.lerp(p.canvas, p.raised, .8)!,
              ], [0, .55, 1]));
        _tiled(canvas, Rect.fromLTWH(0, 0, w, h * .75));
        _glow(canvas, rect, Offset(w * .82, h * .08), size.longestSide * .5, p.gold, .10);
        _glow(canvas, rect, Offset(w * .3, h * 1.05), size.longestSide * .6, const Color(0xFF7B8BD6), .10);
      case BackdropStyle.halftone:
        _tiled(canvas, rect);
        // The dots fade out toward the left so the menu stays quiet.
        canvas.drawRect(
            rect,
            Paint()
              ..shader = ui.Gradient.linear(Offset.zero, Offset(w, 0), [p.canvas, p.canvas.withValues(alpha: .4), p.canvas.withValues(alpha: 0)], [0, .45, 1]));
        _glow(canvas, rect, Offset(w * 1.02, h * .02), size.longestSide * .45, p.gold, .10);
        // Hazard stripes in the lower right corner.
        final z = preview ? .4 : 1.0;
        canvas.save();
        canvas.clipPath(Path()
          ..moveTo(w, h - 150 * z)
          ..lineTo(w, h)
          ..lineTo(w - 150 * z, h)
          ..close());
        final stripe = Paint()..color = p.gold.withValues(alpha: .13);
        for (var i = 0; i < 12; i++) {
          final x = w - 160 * z + i * 28.0 * z;
          canvas.drawPath(
              Path()
                ..moveTo(x, h)
                ..lineTo(x + 14 * z, h)
                ..lineTo(x + 174 * z, h - 160 * z)
                ..lineTo(x + 160 * z, h - 160 * z)
                ..close(),
              stripe);
        }
        canvas.restore();
      case BackdropStyle.grunge:
        _tiled(canvas, rect);
        // Firelight from below, cold steel from above.
        _glow(canvas, rect, Offset(w * .62, h * 1.1), size.longestSide * .6, p.seal, .16);
        _glow(canvas, rect, Offset(w * .2, -h * .1), size.longestSide * .6, const Color(0xFF9AA6B2), .05);
        _vignette(canvas, size, .7);
      case BackdropStyle.grid:
        _tiled(canvas, rect);
        _glow(canvas, rect, Offset(w * .05, -h * .05), size.longestSide * .55, p.gold, .14);
        _glow(canvas, rect, Offset(w * 1.0, h * 1.05), size.longestSide * .45, p.seal, .09);
        _vignette(canvas, size, .55);
      case BackdropStyle.ripple:
        // Rings spreading on still water from the lower right, fine as wire.
        final c = Offset(w * .86, h * .9);
        for (var i = 1; i <= 14; i++) {
          final rad = (preview ? 14.0 : 46.0) * i * (1 + i * .05);
          canvas.drawCircle(
              c,
              rad,
              Paint()
                ..style = PaintingStyle.stroke
                ..strokeWidth = .8
                ..color = p.ink.withValues(alpha: (.07 - i * .004).clamp(.01, 1)));
        }
        _glow(canvas, rect, c, size.longestSide * .5, p.seal, .07);
        _glow(canvas, rect, Offset(w * .1, -h * .1), size.longestSide * .6, p.ink, .035);
        _vignette(canvas, size, .45);
    }
  }

  @override
  bool shouldRepaint(_CanvasPainter o) => o.p != p || o.tile != tile || o.style != style;
}

/// Ambient motes of gold and ash drifting slowly upward, like dust in lamplight.
/// Sparse by design; paints in its own layer and pauses when [enabled] is false.
class Embers extends StatefulWidget {
  const Embers({super.key, this.enabled = true, this.count = 26, this.color});
  final bool enabled;
  final int count;
  final Color? color;

  @override
  State<Embers> createState() => _EmbersState();
}

class _Mote {
  double x = 0, y = 0, vy = 0, sway = 0, phase = 0, size = 0, alpha = 0;
}

class _EmbersState extends State<Embers> {
  // A plain timer at ~20fps rather than a per-vsync ticker: motes this slow don't
  // need more, and the window stays idle between beats.
  Timer? _timer;
  final _clock = Stopwatch();
  final _r = math.Random(8);
  final _motes = <_Mote>[];
  final _time = ValueNotifier<double>(0);
  Duration _last = Duration.zero;

  @override
  void initState() {
    super.initState();
    for (var i = 0; i < widget.count; i++) {
      _motes.add(_spawn(_Mote(), anywhere: true));
    }
    if (widget.enabled) _start();
  }

  void _start() {
    _clock.start();
    _timer ??= Timer.periodic(const Duration(milliseconds: 50), (_) => _tick(_clock.elapsed));
  }

  void _stop() {
    _timer?.cancel();
    _timer = null;
    _clock.stop();
  }

  _Mote _spawn(_Mote m, {bool anywhere = false}) => m
    ..x = _r.nextDouble()
    ..y = anywhere ? _r.nextDouble() : 1.04
    ..vy = .006 + _r.nextDouble() * .014
    ..sway = .004 + _r.nextDouble() * .01
    ..phase = _r.nextDouble() * 6.28
    ..size = .6 + _r.nextDouble() * 1.7
    ..alpha = .08 + _r.nextDouble() * .3;

  void _tick(Duration t) {
    final dt = ((t - _last).inMicroseconds / 1e6).clamp(0, .1).toDouble();
    _last = t;
    for (final m in _motes) {
      m.y -= m.vy * dt;
      if (m.y < -.04) _spawn(m);
    }
    _time.value = t.inMicroseconds / 1e6;
  }

  @override
  void didUpdateWidget(Embers old) {
    super.didUpdateWidget(old);
    if (widget.enabled && _timer == null) {
      _last = _clock.elapsed;
      _start();
    } else if (!widget.enabled) {
      _stop();
    }
  }

  @override
  void dispose() {
    _stop();
    _time.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) return const SizedBox.expand();
    return IgnorePointer(
      child: RepaintBoundary(
        child: CustomPaint(
          size: Size.infinite,
          painter: _EmberPainter(_motes, _time, widget.color ?? context.ink.gold),
        ),
      ),
    );
  }
}

class _EmberPainter extends CustomPainter {
  _EmberPainter(this.motes, this.time, this.color) : super(repaint: time);
  final List<_Mote> motes;
  final ValueNotifier<double> time;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final t = time.value;
    final paint = Paint();
    for (final m in motes) {
      final x = (m.x + math.sin(t * .4 + m.phase) * m.sway) * size.width;
      final y = m.y * size.height;
      // Fade in from the bottom, out toward the top, and flicker a little.
      final edge = (math.min(m.y, 1 - m.y) * 6).clamp(0.0, 1.0);
      final flicker = .75 + .25 * math.sin(t * 1.7 + m.phase * 3);
      paint.color = color.withValues(alpha: m.alpha * edge * flicker);
      canvas.drawOval(Rect.fromCenter(center: Offset(x, y), width: m.size, height: m.size * 1.5), paint);
    }
  }

  @override
  bool shouldRepaint(_EmberPainter o) => o.color != color;
}

/// Reveals its child behind a ragged brush edge sweeping left to right.
/// [t] 0..1. Used for page and destination transitions.
class InkWipe extends StatelessWidget {
  const InkWipe({super.key, required this.t, required this.child, this.seed = 3});
  final double t;
  final Widget child;
  final int seed;

  @override
  Widget build(BuildContext context) {
    if (t >= 1) return child;
    return ClipPath(clipper: _WipeClipper(t, seed), child: child);
  }
}

class _WipeClipper extends CustomClipper<Path> {
  _WipeClipper(this.t, this.seed);
  final double t;
  final int seed;

  @override
  Path getClip(Size size) {
    // The edge is slanted and ragged; it starts fully off the left and finishes past the right.
    final feather = size.width * .22;
    final front = -feather + (size.width + feather * 2) * t;
    final path = Path()..moveTo(0, 0);
    const steps = 28;
    for (var i = 0; i <= steps; i++) {
      final y = size.height * i / steps;
      final rag = math.sin(i * 1.9 + seed) * 10 + math.sin(i * 4.7 + seed * 2) * 6;
      path.lineTo(front + (y / size.height - .5) * -feather * .6 + rag, y);
    }
    path
      ..lineTo(0, size.height)
      ..close();
    return path;
  }

  @override
  bool shouldReclip(_WipeClipper o) => o.t != t || o.seed != seed;
}
