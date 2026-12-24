import 'package:flutter/material.dart';

import 'looks.dart';

export 'looks.dart';

/// Ink's design tokens: a painted nocturne.
///
/// Ink is drawn as if on a dark, primed canvas by lamplight. Text is the colour of
/// bone, structure is drawn in thin gold leaf, and the only strong colour is the
/// vermilion of the seal. Selection is never a filled box: it is a stroke of pale
/// paint laid behind the word (see [BrushStroke]).
@immutable
class InkPalette extends ThemeExtension<InkPalette> {
  const InkPalette({
    required this.canvas,
    required this.surface,
    required this.raised,
    required this.hairline,
    required this.ink,
    required this.inkMuted,
    required this.inkFaint,
    required this.seal,
    required this.sealSoft,
    required this.danger,
    required this.gold,
    required this.stroke,
    required this.onStroke,
    required this.brightness,
  });

  /// The primed canvas behind everything.
  final Color canvas;

  /// Plates laid on the canvas: menus, dialogs, inputs.
  final Color surface;

  /// Hover washes and pressed plates.
  final Color raised;

  /// Dividers: faded gold leaf.
  final Color hairline;

  /// Primary text (bone by night, lamp-black by day).
  final Color ink;
  final Color inkMuted;
  final Color inkFaint;

  /// Vermilion: the seal, progress, what's new, the one thing to do next.
  final Color seal;
  final Color sealSoft;
  final Color danger;

  /// Gold leaf: ornament, numerals, frames. Never for text you must read.
  final Color gold;

  /// The paint laid behind a selected word, and the colour of words on it.
  final Color stroke;
  final Color onStroke;

  final Brightness brightness;

  static const night = InkPalette(
    canvas: Color(0xFF0E0D0B),
    surface: Color(0xFF16140F),
    raised: Color(0xFF211D17),
    hairline: Color(0xFF332D23),
    ink: Color(0xFFEDE5D3),
    inkMuted: Color(0xFFA79D89),
    inkFaint: Color(0xFF6B6354),
    seal: Color(0xFFD9573B),
    sealSoft: Color(0x26D9573B),
    danger: Color(0xFFE0604A),
    gold: Color(0xFFC6A46A),
    stroke: Color(0xFFEAE0CB),
    onStroke: Color(0xFF15120E),
    brightness: Brightness.dark,
  );

  static const paper = InkPalette(
    canvas: Color(0xFFEAE2D0),
    surface: Color(0xFFF2ECDF),
    raised: Color(0xFFDFD5C0),
    hairline: Color(0xFFCDBF9F),
    ink: Color(0xFF1C1814),
    inkMuted: Color(0xFF5B5246),
    inkFaint: Color(0xFF928671),
    seal: Color(0xFFB83A24),
    sealSoft: Color(0x1FB83A24),
    danger: Color(0xFFB3261E),
    gold: Color(0xFF8E6C34),
    stroke: Color(0xFF1F1B16),
    onStroke: Color(0xFFF1E9D8),
    brightness: Brightness.light,
  );

  @override
  InkPalette copyWith() => this;

  @override
  InkPalette lerp(InkPalette? other, double t) {
    if (other == null) return this;
    Color l(Color a, Color b) => Color.lerp(a, b, t)!;
    return InkPalette(
      canvas: l(canvas, other.canvas),
      surface: l(surface, other.surface),
      raised: l(raised, other.raised),
      hairline: l(hairline, other.hairline),
      ink: l(ink, other.ink),
      inkMuted: l(inkMuted, other.inkMuted),
      inkFaint: l(inkFaint, other.inkFaint),
      seal: l(seal, other.seal),
      sealSoft: l(sealSoft, other.sealSoft),
      danger: l(danger, other.danger),
      gold: l(gold, other.gold),
      stroke: l(stroke, other.stroke),
      onStroke: l(onStroke, other.onStroke),
      brightness: t < .5 ? brightness : other.brightness,
    );
  }
}

/// Type roles. The current [InkLook] decides the families: Ink and Paper speak in
/// Newsreader, a serif with an optical-size axis; other looks use Geist or Geist Mono.
class InkType {
  static const ui = 'Geist';
  static const serif = 'Newsreader';
  static const mono = 'GeistMono';

  /// The look in force. Set before the theme is built (see main.dart).
  static InkLook look = InkLooks.deck;

  static TextStyle _s(double size, double weight, Color color,
      {double height = 1.35, double tracking = 0, FontStyle? style, String? family, List<FontFeature>? features}) {
    family ??= look.text;
    return TextStyle(
      fontFamily: family,
      fontSize: size,
      height: height,
      letterSpacing: tracking,
      color: color,
      fontStyle: style,
      fontWeight: _weight(weight),
      fontFeatures: features,
      fontVariations: [
        FontVariation('wght', weight),
        if (family == serif) FontVariation('opsz', size.clamp(6, 72).toDouble()),
      ],
    );
  }

  static FontWeight _weight(double w) => FontWeight.values[((w / 100).round() - 1).clamp(0, 8)];
  static bool get _serifText => look.text == serif;
  static bool get _monoCaps => look.caps == mono;

  /// A screen's name. Pass text through `.titleCaps`.
  static TextStyle display(Color c, {double size = 44}) => _s(size, look.displayWeight, c,
      family: look.display,
      height: 1.0,
      tracking: size * look.displayTracking,
      style: look.displayItalic ? FontStyle.italic : null);

  /// A title set large in mixed case: an entry's name on its own page.
  static TextStyle hero(Color c, {double size = 40}) => look.display == serif
      ? _s(size, 330, c, family: serif, height: 1.08, tracking: -.3)
      : _s(size, look.displayWeight.clamp(250, 800).toDouble(), c,
          family: look.display,
          height: 1.1,
          tracking: look.display == mono ? 0 : size * (look.displayTracking.clamp(-.03, .02)),
          style: look.displayItalic ? FontStyle.italic : null);

  /// Section headings and quiet asides: italic in serif looks, firm elsewhere.
  static TextStyle heading(Color c, {double size = 21}) => _serifText
      ? _s(size, 380, c, height: 1.2, style: FontStyle.italic)
      : _s(size * .92, look.displayItalic ? 800 : 600, c,
          family: look.display == mono ? ui : look.text,
          height: 1.2,
          tracking: -.2,
          style: look.displayItalic ? FontStyle.italic : null);

  static TextStyle title(Color c) => _s(_serifText ? 15 : 14, _serifText ? 520 : 560, c, height: 1.28);
  static TextStyle body(Color c) => _s(_serifText ? 14.5 : 13.5, 400, c, height: 1.5);
  static TextStyle label(Color c) => _s(_serifText ? 14 : 13.5, _serifText ? 470 : 480, c, height: 1.3);
  static TextStyle caption(Color c) =>
      _s(_serifText ? 12.5 : 12, 420, c, height: 1.3, style: look.italicVoice ? FontStyle.italic : null);

  /// Small labels: buttons, tabs, menu words. Pass text through `.caps`.
  static TextStyle caps(Color c, {double size = 11.5}) => look.capsLabels
      ? _s(_monoCaps ? size * .96 : size, _monoCaps ? 520 : (look.displayItalic ? 750 : 560), c,
          family: look.caps, height: 1.2, tracking: size * (_monoCaps ? .1 : .17),
          style: look.displayItalic ? FontStyle.italic : null)
      : _s(size + 2, 520, c, family: look.caps, height: 1.2);

  /// Section labels. Pass text through `.caps`.
  static TextStyle overline(Color c) => look.capsLabels
      ? _s(10.5, 600, c, family: look.caps, height: 1.2, tracking: _monoCaps ? 1.6 : 2.4)
      : _s(12.5, 600, c, family: look.caps, height: 1.2);

  /// Figures that line up.
  static TextStyle numeric(Color c, {double size = 12.5}) =>
      _s(size, 460, c, height: 1.3, features: const [FontFeature.tabularFigures()]);

  /// Large numerals, for counts that deserve to be seen.
  static TextStyle numeral(Color c, {double size = 54}) => _s(
      size, look.display == serif ? 240 : look.displayWeight.clamp(200, 900).toDouble(), c,
      family: look.display,
      height: .9,
      tracking: -1,
      style: look.displayItalic ? FontStyle.italic : null,
      features: const [FontFeature.tabularFigures()]);

  static TextStyle code(Color c, {double size = 12}) => _s(size, 430, c, family: mono, height: 1.3);

  static TextStyle prose(Color c, {double size = 19, double height = 1.7, String family = serif}) =>
      _s(size, 400, c, family: family, height: height);
}

/// Builds the app theme for [look]. Text styles follow [InkType.look], which main.dart
/// sets; [palette] overrides the colours (the player and reader use this).
ThemeData buildInkTheme(InkLook look, {InkPalette? palette}) {
  final p = palette ?? look.palette;
  final scheme = ColorScheme(
    brightness: p.brightness,
    primary: p.seal,
    onPrimary: const Color(0xFFFFFFFF),
    secondary: p.gold,
    onSecondary: p.canvas,
    error: p.danger,
    onError: const Color(0xFFFFFFFF),
    surface: p.canvas,
    onSurface: p.ink,
    surfaceContainerLowest: p.canvas,
    surfaceContainerLow: p.surface,
    surfaceContainer: p.surface,
    surfaceContainerHigh: p.raised,
    surfaceContainerHighest: p.raised,
    onSurfaceVariant: p.inkMuted,
    outline: p.hairline,
    outlineVariant: p.hairline,
  );

  // Plates (menus, dialogs) take the look's outline, edged in its ornament colour.
  final plate = RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: p.hairline));

  final base = ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    brightness: p.brightness,
    fontFamily: look.text,
    scaffoldBackgroundColor: p.canvas,
    canvasColor: p.canvas,
    splashFactory: NoSplash.splashFactory,
    highlightColor: Colors.transparent,
    hoverColor: p.raised,
    focusColor: p.sealSoft,
    dividerColor: p.hairline,
    visualDensity: VisualDensity.compact,
    extensions: [p],
  );

  return base.copyWith(
    textTheme: base.textTheme.apply(bodyColor: p.ink, displayColor: p.ink, fontFamily: look.text),
    dividerTheme: DividerThemeData(color: p.hairline, thickness: 1, space: 1),
    scrollbarTheme: ScrollbarThemeData(
      thickness: WidgetStateProperty.all(4),
      radius: const Radius.circular(99),
      thumbColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.hovered) || s.contains(WidgetState.dragged) ? p.ink.withValues(alpha: .45) : p.ink.withValues(alpha: .16)),
      crossAxisMargin: 3,
    ),
    tooltipTheme: TooltipThemeData(
      waitDuration: const Duration(milliseconds: 500),
      decoration: BoxDecoration(color: p.raised, borderRadius: BorderRadius.circular(8)),
      textStyle: InkType.caption(p.ink),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: p.surface,
      contentTextStyle: InkType.body(p.ink),
      shape: plate,
      elevation: 12,
      width: 460,
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: p.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 14,
      shadowColor: Colors.black,
      shape: plate,
      textStyle: InkType.label(p.ink),
      labelTextStyle: WidgetStateProperty.all(InkType.label(p.ink)),
    ),
    menuTheme: MenuThemeData(
      style: MenuStyle(
        backgroundColor: WidgetStateProperty.all(p.surface),
        shape: WidgetStateProperty.all(plate),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: p.surface,
      surfaceTintColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      shape: plate,
      titleTextStyle: InkType.heading(p.ink),
      contentTextStyle: InkType.body(p.inkMuted),
    ),
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: p.seal,
      selectionColor: p.sealSoft,
      selectionHandleColor: p.seal,
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: p.seal,
      linearTrackColor: p.hairline,
      circularTrackColor: Colors.transparent,
    ),
    sliderTheme: SliderThemeData(
      activeTrackColor: p.seal,
      inactiveTrackColor: p.hairline,
      thumbColor: p.stroke,
      overlayColor: p.sealSoft,
      trackHeight: 4,
      padding: EdgeInsets.zero,
      thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 8),
    ),
    checkboxTheme: CheckboxThemeData(
      fillColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected) ? p.seal : Colors.transparent),
      side: BorderSide(color: p.inkMuted, width: 1.4),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
    ),
  );
}

extension InkContext on BuildContext {
  InkPalette get ink => Theme.of(this).extension<InkPalette>()!;
}

/// Spacing scale (4pt grid).
class Gap {
  static const xs = 4.0;
  static const sm = 8.0;
  static const md = 12.0;
  static const lg = 16.0;
  static const xl = 24.0;
  static const xxl = 32.0;
  /// Page margins: generous on a desktop window, tighter on a phone. The shell
  /// sets [compact] as it lays out.
  static double get page => compact ? 18.0 : 40.0;
  static bool compact = false;
}
