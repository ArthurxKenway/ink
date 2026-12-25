import 'dart:async';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/services.dart';
import '../games/games.dart';
import '../games/scan.dart' show openFolder;
import '../platform/android_native.dart' show onAndroid;
import '../platform/form_factor.dart';
import '../theme/ink_theme.dart';
import '../ui/art.dart';
import '../ui/primitives.dart';
import 'game_look.dart';
import 'pc_games.dart';

/// One game: its art across the top, Play, your playtime and your list.
class GameScreen extends StatelessWidget {
  const GameScreen({super.key, required this.game});
  final Game game;

  static String ago(DateTime t) {
    final d = DateTime.now().difference(t);
    if (d.inMinutes < 2) return 'just now';
    if (d.inHours < 1) return '${d.inMinutes} minutes ago';
    if (d.inDays < 1) return '${d.inHours} hour${d.inHours == 1 ? '' : 's'} ago';
    if (d.inDays == 1) return 'yesterday';
    if (d.inDays < 30) return '${d.inDays} days ago';
    return '${t.day}/${t.month}/${t.year}';
  }

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    Spotlight.show(game.coverArt ?? game.header);
    return ListenableBuilder(
      listenable: App.games,
      builder: (context, _) {
        final g = game;
        final size = MediaQuery.sizeOf(context);
        final heroH = (size.height * .5).clamp(260.0, 520.0);
        final running = App.games.running?.id == g.id;
        void edit(void Function(Game g) f) => App.games.edit(g, f);

        final pc = g.source == GameSource.pc;
        if (App.games.pcTrouble?.id == g.id) {
          App.games.pcTrouble = null;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (context.mounted) showPcTrouble(context, g);
          });
        }

        Future<void> play() async {
          if (pc && onAndroid) return playPcGame(context, g);
          try {
            await App.games.play(g);
            if (context.mounted) toast(context, 'Starting ${g.title}…');
          } catch (e) {
            if (context.mounted) toast(context, '$e');
          }
        }

        final stats = [
          ('PLAY TIME', g.playtimeLabel ?? 'Not played yet'),
          if (g.lastPlayed != null) ('LAST PLAYED', ago(g.lastPlayed!)),
          ('FROM', g.installed ? g.source.label : '${g.source.label} · not installed'),
        ];

        return ListView(
          padding: EdgeInsets.zero,
          children: [
            SizedBox(
              height: heroH,
              child: Stack(fit: StackFit.expand, children: [
                // The art melts into the page at its foot.
                ShaderMask(
                  blendMode: BlendMode.dstIn,
                  shaderCallback: (r) => const LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Colors.white, Colors.white, Colors.transparent],
                    stops: [0, .55, 1],
                  ).createShader(r),
                  child: Stack(fit: StackFit.expand, children: [
                    BlurArt(sources: [g.myHero, g.coverArt, g.header], sigma: 30),
                    ArtImage(sources: [g.heroArt, g.header], title: g.title, alignment: Alignment(0, g.heroY), fallback: const SizedBox()),
                    if (g.dim > 0) ColoredBox(color: Colors.black.withValues(alpha: g.dim.clamp(0, .8))),
                    DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [Colors.black.withValues(alpha: .3), Colors.transparent],
                          stops: const [0, .3],
                        ),
                      ),
                    ),
                  ]),
                ),
                Positioned(
                  left: Gap.page,
                  top: 14,
                  child: BackLink(onTap: () => Navigator.of(context).maybePop()),
                ),
                Positioned(
                  right: Gap.page,
                  top: 10,
                  child: InkButton(label: 'Customize', icon: Icons.palette_outlined, dense: true, onPressed: () => showGameLook(context, g)),
                ),
                Positioned(
                  left: Gap.page,
                  right: Gap.page,
                  bottom: 18,
                  child: Align(
                    alignment: Alignment.bottomLeft,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: 460, maxHeight: heroH * .38),
                      child: ArtImage(
                        sources: [if (!g.textTitle) g.logoArt],
                        fit: BoxFit.contain,
                        alignment: Alignment.bottomLeft,
                        fallback: Text(
                          g.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: InkType.display(Colors.white, size: isCompact(context) ? 32 : 48).copyWith(
                            fontWeight: FontWeight.w900,
                            height: 1.05,
                            shadows: const [Shadow(color: Colors.black87, blurRadius: 24)],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ]),
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(Gap.page, 8, Gap.page, 0),
              child: Wrap(spacing: 36, runSpacing: 18, crossAxisAlignment: WrapCrossAlignment.center, children: [
                _PlayButton(playing: pc && onAndroid ? 'Back to the game' : 'Playing', color: g.accent == null ? null : Color(g.accent!), running: running, enabled: g.installed || g.exe != null || g.launchUri != null, onPressed: play),
                if (pc && onAndroid) InkButton(label: 'How it runs', icon: Icons.tune_rounded, large: true, onPressed: () => showPcSettings(context, g)),
                for (final (k, v) in stats)
                  Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                    Text(k, style: InkType.label(p.inkFaint).copyWith(fontSize: 11, fontWeight: FontWeight.w700, letterSpacing: 1.2)),
                    const SizedBox(height: 4),
                    Text(v, style: InkType.label(p.ink).copyWith(fontSize: 15, fontWeight: FontWeight.w600)),
                  ]),
              ]),
            ),
            const SizedBox(height: 32),
            Padding(
              padding: EdgeInsets.symmetric(horizontal: Gap.page),
              child: LayoutBuilder(builder: (context, c) {
                final list = _ListPanel(game: g, edit: edit);
                final about = _About(game: g);
                if (c.maxWidth < 900) return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [list, const SizedBox(height: 28), about]);
                return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Expanded(flex: 5, child: list),
                  const SizedBox(width: 40),
                  Expanded(flex: 4, child: about),
                ]);
              }),
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(Gap.page, 28, Gap.page, 40),
              child: Wrap(spacing: 10, runSpacing: 10, children: [
                if (pc && onAndroid) ...[
                  if (running) InkButton(label: 'Close the game', icon: Icons.stop_rounded, onPressed: App.games.stopPc),
                ],
                if (g.installDir != null && !pc)
                  InkButton(label: 'Open folder', icon: Icons.folder_open_rounded, onPressed: () => openFolder(g.installDir!)),
                if (g.steamAppId != null)
                  InkButton(
                    label: 'Store page',
                    icon: Icons.storefront_rounded,
                    onPressed: () => launchUrl(Uri.parse('https://store.steampowered.com/app/${g.steamAppId}')),
                  ),
                InkButton(
                  label: g.addedByYou ? 'Remove from Ink' : 'Hide from Ink',
                  icon: g.addedByYou ? Icons.delete_outline_rounded : Icons.visibility_off_outlined,
                  style: InkButtonStyle.danger,
                  onPressed: () async {
                    if (pc && onAndroid) {
                      if (await removePcGame(context, g) && context.mounted) {
                        unawaited(Navigator.of(context).maybePop());
                        toast(context, 'Removed “${g.title}”');
                      }
                      return;
                    }
                    App.games.remove(g);
                    unawaited(Navigator.of(context).maybePop());
                    toast(context, g.addedByYou ? 'Removed “${g.title}”' : 'Hid “${g.title}”', action: 'Undo', onAction: () => App.games.add(g));
                  },
                ),
              ]),
            ),
          ],
        );
      },
    );
  }
}

class _PlayButton extends StatelessWidget {
  const _PlayButton({this.color, this.playing = 'Playing', required this.running, required this.enabled, required this.onPressed});
  final Color? color;
  final String playing;
  final bool running;
  final bool enabled;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final green = color ?? const Color(0xFF3FBF5F);
    return Hover(
      onTap: enabled ? onPressed : null,
      autofocus: true,
      ring: 12,
      cursor: SystemMouseCursors.click,
      builder: (context, h) => GestureDetector(
        onTap: enabled ? onPressed : null,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          height: 56,
          padding: const EdgeInsets.symmetric(horizontal: 34),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: enabled
                  ? [Color.lerp(green, Colors.white, h ? .2 : .08)!, Color.lerp(green, Colors.black, h ? 0 : .12)!]
                  : [Colors.white12, Colors.white10],
            ),
            borderRadius: BorderRadius.circular(12),
            boxShadow: enabled ? [BoxShadow(color: green.withValues(alpha: h ? .45 : .25), blurRadius: h ? 28 : 16, offset: const Offset(0, 6))] : null,
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(running ? Icons.sports_esports_rounded : Icons.play_arrow_rounded, color: Colors.white, size: 28),
            const SizedBox(width: 10),
            Text(running ? playing : (enabled ? 'Play' : 'Not installed'),
                style: InkType.label(Colors.white).copyWith(fontSize: 19, fontWeight: FontWeight.w800)),
          ]),
        ),
      ),
    );
  }
}

/// Status, score, dates and notes.
class _ListPanel extends StatelessWidget {
  const _ListPanel({required this.game, required this.edit});
  final Game game;
  final void Function(void Function(Game g)) edit;

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    final g = game;

    Future<void> pickDate(bool start) async {
      final now = DateTime.now();
      final d = await showDatePicker(
        context: context,
        firstDate: DateTime(1980),
        lastDate: now.add(const Duration(days: 1)),
        initialDate: (start ? g.startedAt : g.finishedAt) ?? now,
      );
      if (d != null) edit((g) => start ? g.startedAt = d : g.finishedAt = d);
    }

    Future<void> notes() async {
      final c = TextEditingController(text: g.notes);
      final r = await showDialog<String>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Notes'),
          content: SizedBox(
            width: 420,
            child: TextField(controller: c, autofocus: true, maxLines: 6, minLines: 3, decoration: const InputDecoration(hintText: 'Builds, endings, where you left off')),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(context, c.text), child: const Text('Save')),
          ],
        ),
      );
      if (r != null) edit((g) => g.notes = r.trim());
    }

    String date(DateTime? d) => d == null ? 'Set' : '${d.day}/${d.month}/${d.year}';

    return _Panel(
      title: 'Your list',
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final s in GameStatus.values)
            ChoicePill(label: s.label, selected: g.listStatus == s && g.status != null, onTap: () => edit((g) => g.status = s)),
        ]),
        const SizedBox(height: 20),
        Wrap(spacing: 28, runSpacing: 14, crossAxisAlignment: WrapCrossAlignment.center, children: [
          Row(mainAxisSize: MainAxisSize.min, children: [
            Text('Score', style: InkType.caption(p.inkMuted)),
            const SizedBox(width: 8),
            InkIconButton(icon: Icons.remove_rounded, tooltip: 'Lower', size: 30, onPressed: g.score == null ? null : () => edit((g) => g.score = g.score! <= 1 ? null : g.score! - 1)),
            SizedBox(
              width: 44,
              child: Text(g.score == null ? '–' : '★ ${g.score}',
                  textAlign: TextAlign.center, style: InkType.numeric(g.score == null ? p.inkFaint : const Color(0xFFFFC94D), size: 15).copyWith(fontWeight: FontWeight.w700)),
            ),
            InkIconButton(icon: Icons.add_rounded, tooltip: 'Higher', size: 30, onPressed: (g.score ?? 0) >= 10 ? null : () => edit((g) => g.score = (g.score ?? 6) + (g.score == null ? 0 : 1))),
          ]),
          Row(mainAxisSize: MainAxisSize.min, children: [
            Text('Started', style: InkType.caption(p.inkMuted)),
            const SizedBox(width: 8),
            InkButton(label: date(g.startedAt), dense: true, onPressed: () => pickDate(true)),
          ]),
          Row(mainAxisSize: MainAxisSize.min, children: [
            Text('Finished', style: InkType.caption(p.inkMuted)),
            const SizedBox(width: 8),
            InkButton(label: date(g.finishedAt), dense: true, onPressed: () => pickDate(false)),
          ]),
        ]),
        const SizedBox(height: 18),
        InkButton(label: g.notes.isEmpty ? 'Add notes' : 'Edit notes', icon: Icons.edit_note_rounded, dense: true, onPressed: notes),
        if (g.notes.isNotEmpty) ...[
          const SizedBox(height: 10),
          Text(g.notes, style: InkType.body(p.inkMuted)),
        ],
      ]),
    );
  }
}

class _About extends StatelessWidget {
  const _About({required this.game});
  final Game game;

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    final g = game;
    final facts = [
      if (g.developer != null) ('Developer', g.developer!),
      if (g.released != null) ('Released', g.released!),
      if (g.genres.isNotEmpty) ('Genres', g.genres.join(', ')),
      if (g.installDir != null) ('Folder', g.installDir!),
    ];
    return _Panel(
      title: 'About',
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(g.summary ?? (g.artChecked ? 'No description found.' : 'Looking up details…'), style: InkType.body(p.ink.withValues(alpha: .85)).copyWith(fontSize: 14.5)),
        if (facts.isNotEmpty) const SizedBox(height: 16),
        for (final (k, v) in facts)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              SizedBox(width: 96, child: Text(k, style: InkType.caption(p.inkFaint))),
              Expanded(child: Text(v, style: InkType.caption(p.inkMuted))),
            ]),
          ),
      ]),
    );
  }
}

class _Panel extends StatelessWidget {
  const _Panel({required this.title, required this.child});
  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(color: p.surface.withValues(alpha: .72), borderRadius: BorderRadius.circular(14)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title, style: InkType.heading(p.ink, size: 18).copyWith(fontWeight: FontWeight.w700)),
        const SizedBox(height: 16),
        child,
      ]),
    );
  }
}
