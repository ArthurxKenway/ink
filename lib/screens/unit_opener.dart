import 'package:flutter/material.dart';

import '../addons/addon_media.dart';

import '../core/models.dart';
import '../ui/shell.dart';
import 'manga_reader_screen.dart';
import 'player_screen.dart';
import 'reader_screen.dart';

/// Opens a chapter in the reader or an episode in the player, full-window.
Future<void> openUnit(BuildContext context, Entry entry, Unit unit, List<Unit> units) {
  if (entry.isAddon) return playAddonUnit(context, entry, unit, units);
  final Widget page = switch (entry.kind) {
    MediaKind.novel => ReaderScreen(entry: entry, units: units, start: unit),
    MediaKind.manga => MangaReaderScreen(entry: entry, units: units, start: unit),
    MediaKind.anime => PlayerScreen(entry: entry, units: units, start: unit),
  };
  return Navigator.of(context, rootNavigator: true).push(inkRoute(page));
}
