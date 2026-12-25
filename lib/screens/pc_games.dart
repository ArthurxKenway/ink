import 'dart:async';

import 'package:flutter/material.dart';

import '../core/services.dart';
import '../games/games.dart';
import '../games/pc/pc_engine.dart';
import '../games/pc/pc_files.dart';
import '../games/pc/pc_tuning.dart';
import '../platform/form_factor.dart';
import '../theme/ink_theme.dart';
import '../ui/primitives.dart';
import '../ui/shell.dart';
import 'game_screen.dart';

String _size(int bytes) => bytes >= 1 << 30 ? '${(bytes / (1 << 30)).toStringAsFixed(1)} GB' : '${(bytes / (1 << 20)).round()} MB';
String _name(String path) => path.substring(path.lastIndexOf('/') + 1);

/// Windows games on this phone: setting them up, adding them, and what the phone can take.
class PcGamesScreen extends StatefulWidget {
  const PcGamesScreen({super.key});
  @override
  State<PcGamesScreen> createState() => _PcGamesScreenState();
}

class _PcGamesScreenState extends State<PcGamesScreen> {
  PcEngine get pc => App.games.pc;

  @override
  void initState() {
    super.initState();
    if (pc.busy == null) unawaited(pc.refresh().catchError((Object _) {}));
  }

  Future<void> _remove() async {
    final sure = await confirm(
      context,
      title: 'Remove PC games?',
      body: 'This deletes the engine, everything installed in Windows, the games copied into Ink and the saves in all of them. Games in your own folders stay.',
      action: 'Remove',
    );
    if (!sure) return;
    try {
      await pc.remove();
      await App.games.scan();
    } catch (e) {
      if (mounted) toast(context, '$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    return ListenableBuilder(
      listenable: Listenable.merge([pc, App.games]),
      builder: (context, _) {
        final games = App.games.all().where((g) => g.source == GameSource.pc).toList();
        final ready = pc.installed && pc.busy == null;
        return ListView(padding: const EdgeInsets.only(bottom: 40), children: [
          PageHeader(
            title: 'PC games',
            subtitle: ready ? 'Windows games, played on this phone' : 'Play Windows games on this phone',
            onBack: () => Navigator.of(context).maybePop(),
            trailing: ready
                ? Wrap(spacing: 10, runSpacing: 10, children: [
                    InkButton(label: 'Add a game', icon: Icons.add_rounded, style: InkButtonStyle.primary, onPressed: () => addPcGame(context)),
                    InkButton(label: 'Installed in Windows', icon: Icons.window_rounded, onPressed: () => _pickInstalled(context)),
                  ])
                : null,
          ),
          const SizedBox(height: 24),
          Padding(
            padding: EdgeInsets.symmetric(horizontal: Gap.page),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (pc.unsupported != null)
                _Box(children: [
                  Text('Not on this device', style: InkType.heading(p.ink, size: 18)),
                  const SizedBox(height: 8),
                  Text(pc.unsupported!, style: InkType.body(p.inkMuted)),
                ])
              else if (!ready)
                _setup(p)
              else ...[
                if (games.isEmpty)
                  _Box(children: [
                    Text('Add your first game', style: InkType.heading(p.ink, size: 18)),
                    const SizedBox(height: 8),
                    Text(
                      'Copy a game’s folder from your PC to your phone, then pick its .exe here. If you have an installer, pick that and Ink runs it.',
                      style: InkType.body(p.inkMuted),
                    ),
                  ])
                else
                  _Box(children: [
                    for (final (i, g) in games.indexed) ...[
                      if (i > 0) const SizedBox(height: 4),
                      _Row(
                        icon: Icons.sports_esports_rounded,
                        title: g.title,
                        subtitle: g.installed ? (g.playtimeLabel ?? 'Not played yet') : 'Its files are gone',
                        onTap: () => AppShell.of(context).push(GameScreen(game: g)),
                      ),
                    ],
                  ]),
                const SizedBox(height: 18),
                _phone(p),
                const SizedBox(height: 18),
                Align(
                  alignment: Alignment.centerLeft,
                  child: InkButton(label: 'Remove PC games', icon: Icons.delete_outline_rounded, style: InkButtonStyle.danger, onPressed: _remove),
                ),
              ],
            ]),
          ),
        ]);
      },
    );
  }

  Widget _phone(InkPalette p) {
    final d = pc.device;
    return _Box(children: [
      Text('Your phone', style: InkType.heading(p.ink, size: 18)),
      const SizedBox(height: 12),
      _Fact('What to expect', d.tierLabel),
      _Fact('Graphics', d.gpu.isEmpty ? 'Unknown' : d.gpu),
      _Fact('Memory', '${(d.ramMb / 1024).ceil()} GB'),
      if (d.free > 0) _Fact('Free space', _size(d.free)),
      _Fact('New games start with', tune(d, PcSettings()).summary),
      const SizedBox(height: 8),
      Text('Games with anti-cheat, and most of the newest big ones, won’t run on a phone.', style: InkType.caption(p.inkMuted)),
    ]);
  }

  Widget _setup(InkPalette p) {
    final busy = pc.busy;
    return _Box(children: [
      Text(busy ?? 'Set up once', style: InkType.heading(p.ink, size: 20)),
      const SizedBox(height: 8),
      if (busy != null) ...[
        Text(
          pc.canCancel ? '${_size((PcEngine.downloadSize * (pc.progress ?? 0)).round())} of ${_size(PcEngine.downloadSize)}' : 'Keep Ink open. This takes a minute or two.',
          style: InkType.body(p.inkMuted),
        ),
        const SizedBox(height: 16),
        if (pc.progress != null)
          ProgressLine(pc.progress!, height: 6)
        else
          ClipRRect(
            borderRadius: BorderRadius.circular(99),
            child: LinearProgressIndicator(minHeight: 6, color: p.seal, backgroundColor: p.ink.withValues(alpha: .12)),
          ),
        if (pc.canCancel) ...[
          const SizedBox(height: 16),
          InkButton(label: 'Stop', icon: Icons.close_rounded, onPressed: pc.cancel),
        ],
      ] else ...[
        Text(
          'Ink downloads a Windows engine (Winlator, ${_size(PcEngine.downloadSize)}) and unpacks it. It takes about 600 MB on your phone, and you can remove it again.',
          style: InkType.body(p.inkMuted),
        ),
        if (pc.error != null) ...[
          const SizedBox(height: 12),
          Text('${pc.error}', style: InkType.body(p.danger)),
        ],
        if (!pc.enoughRoom) ...[
          const SizedBox(height: 12),
          Text('You need ${_size(PcEngine.roomNeeded)} free for this, and have ${_size(pc.device.free)}.', style: InkType.body(p.danger)),
        ],
        const SizedBox(height: 18),
        InkButton(
          label: pc.error == null ? 'Set up' : 'Try again',
          icon: Icons.download_rounded,
          style: InkButtonStyle.primary,
          busy: !pc.loaded,
          onPressed: pc.enoughRoom ? () => unawaited(pc.setUp()) : null,
        ),
        const SizedBox(height: 18),
        _Fact('Your phone', pc.device.gpu.isEmpty ? '…' : '${pc.device.gpu}, ${(pc.device.ramMb / 1024).ceil()} GB memory'),
        _Fact('What to expect', pc.loaded ? pc.device.tierLabel : '…'),
      ],
    ]);
  }
}

class _Box extends StatelessWidget {
  const _Box({required this.children});
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => Container(
        width: double.infinity,
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(color: context.ink.surface.withValues(alpha: .72), borderRadius: BorderRadius.circular(14)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: children),
      );
}

class _Fact extends StatelessWidget {
  const _Fact(this.name, this.value);
  final String name, value;
  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(name, style: InkType.caption(p.inkFaint)),
        Text(value, style: InkType.label(p.ink)),
      ]),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({required this.icon, required this.title, this.subtitle, required this.onTap, this.strong = false});
  final IconData icon;
  final String title;
  final String? subtitle;
  final VoidCallback onTap;
  final bool strong;

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    return Hover(
      onTap: onTap,
      ring: 10,
      cursor: SystemMouseCursors.click,
      builder: (context, h) => GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: Container(
          constraints: const BoxConstraints(minHeight: 52),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(color: p.ink.withValues(alpha: h ? .1 : (strong ? .06 : 0)), borderRadius: BorderRadius.circular(10)),
          child: Row(children: [
            Icon(icon, size: 22, color: strong ? p.seal : p.inkMuted),
            const SizedBox(width: 14),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                Text(title, maxLines: 2, overflow: TextOverflow.ellipsis, style: InkType.title(p.ink)),
                if (subtitle != null) Text(subtitle!, maxLines: 1, overflow: TextOverflow.ellipsis, style: InkType.caption(p.inkMuted)),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}

// ------------------------------------------------------------- picking a file

/// Walks through the phone's folders to a Windows program. Pops with its path.
class PcFileBrowser extends StatefulWidget {
  const PcFileBrowser({super.key, required this.places, required this.start, this.list = listFolder});

  /// Named starting points: the phone, a memory card.
  final Map<String, String> places;
  final String start;
  final Future<({List<String> folders, List<PcFile> programs})> Function(String path) list;

  @override
  State<PcFileBrowser> createState() => _PcFileBrowserState();
}

class _PcFileBrowserState extends State<PcFileBrowser> {
  late String at = widget.start;
  ({List<String> folders, List<PcFile> programs})? here;
  Object? error;

  @override
  void initState() {
    super.initState();
    unawaited(_open(at));
  }

  Future<void> _open(String path) async {
    setState(() {
      at = path;
      here = null;
      error = null;
    });
    try {
      final l = await widget.list(path);
      if (mounted && at == path) setState(() => here = (folders: l.folders, programs: rankPrograms(l.programs, path)));
    } catch (_) {
      if (mounted && at == path) setState(() => error = 'Ink can’t open this folder.');
    }
  }

  /// Nowhere further up to go: one of the places, or outside all of them.
  bool get _top => widget.places.values.contains(at) || !widget.places.values.any((v) => at.startsWith('$v/'));

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    final l = here;
    return PopScope(
      canPop: _top,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) unawaited(_open(at.substring(0, at.lastIndexOf('/'))));
      },
      child: Dialog.fullscreen(
        child: SafeArea(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 8, 4),
              child: Row(children: [
                if (!_top) InkIconButton(icon: Icons.arrow_upward_rounded, tooltip: 'Up one folder', onPressed: () => Navigator.of(context).maybePop()),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(_top ? 'Pick a game or installer' : _name(at), maxLines: 1, overflow: TextOverflow.ellipsis, style: InkType.heading(p.ink, size: 19)),
                ),
                InkIconButton(icon: Icons.close_rounded, tooltip: 'Close', onPressed: () => Navigator.of(context).pop()),
              ]),
            ),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
              child: Row(children: [
                for (final e in widget.places.entries)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoicePill(label: e.key, selected: at == e.value || (at.startsWith('${e.value}/') && e.key != 'Downloads'), onTap: () => _open(e.value)),
                  ),
              ]),
            ),
            Expanded(
              child: error != null
                  ? Notice(title: '$error', enso: false)
                  : l == null
                      ? const Center(child: CircularProgressIndicator())
                      : l.folders.isEmpty && l.programs.isEmpty
                          ? const Notice(icon: Icons.folder_off_outlined, title: 'No games in here', body: 'Ink shows folders and Windows programs (.exe, .msi and .bat).')
                          : ListView(padding: const EdgeInsets.fromLTRB(8, 0, 8, 24), children: [
                              for (final f in l.programs)
                                _Row(
                                  icon: isInstaller(f.path) ? Icons.install_desktop_rounded : Icons.sports_esports_rounded,
                                  title: _name(f.path),
                                  subtitle: [_size(f.size), if (isInstaller(f.path)) 'installer' else if (!isLikelyGame(f.path)) 'probably not the game'].join('  ·  '),
                                  strong: isLikelyGame(f.path) || isInstaller(f.path),
                                  onTap: () => Navigator.of(context).pop(f.path),
                                ),
                              for (final f in l.folders) _Row(icon: Icons.folder_rounded, title: _name(f), onTap: () => _open(f)),
                            ]),
            ),
          ]),
        ),
      ),
    );
  }
}

/// Asks which game or installer to add, then adds or runs it.
Future<void> addPcGame(BuildContext context, {String? start}) async {
  final pc = App.games.pc;
  if (!pc.files && !await pc.allowFiles()) {
    if (context.mounted) toast(context, 'Allow Ink to read your files, so it can find your games.');
    return;
  }
  if (!context.mounted) return;
  final phone = pc.storage['This phone'] ?? '/storage/emulated/0';
  final path = await showDialog<String>(
    context: context,
    builder: (_) => PcFileBrowser(places: {...pc.storage, 'Downloads': '$phone/Download'}, start: start ?? phone),
  );
  if (path == null || !context.mounted) return;
  if (isInstaller(path)) {
    await _install(context, path);
  } else {
    await _add(context, path);
  }
}

Game _game(String path) {
  final dir = path.substring(0, path.lastIndexOf('/'));
  return Game(id: 'pc:$path', source: GameSource.pc, name: gameNameFor(path), exe: path, workingDir: dir, installDir: dir);
}

Future<void> _add(BuildContext context, String path) async {
  final g = App.games['pc:$path'] ?? _game(path);
  g.installed = true;
  App.games.add(g);
  // The Downloads drawer lies over the shell, not in it.
  context.findAncestorStateOfType<AppShellState>()?.push(GameScreen(game: g));
  toast(context, 'Added “${g.title}”');
}

/// Runs an installer, then offers what it put into Windows.
Future<void> _install(BuildContext context, String path) async {
  final pc = App.games.pc;
  final run = await _choose(
    context,
    title: _name(path),
    body: 'This looks like an installer. Ink runs it now: click through it as on a PC, close it when it’s done, and Ink shows what it installed.',
    options: const ['Run the installer', 'It’s the game itself'],
  );
  if (run == null || !context.mounted) return;
  if (run == 1) return _add(context, path);
  try {
    final before = (await pc.windowsPrograms()).map((f) => f.path).toSet();
    final id = 'installer:$path';
    final closed = App.games.pcClosed(id);
    // Installers are simple windows, so the careful settings: they rarely fail on them.
    await pc.start(id: id, name: _name(path), exe: path, settings: PcSettings(size: '1024x768', cpu: PcCpu.stability, translator: PcTranslator.wine));
    await closed;
    final fresh = (await pc.windowsPrograms()).where((f) => !before.contains(f.path)).toList();
    if (!context.mounted) return;
    if (fresh.isEmpty) return toast(context, 'It didn’t install any programs. If you chose another folder, add the game from there.');
    await _pickInstalled(context, from: fresh);
  } catch (e) {
    if (context.mounted) toast(context, '$e');
  }
}

/// Lists the programs in the Windows folders, to add one as a game.
Future<void> _pickInstalled(BuildContext context, {List<PcFile>? from}) async {
  List<PcFile> all;
  try {
    all = from ?? await App.games.pc.windowsPrograms();
  } catch (e) {
    if (context.mounted) toast(context, '$e');
    return;
  }
  // Windows comes with a few programs of its own.
  final own = RegExp(r'/program files( \(x86\))?/(internet explorer|windows (media player|nt)|common files)/', caseSensitive: false);
  final l = rankPrograms(all.where((f) => !own.hasMatch(f.path) && isLikelyGame(f.path)), '');
  if (!context.mounted) return;
  if (l.isEmpty) return toast(context, 'Nothing is installed in Windows yet. Add a game’s installer first.');
  final path = await showDialog<String>(
    context: context,
    builder: (context) {
      final p = context.ink;
      return Dialog(
        insetPadding: const EdgeInsets.all(18),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 20, 22, 10),
              child: Text(from == null ? 'Installed in Windows' : 'Which one is the game?', style: InkType.heading(p.ink, size: 19)),
            ),
            Flexible(
              child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(10, 0, 10, 14), children: [
                for (final f in l)
                  _Row(
                    icon: Icons.sports_esports_rounded,
                    title: _name(f.path),
                    subtitle: f.path.contains('/drive_c/') ? 'C:/${f.path.split('/drive_c/').last}' : f.path,
                    onTap: () => Navigator.pop(context, f.path),
                  ),
              ]),
            ),
          ]),
        ),
      );
    },
  );
  if (path != null && context.mounted) await _add(context, path);
}

/// A question with its answers as full-width buttons. Answers with the index, or null.
Future<int?> _choose(BuildContext context, {required String title, required String body, required List<String> options, int? danger}) => showDialog<int>(
      context: context,
      builder: (context) {
        final p = context.ink;
        return Dialog(
          insetPadding: const EdgeInsets.all(18),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(22),
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Text(title, maxLines: 3, overflow: TextOverflow.ellipsis, style: InkType.heading(p.ink, size: 19)),
                const SizedBox(height: 10),
                Text(body, style: InkType.body(p.inkMuted)),
                const SizedBox(height: 18),
                for (final (i, o) in options.indexed)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: InkButton(
                      label: o,
                      style: i == danger ? InkButtonStyle.danger : (i == 0 ? InkButtonStyle.primary : InkButtonStyle.secondary),
                      autofocus: i == 0,
                      onPressed: () => Navigator.pop(context, i),
                    ),
                  ),
                InkButton(label: 'Cancel', style: InkButtonStyle.ghost, onPressed: () => Navigator.pop(context)),
              ]),
            ),
          ),
        );
      },
    );

// ------------------------------------------------------------- on a game's page

/// Starts a PC game, asking first when another one is still open.
Future<void> playPcGame(BuildContext context, Game g) async {
  final games = App.games;
  final open = games.running;
  if (open != null && open.source == GameSource.pc && open.id != g.id) {
    final sure = await confirm(context, title: 'Close ${open.title}?', body: 'Only one PC game can be open at a time. Anything you haven’t saved in it is lost.', action: 'Close it');
    if (!sure) return;
  }
  try {
    await games.play(g);
    await games.pcClosed(g.id);
    if (games.pcTrouble?.id == g.id && context.mounted) {
      games.pcTrouble = null;
      await showPcTrouble(context, g);
    }
  } catch (e) {
    if (context.mounted) toast(context, '$e');
  }
}

/// Says that a game stopped before it could be played, and offers the next thing to try.
Future<void> showPcTrouble(BuildContext context, Game g) async {
  final s = g.pcSettings;
  final more = s.attempt < PcSettings.attempts;
  final next = PcSettings.fromJson(s.toJson())..attempt = s.attempt + 1;
  final plan = tune(App.games.pc.device, next);
  final pick = await _choose(
    context,
    title: '${g.title} closed by itself',
    body: more
        ? 'Some games need other settings than Ink’s first guess. The next to try: ${plan.turnip ? 'Turnip' : 'your phone’s own graphics driver'}, ${plan.translator.label}, ${plan.cpu.label.toLowerCase()} translation.'
        : 'Ink has tried all its settings for this game, so it may not run on this phone. A log can show why, or go back to the first settings.',
    options: [if (more) 'Try those settings' else 'Back to the first settings', 'Change settings myself', 'Play again and save a log'],
  );
  if (pick == null || !context.mounted) return;
  switch (pick) {
    case 0:
      App.games.edit(g, (g) => g.pcSettings.attempt = more ? next.attempt : 0);
      if (more) await playPcGame(context, g);
    case 1:
      await showPcSettings(context, g, all: true);
    case 2:
      App.games.edit(g, (g) => g.pcSettings.log = true);
      toast(context, 'The log is saved as Ink/pc-game-log.txt in Downloads.');
      await playPcGame(context, g);
  }
}

/// Takes a PC game off the list, and its files with it if you say so. True when it's gone.
Future<bool> removePcGame(BuildContext context, Game g) async {
  final pc = App.games.pc;
  final copied = pc.copyOf(g) != null, own = g.pcSettings.own;
  final saves = own ? ' Its own Windows folder goes with it, and so do the saves in there.' : '';
  final pick = await _choose(
    context,
    title: 'Remove ${g.title}?',
    body: copied ? 'The game’s files are in Ink’s own storage. Nothing else can reach them once it’s off the list.$saves' : 'The game’s files stay where they are.$saves',
    options: [if (copied) 'Remove and delete its files' else 'Remove'],
    danger: 0,
  );
  if (pick == null) return false;
  try {
    if (App.games.running?.id == g.id) await App.games.stopPc();
    await pc.forget(g, files: copied);
  } catch (e) {
    if (context.mounted) toast(context, '$e');
    return false;
  }
  App.games.remove(g);
  return true;
}

/// How one PC game runs: Ink's pick for this phone, and everything you can change about it.
Future<void> showPcSettings(BuildContext context, Game g, {bool all = false}) => showDialog<void>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: .5),
      builder: (_) => _PcSettings(game: g, all: all),
    );

class _PcSettings extends StatefulWidget {
  const _PcSettings({required this.game, required this.all});
  final Game game;
  final bool all;
  @override
  State<_PcSettings> createState() => _PcSettingsState();
}

class _PcSettingsState extends State<_PcSettings> {
  Game get g => widget.game;
  PcSettings get s => g.pcSettings;
  PcEngine get pc => App.games.pc;
  late final _args = TextEditingController(text: g.args ?? '');
  late final _env = TextEditingController(text: s.env);
  late bool advanced = widget.all;
  double? copying;
  bool _stop = false;

  void _set(VoidCallback f) => setState(() => App.games.edit(g, (_) => f()));

  @override
  void dispose() {
    _stop = true;
    _args.dispose();
    _env.dispose();
    super.dispose();
  }

  void _close() {
    // Saved as you leave, not on every letter.
    App.games.edit(g, (g) {
      g.args = _args.text.trim();
      g.pcSettings.env = cleanEnv(_env.text);
    });
    Navigator.of(context).pop();
  }

  /// The game's whole folder: the one below Downloads, Games or a drive, not just the .exe's.
  String get _folder {
    final roots = {...pc.storage.values, for (final v in pc.storage.values) ...['$v/Download', '$v/Games', '$v/Documents']};
    var dir = g.exe!.substring(0, g.exe!.lastIndexOf('/'));
    while (true) {
      final up = dir.substring(0, dir.lastIndexOf('/'));
      if (up.isEmpty || roots.any((r) => r.toLowerCase() == up.toLowerCase())) return dir;
      if (!RegExp(r'^(bin(aries)?|win(64|32)?|x(64|86)|retail|release|system)$', caseSensitive: false).hasMatch(_name(dir))) return dir;
      dir = up;
    }
  }

  Future<void> _copy() async {
    final from = _folder;
    // Never a shared folder with all sorts in it.
    final loose = pc.storage.values.any((r) => const ['', '/Download', '/Games', '/Documents'].any((x) => '$r$x'.toLowerCase() == from.toLowerCase()));
    if (loose) return toast(context, 'Put the game in a folder of its own first.');
    setState(() => copying = 0);
    try {
      final size = await folderSize(from);
      await pc.refresh();
      if (pc.device.free > 0 && size * 1.05 > pc.device.free) throw StateError('That needs ${_size(size)}, and ${_size(pc.device.free)} is free.');
      final to = '${pc.games}/${_name(from).replaceAll(RegExp(r'[\\/:*?"<>|]'), ' ').trim()}-${g.id.hashCode.toUnsigned(20).toRadixString(16)}';
      await copyFolder(from, to, cancelled: () => _stop, onProgress: (v) {
        if (mounted) setState(() => copying = v);
      });
      App.games.edit(g, (g) {
        g.exe = '$to${g.exe!.substring(from.length)}';
        g.workingDir = g.installDir = g.exe!.substring(0, g.exe!.lastIndexOf('/'));
      });
      if (mounted) toast(context, 'Copied. You can delete the first copy if you need the space.');
    } on StateError catch (e) {
      if (mounted) toast(context, e.message);
    } catch (e) {
      if (mounted) toast(context, '$e');
    } finally {
      if (mounted) setState(() => copying = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    final plan = tune(pc.device, s);
    final auto = tune(pc.device, PcSettings(quality: s.quality, attempt: s.attempt));

    Widget pills<T>(T? value, Map<T?, String> items, void Function(T? v) pick) => Wrap(spacing: 8, runSpacing: 8, children: [
          for (final e in items.entries) ChoicePill(label: e.value, selected: e.key == value, onTap: () => _set(() => pick(e.key))),
        ]);
    Widget part(String title, String about, Widget child) => Padding(
          padding: const EdgeInsets.only(bottom: 22),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: InkType.title(p.ink)),
            const SizedBox(height: 2),
            Text(about, style: InkType.caption(p.inkMuted)),
            const SizedBox(height: 10),
            child,
          ]),
        );
    Widget toggle(String title, String about, bool on, ValueChanged<bool> set) => Padding(
          padding: const EdgeInsets.only(bottom: 18),
          child: Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, style: InkType.title(p.ink)),
                Text(about, style: InkType.caption(p.inkMuted)),
              ]),
            ),
            const SizedBox(width: 14),
            InkSwitch(value: on, onChanged: (v) => _set(() => set(v))),
          ]),
        );

    final inWindows = g.exe?.contains('/drive_c/') == true;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) _close();
      },
      child: Dialog(
        alignment: Alignment.centerRight,
        insetPadding: EdgeInsets.all(isCompact(context) ? 14 : 24),
        child: SizedBox(
          width: 520,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 18, 12, 4),
              child: Row(children: [
                Expanded(child: Text('How ${g.title} runs', maxLines: 1, overflow: TextOverflow.ellipsis, style: InkType.heading(p.ink, size: 19))),
                InkIconButton(icon: Icons.close_rounded, tooltip: 'Close', onPressed: _close),
              ]),
            ),
            Flexible(
              child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(22, 4, 22, 22), children: [
                Text(plan.summary, style: InkType.caption(p.inkMuted)),
                const SizedBox(height: 20),
                part('Picture', 'Pick Smooth if it stutters, Sharp if it runs well.', pills<PcQuality>(s.quality, {for (final q in PcQuality.values) q: q.label}, (v) => s.quality = v!)),
                part('Frame limit', 'A limit keeps the phone cooler and the speed even.',
                    pills<int>(s.fps, {null: 'Auto (${auto.fps})', 30: '30', 45: '45', 60: '60', 90: '90', 0: 'None'}, (v) => s.fps = v)),
                part('Counter', 'Shown in the corner while you play.', pills<int>(s.hud, const {0: 'Off', 1: 'Frame rate', 2: 'Everything'}, (v) => s.hud = v!)),
                if (!inWindows && !pc.holds(g) && g.installed)
                  part(
                    'Load faster',
                    'Copy the game into Ink’s own storage. Shared storage is slower for games with many files.',
                    copying == null
                        ? InkButton(label: 'Copy into Ink', icon: Icons.drive_file_move_outline, onPressed: _copy)
                        : Row(children: [
                            Expanded(child: ProgressLine(copying!, height: 6)),
                            const SizedBox(width: 12),
                            InkButton(label: 'Stop', dense: true, onPressed: () {
                              _stop = true;
                              Timer(const Duration(seconds: 1), () => _stop = !mounted);
                            }),
                          ]),
                  ),
                Align(
                  alignment: Alignment.centerLeft,
                  child: InkButton(
                    label: advanced ? 'Fewer settings' : 'More settings',
                    icon: advanced ? Icons.expand_less_rounded : Icons.tune_rounded,
                    style: InkButtonStyle.ghost,
                    onPressed: () => setState(() => advanced = !advanced),
                  ),
                ),
                if (advanced) ...[
                  const SizedBox(height: 14),
                  part('Screen size', 'What the game sees. Old games often want a 4:3 one.',
                      pills<String>(s.size, {null: 'Auto (${auto.size})', for (final x in pcSizes) x: x}, (v) => s.size = v)),
                  part('Graphics driver', 'Turnip is for Snapdragon phones and usually the faster one there.',
                      pills<bool>(s.turnip, {null: 'Auto (${auto.turnip ? 'Turnip' : 'phone’s'})', if (pc.device.turnip) true: 'Turnip', false: 'Phone’s driver'}, (v) => s.turnip = v)),
                  part('DirectX', 'DXVK 1.10 suits phones with older drivers. WineD3D is for old games that show nothing.',
                      pills<PcTranslator>(s.translator, {null: 'Auto (${auto.translator.label})', for (final t in PcTranslator.values) t: t.label}, (v) => s.translator = v)),
                  part('Code translation', 'Careful helps games that crash or freeze. Fast helps slow ones.',
                      pills<PcCpu>(s.cpu, {null: 'Auto (${auto.cpu.label.toLowerCase()})', for (final c in PcCpu.values) c: c.label}, (v) => s.cpu = v)),
                  toggle('Stretch small windows', 'For games that open in a window smaller than the screen.', s.fill, (v) => s.fill = v),
                  toggle('Other sound path', 'Try it when the sound crackles or is missing.', s.pulse, (v) => s.pulse = v),
                  if (!inWindows)
                    toggle('Its own Windows folder', 'Keeps this game’s settings and saves apart from other games. Saves don’t move over when you change this.', s.own, (v) => s.own = v),
                  toggle('Save a log', 'Slows the game down. Goes to Ink/pc-game-log.txt in Downloads.', s.log, (v) => s.log = v),
                  part('Start options', 'Added after the game’s name, like -windowed.', InkTextField(controller: _args, hint: '-windowed', mono: true)),
                  part('Environment', 'NAME=value, with spaces between.', InkTextField(controller: _env, hint: 'DXVK_HUD=fps', mono: true)),
                  InkButton(
                    label: 'Back to Ink’s settings',
                    icon: Icons.restart_alt_rounded,
                    onPressed: () => _set(() {
                      // Where its saves are isn't a matter of tuning.
                      g.pcSettings = PcSettings(own: s.own);
                      _env.clear();
                    }),
                  ),
                ],
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}
