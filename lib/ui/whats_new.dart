import 'package:flutter/material.dart';

import '../core/services.dart';
import '../theme/ink_theme.dart';
import 'primitives.dart';

/// The feature the "What's new" window introduces. Change it to show a new one;
/// everyone sees each one once, the first time they open a version that has it.
const whatsNewId = 'music';

/// Shows the "What's new" window if this copy hasn't shown it yet.
/// Returns true when the person chose to try the feature now.
Future<bool> maybeShowWhatsNew(BuildContext context) async {
  final s = App.settings;
  if (s.whatsNewSeen == whatsNewId) return false;
  s.update((s) => s.whatsNewSeen = whatsNewId);
  final r = await showDialog<bool>(
    context: context,
    barrierColor: Colors.black.withValues(alpha: .72),
    builder: (_) => const WhatsNewDialog(),
  );
  return r ?? false;
}

class _Feature {
  const _Feature(this.icon, this.title, this.body);
  final IconData icon;
  final String title;
  final String body;
}

const _features = [
  _Feature(Icons.search_rounded, 'Search like you mean it',
      'Songs, albums, artists, videos and playlists from YouTube Music, with a top result and suggestions as you type.'),
  _Feature(Icons.person_rounded, 'Artist pages',
      'Top songs, albums, singles, videos and more from the artists you like. Follow them to keep them close.'),
  _Feature(Icons.radio_rounded, 'Radio and queue',
      'Start a radio from any song, shuffle, repeat, crossfade, and line up what plays next.'),
  _Feature(Icons.lyrics_rounded, 'Lyrics and equalizer',
      'Synced lyrics from your own source, and an equalizer with presets.'),
  _Feature(Icons.download_rounded, 'Offline and local',
      'Download songs to play without the internet, and play the music already on your computer.'),
  _Feature(Icons.replay_rounded, 'Your Replay',
      'See what you played most: top songs, artists and how long you listened.'),
];

class WhatsNewDialog extends StatelessWidget {
  const WhatsNewDialog({super.key});

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    final narrow = MediaQuery.sizeOf(context).width < 720;
    return Dialog(
      clipBehavior: Clip.antiAlias,
      insetPadding: const EdgeInsets.all(24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 760, maxHeight: 680),
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            _Hero(version: App.appUpdater.currentVersion),
            Padding(
              padding: const EdgeInsets.fromLTRB(32, 24, 32, 8),
              child: Wrap(spacing: 20, runSpacing: 18, children: [
                for (final f in _features)
                  SizedBox(
                    width: narrow ? double.infinity : 330,
                    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Container(
                        width: 38,
                        height: 38,
                        decoration: BoxDecoration(color: p.sealSoft, borderRadius: BorderRadius.circular(10)),
                        child: Icon(f.icon, size: 20, color: p.seal),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(f.title, style: InkType.title(p.ink)),
                          const SizedBox(height: 3),
                          Text(f.body, style: InkType.caption(p.inkMuted)),
                        ]),
                      ),
                    ]),
                  ),
              ]),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(32, 20, 32, 26),
              child: Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                InkButton(label: 'Later', style: InkButtonStyle.ghost, onPressed: () => Navigator.of(context).pop(false)),
                const SizedBox(width: Gap.sm),
                InkButton(
                  label: 'Open Music',
                  icon: Icons.play_arrow_rounded,
                  autofocus: true,
                  style: InkButtonStyle.primary,
                  onPressed: () => Navigator.of(context).pop(true),
                ),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}

class _Hero extends StatelessWidget {
  const _Hero({required this.version});
  final String version;

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    const white = Colors.white;
    return Container(
      height: 230,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [p.seal, Color.lerp(p.seal, const Color(0xFF12002B), .72)!],
        ),
      ),
      child: Stack(children: [
        // Big faint notes in the corner, like a poster.
        Positioned(
          right: -30,
          top: -20,
          child: Icon(Icons.music_note_rounded, size: 260, color: white.withValues(alpha: .10)),
        ),
        Positioned(
          right: 150,
          bottom: -40,
          child: Icon(Icons.graphic_eq_rounded, size: 160, color: white.withValues(alpha: .08)),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(32, 28, 32, 26),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.end, children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(color: white.withValues(alpha: .18), borderRadius: BorderRadius.circular(99)),
              child: Text(
                version == 'dev' ? 'NEW IN INK' : 'NEW IN INK $version',
                style: InkType.caps(white, size: 11).copyWith(letterSpacing: 1.4, fontWeight: FontWeight.w700),
              ),
            ),
            const SizedBox(height: 14),
            Text('Introducing Music', style: InkType.display(white, size: 46).copyWith(fontWeight: FontWeight.w800, height: 1.05)),
            const SizedBox(height: 8),
            Text(
              'A new tab for everything you listen to. Millions of songs, right next to your shows and games.',
              style: InkType.body(white.withValues(alpha: .86)).copyWith(fontSize: 15),
            ),
          ]),
        ),
      ]),
    );
  }
}
