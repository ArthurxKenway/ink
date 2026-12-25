import 'dart:async';
import 'dart:convert';

import '../core/models.dart' show InkException;
import 'music_models.dart';

/// Where yt-dlp lives and how it runs. The desktop version keeps Ink's own copy in
/// its data folder; tests pass a fake.
abstract class YtDlpHost {
  bool get supported;

  /// Ink's copy of yt-dlp, if it's been downloaded.
  Future<String?> installed();

  /// Downloads yt-dlp (checked against its published checksum) and returns its path.
  Future<String> install({void Function(double progress)? onProgress});

  /// Lets yt-dlp update itself (`-U`). True if it ran.
  Future<bool> update(String exe);

  YtRun run(String exe, List<String> args);
}

/// One yt-dlp run: its output lines as they come, and how it ended.
abstract class YtRun {
  Stream<String> get lines;
  Future<int> get exitCode;
  String get errors;
  void kill();
}

/// The YouTube Music lookups the Music tab needs, through yt-dlp.
class YtDlp {
  YtDlp(this.host, {this.proxy});
  final YtDlpHost host;

  /// The proxy to use, while Ink's unblocking is on; empty for none.
  final Future<String> Function()? proxy;
  String? _exe;

  bool get supported => host.supported;

  Future<String?> find() async => _exe ??= await host.installed();

  Future<String> install({void Function(double progress)? onProgress}) async =>
      _exe = await host.install(onProgress: onProgress);

  static const _common = ['--ignore-config', '--no-warnings', '--no-colors', '--socket-timeout', '15'];

  static String _musicSearch(String query, String filter) =>
      'https://music.youtube.com/search?q=${Uri.encodeQueryComponent(query)}#$filter';

  /// Songs on YouTube Music for [query]: titles only; [details] fills in the rest.
  Future<List<Track>> searchSongs(String query, {int limit = 20}) async {
    final j = await _json(['--flat-playlist', '-J', '--playlist-end', '$limit', _musicSearch(query, 'songs')]);
    return [for (final e in (j['entries'] as List? ?? const [])) if (e is Map) ?trackFromFlat(e)];
  }

  /// Albums on YouTube Music for [query], as their page addresses (titles come with [album]).
  Future<List<String>> searchAlbums(String query, {int limit = 6}) async {
    final j = await _json(['--flat-playlist', '-J', '--playlist-end', '$limit', _musicSearch(query, 'albums')]);
    return [
      for (final e in (j['entries'] as List? ?? const []))
        if (e is Map && e['url'] is String && (e['url'] as String).contains('/browse/MPRE')) e['url'] as String,
    ];
  }

  /// Albums with their tracks, one yt-dlp run for all of them.
  Stream<TrackList> albums(List<String> urls) async* {
    if (urls.isEmpty) return;
    await for (final line in _lines(['--flat-playlist', '-J', ...urls])) {
      final j = _decode(line);
      if (j == null) continue;
      // The address it was asked for (yt-dlp follows albums to their playlist).
      final id = (j['original_url'] ?? j['webpage_url'] ?? j['id'] ?? '').toString();
      final a = albumFromFlat(j, id: id);
      if (a != null && a.loaded) yield a;
    }
  }

  /// Music videos on YouTube Music for [query].
  Future<List<Track>> searchVideos(String query, {int limit = 12}) async {
    final j = await _json(['--flat-playlist', '-J', '--playlist-end', '$limit', _musicSearch(query, 'videos')]);
    return [for (final e in (j['entries'] as List? ?? const [])) if (e is Map) ?trackFromFlat(e)];
  }

  /// Playlists people made, for [query], as addresses [playlists] can open.
  Future<List<String>> searchPlaylists(String query, {int limit = 6}) async {
    final j = await _json(['--flat-playlist', '-J', '--playlist-end', '$limit', _musicSearch(query, 'community playlists')]);
    return [
      for (final e in (j['entries'] as List? ?? const []))
        if (e is Map && e['url'] is String) ?playlistUrl(e['url'] as String),
    ];
  }

  /// Playlists with their songs (the first [limit] of each), one yt-dlp run for all.
  Stream<TrackList> playlists(List<String> urls, {int limit = 100}) async* {
    if (urls.isEmpty) return;
    await for (final line in _lines(['--flat-playlist', '-J', '--playlist-end', '$limit', ...urls])) {
      final j = _decode(line);
      if (j == null) continue;
      final pl = playlistFromFlat(j);
      if (pl != null && pl.loaded) yield pl;
    }
  }

  /// Audio format to ask for; see [AudioQuality].
  String format = AudioQuality.high.format;

  /// Downloads a song's audio (no converting, so no ffmpeg needed) into [dir],
  /// reporting progress from 0 to 1. Returns the file's path.
  Future<String> download(String id, String dir, {void Function(double progress)? onProgress, String? format}) async {
    String? path;
    await for (final line in _lines([
      '--newline',
      '--no-playlist',
      '--no-part',
      '--progress-template',
      'download:%(progress._percent_str)s',
      '--print',
      'after_move:filepath',
      '--no-quiet',
      '-f',
      format ?? this.format,
      '-o',
      '$dir/%(id)s.%(ext)s',
      'https://music.youtube.com/watch?v=$id',
    ])) {
      final pct = RegExp(r'^\s*([\d.]+)%').firstMatch(line);
      if (pct != null) {
        onProgress?.call((double.tryParse(pct.group(1)!) ?? 0) / 100);
      } else if (line.contains(id) && !line.startsWith('[')) {
        path = line.trim();
      }
    }
    if (path == null) throw InkException('The download didn’t finish.');
    return path;
  }

  /// Full details and a playable audio stream for each song, as each is found.
  Stream<(Track, AudioStream?)> details(List<String> ids, {String? format}) async* {
    if (ids.isEmpty) return;
    await for (final line in _lines([
      '-j',
      '--no-playlist',
      '-f',
      format ?? this.format,
      for (final id in ids) 'https://music.youtube.com/watch?v=$id',
    ])) {
      final j = _decode(line);
      if (j == null) continue;
      final r = trackFromFull(j);
      if (r != null) yield r;
    }
  }

  /// A radio of songs like [id] (YouTube's mix for it), [id] first.
  Future<List<Track>> mix(String id, {int limit = 30}) async {
    final j = await _json(['--flat-playlist', '-J', '--playlist-end', '$limit', 'https://www.youtube.com/watch?v=$id&list=RDAMVM$id']);
    return [for (final e in (j['entries'] as List? ?? const [])) if (e is Map) ?trackFromFlat(e)];
  }

  // ---------------------------------------------------------------- running it

  Future<String> _need() async {
    final exe = await find();
    if (exe == null) throw InkException('yt-dlp isn’t set up yet.', hint: 'Open Music to download it.');
    return exe;
  }

  Future<Map> _json(List<String> args) async {
    final out = <String>[];
    await for (final l in _lines(args)) {
      out.add(l);
    }
    final j = _decode(out.join('\n'));
    if (j == null) throw InkException('YouTube sent back something Ink couldn’t read.');
    return j;
  }

  Stream<String> _lines(List<String> args) async* {
    final exe = await _need();
    final via = await proxy?.call() ?? '';
    final run = host.run(exe, [..._common, if (via.isNotEmpty) ...['--proxy', via], ...args]);
    var any = false;
    try {
      await for (final l in run.lines) {
        if (l.trim().isEmpty) continue;
        any = true;
        yield l;
      }
      final code = await run.exitCode;
      if (code != 0 && !any) throw explainError(run.errors);
    } finally {
      // The listener stopped early (a new search replaced this one): end the run too.
      run.kill();
    }
  }

  static Map? _decode(String s) {
    try {
      final j = jsonDecode(s);
      return j is Map ? j : null;
    } catch (_) {
      return null;
    }
  }
}

/// [format], but the audio in segments if there is any: YouTube sometimes sends only
/// the start of a whole file.
String segmentedFormat(String format) => 'bestaudio[protocol^=m3u8]/$format';

/// yt-dlp's error output as something to show.
InkException explainError(String stderr) {
  final s = stderr.toLowerCase();
  if (s.contains('confirm you') && s.contains('not a bot')) {
    return InkException('YouTube is asking this connection to sign in before it plays music.',
        hint: 'This usually passes after a while. Try again later, or from another network.');
  }
  if (s.contains('video unavailable') || s.contains('private video')) {
    return InkException('This song isn’t available.', hint: 'It may be removed, private or blocked in your country.');
  }
  if (s.contains('getaddrinfo') || s.contains('unable to download') || s.contains('timed out')) {
    return InkException('Couldn’t reach YouTube.', hint: 'Check your internet connection.');
  }
  final last = stderr.trim().split('\n').where((l) => l.trim().isNotEmpty).lastOrNull;
  return InkException(last == null ? 'yt-dlp stopped without saying why.' : last.replaceFirst(RegExp(r'^ERROR:\s*'), ''));
}
