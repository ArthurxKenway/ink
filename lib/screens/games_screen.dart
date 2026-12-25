import 'package:flutter/material.dart';

import '../platform/android_native.dart';
import '../core/services.dart';
import '../games/games.dart';
import '../games/scan.dart' show pickGameExe;
import '../theme/ink_theme.dart';
import '../ui/art.dart';
import '../ui/primitives.dart';
import '../ui/shell.dart';
import 'game_screen.dart';
import 'pc_games.dart';

/// Every game on this PC as a wall of covers, filtered by your list.
class GamesScreen extends StatefulWidget {
  const GamesScreen({super.key});
  @override
  State<GamesScreen> createState() => _GamesScreenState();
}

class _GamesScreenState extends State<GamesScreen> {
  GameStatus? status;
  String filter = '';
  bool installedOnly = false;

  Future<void> _add(BuildContext context) async {
    final g = await pickGameExe();
    if (g == null) return;
    App.games.add(g);
    if (context.mounted) toast(context, 'Added “${g.title}”');
  }

  void _pc(BuildContext context) => AppShell.of(context).push(const PcGamesScreen());

  Future<void> _scan(BuildContext context) async {
    final n = await App.games.scan();
    if (context.mounted) toast(context, n == 0 ? 'No new games found.' : 'Found $n new game${n == 1 ? '' : 's'}.');
  }

  Future<void> _hidden(BuildContext context) async {
    await showDialog<void>(
      context: context,
      builder: (context) => ListenableBuilder(
        listenable: App.games,
        builder: (context, _) {
          final l = App.games.hiddenGames;
          return AlertDialog(
            title: const Text('Hidden games'),
            content: SizedBox(
              width: 420,
              child: l.isEmpty
                  ? const Text('Nothing hidden.')
                  : ListView(shrinkWrap: true, children: [
                      for (final g in l)
                        ListTile(
                          title: Text(g.title),
                          subtitle: Text(g.source.label),
                          trailing: TextButton(onPressed: () => App.games.edit(g, (g) => g.hidden = false), child: const Text('Show')),
                        ),
                    ]),
            ),
            actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close'))],
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    if (!App.games.supported) {
      return const Notice(
        icon: Icons.sports_esports_rounded,
        title: 'Games need the app',
        body: 'On a PC, Ink finds your Steam, Epic and GOG games; on Android, the games on your phone, and it can play Windows games there. Open the Ink app to see them here.',
      );
    }
    return ListenableBuilder(
      listenable: App.games,
      builder: (context, _) {
        final games = App.games;
        final everything = games.all();
        final counts = <GameStatus, int>{};
        for (final g in everything) {
          counts[g.listStatus] = (counts[g.listStatus] ?? 0) + 1;
        }
        final q = filter.toLowerCase();
        final shown = everything
            .where((g) =>
                (status == null || g.listStatus == status) &&
                (!installedOnly || g.installed) &&
                (q.isEmpty || g.title.toLowerCase().contains(q) || g.genres.any((x) => x.toLowerCase().contains(q))))
            .toList();
        final hours = everything.fold<int>(0, (n, g) => n + g.minutes) / 60;
        final hidden = games.hiddenGames.length;
        return CustomScrollView(slivers: [
          SliverToBoxAdapter(
            child: PageHeader(
              title: 'Games',
              subtitle: games.scanning
                  ? 'Looking for games…'
                  : '${everything.length} game${everything.length == 1 ? '' : 's'}${hours >= 1 ? '  ·  ${hours.round()} hours played' : ''}',
              trailing: Wrap(spacing: 10, runSpacing: 10, children: [
                if (onAndroid)
                  InkButton(label: 'PC games', icon: Icons.computer_rounded, onPressed: () => _pc(context))
                else
                  InkButton(label: 'Add a game', icon: Icons.add_rounded, onPressed: () => _add(context)),
                InkButton(label: 'Scan again', icon: Icons.refresh_rounded, busy: games.scanning, onPressed: () => _scan(context)),
              ]),
              bottom: Wrap(spacing: 16, runSpacing: 12, crossAxisAlignment: WrapCrossAlignment.center, children: [
                Wrap(spacing: 8, runSpacing: 8, children: [
                  ChoicePill(label: 'All', count: everything.length, selected: status == null, onTap: () => setState(() => status = null)),
                  for (final s in GameStatus.values)
                    if ((counts[s] ?? 0) > 0 || s == status)
                      ChoicePill(label: s.label, count: counts[s] ?? 0, selected: s == status, onTap: () => setState(() => status = s)),
                ]),
                ChoicePill(
                  label: 'Installed',
                  icon: installedOnly ? Icons.check_rounded : Icons.download_done_rounded,
                  selected: installedOnly,
                  onTap: () => setState(() => installedOnly = !installedOnly),
                ),
                InkSearchField(width: 260, hint: 'Search games', onChanged: (v) => setState(() => filter = v)),
              ]),
            ),
          ),
          const SliverToBoxAdapter(child: SizedBox(height: 20)),
          if (everything.isEmpty && !games.scanning)
            SliverFillRemaining(
              hasScrollBody: false,
              child: Notice(
                icon: Icons.sports_esports_rounded,
                title: 'No games found',
                body: onAndroid
                    ? 'Ink lists the games on your phone, and can play Windows games too.'
                    : 'Ink looks for Steam, Epic and GOG games. Add anything else by picking its program.',
                action: onAndroid
                    ? InkButton(label: 'PC games', icon: Icons.computer_rounded, style: InkButtonStyle.primary, onPressed: () => _pc(context))
                    : InkButton(label: 'Add a game', icon: Icons.add_rounded, style: InkButtonStyle.primary, onPressed: () => _add(context)),
              ),
            )
          else if (shown.isEmpty)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.all(48),
                child: Center(child: Text('Nothing matches.', style: InkType.body(p.inkMuted))),
              ),
            )
          else
            SliverPadding(
              padding: EdgeInsets.fromLTRB(Gap.page, 0, Gap.page, 24),
              sliver: SliverGrid(
                gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: 200,
                  mainAxisSpacing: 26,
                  crossAxisSpacing: 20,
                  childAspectRatio: .58,
                ),
                delegate: SliverChildBuilderDelegate(
                  (context, i) => GameTile(game: shown[i], onTap: () => openGame(context, shown[i])),
                  childCount: shown.length,
                ),
              ),
            ),
          if (hidden > 0)
            SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.fromLTRB(Gap.page, 0, Gap.page, 32),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: InkButton(label: '$hidden hidden', icon: Icons.visibility_off_outlined, style: InkButtonStyle.ghost, onPressed: () => _hidden(context)),
                ),
              ),
            ),
        ]);
      },
    );
  }
}

void openGame(BuildContext context, Game g) => AppShell.of(context).push(GameScreen(game: g));

/// A game's portrait cover. Grows and lights the backdrop when focused.
class GameTile extends StatelessWidget {
  const GameTile({super.key, required this.game, required this.onTap, this.showName = true});
  final Game game;
  final VoidCallback onTap;
  final bool showName;

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    final g = game;
    return Hover(
      onTap: onTap,
      zoom: true,
      ring: 10,
      onFocus: () => Spotlight.show(g.coverArt ?? g.header),
      cursor: SystemMouseCursors.click,
      builder: (context, h) => GestureDetector(
        onTap: onTap,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 220),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(10),
                boxShadow: [
                  BoxShadow(color: Colors.black.withValues(alpha: h ? .6 : .35), blurRadius: h ? 32 : 14, offset: Offset(0, h ? 14 : 6)),
                ],
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: Stack(fit: StackFit.expand, children: [
                  GameCover(game: g),
                  if (!g.installed)
                    Positioned(
                      left: 8,
                      top: 8,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(color: Colors.black.withValues(alpha: .7), borderRadius: BorderRadius.circular(99)),
                        child: Text('Not installed', style: InkType.label(Colors.white70).copyWith(fontSize: 11)),
                      ),
                    ),
                  if (App.games.running?.id == g.id)
                    Positioned(
                      left: 8,
                      top: 8,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(color: const Color(0xFF3FBF5F), borderRadius: BorderRadius.circular(99)),
                        child: Text('Playing', style: InkType.label(Colors.white).copyWith(fontSize: 11, fontWeight: FontWeight.w700)),
                      ),
                    ),
                ]),
              ),
            ),
          ),
          if (showName) ...[
            const SizedBox(height: 10),
            Text(g.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: InkType.title(h ? p.ink : p.ink.withValues(alpha: .85)).copyWith(fontSize: 14)),
            const SizedBox(height: 2),
            Text(
              g.playtimeLabel ?? g.listStatus.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: InkType.caption(p.inkFaint),
            ),
          ],
        ]),
      ),
    );
  }
}

/// Portrait art; when a game only has a wide picture, that sits on a blurred copy of itself.
class GameCover extends StatelessWidget {
  const GameCover({super.key, required this.game});
  final Game game;

  @override
  Widget build(BuildContext context) {
    final g = game;
    final wide = g.header ?? g.heroArt;
    final fallback = wide == null
        ? TitleCard(title: g.title, icon: Icons.sports_esports_rounded)
        : Stack(fit: StackFit.expand, children: [
            BlurArt(sources: [wide]),
            ColoredBox(color: Colors.black.withValues(alpha: .35)),
            Center(child: ArtImage(sources: [wide], fit: BoxFit.fitWidth, title: g.title, fallback: const SizedBox())),
            Positioned(
              left: 12,
              right: 12,
              bottom: 12,
              child: Text(g.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: InkType.heading(Colors.white, size: 15).copyWith(fontWeight: FontWeight.w800, height: 1.15)),
            ),
          ]);
    return ArtImage(sources: [g.coverArt], title: g.title, cacheWidth: 400, fallback: fallback);
  }
}
