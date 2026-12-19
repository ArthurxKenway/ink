import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../addons/engine/engine_process_io.dart' if (dart.library.js_interop) '../addons/engine/engine_process_web.dart' as files;
import '../core/models.dart' show InkException;
import '../core/store.dart';
import 'audio_out.dart';
import 'music_models.dart';
import 'yt_dlp.dart';

enum MusicSetup { checking, needed, installing, ready, unsupported, failed }

enum MusicRepeat { off, all, one }

/// Where downloaded songs go, and reading lyrics from the web. Tests pass fakes.
class MusicIo {
  const MusicIo({this.folder, this.exists, this.delete, this.fetch});
  final Future<String> Function()? folder;
  final Future<bool> Function(String path)? exists;
  final Future<void> Function(String path)? delete;

  /// GETs a URL and returns its body, or null when it isn't found.
  final Future<String?> Function(Uri url)? fetch;

  Future<String> musicFolder() => folder?.call() ?? files.dataFolder('music');
  Future<bool> fileExists(String path) => exists?.call(path) ?? files.fileExists(path);
  Future<void> deleteFile(String path) => delete?.call(path) ?? files.deleteQuietly(path);
}

/// What an artist page shows. yt-dlp can't open artist pages, so it's built from search.
class ArtistInfo {
  ArtistInfo(this.artist);
  final Artist artist;
  final List<Track> songs = [];
  final List<TrackList> albums = [];
  bool loading = true;
  String? error;

  /// Songs credited to this artist (songs whose artist isn't known yet are kept until it is).
  List<Track> get popular {
    final n = artist.name.toLowerCase();
    return songs.where((t) => t.artist.isEmpty || t.artists.any((a) => a.toLowerCase() == n)).toList();
  }
}

/// The Music tab: your library, search, and the queue that's playing.
class MusicService extends ChangeNotifier {
  MusicService(this._store, this.yt, {AudioOut Function()? audio, this.io = const MusicIo()}) : _makeAudio = audio ?? MpvAudioOut.new;

  final Store _store;
  final YtDlp yt;
  final MusicIo io;
  final AudioOut Function() _makeAudio;
  AudioOut? _audioOut;

  // ------------------------------------------------------------------ setup

  MusicSetup setup = MusicSetup.checking;
  double setupProgress = 0;
  String? setupError;
  bool _loaded = false;

  /// Loads your library and finds yt-dlp. Called when you first open Music.
  Future<void> open() async {
    if (!_loaded) {
      _loaded = true;
      await _load();
    }
    if (setup == MusicSetup.ready || setup == MusicSetup.installing) return;
    if (!yt.supported) {
      setup = MusicSetup.unsupported;
    } else {
      setup = await yt.find() == null ? MusicSetup.needed : MusicSetup.ready;
      if (setup == MusicSetup.ready) _updateYtDlpDaily();
    }
    notifyListeners();
  }

  /// Downloads yt-dlp.
  Future<void> install() async {
    setup = MusicSetup.installing;
    setupProgress = 0;
    setupError = null;
    notifyListeners();
    try {
      await yt.install(onProgress: (p) {
        setupProgress = p;
        notifyListeners();
      });
      setup = MusicSetup.ready;
      _lastYtUpdate = DateTime.now();
      _save();
    } catch (e) {
      setup = MusicSetup.failed;
      setupError = '$e';
    }
    notifyListeners();
  }

  /// YouTube changes often and old yt-dlp copies stop working, so it updates itself once a day.
  void _updateYtDlpDaily() {
    final last = _lastYtUpdate;
    if (last != null && DateTime.now().difference(last) < const Duration(days: 1)) return;
    _lastYtUpdate = DateTime.now();
    _save();
    unawaited(yt.find().then((exe) => exe == null ? false : yt.host.update(exe)));
  }

  DateTime? _lastYtUpdate;

  // ------------------------------------------------------------------ settings

  AudioQuality quality = AudioQuality.high;
  bool normalize = false;
  bool eqOn = false;
  List<double> eqGains = List.filled(eqBands.length, 0);
  String eqPreset = 'Flat';

  /// An address with {artist}, {title}, {album} and {duration} in it that returns
  /// lyrics (LRC or plain text, or JSON with `syncedLyrics` / `plainLyrics`). Empty: no lyrics.
  String lyricsSource = '';

  void setQuality(AudioQuality q) {
    quality = q;
    yt.format = q.format;
    // Links already found are for the old quality; songs pick the new one as they're looked up.
    _streams.clear();
    _changed();
  }

  void setNormalize(bool on) {
    normalize = on;
    _applyFilters();
    _changed();
  }

  void setEq({bool? on, List<double>? gains, String? preset}) {
    if (on != null) eqOn = on;
    if (preset != null && eqPresets[preset] != null) {
      eqPreset = preset;
      eqGains = [...eqPresets[preset]!];
    }
    if (gains != null) {
      eqGains = [...gains];
      eqPreset = eqPresets.entries.firstWhere((e) => listEquals(e.value, eqGains), orElse: () => const MapEntry('Custom', [])).key;
    }
    _applyFilters();
    _changed();
  }

  void setLyricsSource(String s) {
    lyricsSource = s.trim();
    _lyrics.clear();
    _changed();
  }

  /// mpv's audio filters for the equalizer and volume normalising.
  String get audioFilters => [
        if (eqOn) eqFilter(eqGains),
        if (normalize) 'lavfi-loudnorm=I=-14:TP=-1.5:LRA=11',
      ].where((f) => f.isNotEmpty).join(',');

  void _applyFilters() => unawaited(_audioOut?.setFilters(audioFilters));

  // ------------------------------------------------------------------ library

  final List<Track> liked = [];

  /// When each liked song was liked (ms since epoch).
  final Map<String, int> likedAt = {};
  final List<TrackList> playlists = [];
  final List<TrackList> savedAlbums = [];
  final List<Artist> followed = [];

  /// Most recent first.
  final List<Track> recent = [];
  final List<String> recentSearches = [];
  double volume = 80;
  bool autoplay = true;

  bool isLiked(Track t) => liked.contains(t);

  void toggleLike(Track t) {
    if (liked.remove(t)) {
      likedAt.remove(t.id);
    } else {
      liked.insert(0, _canon(t));
      likedAt[t.id] = DateTime.now().millisecondsSinceEpoch;
    }
    _changed();
  }

  bool isSaved(TrackList a) => savedAlbums.any((x) => x.id == a.id);

  void toggleSaved(TrackList a) {
    final i = savedAlbums.indexWhere((x) => x.id == a.id);
    if (i >= 0) {
      savedAlbums.removeAt(i);
    } else {
      savedAlbums.insert(0, a..saved = DateTime.now());
    }
    _changed();
  }

  bool isFollowing(String name) => followed.contains(Artist(name));

  void toggleFollow(Artist a) {
    if (!followed.remove(a)) followed.insert(0, a);
    _changed();
  }

  TrackList createPlaylist(String name, {List<Track> tracks = const [], String description = ''}) {
    final now = DateTime.now().millisecondsSinceEpoch;
    final p = TrackList(
      id: 'pl-${DateTime.now().microsecondsSinceEpoch}',
      title: name.trim().isEmpty ? 'My playlist ${playlists.length + 1}' : name.trim(),
      kind: TrackListKind.playlist,
      description: description,
      tracks: [for (final t in tracks) _canon(t)],
      added: {for (final t in tracks) t.id: now},
    );
    playlists.insert(0, p);
    _changed();
    return p;
  }

  void editPlaylist(TrackList p, {String? name, String? description}) {
    if (name != null && name.trim().isNotEmpty) p.title = name.trim();
    if (description != null) p.description = description.trim();
    _changed();
  }

  /// Renames a playlist (kept for callers that only rename).
  void renamePlaylist(TrackList p, String name) => editPlaylist(p, name: name);

  void deletePlaylist(TrackList p) {
    playlists.remove(p);
    _changed();
  }

  void togglePin(TrackList p) {
    p.pinned = !p.pinned;
    _changed();
  }

  /// False if it was already there.
  bool addToPlaylist(TrackList p, Track t) {
    if (p.tracks.contains(t)) return false;
    p.tracks.add(_canon(t));
    p.added[t.id] = DateTime.now().millisecondsSinceEpoch;
    _changed();
    return true;
  }

  void removeFromPlaylist(TrackList p, Track t) {
    p.tracks.remove(t);
    p.added.remove(t.id);
    _changed();
  }

  /// Moves a song within your playlist ([to] counts after the song is taken out).
  void movePlaylistTrack(TrackList p, int from, int to) {
    if (from < 0 || from >= p.tracks.length) return;
    final t = p.tracks.removeAt(from);
    p.tracks.insert(to.clamp(0, p.tracks.length), t);
    _changed();
  }

  /// Makes your own copy of a YouTube playlist (a link to it, or to a song in it).
  Future<TrackList> importPlaylist(String link) async {
    final url = playlistUrl(link.trim());
    if (url == null) throw InkException('That isn’t a playlist link.', hint: 'Copy the address of a YouTube or YouTube Music playlist.');
    await for (final pl in yt.playlists([url], limit: 500)) {
      return createPlaylist(pl.title, tracks: pl.tracks, description: pl.description.isNotEmpty ? pl.description : 'Imported from YouTube');
    }
    throw InkException('Couldn’t open that playlist.', hint: 'It may be private.');
  }

  void setVolume(double v) {
    volume = v.clamp(0, 100).toDouble();
    unawaited(_audioOut?.setVolume(volume));
    _changed();
  }

  void setAutoplay(bool on) {
    autoplay = on;
    _changed();
  }

  void clearRecentSearches() {
    recentSearches.clear();
    _changed();
  }

  void _changed() {
    _save();
    notifyListeners();
  }

  Future<void> _load() async {
    final j = await _store.readJson('music');
    if (j is! Map) return;
    List<Track> tracks(Object? l) => [for (final t in (l is List ? l : const [])) ?Track.fromJson(t)];
    List<TrackList> lists(Object? l) => [for (final t in (l is List ? l : const [])) ?TrackList.fromJson(t)];
    liked.addAll(tracks(j['liked']));
    recent.addAll(tracks(j['recent']));
    playlists.addAll(lists(j['playlists']));
    savedAlbums.addAll(lists(j['albums']));
    followed.addAll([for (final a in (j['artists'] is List ? j['artists'] as List : const [])) ?Artist.fromJson(a)]);
    recentSearches.addAll([for (final s in (j['searches'] is List ? j['searches'] as List : const [])) if (s is String) s]);
    if (j['likedAt'] is Map) {
      for (final e in (j['likedAt'] as Map).entries) {
        if (e.value is int) likedAt['${e.key}'] = e.value;
      }
    }
    if (j['plays'] is List) {
      for (final p in j['plays'] as List) {
        final t = p is Map ? Track.fromJson(p['t']) : null;
        if (t != null && p['n'] is int) {
          _plays[t.id] = p['n'];
          _known.putIfAbsent(t.id, () => t);
        }
      }
    }
    if (j['downloads'] is Map) {
      for (final e in (j['downloads'] as Map).entries) {
        if (e.value is String) downloads['${e.key}'] = e.value;
      }
    }
    if (j['volume'] is num) volume = (j['volume'] as num).toDouble().clamp(0, 100);
    if (j['autoplay'] is bool) autoplay = j['autoplay'];
    if (j['ytUpdated'] is String) _lastYtUpdate = DateTime.tryParse(j['ytUpdated']);
    quality = AudioQuality.values.asNameMap()[j['quality']] ?? AudioQuality.high;
    yt.format = quality.format;
    normalize = j['normalize'] == true;
    eqOn = j['eqOn'] == true;
    if (j['eq'] is List && (j['eq'] as List).length == eqBands.length) {
      eqGains = [for (final g in j['eq'] as List) g is num ? g.toDouble() : 0];
    }
    if (j['eqPreset'] is String) eqPreset = j['eqPreset'];
    if (j['lyrics'] is String) lyricsSource = j['lyrics'];
    for (final t in [...liked, ...recent, for (final l in [...playlists, ...savedAlbums]) ...l.tracks]) {
      _known.putIfAbsent(t.id, () => t);
    }
  }

  void _save() => _store.writeLater('music', () => {
        'liked': [for (final t in liked) t.toJson()],
        'likedAt': likedAt,
        'recent': [for (final t in recent.take(100)) t.toJson()],
        'playlists': [for (final p in playlists) p.toJson()],
        'albums': [for (final a in savedAlbums) a.toJson()],
        'artists': [for (final a in followed) a.toJson()],
        'searches': recentSearches.take(12).toList(),
        'plays': [
          for (final e in (_plays.entries.toList()..sort((a, b) => b.value - a.value)).take(300))
            if (_known[e.key] != null) {'t': _known[e.key]!.toJson(), 'n': e.value},
        ],
        'downloads': downloads,
        'volume': volume,
        'autoplay': autoplay,
        'quality': quality.name,
        'normalize': normalize,
        'eqOn': eqOn,
        'eq': eqGains,
        'eqPreset': eqPreset,
        if (lyricsSource.isNotEmpty) 'lyrics': lyricsSource,
        if (_lastYtUpdate != null) 'ytUpdated': _lastYtUpdate!.toIso8601String(),
      });

  // ------------------------------------------------------------------ what you listen to

  /// How often each song has been played (past 30 seconds).
  final Map<String, int> _plays = {};
  int plays(Track t) => _plays[t.id] ?? 0;

  /// Your most played songs.
  List<Track> get topTracks {
    final ids = _plays.keys.where((id) => _known[id] != null).toList()..sort((a, b) => _plays[b]! - _plays[a]!);
    return [for (final id in ids.take(50)) _known[id]!];
  }

  /// Your most played artists, with a cover from one of their songs.
  List<Artist> get topArtists {
    final count = <String, int>{};
    final art = <String, String>{};
    for (final e in _plays.entries) {
      final t = _known[e.key];
      if (t == null) continue;
      for (final a in t.artists) {
        count[a] = (count[a] ?? 0) + e.value;
        art.putIfAbsent(a, () => t.art);
      }
    }
    final names = count.keys.toList()..sort((a, b) => count[b]! - count[a]!);
    return [for (final n in names.take(20)) Artist(n, art: art[n])];
  }

  bool _counted = false;

  void _countPlay(Duration at) {
    final t = current;
    if (_counted || t == null || at < const Duration(seconds: 30)) return;
    _counted = true;
    _plays[t.id] = (_plays[t.id] ?? 0) + 1;
    _save();
  }

  // ------------------------------------------------------------------ what's known about songs

  /// One object per song, so details found anywhere show everywhere.
  final Map<String, Track> _known = {};
  final Map<String, AudioStream> _streams = {};
  final Map<String, TrackList> _albums = {};

  Track _canon(Track t) {
    final k = _known[t.id];
    if (k == null) return _known[t.id] = t;
    if (!identical(k, t)) k.merge(t);
    return k;
  }

  /// Looks up full details (and streams) for songs that don't have them, in the background.
  final List<String> _detailQueue = [];
  bool _detailing = false;

  void fillDetails(Iterable<Track> tracks, {int limit = 8}) {
    var n = 0;
    for (final t in tracks) {
      if (n >= limit) break;
      final s = _streams[t.id];
      if ((t.detailed && t.hasArt) && s != null && s.fresh) continue;
      if (_detailQueue.contains(t.id)) continue;
      _detailQueue.add(t.id);
      n++;
    }
    unawaited(_runDetails());
  }

  Future<void> _runDetails() async {
    if (_detailing || _detailQueue.isEmpty) return;
    _detailing = true;
    try {
      while (_detailQueue.isNotEmpty) {
        final batch = _detailQueue.take(6).toList();
        _detailQueue.removeRange(0, batch.length);
        try {
          await for (final (t, s) in yt.details(batch)) {
            _canon(t);
            if (s != null) _streams[t.id] = s;
            notifyListeners();
          }
        } catch (e) {
          debugPrint('Music: details: $e');
        }
      }
    } finally {
      _detailing = false;
    }
  }

  Future<AudioStream> _stream(Track t) async {
    final local = downloads[t.id];
    if (local != null && await io.fileExists(local)) return AudioStream(local, expires: DateTime(9999));
    final s = _streams[t.id];
    if (s != null && s.fresh) return s;
    _detailQueue.remove(t.id);
    await for (final (d, st) in yt.details([t.id])) {
      _canon(d);
      if (st != null) {
        _streams[t.id] = st;
        return st;
      }
    }
    throw InkException('Couldn’t find audio for “${t.title}”.');
  }

  // ------------------------------------------------------------------ downloads

  /// Downloaded songs: song id → file.
  final Map<String, String> downloads = {};

  /// Songs downloading now: id → progress (0 to 1).
  final Map<String, double> downloading = {};
  final List<Track> _downloadQueue = [];
  bool _downloadingNow = false;

  bool isDownloaded(Track t) => downloads.containsKey(t.id);
  bool isListDownloaded(TrackList l) => l.tracks.isNotEmpty && l.tracks.every(isDownloaded);
  List<Track> get downloadedTracks => [for (final id in downloads.keys) ?_known[id]];

  /// Downloads songs one at a time, so they play without a connection.
  void download(Iterable<Track> tracks) {
    for (final t in tracks) {
      if (isDownloaded(t) || downloading.containsKey(t.id)) continue;
      _downloadQueue.add(_canon(t));
      downloading[t.id] = 0;
    }
    notifyListeners();
    unawaited(_runDownloads());
  }

  Future<void> _runDownloads() async {
    if (_downloadingNow) return;
    _downloadingNow = true;
    try {
      final dir = await io.musicFolder();
      while (_downloadQueue.isNotEmpty) {
        final t = _downloadQueue.removeAt(0);
        try {
          final path = await yt.download(t.id, dir, onProgress: (p) {
            downloading[t.id] = p;
            notifyListeners();
          });
          downloads[t.id] = path;
        } catch (e) {
          debugPrint('Music: download ${t.id}: $e');
        }
        downloading.remove(t.id);
        _changed();
      }
    } finally {
      _downloadingNow = false;
    }
  }

  Future<void> removeDownloads(Iterable<Track> tracks) async {
    for (final t in tracks.toList()) {
      _downloadQueue.remove(t);
      downloading.remove(t.id);
      final path = downloads.remove(t.id);
      if (path != null) await io.deleteFile(path);
    }
    _changed();
  }

  // ------------------------------------------------------------------ lyrics

  final Map<String, List<LyricLine>?> _lyrics = {};

  /// Lyrics for [t] from your lyrics source; null when there are none (or no source).
  Future<List<LyricLine>?> lyrics(Track t) async {
    if (_lyrics.containsKey(t.id)) return _lyrics[t.id];
    final fetch = io.fetch;
    if (lyricsSource.isEmpty || fetch == null) return null;
    final title = t.title.replaceAll(RegExp(r'\s*[\(\[](feat|ft|with|from|official|lyric|audio|video|remaster)[^\)\]]*[\)\]]', caseSensitive: false), '').trim();
    String q(String v) => Uri.encodeQueryComponent(v);
    final url = lyricsSource
        .replaceAll('{artist}', q(t.mainArtist))
        .replaceAll('{title}', q(title))
        .replaceAll('{album}', q(t.album ?? ''))
        .replaceAll('{duration}', '${t.duration?.inSeconds ?? ''}');
    final u = Uri.tryParse(url);
    if (u == null || !u.hasScheme) return null;
    try {
      final body = await fetch(u);
      final lines = body == null ? null : _readLyrics(body);
      return _lyrics[t.id] = (lines == null || lines.isEmpty) ? null : lines;
    } catch (e) {
      debugPrint('Music: lyrics: $e');
      return null;
    }
  }

  static List<LyricLine>? _readLyrics(String body) {
    final s = body.trimLeft();
    if (s.startsWith('{') || s.startsWith('[{')) {
      try {
        var j = jsonDecode(s);
        if (j is List) j = j.firstOrNull;
        if (j is! Map) return null;
        for (final k in ['syncedLyrics', 'plainLyrics', 'lyrics']) {
          final v = j[k];
          if (v is String && v.trim().isNotEmpty) return parseLyrics(v);
        }
        return null;
      } catch (_) {
        return null;
      }
    }
    return parseLyrics(s);
  }

  // ------------------------------------------------------------------ search

  MusicResults? results;
  MusicFilter filter = MusicFilter.all;
  bool searching = false;
  String? searchError;
  int _searchGen = 0;

  Future<void> search(String query, {MusicFilter? only}) async {
    final q = query.trim();
    if (q.isEmpty) return;
    final gen = ++_searchGen;
    if (only != null) filter = only;
    searching = true;
    searchError = null;
    results = MusicResults(q);
    recentSearches
      ..remove(q)
      ..insert(0, q);
    if (recentSearches.length > 12) recentSearches.removeRange(12, recentSearches.length);
    _save();
    notifyListeners();
    // Songs first (what you most likely want); albums and playlists alongside.
    final others = Future.wait([_searchAlbums(q, gen), _searchPlaylists(q, gen, limit: 4)]);
    if (filter == MusicFilter.videos) unawaited(_searchVideos(q, gen));
    try {
      final songs = await yt.searchSongs(q);
      if (gen != _searchGen) return;
      results!.songs.addAll(songs.map(_canon));
      results!.loaded
        ..add(MusicFilter.songs)
        ..add(MusicFilter.artists);
      fillDetails(results!.songs);
    } catch (e) {
      if (gen == _searchGen) searchError = '$e';
    }
    if (gen == _searchGen) {
      searching = false;
      notifyListeners();
    }
    await others;
  }

  /// Narrows the search; looks up that kind the first time it's picked.
  void setFilter(MusicFilter f) {
    filter = f;
    final r = results;
    notifyListeners();
    if (r == null) return;
    if (f == MusicFilter.videos && !r.loaded.contains(f) && !r.loading.contains(f)) unawaited(_searchVideos(r.query, _searchGen));
    if (f == MusicFilter.playlists && r.playlists.length <= 4 && !r.loading.contains(f)) {
      unawaited(_searchPlaylists(r.query, _searchGen, limit: 12, skip: r.playlists.length));
    }
    if (f == MusicFilter.songs || f == MusicFilter.artists) fillDetails(r.songs, limit: 20);
  }

  Future<void> _searchAlbums(String q, int gen) async {
    final r = results!;
    r.loading.add(MusicFilter.albums);
    try {
      final urls = await yt.searchAlbums(q, limit: 6);
      if (gen != _searchGen) return;
      await for (final a in yt.albums(urls)) {
        if (gen != _searchGen) return;
        _albums[a.id] = a;
        for (var i = 0; i < a.tracks.length; i++) {
          a.tracks[i] = _canon(a.tracks[i]);
        }
        r.albums.add(a);
        notifyListeners();
      }
    } catch (e) {
      debugPrint('Music: albums: $e');
    } finally {
      r.loading.remove(MusicFilter.albums);
      r.loaded.add(MusicFilter.albums);
      if (gen == _searchGen) notifyListeners();
    }
  }

  Future<void> _searchPlaylists(String q, int gen, {required int limit, int skip = 0}) async {
    final r = results!;
    r.loading.add(MusicFilter.playlists);
    try {
      final urls = (await yt.searchPlaylists(q, limit: limit)).skip(skip).toList();
      if (gen != _searchGen) return;
      await for (final pl in yt.playlists(urls, limit: 100)) {
        if (gen != _searchGen) return;
        for (var i = 0; i < pl.tracks.length; i++) {
          pl.tracks[i] = _canon(pl.tracks[i]);
        }
        if (!r.playlists.any((x) => x.id == pl.id)) r.playlists.add(pl);
        notifyListeners();
      }
    } catch (e) {
      debugPrint('Music: playlists: $e');
    } finally {
      r.loading.remove(MusicFilter.playlists);
      r.loaded.add(MusicFilter.playlists);
      if (gen == _searchGen) notifyListeners();
    }
  }

  Future<void> _searchVideos(String q, int gen) async {
    final r = results!;
    r.loading.add(MusicFilter.videos);
    notifyListeners();
    try {
      final v = await yt.searchVideos(q);
      if (gen != _searchGen) return;
      r.videos.addAll(v.map(_canon));
      fillDetails(r.videos, limit: 6);
    } catch (e) {
      debugPrint('Music: videos: $e');
    } finally {
      r.loading.remove(MusicFilter.videos);
      r.loaded.add(MusicFilter.videos);
      if (gen == _searchGen) notifyListeners();
    }
  }

  /// An album's tracks (cached), looking them up when needed.
  Future<TrackList> album(TrackList a) async {
    if (a.loaded) return a;
    final cached = _albums[a.id];
    if (cached != null) return cached;
    final stream = a.kind == TrackListKind.online ? yt.playlists([a.id]) : yt.albums([a.id]);
    await for (final full in stream) {
      for (var i = 0; i < full.tracks.length; i++) {
        full.tracks[i] = _canon(full.tracks[i]);
      }
      return _albums[a.id] = full;
    }
    throw InkException('Couldn’t open this ${a.kind == TrackListKind.online ? 'playlist' : 'album'}.');
  }

  /// Finds an album by name (for "Go to album" on a song that only knows its album's name).
  Future<TrackList?> findAlbum(Track t) async {
    if (t.albumId != null && _albums[t.albumId] != null) return _albums[t.albumId];
    final name = t.album;
    if (name == null) return null;
    final urls = await yt.searchAlbums('$name ${t.mainArtist}', limit: 3);
    await for (final a in yt.albums(urls)) {
      if (a.title.toLowerCase() == name.toLowerCase() || a.tracks.contains(t)) {
        for (var i = 0; i < a.tracks.length; i++) {
          a.tracks[i] = _canon(a.tracks[i]);
        }
        return _albums[a.id] = a;
      }
    }
    return null;
  }

  final Map<String, ArtistInfo> _artists = {};

  /// An artist's songs and albums, from searching their name.
  ArtistInfo artist(String name) {
    final key = name.toLowerCase();
    final cached = _artists[key];
    if (cached != null) return cached;
    final info = _artists[key] = ArtistInfo(Artist(name));
    unawaited(() async {
      try {
        final songs = await yt.searchSongs(name, limit: 20);
        info.songs.addAll(songs.map(_canon));
        info.artist.art ??= info.songs.firstOrNull?.art;
        fillDetails(info.songs, limit: 12);
        notifyListeners();
        final urls = await yt.searchAlbums(name, limit: 8);
        await for (final a in yt.albums(urls)) {
          for (var i = 0; i < a.tracks.length; i++) {
            a.tracks[i] = _canon(a.tracks[i]);
          }
          _albums[a.id] = a;
          if (a.subtitle.toLowerCase().contains(key) || a.tracks.any((t) => t.artist.toLowerCase().contains(key))) info.albums.add(a);
          notifyListeners();
        }
      } catch (e) {
        info.error = '$e';
        _artists.remove(key);
      }
      info.loading = false;
      notifyListeners();
    }());
    return info;
  }

  /// A radio of songs like [t].
  Future<TrackList> radio(Track t) async {
    final songs = (await yt.mix(t.id)).map(_canon).toList();
    if (songs.isEmpty || songs.first.id != t.id) songs.insert(0, _canon(t));
    return TrackList(id: 'mix-${t.id}', title: '${t.title} radio', subtitle: 'Songs like ${t.title}', art: t.art, tracks: songs, kind: TrackListKind.mix);
  }

  /// A radio built around an artist (from one of their songs).
  Future<TrackList> artistRadio(Artist a) async {
    var seed = topTracks.where((t) => t.artists.contains(a.name)).firstOrNull;
    seed ??= (await yt.searchSongs(a.name, limit: 1)).map(_canon).firstOrNull;
    if (seed == null) throw InkException('Couldn’t find songs by ${a.name}.');
    final r = await radio(seed);
    return TrackList(id: 'mix-${a.name}', title: '${a.name} Radio', subtitle: 'With ${a.name} and artists like them', art: a.art ?? seed.art, tracks: r.tracks, kind: TrackListKind.mix);
  }

  /// Songs that would fit [list], not already in it.
  Future<List<Track>> recommend(TrackList list, {int count = 10}) async {
    if (list.tracks.isEmpty) return const [];
    final seed = list.tracks[Random().nextInt(list.tracks.length)];
    final r = await yt.mix(seed.id, limit: 30);
    final have = list.tracks.toSet();
    final out = [for (final t in r.map(_canon)) if (!have.contains(t)) t].take(count).toList();
    fillDetails(out, limit: count);
    return out;
  }

  // ------------------------------------------------------------------ playing

  final List<Track> queue = [];
  int index = -1;

  /// Where the queue came from, to show ("Playing from Liked Songs").
  String? playingFrom;
  String? playingListId;
  bool shuffle = false;

  /// Shuffle that also slips in songs that fit the ones you're playing.
  bool smartShuffle = false;

  /// Songs Smart Shuffle added.
  final Set<String> recommended = {};
  MusicRepeat repeat = MusicRepeat.off;
  List<Track>? _unshuffled;

  bool playing = false;
  bool loading = false;
  String? playError;

  /// Updated several times a second, apart from the rest so only the seek bar redraws.
  final position = ValueNotifier<Duration>(Duration.zero);
  final length = ValueNotifier<Duration>(Duration.zero);

  Track? get current => index >= 0 && index < queue.length ? queue[index] : null;
  List<Track> get upNext => index < 0 ? const [] : queue.sublist((index + 1).clamp(0, queue.length));
  bool get hasNext => index + 1 < queue.length || repeat == MusicRepeat.all || autoplay;

  final List<StreamSubscription<Object?>> _subs = [];
  int _playGen = 0;
  int _failures = 0;

  AudioOut get _audio {
    final a = _audioOut;
    if (a != null) return a;
    final made = _audioOut = _makeAudio();
    unawaited(made.setVolume(volume));
    if (audioFilters.isNotEmpty) unawaited(made.setFilters(audioFilters));
    _subs
      ..add(made.position.listen((p) {
        position.value = p;
        _countPlay(p);
      }))
      ..add(made.duration.listen((d) {
        if (d > Duration.zero) length.value = d;
      }))
      ..add(made.playing.listen((p) {
        if (p == playing) return;
        playing = p;
        notifyListeners();
      }))
      ..add(made.finished.listen((_) => _finished()))
      ..add(made.errors.listen((e) => debugPrint('Music: player: $e')));
    return made;
  }

  /// Plays [tracks] from [start], replacing the queue.
  Future<void> playList(List<Track> tracks, {int start = 0, String? from, TrackList? list}) async {
    if (tracks.isEmpty) return;
    queue
      ..clear()
      ..addAll(tracks.map(_canon));
    recommended.clear();
    _unshuffled = null;
    playingFrom = from ?? list?.title;
    playingListId = list?.id;
    if (list != null) {
      list.played = DateTime.now();
      _save();
    }
    index = start.clamp(0, queue.length - 1);
    if (shuffle) _shuffleRest();
    if (smartShuffle) unawaited(_addSmart());
    await _playCurrent();
  }

  Future<void> playTrack(Track t, {String? from}) => playList([t], from: from);

  /// Plays [t] right after the current song.
  void playNext(Track t) {
    final c = _canon(t);
    if (current == null) {
      unawaited(playTrack(c));
      return;
    }
    queue.insert(index + 1, c);
    fillDetails([c], limit: 1);
    notifyListeners();
  }

  void addToQueue(Track t) {
    final c = _canon(t);
    if (current == null) {
      unawaited(playTrack(c));
      return;
    }
    queue.add(c);
    notifyListeners();
  }

  void addAllToQueue(Iterable<Track> tracks) {
    final list = tracks.toList();
    if (list.isEmpty) return;
    if (current == null) {
      unawaited(playList(list));
      return;
    }
    queue.addAll(list.map(_canon));
    notifyListeners();
  }

  void removeFromQueue(int i) {
    if (i <= index || i >= queue.length) return;
    queue.removeAt(i);
    notifyListeners();
  }

  /// Moves a song in "Next up" (counting from the song after the current one; [to] after it's taken out).
  void moveInQueue(int from, int to) {
    final base = index + 1;
    if (from < 0 || base + from >= queue.length) return;
    final t = queue.removeAt(base + from);
    queue.insert((base + to).clamp(base, queue.length), t);
    notifyListeners();
  }

  /// Empties "Next up".
  void clearQueue() {
    if (index + 1 < queue.length) queue.removeRange(index + 1, queue.length);
    notifyListeners();
  }

  /// Jumps to song [i] of the queue.
  Future<void> jumpTo(int i) async {
    if (i < 0 || i >= queue.length) return;
    index = i;
    await _playCurrent();
  }

  Future<void> toggle() async {
    if (current == null) return;
    if (playing) {
      await _audio.pause();
    } else if (loading) {
      return;
    } else if (playError != null) {
      await _playCurrent();
    } else {
      await _audio.play();
    }
  }

  Future<void> seek(Duration to) async {
    position.value = to;
    await _audio.seek(to);
  }

  /// Jumps [by] forward (or back, if negative) within the song.
  Future<void> skipBy(Duration by) async {
    final to = position.value + by;
    await seek(to < Duration.zero ? Duration.zero : (length.value > Duration.zero && to > length.value ? length.value : to));
  }

  Future<void> next() => _advance(user: true);

  /// Back to the start of the song, or the song before if it just began.
  Future<void> previous() async {
    if (position.value > const Duration(seconds: 3) || index <= 0) {
      await seek(Duration.zero);
      return;
    }
    index--;
    await _playCurrent();
  }

  void toggleShuffle() {
    shuffle = !shuffle;
    if (shuffle) {
      _shuffleRest();
    } else {
      _setSmart(false);
      if (_unshuffled != null) {
        final c = current;
        queue
          ..clear()
          ..addAll(_unshuffled!);
        _unshuffled = null;
        index = c == null ? -1 : queue.indexOf(c);
      }
    }
    notifyListeners();
  }

  /// The shuffle button: off → shuffle → Smart Shuffle → off.
  void cycleShuffle() {
    if (!shuffle) {
      toggleShuffle();
    } else if (!smartShuffle) {
      _setSmart(true);
      notifyListeners();
    } else {
      toggleShuffle();
    }
  }

  void _setSmart(bool on) {
    if (smartShuffle == on) return;
    smartShuffle = on;
    if (on) {
      unawaited(_addSmart());
    } else {
      // Take out the songs it added that haven't played yet.
      for (var i = queue.length - 1; i > index; i--) {
        if (recommended.contains(queue[i].id)) queue.removeAt(i);
      }
      recommended.clear();
    }
  }

  /// Smart Shuffle: one song that fits in after every three of yours.
  Future<void> _addSmart() async {
    final c = current;
    if (c == null) return;
    try {
      final mix = (await yt.mix(c.id, limit: 25)).map(_canon).where((t) => !queue.contains(t)).take(8).toList();
      if (!smartShuffle) return;
      var at = index + 1;
      for (final t in mix) {
        at = min(at + 3, queue.length);
        queue.insert(at, t);
        recommended.add(t.id);
        at++;
      }
      fillDetails(mix, limit: 8);
      notifyListeners();
    } catch (e) {
      debugPrint('Music: smart shuffle: $e');
    }
  }

  void cycleRepeat() {
    repeat = MusicRepeat.values[(repeat.index + 1) % MusicRepeat.values.length];
    notifyListeners();
  }

  void _shuffleRest() {
    _unshuffled = [...queue];
    final rest = queue.sublist(index + 1)..shuffle(Random());
    queue
      ..removeRange(index + 1, queue.length)
      ..addAll(rest);
  }

  // ------------------------------------------------------------------ sleep timer

  DateTime? sleepAt;
  bool sleepAfterSong = false;
  Timer? _sleep;

  bool get sleepSet => sleepAt != null || sleepAfterSong;

  /// Pauses after [after], or at the end of this song when [endOfSong]; null turns it off.
  void setSleepTimer(Duration? after, {bool endOfSong = false}) {
    _sleep?.cancel();
    sleepAt = null;
    sleepAfterSong = endOfSong;
    if (after != null) {
      sleepAt = DateTime.now().add(after);
      _sleep = Timer(after, () {
        sleepAt = null;
        unawaited(_audioOut?.pause());
        notifyListeners();
      });
    }
    notifyListeners();
  }

  Future<void> _finished() async {
    if (sleepAfterSong) {
      sleepAfterSong = false;
      playing = false;
      notifyListeners();
      return;
    }
    if (repeat == MusicRepeat.one) {
      _counted = false;
      await seek(Duration.zero);
      await _audio.play();
      return;
    }
    await _advance(user: false);
  }

  Future<void> _advance({required bool user}) async {
    if (index + 1 < queue.length) {
      index++;
      await _playCurrent();
      return;
    }
    if (repeat == MusicRepeat.all && queue.isNotEmpty) {
      index = 0;
      await _playCurrent();
      return;
    }
    final last = current;
    if (autoplay && last != null) {
      // Autoplay: keep going with songs like the last one.
      try {
        loading = true;
        notifyListeners();
        final more = (await radio(last)).tracks.where((t) => !queue.contains(t)).take(20).toList();
        if (more.isNotEmpty) {
          queue.addAll(more);
          index++;
          await _playCurrent();
          return;
        }
      } catch (e) {
        debugPrint('Music: autoplay: $e');
      }
    }
    loading = false;
    if (!user) {
      playing = false;
      position.value = Duration.zero;
    }
    notifyListeners();
  }

  Future<void> _playCurrent() async {
    final t = current;
    if (t == null) return;
    final gen = ++_playGen;
    loading = true;
    playError = null;
    _counted = false;
    position.value = Duration.zero;
    length.value = t.duration ?? Duration.zero;
    notifyListeners();
    _remember(t);
    try {
      final s = await _stream(t);
      if (gen != _playGen) return;
      await _audio.open(s.url, s.headers);
      _failures = 0;
      // Have the next song's audio ready before this one ends.
      final n = index + 1 < queue.length ? queue[index + 1] : null;
      if (n != null) fillDetails([n], limit: 1);
    } catch (e) {
      if (gen != _playGen) return;
      playError = e is InkException ? e.message : '$e';
      _streams.remove(t.id);
      // A song that won't play shouldn't stop the music; a run of them should.
      if (++_failures < 3 && index + 1 < queue.length) {
        loading = false;
        notifyListeners();
        index++;
        await _playCurrent();
        return;
      }
    }
    if (gen == _playGen) {
      loading = false;
      notifyListeners();
    }
  }

  void _remember(Track t) {
    recent
      ..remove(t)
      ..insert(0, t);
    if (recent.length > 100) recent.removeRange(100, recent.length);
    _save();
  }

  /// Stops and forgets the queue.
  Future<void> stopAll() async {
    _playGen++;
    queue.clear();
    index = -1;
    loading = false;
    playing = false;
    await _audioOut?.stop();
    notifyListeners();
  }

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    _sleep?.cancel();
    unawaited(_audioOut?.dispose());
    super.dispose();
  }
}
