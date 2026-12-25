import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../platform/android_native.dart';
import '../core/models.dart';
import '../core/services.dart';
import '../games/scan.dart' show pickGameExe;
import '../screens/pc_games.dart' show addPcGame;
import '../theme/ink_theme.dart';
import '../ui/primitives.dart';
import '../platform/platform.dart';
import 'local_download_engine.dart';
import 'site_rules.dart';

/// Shows a download: its folder on a computer, the file itself on a phone.
Future<void> openDownloadPath(String path) async {
  if (onAndroid) {
    await AndroidNative.open(path);
  } else {
    await launchUrl(Uri.file(path));
  }
}

/// Dialogs sit outside the shell's key handling; browsers and some platforms don't
/// map these keys by default.
const _keys = {
  SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
  SingleActivator(LogicalKeyboardKey.numpadEnter): ActivateIntent(),
  SingleActivator(LogicalKeyboardKey.gameButtonA): ActivateIntent(),
  SingleActivator(LogicalKeyboardKey.arrowDown): DirectionalFocusIntent(TraversalDirection.down),
  SingleActivator(LogicalKeyboardKey.arrowUp): DirectionalFocusIntent(TraversalDirection.up),
  SingleActivator(LogicalKeyboardKey.arrowLeft): DirectionalFocusIntent(TraversalDirection.left),
  SingleActivator(LogicalKeyboardKey.arrowRight): DirectionalFocusIntent(TraversalDirection.right),
};

/// Slides the Downloads drawer in from the right.
Future<void> showDownloadsDrawer(BuildContext context) {
  return showGeneralDialog(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Close downloads',
    barrierColor: Colors.black54,
    transitionDuration: const Duration(milliseconds: 220),
    pageBuilder: (_, _, _) => const Align(alignment: Alignment.centerRight, child: DownloadsDrawer()),
    transitionBuilder: (_, a, _, child) => SlideTransition(
      position: Tween(begin: const Offset(1, 0), end: Offset.zero).animate(CurvedAnimation(parent: a, curve: Curves.easeOutCubic)),
      child: child,
    ),
  );
}

class DownloadsDrawer extends StatelessWidget {
  const DownloadsDrawer({super.key});

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    final w = MediaQuery.sizeOf(context).width;
    return Shortcuts(
      shortcuts: _keys,
      child: Material(
        color: p.surface,
        elevation: 24,
        child: SizedBox(
          width: w < 520 ? w : 460,
          height: double.infinity,
          child: SafeArea(
            child: ListenableBuilder(
              listenable: App.downloads,
              builder: (context, _) {
                final e = App.downloads;
                final items = e.items;
                final finished = items.where((i) => !i.running && i.status != DownloadStatus.paused).length;
                return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(22, 18, 12, 8),
                    child: Row(children: [
                      Expanded(child: Text('Downloads', style: InkType.heading(p.ink, size: 22).copyWith(fontWeight: FontWeight.w800))),
                      if (e.running)
                        InkButton(label: 'Add', icon: Icons.add_rounded, style: InkButtonStyle.primary, dense: true, autofocus: true, onPressed: () => showAddDownload(context)),
                      const SizedBox(width: 4),
                      InkIconButton(icon: Icons.close_rounded, tooltip: 'Close (Esc)', onPressed: () => Navigator.pop(context)),
                    ]),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(22, 0, 22, 8),
                    child: Text('Saving to ${App.downloadDir}', maxLines: 1, overflow: TextOverflow.ellipsis, style: InkType.caption(p.inkFaint)),
                  ),
                  Divider(color: p.hairline, height: 1),
                  Expanded(
                    child: switch (e.state) {
                      DownloadEngineState.missing => const _Empty(
                          icon: Icons.download_rounded,
                          title: 'No download engine',
                          body: 'This copy of Ink doesn’t include aria2c. Put aria2c in the “engine” folder next to Ink and restart it.',
                        ),
                      DownloadEngineState.starting => const Center(child: SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2))),
                      DownloadEngineState.failed => _Empty(icon: Icons.error_outline_rounded, title: 'The download engine isn’t running', body: e.error ?? ''),
                      DownloadEngineState.running when items.isEmpty => const _Empty(
                          icon: Icons.download_rounded,
                          title: 'Nothing downloading',
                          body: 'Add a web address, a magnet link or a .torrent file. Downloads keep going in the background and pick up again next time you open Ink.',
                        ),
                      _ => FocusTraversalGroup(
                          child: ListView.separated(
                            padding: const EdgeInsets.fromLTRB(12, 10, 12, 20),
                            itemCount: items.length,
                            separatorBuilder: (_, _) => const SizedBox(height: 6),
                            itemBuilder: (context, i) => DownloadRow(item: items[i]),
                          ),
                        ),
                    },
                  ),
                  if (finished > 0)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: InkButton(label: 'Clear finished', dense: true, style: InkButtonStyle.ghost, onPressed: () => e.clearFinished()),
                      ),
                    ),
                ]);
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty({required this.icon, required this.title, required this.body});
  final IconData icon;
  final String title, body;

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    return Padding(
      padding: const EdgeInsets.all(32),
      child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
        Icon(icon, size: 36, color: p.inkFaint),
        const SizedBox(height: 14),
        Text(title, textAlign: TextAlign.center, style: InkType.heading(p.ink, size: 17).copyWith(fontWeight: FontWeight.w700)),
        const SizedBox(height: 8),
        Text(body, textAlign: TextAlign.center, style: InkType.caption(p.inkMuted).copyWith(height: 1.5)),
      ]),
    );
  }
}

/// One download: name, progress, speed and time left, and its controls.
class DownloadRow extends StatelessWidget {
  const DownloadRow({super.key, required this.item});
  final DownloadItem item;

  String _line() {
    final i = item;
    final parts = <String>[];
    switch (i.status) {
      case DownloadStatus.complete:
        parts.add('Done');
        if (i.total > 0) parts.add(sizeLabel(i.total));
      case DownloadStatus.error:
        parts.add(i.error ?? 'Failed');
      case DownloadStatus.removed:
        parts.add('Cancelled');
      case DownloadStatus.paused:
        parts.add('Paused');
        if (i.total > 0) parts.add('${sizeLabel(i.done)} of ${sizeLabel(i.total)}');
      case DownloadStatus.waiting:
        parts.add('Queued');
      case DownloadStatus.active:
        if (i.total == 0) {
          parts.add(i.torrent ? 'Finding peers…' : 'Connecting…');
        } else {
          parts.add('${((i.progress ?? 0) * 100).toStringAsFixed(i.progress! < .1 ? 1 : 0)}%');
          parts.add('${sizeLabel(i.done)} of ${sizeLabel(i.total)}');
        }
        if (i.speed > 0) parts.add('${sizeLabel(i.speed)}/s');
        if (i.eta != null) parts.add('${etaLabel(i.eta!)} left');
    }
    return parts.join('  ·  ');
  }

  Future<void> _addToGames(BuildContext context) async {
    if (onAndroid) return addPcGame(context, start: item.dir);
    final g = await pickGameExe(initialDirectory: item.mainPath ?? item.dir);
    if (g == null) return;
    App.games.add(g);
    if (context.mounted) toast(context, 'Added “${g.title}” to Games');
  }

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    final i = item;
    final e = App.downloads;
    final bad = i.status == DownloadStatus.error;
    final color = bad ? p.danger : (i.finished ? const Color(0xFF3DDC84) : p.seal);
    final buttons = <Widget>[
      if (i.status == DownloadStatus.active || i.status == DownloadStatus.waiting)
        InkIconButton(icon: Icons.pause_rounded, tooltip: 'Pause', size: 32, onPressed: () => _guard(context, () => e.pause(i.gid))),
      if (i.status == DownloadStatus.paused)
        InkIconButton(icon: Icons.play_arrow_rounded, tooltip: 'Resume', size: 32, onPressed: () => _guard(context, () => e.resume(i.gid))),
      if (i.finished && i.mainPath != null) ...[
        InkIconButton(
          icon: onAndroid ? Icons.open_in_new_rounded : Icons.folder_open_rounded,
          tooltip: onAndroid ? 'Open' : 'Show in folder',
          size: 32,
          onPressed: () => openDownloadPath(onAndroid ? i.mainPath! : (i.dir ?? i.mainPath!)),
        ),
        if (gamesLike(i) && (!onAndroid || App.games.pc.installed)) InkIconButton(icon: Icons.sports_esports_rounded, tooltip: 'Add to Games', size: 32, onPressed: () => _addToGames(context)),
      ],
      InkIconButton(
        icon: i.running || i.status == DownloadStatus.paused ? Icons.close_rounded : Icons.playlist_remove_rounded,
        tooltip: i.running || i.status == DownloadStatus.paused ? 'Cancel' : 'Remove from list',
        size: 32,
        onPressed: () => _guard(context, () => e.remove(i.gid)),
      ),
    ];
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 6, 12),
      decoration: BoxDecoration(color: Colors.white.withValues(alpha: .04), borderRadius: BorderRadius.circular(12)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Icon(i.torrent ? Icons.hub_rounded : Icons.insert_drive_file_rounded, size: 18, color: p.inkMuted),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(i.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: InkType.label(p.ink).copyWith(fontWeight: FontWeight.w600, height: 1.3)),
              const SizedBox(height: 3),
              Text(_line(), maxLines: 2, overflow: TextOverflow.ellipsis, style: InkType.caption(bad ? p.danger : p.inkMuted)),
            ]),
          ),
          Row(mainAxisSize: MainAxisSize.min, children: buttons),
        ]),
        if (i.running || i.status == DownloadStatus.paused || i.finished) ...[
          const SizedBox(height: 10),
          Padding(
            padding: const EdgeInsets.only(right: 6),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(3),
              child: LinearProgressIndicator(
                value: i.finished ? 1 : i.progress,
                minHeight: 5,
                backgroundColor: Colors.white.withValues(alpha: .08),
                color: i.status == DownloadStatus.paused ? p.inkFaint : color,
              ),
            ),
          ),
        ],
      ]),
    );
  }

  /// Finished downloads that may hold a game: a program, or a folder of files.
  static bool gamesLike(DownloadItem i) =>
      i.files.length > 1 || i.files.any((f) => RegExp(r'\.(exe|msi|bat|lnk)$', caseSensitive: false).hasMatch(f));
}

Future<void> _guard(BuildContext context, Future<void> Function() fn) async {
  try {
    await fn();
  } catch (e) {
    if (context.mounted) toast(context, e is InkException ? e.message : '$e');
  }
}

/// Paste a link or magnet, or choose a .torrent file. [link] fills the address
/// in (a link opened from your browser, say); [fromBrowser] says where it came from.
Future<void> showAddDownload(BuildContext context, {String? link, bool fromBrowser = false}) async {
  var text = link;
  if (text == null) {
    final clip = await Clipboard.getData('text/plain');
    final pasted = clip?.text?.trim() ?? '';
    if (pasted.startsWith('magnet:?') || RegExp(r'^https?://\S+$').hasMatch(pasted)) text = pasted;
  }
  if (!context.mounted) return;
  await showDialog<void>(context: context, builder: (_) => _AddDownloadDialog(initial: text ?? '', fromBrowser: fromBrowser));
}

class _AddDownloadDialog extends StatefulWidget {
  const _AddDownloadDialog({required this.initial, required this.fromBrowser});
  final String initial;
  final bool fromBrowser;
  @override
  State<_AddDownloadDialog> createState() => _AddDownloadDialogState();
}

class _AddDownloadDialogState extends State<_AddDownloadDialog> {
  late final url = TextEditingController(text: widget.initial);
  final referer = TextEditingController(), agent = TextEditingController();
  bool showHeaders = false, remember = false, edited = false, busy = false;

  /// The site rule's headers fill in until you change them yourself.
  void _fromRule() {
    if (edited) return;
    final r = ruleFor(url.text.trim(), App.settings.siteRules);
    referer.text = r?.referer ?? '';
    agent.text = r?.userAgent ?? '';
    if (r != null && !r.isEmpty) showHeaders = true;
  }

  @override
  void initState() {
    super.initState();
    _fromRule();
    url.addListener(() => setState(_fromRule));
  }

  @override
  void dispose() {
    url.dispose();
    referer.dispose();
    agent.dispose();
    super.dispose();
  }

  String? get _host => url.text.trim().startsWith('magnet:') ? null : SiteRule.hostOf(url.text);

  Future<void> _add() async {
    final text = url.text.trim();
    if (text.isEmpty || busy) return;
    setState(() => busy = true);
    try {
      final ref = referer.text.trim(), ua = agent.text.trim();
      await App.downloads.addDownload(text, App.downloadDir, referer: ref, userAgent: ua);
      final host = _host;
      if (remember && host != null) {
        App.settings.update((s) {
          s.siteRules = [
            for (final r in s.siteRules)
              if (r.host != host) r,
            if (ref.isNotEmpty || ua.isNotEmpty) SiteRule(host: host, referer: ref.isEmpty ? null : ref, userAgent: ua.isEmpty ? null : ua),
          ];
        });
      }
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) toast(context, e is InkException ? [e.message, ?e.hint].join(' ') : '$e');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _torrentFile() async {
    final f = await openFile(acceptedTypeGroups: pickTypes('Torrent files', const ['torrent']) ?? const []);
    if (f == null) return;
    try {
      await App.downloads.addTorrent(await f.readAsBytes(), App.downloadDir);
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) toast(context, e is InkException ? e.message : '$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    final magnet = url.text.trim().startsWith('magnet:');
    final host = _host;
    return Shortcuts(
      shortcuts: const {SingleActivator(LogicalKeyboardKey.gameButtonA): ActivateIntent()},
      child: AlertDialog(
        title: Text(widget.fromBrowser ? 'Download this link?' : 'Add a download'),
        content: SizedBox(
          width: 520,
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (widget.fromBrowser) ...[
                Text('A link was sent to Ink from another app.', style: InkType.caption(p.inkMuted)),
                const SizedBox(height: 10),
              ],
              TextField(
                controller: url,
                autofocus: !widget.fromBrowser,
                decoration: const InputDecoration(labelText: 'Web address or magnet link', hintText: 'https://… or magnet:?xt=…'),
                onSubmitted: (_) => _add(),
              ),
              const SizedBox(height: 10),
              if (!magnet) ...[
                InkButton(
                  label: showHeaders ? 'Hide request headers' : 'Request headers…',
                  icon: showHeaders ? Icons.expand_less_rounded : Icons.tune_rounded,
                  dense: true,
                  style: InkButtonStyle.ghost,
                  onPressed: () => setState(() => showHeaders = !showHeaders),
                ),
                if (showHeaders) ...[
                  const SizedBox(height: 6),
                  TextField(
                    controller: referer,
                    decoration: const InputDecoration(labelText: 'Referer', hintText: 'The page the link came from'),
                    onChanged: (_) => edited = true,
                  ),
                  const SizedBox(height: 6),
                  TextField(
                    controller: agent,
                    decoration: InputDecoration(
                      labelText: 'User-Agent',
                      hintText: 'Leave empty for aria2’s own',
                      suffixIcon: TextButton(
                        onPressed: () => setState(() {
                          agent.text = browserUserAgent;
                          edited = true;
                        }),
                        child: const Text('Use a browser’s'),
                      ),
                    ),
                    onChanged: (_) => edited = true,
                  ),
                  if (host != null)
                    CheckboxListTile(
                      value: remember,
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      controlAffinity: ListTileControlAffinity.leading,
                      title: Text('Use these for every download from $host'),
                      onChanged: (v) => setState(() => remember = v ?? false),
                    ),
                ],
                const SizedBox(height: 4),
              ],
              if (!widget.fromBrowser)
                InkButton(label: 'Choose a .torrent file…', icon: Icons.file_open_rounded, dense: true, style: InkButtonStyle.ghost, onPressed: _torrentFile),
              const SizedBox(height: 10),
              Text('Saves to ${App.downloadDir}. Torrents stop sharing as soon as they finish.', style: InkType.caption(p.inkFaint).copyWith(height: 1.4)),
            ]),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(autofocus: widget.fromBrowser, onPressed: busy ? null : _add, child: const Text('Download')),
        ],
      ),
    );
  }
}

/// The top bar's Downloads button: a badge with how many are running.
class DownloadsButton extends StatelessWidget {
  const DownloadsButton({super.key});

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    return ListenableBuilder(
      listenable: App.downloads,
      builder: (context, _) {
        final e = App.downloads;
        if (e.state == DownloadEngineState.missing && e.items.isEmpty) return const SizedBox.shrink();
        final active = e.items.where((i) => i.running).toList();
        final total = active.fold<int>(0, (n, i) => n + i.total), done = active.fold<int>(0, (n, i) => n + i.done);
        return Padding(
          padding: const EdgeInsets.only(left: 10),
          child: Stack(clipBehavior: Clip.none, alignment: Alignment.center, children: [
            if (active.isNotEmpty)
              SizedBox(
                width: 34,
                height: 34,
                child: CircularProgressIndicator(value: total > 0 ? done / total : null, strokeWidth: 2.5, color: p.seal, backgroundColor: Colors.white12),
              ),
            InkIconButton(icon: Icons.download_rounded, tooltip: active.isEmpty ? 'Downloads' : 'Downloads · ${active.length} running', onPressed: () => showDownloadsDrawer(context)),
          ]),
        );
      },
    );
  }
}
