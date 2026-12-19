/// Songs, albums and playlists for the Music tab. Everything comes from YouTube
/// through yt-dlp; ids are YouTube video ids (songs) and browse/playlist ids.
library;

import 'dart:convert';

/// A song.
class Track {
  // ignore: prefer_initializing_formals
  Track({required this.id, required this.title, this.artist = '', this.album, this.albumId, this.duration, this.year, String? art}) : _art = art;

  final String id;
  String title;

  /// "Daft Punk, Pharrell Williams". Empty until it's known.
  String artist;
  String? album;
  String? albumId;
  Duration? duration;
  int? year;
  String? _art;

  /// Each artist on its own ("Daft Punk", "Pharrell Williams").
  List<String> get artists => [for (final a in artist.split(', ')) if (a.trim().isNotEmpty) a.trim()];
  String get mainArtist => artists.firstOrNull ?? '';

  /// Square-ish cover art: what yt-dlp found, else YouTube's own thumbnail for the video.
  String get art => _art ?? 'https://i.ytimg.com/vi/$id/hqdefault.jpg';
  set art(String v) => _art = v;
  bool get hasArt => _art != null;

  /// Full details (artist, album, length) have been looked up.
  bool get detailed => artist.isNotEmpty && duration != null;

  String get pageUrl => 'https://music.youtube.com/watch?v=$id';

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        if (artist.isNotEmpty) 'artist': artist,
        if (album != null) 'album': album,
        if (albumId != null) 'albumId': albumId,
        if (duration != null) 'duration': duration!.inSeconds,
        if (year != null) 'year': year,
        if (_art != null) 'art': _art,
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
      art: j['art'] is String ? j['art'] : null,
    );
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
    if (other.hasArt) art = other.art;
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
    )..played = j['played'] is int ? DateTime.fromMillisecondsSinceEpoch(j['played']) : null;
  }
}

/// album: from YouTube Music. playlist: one you made. online: a playlist someone
/// made on YouTube or YouTube Music. mix: a radio of similar songs.
enum TrackListKind { album, playlist, online, mix }

/// An artist. yt-dlp can't open artist pages, so Ink builds them from search.
class Artist {
  Artist(this.name, {this.art});
  final String name;
  String? art;

  Map<String, dynamic> toJson() => {'name': name, if (art != null) 'art': art};
  static Artist? fromJson(Object? j) =>
      j is Map && j['name'] is String ? Artist(j['name'], art: j['art'] is String ? j['art'] : null) : null;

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

  /// Which kinds have been looked up (each filter is searched the first time it's picked).
  final Set<MusicFilter> loaded = {};
  final Set<MusicFilter> loading = {};

  /// Artists, from the songs found: the artist named like the search first.
  List<Artist> get artists {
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

/// A line of lyrics; [at] is set for synced lyrics.
class LyricLine {
  const LyricLine(this.text, {this.at});
  final String text;
  final Duration? at;
}

/// Lyrics as LRC ("[01:02.50] words") or plain text.
List<LyricLine> parseLyrics(String text) {
  final timed = RegExp(r'\[(\d+):(\d+(?:\.\d+)?)\]');
  final out = <LyricLine>[];
  var anyTimed = false;
  for (final raw in const LineSplitter().convert(text)) {
    final stamps = timed.allMatches(raw).toList();
    final words = raw.replaceAll(timed, '').trim();
    if (stamps.isEmpty) {
      // Tags like [ar: Artist] carry no words to show.
      if (RegExp(r'^\[[a-z]+:.*\]$').hasMatch(raw.trim())) continue;
      out.add(LyricLine(words));
      continue;
    }
    anyTimed = true;
    for (final m in stamps) {
      final ms = (int.parse(m.group(1)!) * 60000 + double.parse(m.group(2)!) * 1000).round();
      out.add(LyricLine(words, at: Duration(milliseconds: ms)));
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
const eqBands = [60, 150, 400, 1000, 2400, 15000];
const eqPresets = <String, List<double>>{
  'Flat': [0, 0, 0, 0, 0, 0],
  'Bass boost': [6, 4, 1, 0, 0, 0],
  'Bass reducer': [-6, -4, -1, 0, 0, 0],
  'Treble boost': [0, 0, 0, 1, 4, 6],
  'Vocal': [-2, -1, 2, 4, 2, 0],
  'Acoustic': [3, 2, 0, 1, 2, 3],
  'Electronic': [4, 3, 0, -1, 2, 4],
  'Hip-hop': [5, 3, 0, 1, -1, 2],
  'Rock': [4, 2, -1, 0, 2, 4],
  'Piano': [1, 0, 0, 2, 3, 1],
  'Late night': [3, 2, 0, -1, -2, -3],
};

/// mpv's audio filter for the equalizer bands (empty when all are flat).
String eqFilter(List<double> gains) {
  if (gains.every((g) => g == 0)) return '';
  return [
    for (final (i, f) in eqBands.indexed)
      if (gains[i] != 0) 'lavfi-equalizer=f=$f:width_type=o:width=1.2:g=${gains[i].toStringAsFixed(1)}',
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
  AudioStream(this.url, {this.headers = const {}, DateTime? expires})
      : expires = expires ?? DateTime.now().add(const Duration(hours: 5));
  final String url;
  final Map<String, String> headers;
  final DateTime expires;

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
      expires: _expiry(url),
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

DateTime? _expiry(String url) {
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
