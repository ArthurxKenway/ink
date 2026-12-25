/// Songs, albums and playlists for the Music tab. Everything comes from YouTube
/// through yt-dlp; ids are YouTube video ids (songs) and browse/playlist ids.
library;

import 'dart:convert';

/// A song.
class Track {
  // ignore: prefer_initializing_formals
  Track({required this.id, required this.title, this.artist = '', this.album, this.albumId, this.duration, this.year, this.trackNo, String? art}) : _art = art;

  /// A song from a file on this computer (Local Music).
  factory Track.local(String path, {required String title, String artist = '', String? album, Duration? duration, int? year, int? trackNo, String? art}) =>
      Track(id: 'file:$path', title: title, artist: artist, album: album, duration: duration, year: year, trackNo: trackNo, art: art);

  final String id;
  String title;

  /// "Daft Punk, Pharrell Williams". Empty until it's known.
  String artist;
  String? album;
  String? albumId;
  Duration? duration;
  int? year;

  /// Its place on the album (local files).
  int? trackNo;
  String? _art;

  /// "1.9B plays", from YouTube Music (not kept).
  String? plays;

  /// Marked explicit on YouTube Music.
  bool explicit = false;

  /// A music video rather than the song itself (not kept).
  bool video = false;

  /// A file on this computer rather than a song on YouTube.
  bool get isLocal => id.startsWith('file:');
  String? get path => isLocal ? id.substring(5) : null;

  /// Each artist on its own ("Daft Punk", "Pharrell Williams").
  List<String> get artists => [for (final a in artist.split(', ')) if (a.trim().isNotEmpty) a.trim()];
  String get mainArtist => artists.firstOrNull ?? '';

  /// Square-ish cover art: what yt-dlp found, else YouTube's own thumbnail for the video.
  String get art => _art ?? (isLocal ? '' : 'https://i.ytimg.com/vi/$id/hqdefault.jpg');
  set art(String v) => _art = v;
  bool get hasArt => _art != null;

  /// Full details (artist, album, length) have been looked up.
  bool get detailed => artist.isNotEmpty && duration != null;

  String get pageUrl => isLocal ? path! : 'https://music.youtube.com/watch?v=$id';

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        if (artist.isNotEmpty) 'artist': artist,
        if (album != null) 'album': album,
        if (albumId != null) 'albumId': albumId,
        if (duration != null) 'duration': duration!.inSeconds,
        if (year != null) 'year': year,
        if (trackNo != null) 'no': trackNo,
        if (_art != null) 'art': _art,
        if (explicit) 'e': true,
      };

  static Track? fromJson(Object? j) {
    if (j is! Map || j['id'] is! String || j['title'] is! String) return null;
    final d = j['duration'];
    return Track(
      id: j['id'],
      title: j['title'],
      artist: j['artist'] is String ? j['artist'] : '',
      album: j['album'] is String ? j['album'] : null,
      albumId: j['albumId'] is String ? j['albumId'] : null,
      duration: d is num ? Duration(seconds: d.round()) : null,
      year: j['year'] is int ? j['year'] : null,
      trackNo: j['no'] is int ? j['no'] : null,
      art: j['art'] is String ? j['art'] : null,
    )..explicit = j['e'] == true;
  }

  /// Takes the details [other] knows that this one doesn't.
  void merge(Track other) {
    if (other.id != id) return;
    if (other.title.isNotEmpty) title = other.title;
    if (other.artist.isNotEmpty) artist = other.artist;
    album = other.album ?? album;
    albumId = other.albumId ?? albumId;
    duration = other.duration ?? duration;
    year = other.year ?? year;
    trackNo = other.trackNo ?? trackNo;
    if (other.hasArt) art = other.art;
    plays = other.plays ?? plays;
    explicit = explicit || other.explicit;
  }

  @override
  bool operator ==(Object other) => other is Track && other.id == id;
  @override
  int get hashCode => id.hashCode;
}

/// An album from YouTube Music, or a playlist you made in Ink.
class TrackList {
  TrackList({
    required this.id,
    required this.title,
    this.subtitle = '',
    this.art,
    List<Track>? tracks,
    this.kind = TrackListKind.album,
    this.description = '',
    this.pinned = false,
    DateTime? saved,
    Map<String, int>? added,
  })  : tracks = tracks ?? [],
        saved = saved ?? DateTime.now(),
        added = added ?? {};

  /// For albums, the YouTube Music browse id or playlist url; for your playlists, a local id.
  final String id;
  String title;
  String subtitle;
  String? art;
  final List<Track> tracks;
  final TrackListKind kind;
  String description;
  bool pinned;

  /// "Single · 2022" or "50 songs", from YouTube Music.
  String? note;

  /// When it was made or saved to your library.
  DateTime saved;

  /// When you last played it (for sorting your library by "Recents").
  DateTime? played;

  /// For your playlists: when each song was added (ms since epoch), by song id.
  final Map<String, int> added;

  /// You made it (and can rename, reorder and delete it).
  bool get mine => kind == TrackListKind.playlist;

  /// Up to four different covers, for a playlist's mosaic.
  List<String> get mosaic {
    final seen = <String>{};
    return [for (final t in tracks) if (seen.add(t.album ?? t.id)) t.art].take(4).toList();
  }

  /// The tracks are known (albums are found by search before their tracks are looked up).
  bool get loaded => tracks.isNotEmpty;

  Duration get length => tracks.fold(Duration.zero, (a, t) => a + (t.duration ?? Duration.zero));

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'subtitle': subtitle,
        if (art != null) 'art': art,
        'kind': kind.name,
        if (description.isNotEmpty) 'description': description,
        if (note != null) 'note': note,
        if (pinned) 'pinned': true,
        'saved': saved.millisecondsSinceEpoch,
        if (played != null) 'played': played!.millisecondsSinceEpoch,
        if (added.isNotEmpty) 'added': added,
        'tracks': [for (final t in tracks) t.toJson()],
      };

  static TrackList? fromJson(Object? j) {
    if (j is! Map || j['id'] is! String || j['title'] is! String) return null;
    return TrackList(
      id: j['id'],
      title: j['title'],
      subtitle: j['subtitle'] is String ? j['subtitle'] : '',
      art: j['art'] is String ? j['art'] : null,
      kind: TrackListKind.values.asNameMap()[j['kind']] ?? TrackListKind.album,
      tracks: [for (final t in (j['tracks'] is List ? j['tracks'] as List : const [])) ?Track.fromJson(t)],
      description: j['description'] is String ? j['description'] : '',
      pinned: j['pinned'] == true,
      saved: j['saved'] is int ? DateTime.fromMillisecondsSinceEpoch(j['saved']) : null,
      added: {
        if (j['added'] is Map)
          for (final e in (j['added'] as Map).entries)
            if (e.value is int) '${e.key}': e.value as int,
      },
    )
      ..played = j['played'] is int ? DateTime.fromMillisecondsSinceEpoch(j['played']) : null
      ..note = j['note'] is String ? j['note'] : null;
  }
}

/// album: from YouTube Music. playlist: one you made. online: a playlist someone
/// made on YouTube or YouTube Music. mix: a radio of similar songs.
enum TrackListKind { album, playlist, online, mix }

/// An artist. [id] is their YouTube Music channel, when known.
class Artist {
  Artist(this.name, {this.art, this.id});
  final String name;
  String? art;
  String? id;

  /// "75.3M monthly audience", from YouTube Music (not kept).
  String? note;

  Map<String, dynamic> toJson() => {'name': name, if (art != null) 'art': art, if (id != null) 'id': id};
  static Artist? fromJson(Object? j) => j is Map && j['name'] is String
      ? Artist(j['name'], art: j['art'] is String ? j['art'] : null, id: j['id'] is String ? j['id'] : null)
      : null;

  @override
  bool operator ==(Object other) => other is Artist && other.name.toLowerCase() == name.toLowerCase();
  @override
  int get hashCode => name.toLowerCase().hashCode;
}

/// What a search can be narrowed to.
enum MusicFilter {
  all('All'),
  songs('Songs'),
  albums('Albums'),
  artists('Artists'),
  playlists('Playlists'),
  videos('Videos');

  const MusicFilter(this.label);
  final String label;
}

/// What a search finds.
class MusicResults {
  MusicResults(this.query, {List<Track>? songs, List<TrackList>? albums})
      : songs = songs ?? [],
        albums = albums ?? [];
  final String query;
  final List<Track> songs;
  final List<TrackList> albums;
  final List<TrackList> playlists = [];
  final List<Track> videos = [];

  /// YouTube Music's top result: a [Track], [Artist] or [TrackList].
  Object? top;

  /// Artists YouTube Music found (else they're gathered from the songs).
  final List<Artist> found = [];

  /// Where each kind's next page starts.
  final Map<MusicFilter, String> more = {};

  /// Which kinds have been looked up (each filter is searched the first time it's picked).
  final Set<MusicFilter> loaded = {};
  final Set<MusicFilter> loading = {};

  /// Artists, from the songs found: the artist named like the search first.
  List<Artist> get artists {
    if (found.isNotEmpty) return found;
    final out = <Artist>[];
    for (final t in songs) {
      for (final a in t.artists) {
        final artist = Artist(a, art: t.art);
        if (!out.contains(artist)) out.add(artist);
      }
    }
    final q = query.toLowerCase();
    out.sort((a, b) => (b.name.toLowerCase() == q ? 1 : 0) - (a.name.toLowerCase() == q ? 1 : 0));
    return out;
  }

  bool get isEmpty => songs.isEmpty && albums.isEmpty && playlists.isEmpty && videos.isEmpty;
}

/// A word of word-synced lyrics.
class LyricWord {
  const LyricWord(this.text, this.at);
  final String text;
  final Duration at;
}

/// A line of lyrics; [at] is set for synced lyrics, [words] for word-synced ones.
class LyricLine {
  const LyricLine(this.text, {this.at, this.words});
  final String text;
  final Duration? at;
  final List<LyricWord>? words;
}

/// How well lyrics follow the song: by word, by line, or not at all.
enum LyricTiming { none, lines, words }

LyricTiming lyricTiming(List<LyricLine>? l) {
  if (l == null || l.isEmpty || l.first.at == null) return LyricTiming.none;
  return l.any((x) => x.words != null) ? LyricTiming.words : LyricTiming.lines;
}

final _wordStamp = RegExp(r'<(\d+):(\d+(?:\.\d+)?)>');

Duration _stamp(Match m) => Duration(milliseconds: (int.parse(m.group(1)!) * 60000 + double.parse(m.group(2)!) * 1000).round());

/// Lyrics as LRC ("[01:02.50] words"), LRC with word timings ("<01:02.50>word"), or plain text.
List<LyricLine> parseLyrics(String text) {
  final timed = RegExp(r'\[(\d+):(\d+(?:\.\d+)?)\]');
  final out = <LyricLine>[];
  var anyTimed = false;
  for (final raw in const LineSplitter().convert(text)) {
    final stamps = timed.allMatches(raw).toList();
    final body = raw.replaceAll(timed, '');
    final words = body.replaceAll(_wordStamp, '').replaceAll(RegExp(r'\s+'), ' ').trim();
    List<LyricWord>? wordTimes;
    final ws = _wordStamp.allMatches(body).toList();
    if (ws.isNotEmpty) {
      wordTimes = [];
      for (var i = 0; i < ws.length; i++) {
        final end = i + 1 < ws.length ? ws[i + 1].start : body.length;
        final w = body.substring(ws[i].end, end);
        if (w.trim().isNotEmpty) wordTimes.add(LyricWord(w, _stamp(ws[i])));
      }
      // Words before the first stamp start with the line.
      final lead = body.substring(0, ws.first.start);
      if (lead.trim().isNotEmpty && stamps.isNotEmpty) wordTimes.insert(0, LyricWord(lead, _stamp(stamps.first)));
      if (wordTimes.isEmpty) wordTimes = null;
    }
    if (stamps.isEmpty) {
      // Tags like [ar: Artist] carry no words to show.
      if (RegExp(r'^\[[a-z]+:.*\]$').hasMatch(raw.trim())) continue;
      out.add(LyricLine(words));
      continue;
    }
    anyTimed = true;
    for (final m in stamps) {
      out.add(LyricLine(words, at: _stamp(m), words: stamps.length == 1 ? wordTimes : null));
    }
  }
  if (anyTimed) {
    out.removeWhere((l) => l.at == null && l.text.isEmpty);
    out.sort((a, b) => (a.at ?? Duration.zero).compareTo(b.at ?? Duration.zero));
  }
  while (out.isNotEmpty && out.first.text.isEmpty) {
    out.removeAt(0);
  }
  return out;
}

/// Equalizer bands (Hz) and presets (dB per band).
const eqBands = [31, 62, 125, 250, 500, 1000, 2000, 4000, 8000, 16000];
const eqPresets = <String, List<double>>{
  'Flat': [0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
  'Bass boost': [6, 5, 4, 2, 0, 0, 0, 0, 0, 0],
  'Bass reducer': [-6, -5, -4, -2, 0, 0, 0, 0, 0, 0],
  'Treble boost': [0, 0, 0, 0, 0, 1, 2, 4, 5, 6],
  'Vocal': [-2, -2, -1, 1, 3, 4, 3, 1, 0, -1],
  'Acoustic': [4, 3, 2, 1, 1, 1, 2, 3, 3, 2],
  'Electronic': [4, 4, 2, 0, -1, 1, 0, 2, 4, 4],
  'Hip-hop': [5, 4, 2, 3, -1, -1, 1, -1, 2, 3],
  'Rock': [5, 4, 2, 0, -1, -1, 1, 3, 4, 4],
  'Piano': [2, 1, 0, 1, 2, 1, 3, 4, 3, 2],
  'Small speakers': [-4, -2, 3, 4, 3, 2, 2, 3, 2, 0],
  'Late night': [3, 3, 2, 1, 0, -1, -2, -2, -3, -3],
};

/// mpv's audio filter for the equalizer bands (empty when all are flat).
String eqFilter(List<double> gains) {
  if (gains.every((g) => g == 0)) return '';
  return [
    for (final (i, f) in eqBands.indexed)
      if (gains[i] != 0) 'lavfi-equalizer=f=$f:width_type=o:width=1:g=${gains[i].toStringAsFixed(1)}',
  ].join(',');
}

/// How good the audio is, and how much data it uses.
enum AudioQuality {
  low('Low', 'About 50 kbps', 'bestaudio[abr<=70]/worstaudio/bestaudio'),
  normal('Normal', 'About 130 kbps', 'bestaudio[acodec=opus][abr<=140]/bestaudio[abr<=140]/bestaudio'),
  high('Very high', 'The best there is (up to about 160 kbps)', 'bestaudio[acodec=opus]/bestaudio/best');

  const AudioQuality(this.label, this.detail, this.format);
  final String label, detail, format;
}

/// A playable audio stream for a song, valid until [expires].
class AudioStream {
  AudioStream(this.url, {this.headers = const {}, DateTime? expires, this.segments})
      : expires = expires ?? DateTime.now().add(const Duration(hours: 5));
  final String url;
  final Map<String, String> headers;
  final DateTime expires;

  /// What [url] holds, when it's a finished list of segments: the player starts seconds
  /// sooner when it's handed the list than when it gets it itself.
  final String? segments;

  /// Leaves a few minutes so a song never starts on a link about to run out.
  bool get fresh => DateTime.now().isBefore(expires.subtract(const Duration(minutes: 10)));
}

// ------------------------------------------------------------------ parsing yt-dlp output

/// A song from a YouTube Music search or a mix, as `--flat-playlist` lists it.
Track? trackFromFlat(Map e) {
  final id = e['id'];
  final title = e['title'];
  if (id is! String || id.length != 11 || title is! String || title.isEmpty) return null;
  final d = e['duration'];
  return Track(
    id: id,
    title: title,
    artist: _artistOf(e) ?? '',
    duration: d is num ? Duration(seconds: d.round()) : null,
  );
}

/// A song with its full details, from `yt-dlp -j` on its page. Returns the stream too
/// when a format was chosen.
(Track, AudioStream?)? trackFromFull(Map j) {
  final id = j['id'];
  if (id is! String) return null;
  final d = j['duration'];
  final t = Track(
    id: id,
    title: (j['track'] is String && (j['track'] as String).isNotEmpty ? j['track'] : j['title']) as String? ?? id,
    artist: _artistOf(j) ?? '',
    album: j['album'] is String ? j['album'] : null,
    duration: d is num ? Duration(seconds: d.round()) : null,
    year: j['release_year'] is int
        ? j['release_year']
        : int.tryParse(((j['release_date'] ?? j['upload_date']) as String? ?? '').padRight(4).substring(0, 4)),
    art: _bestSquareArt(j),
  );
  final url = j['url'];
  AudioStream? stream;
  if (url is String && url.startsWith('http')) {
    stream = AudioStream(
      url,
      headers: {for (final e in ((j['http_headers'] as Map?) ?? const {}).entries) '${e.key}': '${e.value}'},
      expires: streamExpiry(url),
    );
  }
  return (t, stream);
}

/// An album page (`--flat-playlist -J` on a YouTube Music album).
TrackList? albumFromFlat(Map j, {required String id}) {
  final entries = j['entries'];
  if (entries is! List) return null;
  var title = j['title'] is String ? j['title'] as String : '';
  title = title.replaceFirst(RegExp(r'^(Album|EP|Single) - '), '');
  final tracks = [for (final e in entries) if (e is Map) ?trackFromFlat(e)];
  final artist = tracks.isEmpty ? '' : tracks.first.artist;
  final art = _bestArt(j);
  for (final t in tracks) {
    t.album ??= title;
    t.albumId ??= id;
    if (art != null && !t.hasArt) t.art = art;
  }
  return TrackList(id: id, title: title, subtitle: artist, art: art, tracks: tracks);
}

/// A playlist page (`--flat-playlist -J` on a YouTube or YouTube Music playlist).
TrackList? playlistFromFlat(Map j) {
  final entries = j['entries'];
  if (entries is! List) return null;
  final id = (j['original_url'] ?? j['webpage_url'] ?? j['id'] ?? '').toString();
  final tracks = [for (final e in entries) if (e is Map) ?trackFromFlat(e)];
  final owner = [j['uploader'], j['channel']].whereType<String>().firstOrNull ?? '';
  return TrackList(
    id: id,
    title: j['title'] is String ? j['title'] : 'Playlist',
    subtitle: owner.replaceFirst(RegExp(r' - Topic$'), ''),
    description: j['description'] is String ? j['description'] : '',
    art: _bestArt(j),
    tracks: tracks,
    kind: TrackListKind.online,
  );
}

/// A YouTube Music browse address for a playlist ("…/browse/VLPL…") as the playlist's own address.
String? playlistUrl(String url) {
  final u = Uri.tryParse(url);
  if (u == null) return null;
  final list = u.queryParameters['list'];
  if (list != null && list.isNotEmpty) return 'https://www.youtube.com/playlist?list=$list';
  final seg = u.pathSegments;
  if (seg.length == 2 && seg[0] == 'browse' && seg[1].startsWith('VL')) return 'https://www.youtube.com/playlist?list=${seg[1].substring(2)}';
  return null;
}

String? _artistOf(Map e) {
  final artists = e['artists'];
  if (artists is List && artists.isNotEmpty) return artists.whereType<String>().join(', ');
  for (final k in ['artist', 'creator', 'channel', 'uploader']) {
    final v = e[k];
    if (v is String && v.isNotEmpty) return v.replaceFirst(RegExp(r' - Topic$'), '');
  }
  return null;
}

String? _bestArt(Map j) {
  final t = j['thumbnails'];
  if (t is List && t.isNotEmpty) {
    final last = t.last;
    if (last is Map && last['url'] is String) return last['url'];
  }
  final one = j['thumbnail'];
  return one is String ? one : null;
}

/// YouTube Music's square album art when yt-dlp lists it, else the largest thumbnail.
String? _bestSquareArt(Map j) {
  final t = j['thumbnails'];
  if (t is List) {
    Map? best;
    for (final x in t) {
      if (x is! Map || x['url'] is! String) continue;
      final w = x['width'], h = x['height'];
      if (w is num && h is num && w == h && (best == null || (best['width'] as num) < w)) best = x;
    }
    if (best != null) return best['url'];
  }
  return _bestArt(j);
}

String _plainTitle(String s) => s
    .toLowerCase()
    .replaceAll(RegExp(r'[(\[【][^)\]】]*[)\]】]'), ' ')
    .replaceAll(RegExp(r'\b(official|music|lyrics?|audio|video|hd|hq|4k|mv)\b'), ' ')
    .replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), ' ')
    .trim();

/// Whether [song] is the song in [video]: the artist's name and the title both match
/// ("Billie Eilish - bad guy (Lyrics)" and "bad guy" by Billie Eilish). Live versions,
/// covers and remixes only match their own kind.
bool sameSong(Track video, Track song) {
  final all = ' ${_plainTitle('${video.artist} ${video.title}')} ';
  final title = _plainTitle(song.title);
  if (title.isEmpty || !all.contains(' $title ')) return false;
  if (!song.artists.any((a) => _plainTitle(a).isNotEmpty && all.contains(' ${_plainTitle(a)} '))) return false;
  final kinds = RegExp(r'\b(live|cover|remix|karaoke|instrumental|slowed|reverb|sped|acoustic|nightcore|mix|concert)\b', caseSensitive: false);
  Set<String> of(Track t) => {for (final m in kinds.allMatches(t.title)) m.group(0)!.toLowerCase()};
  final a = of(video), b = of(song);
  return a.length == b.length && a.containsAll(b);
}

/// When a stream link stops working, which it says itself.
DateTime? streamExpiry(String url) {
  final e = int.tryParse(Uri.tryParse(url)?.queryParameters['expire'] ?? '');
  return e == null ? null : DateTime.fromMillisecondsSinceEpoch(e * 1000);
}

/// "3:45" or "1:02:03".
String formatDuration(Duration? d) {
  if (d == null) return '';
  final h = d.inHours, m = d.inMinutes % 60, s = d.inSeconds % 60;
  final ss = s.toString().padLeft(2, '0');
  return h > 0 ? '$h:${m.toString().padLeft(2, '0')}:$ss' : '$m:$ss';
}

/// Your listening, for Replay: one entry each time a song plays.
class PlayEvent {
  PlayEvent(this.id, this.at, [this.ms = 0]);
  final String id;

  /// When it started.
  final DateTime at;

  /// How long you listened.
  int ms;

  List<Object> toJson() => [id, at.millisecondsSinceEpoch ~/ 1000, ms ~/ 1000];
  static PlayEvent? fromJson(Object? j) => j is List && j.length == 3 && j[0] is String && j[1] is int && j[2] is int
      ? PlayEvent(j[0] as String, DateTime.fromMillisecondsSinceEpoch((j[1] as int) * 1000), (j[2] as int) * 1000)
      : null;
}

enum ReplayPeriod {
  week('This week', Duration(days: 7)),
  month('This month', Duration(days: 30)),
  year('This year', Duration(days: 365)),
  all('All time', null);

  const ReplayPeriod(this.label, this.span);
  final String label;
  final Duration? span;
}

/// What you listened to in a period.
class ReplayStats {
  ReplayStats(this.period);
  final ReplayPeriod period;
  int minutes = 0;
  int plays = 0;
  int days = 0;

  /// Days in a row up to today with some listening.
  int streak = 0;

  /// The hour of the day (0–23) you listen most, or null with no listening.
  int? peakHour;
  final List<int> byHour = List.filled(24, 0);
  final List<(Track, int)> topSongs = [];
  final List<(Artist, int)> topArtists = [];
  final List<(String album, String artist, String art, int)> topAlbums = [];

  bool get isEmpty => minutes == 0 && plays == 0;
}

/// Splits a line of a song list into artist and title ("Artist - Title", or "Title by Artist").
(String artist, String title)? splitSongLine(String line) {
  final l = line.trim().replaceFirst(RegExp(r'^\d+[.)]\s+'), '');
  if (l.isEmpty || l.startsWith('#')) return null;
  for (final sep in [' - ', ' – ', ' — ', '\t']) {
    final i = l.indexOf(sep);
    if (i > 0) return (l.substring(0, i).trim(), l.substring(i + sep.length).trim());
  }
  final by = RegExp(r'^(.+?)\s+by\s+(.+)$', caseSensitive: false).firstMatch(l);
  if (by != null) return (by.group(2)!.trim(), by.group(1)!.trim());
  return ('', l);
}

/// Reads CSV (quotes and all) into rows.
List<List<String>> parseCsv(String text) {
  final rows = <List<String>>[];
  var row = <String>[];
  final cell = StringBuffer();
  var quoted = false;
  for (var i = 0; i < text.length; i++) {
    final c = text[i];
    if (quoted) {
      if (c == '"') {
        if (i + 1 < text.length && text[i + 1] == '"') {
          cell.write('"');
          i++;
        } else {
          quoted = false;
        }
      } else {
        cell.write(c);
      }
    } else if (c == '"') {
      quoted = true;
    } else if (c == ',') {
      row.add(cell.toString());
      cell.clear();
    } else if (c == '\n' || c == '\r') {
      if (c == '\r' && i + 1 < text.length && text[i + 1] == '\n') i++;
      row.add(cell.toString());
      cell.clear();
      if (row.any((x) => x.isNotEmpty)) rows.add(row);
      row = <String>[];
    } else {
      cell.write(c);
    }
  }
  row.add(cell.toString());
  if (row.any((x) => x.isNotEmpty)) rows.add(row);
  return rows;
}

/// Songs listed in a text you paste or a file you open: "Artist - Title" lines, or
/// a CSV with track and artist columns (as playlist exporters write them).
List<(String artist, String title)> readSongList(String text) {
  final rows = parseCsv(text);
  if (rows.length > 1) {
    final head = [for (final h in rows.first) h.toLowerCase().trim()];
    final ti = head.indexWhere((h) => h == 'track name' || h == 'title' || h == 'name' || h == 'song' || h == 'track');
    final ai = head.indexWhere((h) => h.startsWith('artist'));
    if (ti >= 0) {
      return [
        for (final r in rows.skip(1))
          if (ti < r.length && r[ti].trim().isNotEmpty) (ai >= 0 && ai < r.length ? r[ai].split(RegExp(r'[;,]')).first.trim() : '', r[ti].trim()),
      ];
    }
  }
  return [for (final l in const LineSplitter().convert(text)) ?splitSongLine(l)];
}

/// A playlist as an .m3u8 file: each song's length, name and where it plays from.
String toM3u(TrackList l) {
  final b = StringBuffer('#EXTM3U\n#PLAYLIST:${l.title}\n');
  for (final t in l.tracks) {
    b.writeln('#EXTINF:${t.duration?.inSeconds ?? -1},${t.artist.isEmpty ? t.title : '${t.artist} - ${t.title}'}');
    b.writeln(t.pageUrl);
  }
  return b.toString();
}

/// The songs in an .m3u/.m3u8 file: YouTube links and files on this computer.
(String? title, List<Track>) fromM3u(String text) {
  String? title;
  final out = <Track>[];
  String? info;
  for (final raw in const LineSplitter().convert(text)) {
    final line = raw.trim();
    if (line.isEmpty) continue;
    if (line.startsWith('#PLAYLIST:')) {
      title = line.substring(10).trim();
    } else if (line.startsWith('#EXTINF:')) {
      info = line.substring(8);
    } else if (!line.startsWith('#')) {
      final comma = info?.indexOf(',') ?? -1;
      final secs = comma > 0 ? int.tryParse(info!.substring(0, comma).trim()) : null;
      final name = comma >= 0 ? info!.substring(comma + 1).trim() : '';
      final split = name.isEmpty ? null : splitSongLine(name);
      final u = Uri.tryParse(line);
      final v = u?.queryParameters['v'] ?? (u?.host == 'youtu.be' ? u!.pathSegments.firstOrNull : null);
      final d = secs != null && secs > 0 ? Duration(seconds: secs) : null;
      if (v != null && v.length == 11) {
        out.add(Track(id: v, title: split?.$2 ?? v, artist: split?.$1 ?? '', duration: d));
      } else if (u == null || !u.hasScheme || u.scheme == 'file' || RegExp(r'^[A-Za-z]:[\\/]').hasMatch(line)) {
        final path = u?.scheme == 'file' ? u!.toFilePath() : line;
        final file = path.split(RegExp(r'[\\/]')).last;
        out.add(Track.local(path, title: split?.$2 ?? file.replaceFirst(RegExp(r'\.[^.]+$'), ''), artist: split?.$1 ?? '', duration: d));
      }
      info = null;
    }
  }
  return (title, out);
}
