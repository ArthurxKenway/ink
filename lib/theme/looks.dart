import 'package:flutter/material.dart';

import 'ink_theme.dart';

/// How a selected word, tab or option is marked.
enum MarkStyle {
  /// A stroke of paint (Ink).
  brush,

  /// A soft rounded capsule.
  pill,

  /// A forward-leaning parallelogram, like a sticker slapped on.
  slant,

  /// A solid plate with clipped corners and an accent bar at its edge.
  bracket,

  /// A wash of colour fading to the right, over a hairline.
  glow,

  /// A pale plate with fine corner ticks.
  frame,
}

/// How a section divider is drawn.
enum RuleStyle { flourish, plain, star, notch, segments, diamond }

/// What a hovered or chosen picture gets around it.
enum FrameStyle { corners, rounded, cut, ticks, none }

/// What the window is painted on.
enum BackdropStyle { canvas, flat, sky, halftone, grunge, grid, ripple }

/// How the main menu numbers its places.
enum MenuIndex { roman, digits, none }

/// The outline shape of plates: buttons, chips, panels.
enum PlateShape { bevel, round, pill, sharp }

/// A complete look: colours plus the shape language that goes with them.
@immutable
class InkLook {
  const InkLook({
    required this.id,
    required this.name,
    required this.blurb,
    required this.palette,
    this.mark = MarkStyle.brush,
    this.rule = RuleStyle.flourish,
    this.frame = FrameStyle.corners,
    this.backdrop = BackdropStyle.canvas,
    this.menuIndex = MenuIndex.roman,
    this.plate = PlateShape.bevel,
    this.radius = 5,
    this.display = InkType.serif,
    this.text = InkType.serif,
    this.capsFont,
    this.displayWeight = 300,
    this.displayTracking = .12,
    this.displayItalic = false,
    this.italicVoice = true,
    this.capsLabels = true,
    this.capsTitles = true,
    this.accentPrimary = false,
    this.ambient = true,
    this.wordmarkItalic = true,
  });

  final String id;
  final String name;

  /// One line for the theme picker.
  final String blurb;

  final InkPalette palette;
  final MarkStyle mark;
  final RuleStyle rule;
  final FrameStyle frame;
  final BackdropStyle backdrop;
  final MenuIndex menuIndex;
  final PlateShape plate;
  final double radius;

  /// Font families: screen titles, running text, small capitals.
  final String display;
  final String text;
  final String? capsFont;
  String get caps => capsFont ?? text;

  final double displayWeight;

  /// Letter spacing of screen titles, as a fraction of their size.
  final double displayTracking;
  final bool displayItalic;

  /// Headings and asides set in italic (serif looks).
  final bool italicVoice;

  /// Buttons, tabs and labels in capitals.
  final bool capsLabels;

  /// Screen titles in capitals.
  final bool capsTitles;

  /// Primary buttons filled with the accent (seal) colour rather than the selection colour.
  final bool accentPrimary;

  /// Tint the window with the cover of what you're reading.
  final bool ambient;
  final bool wordmarkItalic;

  bool get dark => palette.brightness == Brightness.dark;

  /// The outline for a plate of this look.
  OutlinedBorder shape({BorderSide side = BorderSide.none, double? radius}) {
    final r = radius ?? this.radius;
    return switch (plate) {
      PlateShape.bevel => BeveledRectangleBorder(borderRadius: BorderRadius.circular(r), side: side),
      PlateShape.round => RoundedRectangleBorder(borderRadius: BorderRadius.circular(r), side: side),
      PlateShape.pill => StadiumBorder(side: side),
      PlateShape.sharp => RoundedRectangleBorder(side: side),
    };
  }
}

/// Ink's one look: a console-style dark interface, big type, clear focus.
class InkLooks {
  static const deck = InkLook(
    id: 'deck',
    name: 'Deck',
    blurb: 'Big screen: ink-black, bright focus, one vermilion accent, made for a controller.',
    // Ink's own: blue-black ink with the vermilion of the seal as the one accent.
    palette: InkPalette(
      canvas: Color(0xFF0A0D12),
      surface: Color(0xFF141922),
      raised: Color(0xFF1D2430),
      hairline: Color(0xFF252D3A),
      ink: Color(0xFFF3F5F8),
      inkMuted: Color(0xFFA3ADBB),
      inkFaint: Color(0xFF677285),
      seal: Color(0xFFFF5A36),
      sealSoft: Color(0x33FF5A36),
      danger: Color(0xFFFF5D5D),
      gold: Color(0xFF394457),
      stroke: Color(0xFFF3F5F8),
      onStroke: Color(0xFF0A0D12),
      brightness: Brightness.dark,
    ),
    mark: MarkStyle.pill,
    rule: RuleStyle.plain,
    frame: FrameStyle.rounded,
    backdrop: BackdropStyle.flat,
    menuIndex: MenuIndex.none,
    plate: PlateShape.round,
    radius: 10,
    display: InkType.ui,
    text: InkType.ui,
    displayWeight: 700,
    displayTracking: -.01,
    italicVoice: false,
    capsLabels: false,
    capsTitles: false,
    accentPrimary: true,
    ambient: true,
    wordmarkItalic: false,
  );

  static const all = [deck];

  static InkLook byId(String? id) => deck;
}

extension LookContext on BuildContext {
  InkLook get look => InkType.look;
}

extension CapsText on String {
  /// Capitals when the current look sets labels in capitals.
  String get caps => InkType.look.capsLabels ? toUpperCase() : this;

  /// Capitals when the current look sets screen titles in capitals.
  String get titleCaps => InkType.look.capsTitles ? toUpperCase() : this;
}
