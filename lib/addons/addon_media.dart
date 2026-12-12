import 'package:flutter/material.dart';

import '../core/models.dart';
import '../core/services.dart';
import '../screens/player_screen.dart';
import '../ui/shell.dart';
import 'local_stream_engine.dart';
import 'stream_picker.dart';
import 'stremio_addon_service.dart';

/// Addon titles are ordinary entries (source `stremio`, path `type/id`), so your list,
/// history, progress, Continue watching and backups all work for them as for anime.
Entry entryFromMeta(AddonMeta m) => Entry(
      sourceId: addonSource,
      kind: MediaKind.anime,
      path: '${m.type}/${m.id}',
      title: m.name,
      cover: m.poster,
      summary: m.description,
      genres: m.genres,
      extra: {
        'type': m.type,
        'id': m.id,
        'background': ?m.background,
        'logo': ?m.logo,
        'year': ?m.releaseInfo,
      },
    );

/// The addon type (`movie`, `series`…) and ID of an addon entry.
(String type, String id) addonRef(Entry e) {
  final i = e.path.indexOf('/');
  return (e.path.substring(0, i), e.path.substring(i + 1));
}

/// Episodes as units: the unit path is the video ID addons know it by.
/// A movie is one unit whose path is the movie's own ID.
List<Unit> unitsFromMeta(AddonMeta m) {
  if (m.isMovie) return [Unit(path: m.id, name: m.name, number: 1)];
  final seasons = m.seasons.length > 1;
  return [
    for (final v in m.videos)
      Unit(
        path: v.id,
        name: v.title,
        number: v.episode?.toDouble(),
        date: v.released?.toIso8601String().substring(0, 10),
        extra: {
          'season': ?v.season,
          'label': seasons || (v.season ?? 1) != 1 ? 'S${v.season ?? 1} E${v.episode ?? '?'}' : 'E${v.episode ?? '?'}',
        },
      ),
  ];
}

/// The addon you last picked a stream from, per title: the next episode
/// tries it first, so a show keeps playing from the same place.
final Map<String, String> _preferred = {};

/// Content types to ask streams for, most specific first.
List<String> _typesFor(String type) => {type, if (type == 'series') 'anime', if (type == 'anime') 'series'}.toList();

/// Pick a stream from your addons, then play it. Later episodes play on their own.
Future<void> playAddonUnit(BuildContext context, Entry entry, Unit unit, List<Unit> units) async {
  final (type, _) = addonRef(entry);
  final s = await showAddonStreamPicker(context, types: _typesFor(type), id: unit.path, title: units.length == 1 ? entry.title : '${entry.title} · ${unit.name}');
  if (s == null || !context.mounted) return;
  if (s.isTorrent && !await confirmTorrentNotice(context)) return;
  if (!context.mounted) return;
  _preferred[entry.key] = s.addonName;
  await Navigator.of(context, rootNavigator: true).push(inkRoute(PlayerScreen(
    entry: entry,
    units: units,
    start: unit,
    direct: videoFromAddon(s),
    resolve: (u) => addonVideos(entry, u),
  )));
}

/// Every playable stream for [unit], the addon you last used first.
Future<List<VideoStream>> addonVideos(Entry entry, Unit unit) async {
  final (type, _) = addonRef(entry);
  final results = await App.addons.streamsForAny(_typesFor(type), unit.path).toList();
  final order = {for (final (i, a) in App.addons.addons.indexed) a.id: i};
  final want = _preferred[entry.key];
  results.sort((a, b) {
    final pa = a.addon.name == want ? -1 : order[a.addon.id] ?? 0;
    final pb = b.addon.name == want ? -1 : order[b.addon.id] ?? 0;
    return pa.compareTo(pb);
  });
  // Direct links first (no warm-up), torrents after them when the engine runs.
  final list = [
    for (final r in results) for (final s in r.streams) if (s.isDirect) videoFromAddon(s),
    if (App.engine.running && App.settings.torrentNoticeSeen)
      for (final r in results) for (final s in r.streams) if (s.isTorrent) videoFromAddon(s),
  ];
  if (list.isEmpty) {
    final any = results.any((r) => r.streams.isNotEmpty);
    throw InkException(
      any ? 'Your addons only found torrents for this one.' : 'None of your addons found a stream for this.',
      hint: any ? 'Turn on the streaming engine in Settings → Stremio addons, or use an addon set up with a debrid service.' : null,
    );
  }
  return list;
}

VideoStream videoFromAddon(AddonStream s) {
  var label = (s.name ?? '').replaceAll(RegExp(r'\s+'), ' ').trim();
  if (label.length > 36) label = '${label.substring(0, 35)}…';
  return VideoStream(
    url: s.isDirect ? s.url! : LocalStreamEngine.streamUrl(s),
    quality: label.isEmpty ? s.addonName : '${s.addonName} · $label',
    headers: s.headers,
    subtitles: [for (final x in s.subtitles) MediaTrack(x.url, x.lang)],
  );
}

/// Once, before the first torrent plays: how torrent streaming works.
Future<bool> confirmTorrentNotice(BuildContext context) async {
  if (App.settings.torrentNoticeSeen) return true;
  final ok = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Playing a torrent stream'),
      content: const SizedBox(
        width: 460,
        child: Text(
          'Ink’s streaming engine downloads this video from other people and, while it plays, shares the pieces it has with them. '
          'Those people can see your IP address, and what you can legally stream this way depends on where you live and on the video. '
          'Only play things you have the right to.\n\n'
          'The first seconds may take a moment while the engine finds peers. You can turn the engine off in Settings → Stremio addons.',
          style: TextStyle(height: 1.45),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
        FilledButton(autofocus: true, onPressed: () => Navigator.pop(context, true), child: const Text('Play')),
      ],
    ),
  );
  if (ok == true) App.settings.update((s) => s.torrentNoticeSeen = true);
  return ok == true;
}
