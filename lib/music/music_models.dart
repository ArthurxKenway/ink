/// Songs, albums and playlists for the Music tab. Everything comes from YouTube
/// through yt-dlp; ids are YouTube video ids (songs) and browse/playlist ids.
library;

/// A song.
class Track {
  // ignore: prefer_initializing_formals
  Track({required this.id, required this.title, this.artist = '', this.album, this.albumId, this.duration, String? art}) : _art = art;

  final String id;
  String title;

  /// "Daft Punk, Pharrell Williams". Empty until it's known.
  String artist;
  String? album;
  String? albumId;
  Duration? duration;
  String? _art;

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
    if (other.hasArt) art = other.art;
  }

  @override
  bool operator ==(Object other) => other is Track && other.id == id;
  @override
  int get hashCode => id.hashCode;
}

/// An album from YouTube Music, or a playlist you made in Ink.
class TrackList {
  TrackList({required this.id, required this.title, this.subtitle = '', this.art, List<Track>? tracks, this.kind = TrackListKind.album})
      : tracks = tracks ?? [];

  /// For albums, the YouTube Music browse id or playlist url; for your playlists, a local id.
  final String id;
  String title;
  String subtitle;
  String? art;
  final List<Track> tracks;
  final TrackListKind kind;

  /// The tracks are known (albums are found by search before their tracks are looked up).
  bool get loaded => tracks.isNotEmpty;

  Duration get length => tracks.fold(Duration.zero, (a, t) => a + (t.duration ?? Duration.zero));

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'subtitle': subtitle,
        if (art != null) 'art': art,
        'kind': kind.name,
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
    );
  }
}

enum TrackListKind { album, playlist, mix }

/// What a search finds.
class MusicResults {
  MusicResults(this.query, {List<Track>? songs, List<TrackList>? albums})
      : songs = songs ?? [],
        albums = albums ?? [];
  final String query;
  final List<Track> songs;
  final List<TrackList> albums;
  bool get isEmpty => songs.isEmpty && albums.isEmpty;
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
