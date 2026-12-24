import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/models.dart';
import '../core/services.dart';
import '../platform/form_factor.dart';
import '../screens/player_screen.dart';
import '../theme/ink_theme.dart';
import '../ui/primitives.dart';
import '../ui/shell.dart';
import 'addon_media.dart';
import 'local_stream_engine.dart';
import 'stremio_addon_service.dart';

/// Asks the installed addons for streams of [id] and lets you pick one.
/// Arrows / D-pad move, Enter / A picks, Escape / B closes. Returns the chosen stream.
Future<AddonStream?> showAddonStreamPicker(BuildContext context, {required List<String> types, required String id, String? title}) {
  return showDialog<AddonStream>(
    context: context,
    builder: (_) => StreamPicker(types: types, id: id, title: title),
  );
}

class StreamPicker extends StatefulWidget {
  const StreamPicker({super.key, required this.types, required this.id, this.title});

  /// Content types to ask for, in order of preference (`series`, then `anime`).
  final List<String> types;
  final String id;
  final String? title;

  @override
  State<StreamPicker> createState() => _StreamPickerState();
}

class _StreamPickerState extends State<StreamPicker> {
  final List<AddonResult> _results = [];
  final Set<String> _waiting = {};
  StreamSubscription<AddonResult>? _sub;
  String _q = '';
  bool _focused = false;

  void _engineChanged() => setState(() {});

  @override
  void initState() {
    super.initState();
    App.engine.addListener(_engineChanged);
    final asks = App.addons.addons.where((a) => widget.types.any((t) => a.canStream(t, widget.id))).toList();
    _waiting.addAll(asks.map((a) => a.id));
    _sub = App.addons.streamsForAny(widget.types, widget.id).listen((r) {
      if (!mounted) return;
      setState(() {
        _results.add(r);
        _waiting.remove(r.addon.id);
      });
    });
  }

  @override
  void dispose() {
    App.engine.removeListener(_engineChanged);
    _sub?.cancel();
    super.dispose();
  }

  bool _match(AddonStream s) => _q.isEmpty || '${s.name ?? ''} ${s.title ?? ''}'.toLowerCase().contains(_q);

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    final installed = App.addons.addons;
    // Keep the addons in your order, whatever order they answered in.
    final order = {for (final (i, a) in installed.indexed) a.id: i};
    final results = [..._results]..sort((a, b) => (order[a.addon.id] ?? 0).compareTo(order[b.addon.id] ?? 0));
    final total = results.fold<int>(0, (n, r) => n + r.streams.length);
    final firstPlayable = results.expand((r) => r.streams).where((s) => s.playable && _match(s)).firstOrNull;

    Widget body;
    if (installed.isEmpty) {
      body = _Message('No addons installed', 'Add one in Settings → Stremio addons by pasting its manifest.json address.');
    } else if (_waiting.isEmpty && results.isEmpty) {
      body = _Message('No addon can answer for this', 'None of your addons accepts “${widget.id}”. Check the ID, or add an addon that supports it.');
    } else {
      body = ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.only(bottom: 8),
        children: [
          for (final r in results) ...[
            _AddonHeader(result: r),
            for (final s in r.streams.where(_match))
              _StreamRow(
                stream: s,
                autofocus: !_focused && identical(s, firstPlayable),
                onFocus: () => _focused = true,
                onPick: () => Navigator.pop(context, s),
              ),
          ],
          for (final id in _waiting)
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 14, 4, 6),
              child: Row(children: [
                SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: p.inkMuted)),
                const SizedBox(width: 10),
                Expanded(child: Text('Asking ${installed.where((a) => a.id == id).firstOrNull?.name ?? id}…', style: InkType.caption(p.inkMuted))),
              ]),
            ),
        ],
      );
    }

    // Dialogs sit outside the shell's key handling, and browsers don't map Enter
    // or arrows to focus actions by default, so map them here.
    return Shortcuts(
      shortcuts: const {
        SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
        SingleActivator(LogicalKeyboardKey.numpadEnter): ActivateIntent(),
        SingleActivator(LogicalKeyboardKey.gameButtonA): ActivateIntent(),
        SingleActivator(LogicalKeyboardKey.arrowDown): DirectionalFocusIntent(TraversalDirection.down),
        SingleActivator(LogicalKeyboardKey.arrowUp): DirectionalFocusIntent(TraversalDirection.up),
      },
      child: _dialog(context, body, total),
    );
  }

  Widget _dialog(BuildContext context, Widget body, int total) {
    final p = context.ink;
    return Dialog(
      backgroundColor: p.surface,
      insetPadding: EdgeInsets.all(isCompact(context) ? 14 : 32),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 680, maxHeight: 720),
        child: Padding(
          padding: isCompact(context) ? const EdgeInsets.fromLTRB(16, 16, 16, 10) : const EdgeInsets.fromLTRB(24, 22, 24, 12),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(widget.title ?? 'Pick a stream', maxLines: 2, overflow: TextOverflow.ellipsis, style: InkType.heading(p.ink, size: 20).copyWith(fontWeight: FontWeight.w800)),
                  const SizedBox(height: 4),
                  Text(
                    '${widget.id}  ·  ${_waiting.isEmpty ? '$total stream${total == 1 ? '' : 's'}' : 'searching…'}',
                    style: InkType.numeric(p.inkMuted, size: 12),
                  ),
                ]),
              ),
              InkIconButton(icon: Icons.close_rounded, tooltip: 'Close (Esc)', onPressed: () => Navigator.pop(context)),
            ]),
            if (total > 6) ...[
              const SizedBox(height: 12),
              InkSearchField(hint: 'Filter by quality, size, source…', width: double.infinity, onChanged: (v) => setState(() => _q = v.trim().toLowerCase())),
            ],
            const SizedBox(height: 10),
            Flexible(child: FocusTraversalGroup(child: body)),
          ]),
        ),
      ),
    );
  }
}

class _Message extends StatelessWidget {
  const _Message(this.title, this.body);
  final String title, body;

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 28),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Text(title, style: InkType.heading(p.ink, size: 17).copyWith(fontWeight: FontWeight.w700)),
        const SizedBox(height: 8),
        Text(body, textAlign: TextAlign.center, style: InkType.body(p.inkMuted)),
      ]),
    );
  }
}

class _AddonHeader extends StatelessWidget {
  const _AddonHeader({required this.result});
  final AddonResult result;

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    final r = result;
    final note = r.error != null ? 'didn’t answer (${r.error})' : (r.streams.isEmpty ? 'nothing found' : '${r.streams.length}');
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 14, 4, 6),
      child: Row(children: [
        Flexible(
          child: Text(r.addon.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: InkType.label(p.ink).copyWith(fontWeight: FontWeight.w700, fontSize: 14)),
        ),
        const SizedBox(width: 8),
        Flexible(
          child: Text(note, overflow: TextOverflow.ellipsis, style: InkType.caption(r.error != null ? p.danger : p.inkFaint)),
        ),
      ]),
    );
  }
}

class _StreamRow extends StatelessWidget {
  const _StreamRow({required this.stream, required this.onPick, required this.onFocus, this.autofocus = false});
  final AddonStream stream;
  final VoidCallback onPick;
  final VoidCallback onFocus;
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    final s = stream;
    final ok = s.playable;
    final name = (s.name ?? '').trim();
    final detail = (s.title ?? '').trim();
    Widget row(bool h) => AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          margin: const EdgeInsets.symmetric(vertical: 2),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: h ? Colors.white.withValues(alpha: .09) : Colors.white.withValues(alpha: .03),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Padding(
              padding: const EdgeInsets.only(top: 1),
              child: Icon(
                ok ? (s.isTorrent ? Icons.hub_rounded : Icons.play_circle_outline_rounded) : Icons.block_rounded,
                size: 20,
                color: ok ? p.seal : p.inkFaint,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(name.isEmpty ? s.addonName : name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: InkType.label(ok ? p.ink : p.inkFaint).copyWith(fontWeight: FontWeight.w600, height: 1.3)),
                if (detail.isNotEmpty) ...[
                  const SizedBox(height: 3),
                  Text(detail, maxLines: 4, overflow: TextOverflow.ellipsis, style: InkType.caption(ok ? p.inkMuted : p.inkFaint).copyWith(height: 1.4)),
                ],
                if (!ok) ...[
                  const SizedBox(height: 3),
                  Text(
                    !s.isTorrent
                        ? 'No playable address'
                        : switch (App.engine.state) {
                            EngineState.starting => 'Torrent: the streaming engine is starting…',
                            EngineState.off => 'Torrent: turn on the streaming engine in Settings',
                            EngineState.failed => 'Torrent: the streaming engine isn’t running',
                            _ => 'Torrent: this copy of Ink has no streaming engine',
                          },
                    style: InkType.caption(p.inkFaint),
                  ),
                ],
                if (ok && s.isTorrent) ...[
                  const SizedBox(height: 3),
                  Text('Torrent · plays through the built-in engine', style: InkType.caption(p.inkFaint)),
                ],
              ]),
            ),
          ]),
        );
    if (!ok) return row(false);
    return Hover(
      onTap: onPick,
      autofocus: autofocus,
      onFocus: onFocus,
      ring: 10,
      cursor: SystemMouseCursors.click,
      builder: (context, h) => GestureDetector(onTap: onPick, child: row(h)),
    );
  }
}

// ------------------------------------------------------------- episode view

/// From an episode: ask your addons for it, then play the stream you pick.
/// The first time, asks for the title's addon ID (IMDb `tt…` or `kitsu:…`).
Future<void> playFromAddons(BuildContext context, Entry entry, Unit unit, List<Unit> units) async {
  var t = App.library[entry.key]?.tracking;
  if (t?.addonId == null) {
    final ok = await editAddonId(context, entry);
    if (!ok || !context.mounted) return;
    t = App.library[entry.key]?.tracking;
  }
  final titleId = t!.addonId!;
  final movie = units.length == 1;
  final ep = unit.number?.round() ?? (units.indexWhere((u) => u.path == unit.path) + 1);
  final id = addonEpisodeId(titleId, type: movie ? 'movie' : 'series', season: t.addonSeason, episode: ep);
  final s = await showAddonStreamPicker(
    context,
    types: movie ? const ['movie', 'anime'] : const ['series', 'anime'],
    id: id,
    title: '${entry.title} · ${unit.name}',
  );
  if (s == null || !context.mounted) return;
  if (s.isTorrent && !await confirmTorrentNotice(context)) return;
  if (!context.mounted) return;
  final video = videoFromAddon(s);
  await Navigator.of(context, rootNavigator: true).push(inkRoute(PlayerScreen(entry: entry, units: units, start: unit, direct: video)));
}

/// Sets which ID addons know this title by. Returns false if cancelled.
Future<bool> editAddonId(BuildContext context, Entry entry) async {
  final t = App.library[entry.key]?.tracking;
  final id = TextEditingController(text: t?.addonId ?? '');
  final season = TextEditingController(text: '${t?.addonSeason ?? 1}');
  final r = await showDialog<bool>(
    context: context,
    builder: (context) {
      final p = context.ink;
      return AlertDialog(
        title: const Text('Addon ID for this title'),
        content: SizedBox(
          width: 440,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(
              'Addons look titles up by ID: an IMDb ID like tt0388629 (from the title’s imdb.com address) or a Kitsu ID like kitsu:12. '
              'Use whichever your addons support.',
              style: InkType.caption(p.inkMuted).copyWith(height: 1.45),
            ),
            const SizedBox(height: 14),
            TextField(controller: id, autofocus: true, decoration: const InputDecoration(labelText: 'ID', hintText: 'tt0388629 or kitsu:12')),
            const SizedBox(height: 10),
            TextField(
              controller: season,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Season (IMDb shows only)'),
              onSubmitted: (_) => Navigator.pop(context, true),
            ),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Save')),
        ],
      );
    },
  );
  if (r != true) return false;
  final value = normalizeAddonId(id.text);
  if (value == null) {
    if (context.mounted) toast(context, 'That doesn’t look like an IMDb (tt…) or Kitsu (kitsu:…) ID.');
    return false;
  }
  App.library.editTracking(entry, (t) {
    t.addonId = value;
    t.addonSeason = int.tryParse(season.text.trim());
  });
  return true;
}

/// Accepts `tt0388629`, an imdb.com address, `kitsu:12`, or other `prefix:id` forms.
String? normalizeAddonId(String input) {
  final s = input.trim();
  final imdb = RegExp(r'tt\d{5,}').firstMatch(s);
  if (imdb != null) return imdb.group(0);
  if (RegExp(r'^[a-z]+:[\w-]+$').hasMatch(s)) return s;
  return null;
}
