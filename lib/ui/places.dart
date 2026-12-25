import 'package:flutter/material.dart';

import '../core/services.dart';
import '../downloads/downloads_drawer.dart';
import '../downloads/local_download_engine.dart' show DownloadEngineState;
import '../platform/android_native.dart';
import '../screens/pc_games.dart';
import '../theme/ink_theme.dart';
import 'primitives.dart';
import 'shell.dart';
import 'whats_new.dart';

/// Somewhere to go in Ink. A phone's bottom bar only fits a few, so the rest are laid
/// out with their names on Home and under More.
class Place {
  const Place(this.label, this.about, this.icon, this.color, this.open, {this.to});
  final String label, about;
  final IconData icon;
  final Color color;
  final void Function(AppShellState shell) open;
  final Destination? to;
}

Place _tab(Destination d, String about, Color color) => Place(d.label, about, d.icon, color, (s) => s.go(d), to: d);

bool get _downloads => App.downloads.state != DownloadEngineState.missing || App.downloads.items.isNotEmpty;

/// Everything that isn't on the bottom bar.
List<Place> morePlaces() => [
      for (final p in [
        _tab(Destination.games, onAndroid ? 'Your phone’s games and play time' : 'Your games and play time', const Color(0xFF3FA66B)),
        if (onAndroid)
          Place('PC games', 'Play Windows games on this phone', Icons.computer_rounded, const Color(0xFF4A7DD6), (s) {
            s.go(Destination.games);
            WidgetsBinding.instance.addPostFrameCallback((_) => s.push(const PcGamesScreen()));
          }),
        _tab(Destination.watch, 'Films and shows from your addons', const Color(0xFFB0547F)),
        _tab(Destination.feeds, 'Stories from the sites you follow', const Color(0xFFC98A2B)),
        _tab(Destination.web, 'A browser that blocks ads', const Color(0xFF2F9AA8)),
        if (_downloads) Place('Downloads', 'Files, links and torrents', Icons.download_rounded, const Color(0xFF7A66D9), (s) => showDownloadsDrawer(s.context)),
        _tab(Destination.history, 'What you read and watched', const Color(0xFF8A6F56)),
        _tab(Destination.settings, 'Extensions, backups, looks, updates', const Color(0xFF6B7688)),
        Place('What’s new', 'The latest changes to Ink', Icons.campaign_rounded, const Color(0xFFD9573F), (s) {
          showDialog<void>(context: s.context, builder: (_) => WhatsNewDialog(notes: patchNotes.take(3).toList()));
        }),
      ])
        if (p.to == null || Destination.shown.contains(p.to)) p,
    ];

class _PlaceIcon extends StatelessWidget {
  const _PlaceIcon(this.place, {this.size = 46});
  final Place place;
  final double size;
  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: Color.lerp(place.color, context.ink.surface, .62),
          borderRadius: BorderRadius.circular(size * .3),
        ),
        child: Icon(place.icon, size: size * .5, color: Color.lerp(place.color, Colors.white, .55)),
      );
}

/// The places with a line about each, for the More sheet.
class PlaceList extends StatelessWidget {
  const PlaceList({super.key, required this.places, required this.onTap, this.current});
  final List<Place> places;
  final ValueChanged<Place> onTap;
  final Destination? current;

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    return LayoutBuilder(builder: (context, c) {
      final cols = c.maxWidth > 620 ? 2 : 1;
      return Wrap(children: [
        for (final x in places)
          SizedBox(
            width: c.maxWidth / cols,
            child: Hover(
              onTap: () => onTap(x),
              ring: 12,
              cursor: SystemMouseCursors.click,
              builder: (context, h) => GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => onTap(x),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                  decoration: BoxDecoration(color: h || (x.to != null && x.to == current) ? p.raised : null, borderRadius: BorderRadius.circular(12)),
                  child: Row(children: [
                    _PlaceIcon(x, size: 42),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(x.label, style: InkType.label(p.ink).copyWith(fontSize: 15.5, fontWeight: FontWeight.w700)),
                        const SizedBox(height: 2),
                        Text(x.about, maxLines: 1, overflow: TextOverflow.ellipsis, style: InkType.caption(p.inkMuted)),
                      ]),
                    ),
                    Icon(Icons.chevron_right_rounded, size: 20, color: p.inkMuted),
                  ]),
                ),
              ),
            ),
          ),
      ]);
    });
  }
}

/// The same places as a grid of labelled buttons, for Home on a phone.
class PlaceGrid extends StatelessWidget {
  const PlaceGrid({super.key});

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    return ListenableBuilder(
      listenable: App.downloads,
      builder: (context, _) => Padding(
        padding: EdgeInsets.fromLTRB(Gap.page, 26, Gap.page, 0),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const SectionLabel('Explore Ink'),
          const SizedBox(height: 14),
          LayoutBuilder(builder: (context, c) {
            final cols = c.maxWidth > 620 ? 8 : 4;
            return Wrap(runSpacing: 14, children: [
              for (final x in morePlaces())
                SizedBox(
                  width: c.maxWidth / cols,
                  child: Hover(
                    onTap: () => x.open(AppShell.of(context)),
                    ring: 12,
                    cursor: SystemMouseCursors.click,
                    builder: (context, h) => GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => x.open(AppShell.of(context)),
                      child: Column(children: [
                        _PlaceIcon(x, size: 52),
                        const SizedBox(height: 7),
                        Text(x.label, maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center, style: InkType.label(p.ink).copyWith(fontSize: 12)),
                      ]),
                    ),
                  ),
                ),
            ]);
          }),
        ]),
      ),
    );
  }
}
