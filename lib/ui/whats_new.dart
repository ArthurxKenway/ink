import 'package:flutter/material.dart';

import '../core/app_updater.dart' show compareVersions;
import '../core/services.dart';
import '../theme/ink_theme.dart';
import 'primitives.dart';
import 'shell.dart' show Destination;

/// What one version changed, for the window shown once after an update.
class PatchNotes {
  const PatchNotes(this.version, {required this.headline, required this.intro, required this.changes, this.open});
  final String version;
  final String headline;
  final String intro;
  final List<PatchChange> changes;

  /// Where the main button goes, when there's something to try.
  final Destination? open;
}

class PatchChange {
  const PatchChange(this.icon, this.title, this.body);
  final IconData icon;
  final String title;
  final String body;
}

/// Newest first. Every release adds one here; a test fails when the version in
/// pubspec.yaml has none.
const patchNotes = [
  PatchNotes(
    '1.1.0',
    headline: 'Ink on your phone',
    intro: 'Ink now runs on Android phones, with the same extensions, library and backups as on your computer.',
    open: Destination.home,
    changes: [
      PatchChange(Icons.phone_android_rounded, 'Ink for Android',
          'Novels, manga, anime, music, news, the web browser and downloads, on 64-bit phones with Android 8 or newer.'),
      PatchChange(Icons.touch_app_rounded, 'Made for touch',
          'Hold a title, episode or song for its menu. In the player, double-tap to skip and slide for volume and brightness.'),
      PatchChange(Icons.headphones_rounded, 'Keeps playing',
          'Music carries on with the screen off, with controls on the lock screen and your headphones.'),
      PatchChange(Icons.sports_esports_rounded, 'Your phone’s games',
          'The Games tab lists the games on your phone and counts the time you play. PC games stay on your PC.'),
      PatchChange(Icons.sync_alt_rounded, 'Bring your library',
          'Make a backup on your computer in Settings, then restore it on your phone.'),
      PatchChange(Icons.menu_book_rounded, 'Novel extensions work again',
          'LNReader plugins failed to start on every device. They install, search and open chapters now; if one failed for you, install it again.'),
      PatchChange(Icons.call_split_rounded, 'Split connection start, everywhere',
          'It did nothing for extensions on Android. It works there now, and also covers novel plugins, covers, videos and music on every device.'),
      PatchChange(Icons.system_update_rounded, 'Updates itself on Linux and Android',
          'New versions download in the background, as on Windows. Linux installs them when Ink closes, Android while you’re not using it.'),
    ],
  ),
  PatchNotes(
    '1.0.13',
    headline: 'Manga extensions, fixed',
    intro: 'Newer Mihon extensions install again, and you’ll see what changed after every update.',
    open: Destination.browse,
    changes: [
      PatchChange(Icons.extension_rounded, 'Newer extensions install',
          'Many recent manga extensions stopped with a long “Bad type on operand stack” error. They install now; if one failed for you, install it again.'),
      PatchChange(Icons.format_list_numbered_rounded, 'Chapters show up',
          'Some of those sources opened a title with an empty chapter list. They load properly now.'),
      PatchChange(Icons.campaign_rounded, 'Patch notes with every update',
          'This window opens once after each update. Skipped a few versions? It shows what you missed too.'),
    ],
  ),
  PatchNotes(
    '1.0.12',
    headline: 'Mihon’s new repositories',
    intro: 'Add the newer kind of Mihon repository.',
    open: Destination.browse,
    changes: [
      PatchChange(Icons.link_rounded, 'index.pb repositories',
          'Paste an index.pb or repo.json link in Settings → Manga extensions. index.min.json links still work.'),
    ],
  ),
  PatchNotes(
    '1.0.11',
    headline: 'Better on Linux',
    intro: 'A fix for getting past site blocking.',
    changes: [
      PatchChange(Icons.lan_rounded, 'Split connection start on Linux',
          'Settings → Network → Split connection start now also takes effect for extensions on Linux.'),
    ],
  ),
  PatchNotes(
    '1.0.10',
    headline: 'Manga is here',
    intro: 'Read manga from Mihon extensions, and find novels in more places.',
    open: Destination.browse,
    changes: [
      PatchChange(Icons.auto_stories_rounded, 'Manga',
          'A new Manga section in Browse. Add a Mihon or Tachiyomi extension repository in Settings, install sources, and read.'),
      PatchChange(Icons.view_day_rounded, 'A manga reader',
          'Long strip for webtoons, or one page at a time in either direction. It keeps your place and moves on to the next chapter.'),
      PatchChange(Icons.menu_book_rounded, 'More novel sources',
          'Shosetsu and IReader extensions now work next to LNReader plugins. Add their repositories in Settings → Novel extensions.'),
      PatchChange(Icons.zoom_in_rounded, 'Covers, full size',
          'Click a cover on any title’s page to see it big. Scroll or double-click to zoom, Esc to close.'),
    ],
  ),
];

/// The notes for everything newer than [seen] (the last version shown), newest
/// first. Just the newest when nothing was shown before.
List<PatchNotes> unseenNotes(String? seen) {
  if (seen == null) return patchNotes.take(1).toList();
  // Before 1.0.10 this held the name of the feature that was introduced.
  final since = seen == 'music' ? '1.0.7' : seen;
  return [for (final n in patchNotes) if (compareVersions(n.version, since) > 0) n];
}

/// Shows the patch notes this copy hasn't shown yet, once. Returns where to go
/// when the person chose to try it now.
Future<Destination?> maybeShowWhatsNew(BuildContext context) async {
  final s = App.settings;
  final notes = unseenNotes(s.whatsNewSeen);
  if (notes.isEmpty) return null;
  s.update((s) => s.whatsNewSeen = patchNotes.first.version);
  return showDialog<Destination>(
    context: context,
    barrierColor: Colors.black.withValues(alpha: .72),
    builder: (_) => WhatsNewDialog(notes: notes),
  );
}

class WhatsNewDialog extends StatelessWidget {
  const WhatsNewDialog({super.key, required this.notes});

  /// Newest first; never empty.
  final List<PatchNotes> notes;

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    final open = notes.first.open;
    return Dialog(
      clipBehavior: Clip.antiAlias,
      insetPadding: const EdgeInsets.all(24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 760, maxHeight: 680),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Flexible(
            child: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                _Hero(note: notes.first),
                Padding(padding: const EdgeInsets.fromLTRB(32, 24, 32, 8), child: _Changes(notes.first.changes)),
                for (final n in notes.skip(1))
                  Padding(
                    padding: const EdgeInsets.fromLTRB(32, 18, 32, 8),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('ALSO NEW · INK ${n.version}', style: InkType.caps(p.inkMuted, size: 11).copyWith(letterSpacing: 1.4)),
                      const SizedBox(height: 14),
                      _Changes(n.changes),
                    ]),
                  ),
              ]),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(32, 16, 32, 24),
            child: Wrap(alignment: WrapAlignment.end, spacing: Gap.sm, runSpacing: Gap.sm, children: [
              if (open != null)
                InkButton(label: 'Open ${open.label}', icon: open.icon, style: InkButtonStyle.ghost, onPressed: () => Navigator.of(context).pop(open)),
              InkButton(label: 'Got it', autofocus: true, style: InkButtonStyle.primary, onPressed: () => Navigator.of(context).pop()),
            ]),
          ),
        ]),
      ),
    );
  }
}

class _Changes extends StatelessWidget {
  const _Changes(this.changes);
  final List<PatchChange> changes;

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    final narrow = MediaQuery.sizeOf(context).width < 720;
    return Wrap(spacing: 20, runSpacing: 18, children: [
      for (final c in changes)
        SizedBox(
          width: narrow || changes.length == 1 ? double.infinity : 330,
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(color: p.sealSoft, borderRadius: BorderRadius.circular(10)),
              child: Icon(c.icon, size: 20, color: p.seal),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(c.title, style: InkType.title(p.ink)),
                const SizedBox(height: 3),
                Text(c.body, style: InkType.caption(p.inkMuted)),
              ]),
            ),
          ]),
        ),
    ]);
  }
}

class _Hero extends StatelessWidget {
  const _Hero({required this.note});
  final PatchNotes note;

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    const white = Colors.white;
    return Container(
      constraints: const BoxConstraints(minHeight: 230),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [p.seal, Color.lerp(p.seal, const Color(0xFF12002B), .72)!],
        ),
      ),
      child: Stack(alignment: Alignment.bottomLeft, children: [
        // Big faint notes in the corner, like a poster.
        Positioned(
          right: -30,
          top: -20,
          child: Icon(note.changes.first.icon, size: 260, color: white.withValues(alpha: .10)),
        ),
        Positioned(
          right: 150,
          bottom: -40,
          child: Icon(note.changes.last.icon, size: 160, color: white.withValues(alpha: .08)),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(32, 28, 32, 26),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(color: white.withValues(alpha: .18), borderRadius: BorderRadius.circular(99)),
              child: Text(
                'PATCH NOTES · INK ${note.version}',
                style: InkType.caps(white, size: 11).copyWith(letterSpacing: 1.4, fontWeight: FontWeight.w700),
              ),
            ),
            const SizedBox(height: 14),
            Text(note.headline, style: InkType.display(white, size: 46).copyWith(fontWeight: FontWeight.w800, height: 1.05)),
            const SizedBox(height: 8),
            Text(
              note.intro,
              style: InkType.body(white.withValues(alpha: .86)).copyWith(fontSize: 15),
            ),
          ]),
        ),
      ]),
    );
  }
}
