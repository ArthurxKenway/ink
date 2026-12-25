/// YouTube Music's own search, artist, album and playlist pages, the same answers
/// its website gets. yt-dlp still plays and downloads the songs; this only finds them.
///
/// Searching through yt-dlp gives a handful of results with no top result, artists or
/// albums; these pages give everything YouTube Music shows, and more as you scroll.
library;

import 'dart:convert';
import 'dart:typed_data';

import '../platform/contracts.dart';
import 'music_models.dart';

/// Sends one request to YouTube Music and gives back its JSON answer.
typedef YtmPost = Future<Map<String, dynamic>> Function(String endpoint, Map<String, dynamic> body, {Map<String, String>? query});

/// What a search page found, in YouTube Music's order.
class YtmPage {
  /// The top result: a [Track], an [Artist] or a [TrackList].
  Object? top;
  final songs = <Track>[];
  final videos = <Track>[];
  final albums = <TrackList>[];
  final playlists = <TrackList>[];
  final artists = <Artist>[];

  /// Asks for the next page ([YtMusic.more]); null when there's none.
  String? more;

  bool get isEmpty => top == null && songs.isEmpty && videos.isEmpty && albums.isEmpty && playlists.isEmpty && artists.isEmpty;
}

/// A shelf of an artist page ("Albums", "Singles & EPs", "Fans might also like").
class YtmShelf {
  YtmShelf(this.title, this.items);
  final String title;

  /// [Track]s (videos), [TrackList]s and [Artist]s.
  final List<Object> items;
}

/// An artist's page.
class YtmArtist {
  YtmArtist(this.artist);
  final Artist artist;
  String about = '';

  /// "7.24M subscribers"-style counts, as YouTube Music words them.
  String? subscribers, audience;

  /// The wide picture at the top of the page.
  String? banner;
  final top = <Track>[];

  /// The playlist with all their songs ("Show all" under Top songs).
  String? allSongs;
  final shelves = <YtmShelf>[];

  List<TrackList> get albums => [for (final s in shelves) for (final i in s.items) if (i is TrackList && i.kind == TrackListKind.album) i];
}

class YtMusic {
  YtMusic(this._post);

  /// Talks to YouTube Music over [http].
  factory YtMusic.http(InkHttpClient http) => YtMusic((endpoint, body, {query}) async {
        final url = Uri.https('music.youtube.com', '/youtubei/v1/$endpoint', {'prettyPrint': 'false', ...?query});
        final r = await http.send(InkRequest(
          '$url',
          method: 'POST',
          headers: {
            'Content-Type': 'application/json',
            'Origin': 'https://music.youtube.com',
            'Referer': 'https://music.youtube.com/',
            'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0 Safari/537.36',
          },
          body: Uint8List.fromList(utf8.encode(jsonEncode(body))),
        ));
        if (r.status != 200) throw YtmException('YouTube Music answered ${r.status}.');
        final j = jsonDecode(utf8.decode(r.bytes, allowMalformed: true));
        if (j is! Map<String, dynamic>) throw const YtmException('YouTube Music sent something unexpected.');
        return j;
      });

  final YtmPost _post;

  /// The web client's version is its build date; a recent date keeps it current.
  static String get clientVersion {
    final d = DateTime.now().toUtc().subtract(const Duration(days: 3));
    String two(int n) => '$n'.padLeft(2, '0');
    return '1.${d.year}${two(d.month)}${two(d.day)}.01.00';
  }

  Map<String, dynamic> get _context => {
        'client': {'clientName': 'WEB_REMIX', 'clientVersion': clientVersion, 'hl': 'en'},
      };

  Future<Map<String, dynamic>> _call(String endpoint, Map<String, dynamic> body, {Map<String, String>? query}) =>
      _post(endpoint, {'context': _context, ...body}, query: query);

  /// The filter's search parameters, as YouTube Music's own filter chips send them.
  static const _params = {
    MusicFilter.songs: 'EgWKAQIIAWoSEAMQBBAFEAkQChAQEBUQDhAR',
    MusicFilter.videos: 'EgWKAQIQAWoSEAMQBBAFEAkQChAQEBUQDhAR',
    MusicFilter.artists: 'EgWKAQIgAWoSEAMQBBAFEAkQChAQEBUQDhAR',
    MusicFilter.albums: 'EgWKAQIYAWoSEAMQBBAFEAkQChAQEBUQDhAR',
    // Featured playlists (YouTube Music's own); community ones come after.
    MusicFilter.playlists: 'EgeKAQQoADgBahIQAxAEEAUQCRAKEBAQFRAOEBE%3D',
  };
  static const communityPlaylists = 'EgeKAQQoAEABahIQAxAEEAUQCRAKEBAQFRAOEBE%3D';

  /// Searches everything, or only [filter]'s kind (with more pages to come).
  Future<YtmPage> search(String q, {MusicFilter filter = MusicFilter.all, String? params}) async {
    final p = params ?? _params[filter];
    return ytmSearchPage(await _call('search', {'query': q, if (p != null) 'params': Uri.decodeComponent(p)}));
  }

  /// The next page of a filtered search.
  Future<YtmPage> more(String token) async {
    final j = token.startsWith('c:')
        ? await _call('search', {'continuation': token.substring(2)})
        : await _call('search', const {}, query: {'ctoken': token, 'continuation': token, 'type': 'next'});
    return ytmSearchPage(j);
  }

  /// What YouTube Music suggests while you type.
  Future<List<String>> suggest(String q) async => ytmSuggestions(await _call('music/get_search_suggestions', {'input': q}));

  /// An artist's page, by their channel id.
  Future<YtmArtist> artist(String id) async => ytmArtistPage(await _call('browse', {'browseId': id}), id);

  /// One song, with its artist, album, length and cover.
  Future<Track?> song(String id) async => ytmQueue(await _call('next', {'videoId': id, 'isAudioOnly': true})).where((t) => t.id == id).firstOrNull;

  /// Songs like [id], which comes first.
  Future<List<Track>> radio(String id) async =>
      ytmQueue(await _call('next', {'videoId': id, 'playlistId': 'RDAMVM$id', 'params': 'wAEB', 'isAudioOnly': true}));

  /// An album ("MPREb_…") or playlist ("VL…"), with all its songs.
  Future<TrackList> list(String id, {int pages = 10}) async {
    final browseId = id.startsWith('MPREb') || id.startsWith('VL') || id.startsWith('FE') ? id : 'VL$id';
    var j = await _call('browse', {'browseId': browseId});
    final l = ytmListPage(j, browseId);
    var token = _nextToken(j);
    for (var i = 0; token != null && i < pages; i++) {
      j = await _call('browse', {'continuation': token});
      final have = l.tracks.toSet();
      final more = [for (final r in _find(j, 'musicResponsiveListItemRenderer')) ?_listRow(r, l)].where((t) => !have.contains(t)).toList();
      if (more.isEmpty) break;
      l.tracks.addAll(more);
      token = _nextToken(j);
    }
    return l;
  }
}

class YtmException implements Exception {
  const YtmException(this.message);
  final String message;
  @override
  String toString() => message;
}

// ---------------------------------------------------------------------------- reading the answers

Iterable<Map<String, dynamic>> _find(Object? o, String key) sync* {
  if (o is Map) {
    for (final e in o.entries) {
      if (e.key == key && e.value is Map<String, dynamic>) yield e.value as Map<String, dynamic>;
      yield* _find(e.value, key);
    }
  } else if (o is List) {
    for (final x in o) {
      yield* _find(x, key);
    }
  }
}

Map<String, dynamic>? _map(Object? o, List<String> path) {
  Object? x = o;
  for (final k in path) {
    if (x is! Map) return null;
    x = x[k];
  }
  return x is Map<String, dynamic> ? x : null;
}

List<Map<String, dynamic>> _runList(Object? text) {
  final r = text is Map ? text['runs'] : null;
  return r is List ? [for (final x in r) if (x is Map<String, dynamic>) x] : const [];
}

String _text(Object? text) => _runList(text).map((r) => r['text'] ?? '').join();

/// The biggest picture, asked for at [size] where the server can resize it.
String? _thumb(Object? o, {int size = 544}) {
  for (final t in _find(o, 'thumbnail')) {
    final list = t['thumbnails'];
    if (list is List && list.isNotEmpty && list.last is Map && list.last['url'] is String) return bigArt(list.last['url'] as String, size: size);
  }
  return null;
}

/// Google's picture links carry their size ("=w120-h120-…"); ask for a sharper one.
String bigArt(String url, {int size = 544}) {
  if (url.startsWith('//')) url = 'https:$url';
  return url.replaceFirstMapped(RegExp(r'=w\d+-h\d+'), (_) => '=w$size-h$size');
}

String? _pageType(Object? nav) {
  for (final c in _find(nav, 'browseEndpointContextMusicConfig')) {
    if (c['pageType'] is String) return c['pageType'] as String;
  }
  return null;
}

String? _videoType(Object? o) {
  for (final c in _find(o, 'watchEndpointMusicConfig')) {
    if (c['musicVideoType'] is String) return c['musicVideoType'] as String;
  }
  return null;
}

final _duration = RegExp(r'^(\d+:)?\d{1,2}:\d{2}$');
final _count = RegExp(r'(views|plays|listeners|audience|subscribers)$', caseSensitive: false);
final _year = RegExp(r'^\d{4}$');
const _kinds = {'Song', 'Video', 'Episode', 'Album', 'Single', 'EP', 'Playlist', 'Artist', 'Podcast', 'Profile', 'Station'};

Duration? parseClock(String s) {
  final parts = s.split(':').map(int.tryParse).toList();
  if (parts.any((p) => p == null) || parts.isEmpty) return null;
  var secs = 0;
  for (final p in parts) {
    secs = secs * 60 + p!;
  }
  return Duration(seconds: secs);
}

/// The "Song • Daft Punk, Pharrell Williams • Random Access Memories • 6:10" line, read.
class _Meta {
  String? kind, album, albumId, count, year;
  Duration? duration;
  final artists = <String>[];

  _Meta(List<Map<String, dynamic>> runs) {
    final segments = <List<Map<String, dynamic>>>[[]];
    for (final r in runs) {
      if ((r['text'] as String?)?.trim() == '•') {
        segments.add([]);
      } else {
        segments.last.add(r);
      }
    }
    for (final (i, seg) in segments.indexed) {
      final text = seg.map((r) => r['text'] ?? '').join().trim();
      if (text.isEmpty) continue;
      if (i == 0 && _kinds.contains(text)) {
        kind = text;
        continue;
      }
      final linked = [
        for (final r in seg)
          if (_pageType(r['navigationEndpoint']) == 'MUSIC_PAGE_TYPE_ARTIST' || _pageType(r['navigationEndpoint']) == 'MUSIC_PAGE_TYPE_USER_CHANNEL') r,
      ];
      final albumRun = seg.where((r) => _pageType(r['navigationEndpoint']) == 'MUSIC_PAGE_TYPE_ALBUM').firstOrNull;
      if (linked.isNotEmpty) {
        artists.addAll(text.split(RegExp(r',\s*|\s+&\s+')).map((s) => s.trim()).where((s) => s.isNotEmpty));
      } else if (albumRun != null) {
        album = text;
        albumId = _map(albumRun, ['navigationEndpoint', 'browseEndpoint'])?['browseId'] as String?;
      } else if (_duration.hasMatch(text)) {
        duration = parseClock(text);
      } else if (_count.hasMatch(text)) {
        count = text;
      } else if (_year.hasMatch(text)) {
        year = text;
      } else if (artists.isEmpty && album == null) {
        // An artist with no page of their own (uploaders of videos).
        artists.addAll(text.split(RegExp(r',\s*|\s+&\s+')).map((s) => s.trim()).where((s) => s.isNotEmpty));
      }
    }
  }
}

/// Artist names and ids found anywhere on a page, so artist pages open straight away.
final ytmArtistIds = <String, String>{};

void _learnArtists(Object? o) {
  void walk(Object? x) {
    if (x is Map) {
      final nav = x['navigationEndpoint'];
      if (x['text'] is String && nav is Map && _pageType(nav) == 'MUSIC_PAGE_TYPE_ARTIST') {
        final id = _map(nav, ['browseEndpoint'])?['browseId'];
        if (id is String) ytmArtistIds[(x['text'] as String).toLowerCase()] = id;
      }
      for (final v in x.values) {
        walk(v);
      }
    } else if (x is List) {
      for (final v in x) {
        walk(v);
      }
    }
  }

  walk(o);
}

bool _explicit(Map<String, dynamic> r) => jsonEncode(r['badges'] ?? r['subtitleBadges'] ?? const []).contains('MUSIC_EXPLICIT_BADGE');

/// One row of results: a [Track] (song or video), [Artist] or [TrackList].
Object? _row(Map<String, dynamic> r) {
  final cols = [
    for (final c in (r['flexColumns'] as List? ?? const []))
      if (c is Map) _map(c, ['musicResponsiveListItemFlexColumnRenderer', 'text']),
  ];
  if (cols.isEmpty) return null;
  final title = _text(cols[0]);
  final meta = _Meta(cols.length > 1 ? _runList(cols[1]) : const []);
  final browse = _map(r, ['navigationEndpoint', 'browseEndpoint']);
  final art = _thumb(r['thumbnail']);
  if (browse != null) {
    final id = browse['browseId'] as String?;
    if (id == null) return null;
    switch (_pageType(r['navigationEndpoint'])) {
      case 'MUSIC_PAGE_TYPE_ARTIST':
        ytmArtistIds[title.toLowerCase()] = id;
        return Artist(title, art: art, id: id)..note = meta.count;
      case 'MUSIC_PAGE_TYPE_ALBUM':
        return TrackList(id: id, title: title, subtitle: meta.artists.join(', '), art: art)..note = [meta.kind ?? 'Album', ?meta.year].join(' · ');
      case 'MUSIC_PAGE_TYPE_PLAYLIST':
        return TrackList(id: id, title: title, subtitle: meta.artists.join(', '), art: art, kind: TrackListKind.online)..note = meta.count;
    }
    return null;
  }
  final videoId = _map(r, ['playlistItemData'])?['videoId'] as String? ?? _find(r['overlay'], 'watchEndpoint').map((w) => w['videoId']).whereType<String>().firstOrNull;
  if (videoId == null || meta.kind == 'Episode' || meta.kind == 'Podcast') return null;
  final plays = cols.length > 2 ? _text(cols[2]) : '';
  return Track(
    id: videoId,
    title: title,
    artist: meta.artists.join(', '),
    album: meta.album,
    albumId: meta.albumId,
    duration: meta.duration,
    year: int.tryParse(meta.year ?? ''),
    art: art,
  )
    ..plays = plays.isNotEmpty ? plays : meta.count
    ..explicit = _explicit(r)
    ..video = meta.kind == 'Video' || (meta.kind != 'Song' && _videoType(r) != null && _videoType(r) != 'MUSIC_VIDEO_TYPE_ATV');
}

/// The big card at the top of a search.
Object? _topCard(Map<String, dynamic> c) {
  final title = _text(c['title']);
  final meta = _Meta(_runList(c['subtitle']));
  final art = _thumb(c['thumbnail']);
  final titleRun = _runList(c['title']).firstOrNull;
  final nav = titleRun?['navigationEndpoint'] ?? c['onTap'];
  final watch = _map(nav, ['watchEndpoint']) ?? _map(c, ['onTap', 'watchEndpoint']);
  if (watch != null && watch['videoId'] is String) {
    return Track(id: watch['videoId'], title: title, artist: meta.artists.join(', '), album: meta.album, albumId: meta.albumId, duration: meta.duration, art: art)
      ..plays = meta.count
      ..explicit = _explicit(c)
      ..video = meta.kind == 'Video' || (_videoType(nav) != null && _videoType(nav) != 'MUSIC_VIDEO_TYPE_ATV');
  }
  final id = _map(nav, ['browseEndpoint'])?['browseId'] as String?;
  if (id == null) return null;
  switch (_pageType(nav)) {
    case 'MUSIC_PAGE_TYPE_ARTIST':
      ytmArtistIds[title.toLowerCase()] = id;
      return Artist(title, art: art, id: id)..note = meta.count;
    case 'MUSIC_PAGE_TYPE_ALBUM':
      return TrackList(id: id, title: title, subtitle: meta.artists.join(', '), art: art)..note = [meta.kind ?? 'Album', ?meta.year].join(' · ');
    case 'MUSIC_PAGE_TYPE_PLAYLIST':
      return TrackList(id: id, title: title, subtitle: meta.artists.join(', '), art: art, kind: TrackListKind.online)..note = meta.count;
  }
  return null;
}

String? _nextToken(Object? j) {
  for (final c in _find(j, 'nextContinuationData')) {
    if (c['continuation'] is String) return c['continuation'] as String;
  }
  for (final c in _find(j, 'continuationCommand')) {
    if (c['token'] is String) return c['token'] as String;
  }
  return null;
}

/// A search answer (first page or a later one).
YtmPage ytmSearchPage(Map<String, dynamic> j) {
  _learnArtists(j);
  final page = YtmPage();
  final card = _find(j, 'musicCardShelfRenderer').firstOrNull;
  if (card != null) page.top = _topCard(card);
  final seen = <String>{};
  for (final r in _find(j, 'musicResponsiveListItemRenderer')) {
    final item = _row(r);
    switch (item) {
      case Track t when seen.add(t.id):
        (t.video ? page.videos : page.songs).add(t);
      case Artist a when seen.add('a:${a.id}'):
        page.artists.add(a);
      case TrackList l when seen.add('l:${l.id}'):
        (l.kind == TrackListKind.album ? page.albums : page.playlists).add(l);
    }
  }
  if (page.top case Track t) {
    page.songs.removeWhere((x) => x.id == t.id && !t.video);
  }
  final c = _find(j, 'nextContinuationData').map((c) => c['continuation']).whereType<String>().firstOrNull;
  final cmd = _find(j, 'continuationCommand').map((c) => c['token']).whereType<String>().firstOrNull;
  page.more = c ?? (cmd == null ? null : 'c:$cmd');
  return page;
}

/// The songs of a "next up" list.
List<Track> ytmQueue(Map<String, dynamic> j) {
  _learnArtists(j);
  final out = <Track>[];
  final contents = _find(j, 'playlistPanelRenderer').firstOrNull?['contents'];
  for (final c in contents is List ? contents : const []) {
    // A song that also has a video comes as a pair; the first is the one meant.
    final r = _map(c, ['playlistPanelVideoRenderer']) ?? _map(c, ['playlistPanelVideoWrapperRenderer', 'primaryRenderer', 'playlistPanelVideoRenderer']);
    final id = r?['videoId'];
    if (r == null || id is! String) continue;
    final meta = _Meta(_runList(r['longBylineText']));
    final type = _videoType(r['navigationEndpoint']);
    out.add(Track(
      id: id,
      title: _text(r['title']),
      artist: meta.artists.join(', '),
      album: meta.album,
      albumId: meta.albumId,
      duration: parseClock(_text(r['lengthText'])),
      year: int.tryParse(meta.year ?? ''),
      art: _thumb({'thumbnail': r['thumbnail']}),
    )
      ..explicit = _explicit(r)
      ..video = type != null && type != 'MUSIC_VIDEO_TYPE_ATV');
  }
  return out;
}

List<String> ytmSuggestions(Map<String, dynamic> j) => [
      for (final s in _find(j, 'searchSuggestionRenderer'))
        if (_text(s['suggestion']).trim().isNotEmpty) _text(s['suggestion']).trim(),
    ];

/// A row of an album or playlist page.
Track? _listRow(Map<String, dynamic> r, TrackList l) {
  final videoId = _map(r, ['playlistItemData'])?['videoId'] as String? ?? _find(r['overlay'], 'watchEndpoint').map((w) => w['videoId']).whereType<String>().firstOrNull;
  if (videoId == null) return null;
  final cols = [
    for (final c in (r['flexColumns'] as List? ?? const []))
      if (c is Map) _map(c, ['musicResponsiveListItemFlexColumnRenderer', 'text']),
  ];
  final fixed = [
    for (final c in (r['fixedColumns'] as List? ?? const []))
      if (c is Map) _text(_map(c, ['musicResponsiveListItemFixedColumnRenderer', 'text'])),
  ];
  final album = l.kind == TrackListKind.album;
  final artistRuns = cols.length > 1 ? _runList(cols[1]) : const <Map<String, dynamic>>[];
  final meta = _Meta(artistRuns);
  final albumCol = !album && cols.length > 2 ? _Meta(_runList(cols[2])) : null;
  final albumRun = !album && cols.length > 2 ? _runList(cols[2]).firstOrNull : null;
  final no = int.tryParse(_text(r['index']));
  return Track(
    id: videoId,
    title: cols.isEmpty ? '' : _text(cols[0]),
    artist: meta.artists.isNotEmpty ? meta.artists.join(', ') : (album ? l.subtitle : ''),
    album: album ? l.title : (albumRun?['text'] as String?),
    albumId: album ? l.id : (_map(albumRun, ['navigationEndpoint', 'browseEndpoint'])?['browseId'] as String? ?? albumCol?.albumId),
    duration: fixed.map(parseClock).whereType<Duration>().firstOrNull,
    trackNo: album ? no : null,
    art: _thumb(r['thumbnail']) ?? l.art,
  )
    ..explicit = _explicit(r)
    ..plays = album && cols.length > 2 ? _text(cols[2]) : null;
}

/// An album or playlist page.
TrackList ytmListPage(Map<String, dynamic> j, String browseId) {
  _learnArtists(j);
  final h = _find(j, 'musicResponsiveHeaderRenderer').firstOrNull ?? _find(j, 'musicDetailHeaderRenderer').firstOrNull ?? const <String, dynamic>{};
  final sub = _Meta(_runList(h['subtitle']));
  final strap = _Meta(_runList(h['straplineTextOne']));
  final isAlbum = browseId.startsWith('MPREb');
  final about = _find(h['description'], 'musicDescriptionShelfRenderer').map((d) => _text(d['description'])).firstOrNull ?? _text(h['description']);
  final l = TrackList(
    id: browseId,
    title: _text(h['title']),
    subtitle: strap.artists.isNotEmpty ? strap.artists.join(', ') : _text(h['straplineTextOne']),
    art: _thumb(h['thumbnail']),
    kind: isAlbum ? TrackListKind.album : TrackListKind.online,
    description: about,
  )..note = [sub.kind ?? (isAlbum ? 'Album' : 'Playlist'), ?sub.year, if (_text(h['secondSubtitle']).isNotEmpty) _text(h['secondSubtitle']).replaceAll(' • ', ' · ')].join(' · ');
  final seen = <String>{};
  for (final r in _find(j['contents'], 'musicResponsiveListItemRenderer')) {
    final t = _listRow(r, l);
    if (t != null && seen.add(t.id)) l.tracks.add(t..year ??= int.tryParse(sub.year ?? ''));
  }
  return l;
}

/// A card of an artist page's shelves.
Object? _card(Map<String, dynamic> c) {
  final title = _text(c['title']);
  final sub = _runList(c['subtitle']);
  final meta = _Meta(sub);
  final art = _thumb(c['thumbnailRenderer']);
  final nav = c['navigationEndpoint'];
  final watch = _map(nav, ['watchEndpoint']);
  if (watch != null && watch['videoId'] is String) {
    return Track(id: watch['videoId'], title: title, artist: meta.artists.join(', '), art: art)
      ..plays = meta.count
      ..video = _videoType(nav) != 'MUSIC_VIDEO_TYPE_ATV';
  }
  final id = _map(nav, ['browseEndpoint'])?['browseId'] as String?;
  if (id == null) return null;
  switch (_pageType(nav)) {
    case 'MUSIC_PAGE_TYPE_ARTIST':
      ytmArtistIds[title.toLowerCase()] = id;
      return Artist(title, art: art, id: id)..note = meta.count;
    case 'MUSIC_PAGE_TYPE_ALBUM':
      return TrackList(id: id, title: title, subtitle: meta.artists.join(', '), art: art)..note = [?meta.kind, ?meta.year].join(' · ');
    case 'MUSIC_PAGE_TYPE_PLAYLIST':
      return TrackList(id: id, title: title, subtitle: meta.artists.join(', '), art: art, kind: TrackListKind.online)..note = meta.count;
  }
  return null;
}

/// An artist's page.
YtmArtist ytmArtistPage(Map<String, dynamic> j, String id) {
  _learnArtists(j);
  final h = _find(j['header'], 'musicImmersiveHeaderRenderer').firstOrNull ?? _find(j['header'], 'musicVisualHeaderRenderer').firstOrNull ?? const <String, dynamic>{};
  final name = _text(h['title']);
  final avatar = _thumb(h['foregroundThumbnail'], size: 544);
  final banner = _thumb(h['thumbnail'], size: 1440);
  final a = YtmArtist(Artist(name, art: avatar ?? (banner == null ? null : bigArt(banner, size: 544)), id: id))
    ..banner = banner
    ..about = _text(h['description'])
    ..subscribers = _find(h['subscriptionButton'], 'subscribeButtonRenderer').map((s) => _text(s['subscriberCountText'])).where((s) => s.isNotEmpty).firstOrNull
    ..audience = _text(h['monthlyListenerCount']).isEmpty ? null : _text(h['monthlyListenerCount']);
  if (name.isNotEmpty) ytmArtistIds[name.toLowerCase()] = id;
  final sections = _map(j, ['contents'])?.values.firstOrNull;
  for (final s in _find(sections, 'musicShelfRenderer')) {
    if (a.top.isNotEmpty) break;
    for (final r in _find(s['contents'], 'musicResponsiveListItemRenderer')) {
      if (_row(r) case Track t) a.top.add(t..artist = t.artist.isEmpty ? name : t.artist);
    }
    a.allSongs = _map(s, ['bottomEndpoint', 'browseEndpoint'])?['browseId'] as String? ??
        _runList(s['title']).map((r) => _map(r['navigationEndpoint'], ['browseEndpoint'])?['browseId']).whereType<String>().firstOrNull;
  }
  for (final s in _find(sections, 'musicCarouselShelfRenderer')) {
    final title = _text(_map(s, ['header', 'musicCarouselShelfBasicHeaderRenderer'])?['title']);
    final items = <Object>[
      for (final c in (s['contents'] as List? ?? const []))
        if (c is Map && c['musicTwoRowItemRenderer'] is Map<String, dynamic>) ?_card(c['musicTwoRowItemRenderer']),
    ];
    for (final i in items) {
      if (i is Track && i.artist.isEmpty) i.artist = name;
      if (i is TrackList && i.kind == TrackListKind.album && i.subtitle.isEmpty) i.subtitle = name;
    }
    if (title.isNotEmpty && items.isNotEmpty) a.shelves.add(YtmShelf(title, items));
  }
  return a;
}
