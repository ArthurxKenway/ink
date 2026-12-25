import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../addons/engine/engine_process_io.dart' if (dart.library.js_interop) '../addons/engine/engine_process_web.dart' as files;
import '../core/models.dart' show InkException;
import '../core/store.dart';
import 'audio_out.dart';
import 'local_scan.dart' as local;
import 'music_models.dart';
import 'yt_dlp.dart';
import 'yt_streams.dart';
import 'ytmusic.dart';

enum MusicSetup { checking, needed, installing, ready, unsupported, failed }

enum MusicRepeat { off, all, one }

/// Where downloaded songs go, and reading lyrics from the web. Tests pass fakes.
class MusicIo {
  const MusicIo({this.folder, this.exists, this.delete, this.fetch, this.scan});
  final Future<String> Function()? folder;
  final Future<bool> Function(String path)? exists;
  final Future<void> Function(String path)? delete;

  /// GETs a URL and returns its body, or null when it isn't found.
  final Future<String?> Function(Uri url)? fetch;

  /// Looks through folders for music files (see [local.scanMusicFolders]).
  final Future<({List<String> all, List<Map<String, Object?>> changed})> Function(List<String> folders, String coverDir, Map<String, int> known)? scan;

  Future<String> musicFolder() => folder?.call() ?? files.dataFolder('music');
  Future<({List<String> all, List<Map<String, Object?>> changed})> scanFolders(List<String> folders, String coverDir, Map<String, int> known) =>
      scan?.call(folders, coverDir, known) ?? local.scanMusicFolders(folders, coverDir, known);
  Future<bool> fileExists(String path) => exists?.call(path) ?? files.fileExists(path);
  Future<void> deleteFile(String path) => delete?.call(path) ?? files.deleteQuietly(path);
}

/// What an artist page shows: YouTube Music's page, or without it, what search finds.
class ArtistInfo {
  ArtistInfo(this.artist);
  final Artist artist;
  final List<Track> songs = [];
  final List<TrackList> albums = [];
  bool loading = true;
  String? error;

  /// YouTube Music's page for them (about, shelves, counts).
  YtmArtist? page;

  /// Songs credited to this artist (songs whose artist isn't known yet are kept until it is).
  List<Track> get popular {
    if (page != null) return songs;
    final n = artist.name.toLowerCase();
    return songs.where((t) => t.artist.isEmpty || t.artists.any((a) => a.toLowerCase() == n)).toList();
  }
}

/// The Music tab: your library, search, and the queue that's playing.
class MusicService extends ChangeNotifier {
  MusicService(this._store, this.yt, {AudioOut Function()? audio, this.io = const MusicIo(), this.ytm, this.streams}) : _makeAudio = audio ?? MpvAudioOut.new;

  final Store _store;
  final YtDlp yt;

  /// YouTube Music's own search and pages; without it, yt-dlp searches.
  final YtMusic? ytm;
  /// Finds songs' audio quickly; without it (or when it can't), yt-dlp does.
  final YtStreams? streams;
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
      if (setup == MusicSetup.ready) {
        _updateYtDlpDaily();
        unawaited(streams?.warmUp());
      }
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
    lyricsFrom.clear();
    _changed();
  }

  /// Seconds songs overlap as one ends and the next begins (0: off, up to 12).
  int crossfade = 0;

  /// Playback speed; the pitch stays the same.
  double speed = 1;

  /// Cuts silence at the start and end of songs (and long gaps in them).
  bool skipSilence = false;

  /// The sound output, by mpv's name for it ("auto" is the system's default).
  String outputDevice = 'auto';
  AudioQuality downloadQuality = AudioQuality.high;

  /// Where downloads go; empty for Ink's own folder.
  String downloadDir = '';

  /// How far each song's lyrics are moved (ms; positive shows them later).
  final Map<String, int> lyricsOffsets = {};

  /// Panel widths and the like, kept between launches.
  final Map<String, double> layout = {};

  void setCrossfade(int seconds) {
    crossfade = seconds.clamp(0, 12);
    _changed();
  }

  void setSpeed(double v) {
    speed = (v.clamp(.5, 2.0) * 100).round() / 100;
    for (final a in [_audioOut, _spare]) {
      unawaited(a?.setSpeed(speed));
    }
    _changed();
  }

  void setSkipSilence(bool on) {
    skipSilence = on;
    _applyFilters();
    _changed();
  }

  /// The sound outputs this computer has: (id, name).
  Future<List<(String, String)>> outputDevices() => _audio.devices();

  void setOutputDevice(String id) {
    outputDevice = id;
    for (final a in [_audioOut, _spare]) {
      unawaited(a?.setDevice(id));
    }
    _changed();
  }

  void setDownloadQuality(AudioQuality q) {
    downloadQuality = q;
    _changed();
  }

  void setDownloadDir(String dir) {
    downloadDir = dir.trim();
    _changed();
  }

  /// Where downloads go now.
  Future<String> downloadFolder() async => downloadDir.isNotEmpty ? downloadDir : await io.musicFolder();

  Duration lyricsOffset(Track t) => Duration(milliseconds: lyricsOffsets[t.id] ?? 0);

  /// Moves [t]'s lyrics [ms] later (or earlier, if negative); 0 puts them back.
  void nudgeLyrics(Track t, int ms) {
    final v = ms == 0 ? 0 : (lyricsOffsets[t.id] ?? 0) + ms;
    if (v == 0) {
      lyricsOffsets.remove(t.id);
    } else {
      lyricsOffsets[t.id] = v;
    }
    _changed();
  }

  void setLayout(String key, double value) {
    layout[key] = value;
    _changed();
  }

  /// mpv's audio filters for the equalizer, volume normalising and skipping silence.
  String get audioFilters => [
        if (skipSilence)
          'lavfi-silenceremove=start_periods=1:start_threshold=-50dB:start_silence=0.1:stop_periods=-1:stop_duration=2:stop_threshold=-50dB',
        if (eqOn) eqFilter(eqGains),
        if (normalize) 'lavfi-loudnorm=I=-14:TP=-1.5:LRA=11',
      ].where((f) => f.isNotEmpty).join(',');

  void _applyFilters() {
    for (final a in [_audioOut, _spare]) {
      unawaited(a?.setFilters(audioFilters));
    }
  }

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
    final listId = Uri.parse(url).queryParameters['list'];
    if (ytm != null && listId != null && listId.startsWith('PL')) {
      try {
        final pl = await ytm!.list(listId);
        if (pl.tracks.isNotEmpty) {
          return createPlaylist(pl.title, tracks: pl.tracks, description: pl.description.isNotEmpty ? pl.description : 'Imported from YouTube');
        }
      } catch (e) {
        debugPrint('Music: YouTube Music playlist: $e');
      }
    }
    await for (final pl in yt.playlists([url], limit: 500)) {
      return createPlaylist(pl.title, tracks: pl.tracks, description: pl.description.isNotEmpty ? pl.description : 'Imported from YouTube');
    }
    throw InkException('Couldn’t open that playlist.', hint: 'It may be private.');
  }

  void setVolume(double v) {
    volume = v.clamp(0, 100).toDouble();
    if (volume > 0) muted = false;
    unawaited(_audioOut?.setVolume(_outVolume));
    _changed();
  }

  bool muted = false;
  double get _outVolume => muted ? 0 : volume;

  void toggleMute() {
    muted = !muted;
    unawaited(_audioOut?.setVolume(_outVolume));
    notifyListeners();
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
    if (j['crossfade'] is int) crossfade = (j['crossfade'] as int).clamp(0, 12);
    if (j['speed'] is num) speed = (j['speed'] as num).toDouble().clamp(.5, 2.0);
    skipSilence = j['skipSilence'] == true;
    if (j['device'] is String) outputDevice = j['device'];
    downloadQuality = AudioQuality.values.asNameMap()[j['dlQuality']] ?? AudioQuality.high;
    if (j['dlDir'] is String) downloadDir = j['dlDir'];
    if (j['lyricsOffsets'] is Map) {
      for (final e in (j['lyricsOffsets'] as Map).entries) {
        if (e.value is int) lyricsOffsets['${e.key}'] = e.value;
      }
    }
    if (j['layout'] is Map) {
      for (final e in (j['layout'] as Map).entries) {
        if (e.value is num) layout['${e.key}'] = (e.value as num).toDouble();
      }
    }
    final loc = j['local'];
    if (loc is Map) {
      localFolders.addAll([for (final f in (loc['folders'] is List ? loc['folders'] as List : const [])) if (f is String) f]);
      hideShortLocal = loc['hideShort'] != false;
      for (final t in (loc['tracks'] is List ? loc['tracks'] as List : const [])) {
        final track = Track.fromJson(t);
        if (track == null || !track.isLocal) continue;
        localTracks.add(track);
        if (t is Map && t['m'] is int) _localMtimes[track.path!] = t['m'];
      }
    }
    if (j['logTracks'] is Map) {
      for (final t in (j['logTracks'] as Map).values) {
        final track = Track.fromJson(t);
        if (track != null) _known.putIfAbsent(track.id, () => track);
      }
    }
    if (j['log'] is List) _log.addAll([for (final e in j['log'] as List) ?PlayEvent.fromJson(e)]);
    if (j['skips'] is Map) {
      for (final e in (j['skips'] as Map).entries) {
        if (e.value is int) _skips['${e.key}'] = e.value;
      }
    }
    for (final t in [...liked, ...recent, ...localTracks, for (final l in [...playlists, ...savedAlbums]) ...l.tracks]) {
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
        'crossfade': crossfade,
        'speed': speed,
        'skipSilence': skipSilence,
        'device': outputDevice,
        'dlQuality': downloadQuality.name,
        if (downloadDir.isNotEmpty) 'dlDir': downloadDir,
        if (lyricsOffsets.isNotEmpty) 'lyricsOffsets': lyricsOffsets,
        if (layout.isNotEmpty) 'layout': layout,
        'local': {
          'folders': localFolders,
          'hideShort': hideShortLocal,
          'tracks': [for (final t in localTracks) {...t.toJson(), 'm': ?_localMtimes[t.path]}],
        },
        'log': [for (final e in _log.skip(max(0, _log.length - _logMax))) e.toJson()],
        'logTracks': {
          for (final id in {for (final e in _log.skip(max(0, _log.length - _logMax))) e.id})
            if (_known[id] != null) id: _known[id]!.toJson(),
        },
        'skips': Map.fromEntries((_skips.entries.toList()..sort((a, b) => b.value - a.value)).take(500)),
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

  // ------------------------------------------------------------------ Replay (your listening)

  static const _logMax = 10000;
  final List<PlayEvent> _log = [];
  PlayEvent? _now;
  Duration _lastPos = Duration.zero;

  /// How often each song was skipped in its first 30 seconds.
  final Map<String, int> _skips = {};

  /// You skip this song more than you listen to it, so mixes and autoplay leave it out.
  bool skippedOften(Track t) {
    final s = _skips[t.id] ?? 0;
    return s >= 2 && s > plays(t);
  }

  void _startListen(Track t) {
    _endListen();
    _log.add(_now = PlayEvent(t.id, DateTime.now()));
    _lastPos = Duration.zero;
  }

  void _endListen({bool skipped = false}) {
    final n = _now;
    if (n == null) return;
    _now = null;
    if (skipped && n.ms < 30000) _skips[n.id] = (_skips[n.id] ?? 0) + 1;
    if (n.ms < 1000) _log.remove(n);
    if (_log.length > _logMax + 500) _log.removeRange(0, _log.length - _logMax);
    _save();
  }

  void _listenTick(Duration p) {
    final n = _now;
    final d = p - _lastPos;
    _lastPos = p;
    if (n != null && playing && d > Duration.zero && d < const Duration(seconds: 3)) n.ms += (d.inMilliseconds / speed).round();
  }

  static int _day(DateTime t) => DateTime.utc(t.year, t.month, t.day).millisecondsSinceEpoch ~/ Duration.millisecondsPerDay;

  /// Minutes, plays, top songs, artists and albums, your streak and the hour you listen most.
  ReplayStats replay(ReplayPeriod period, {DateTime? now}) {
    final n = now ?? DateTime.now();
    final from = period.span == null ? null : n.subtract(period.span!);
    final r = ReplayStats(period);
    final songMs = <String, int>{}, songPlays = <String, int>{}, artistMs = <String, int>{};
    final albumMs = <String, int>{};
    final albumInfo = <String, (String, String, String)>{};
    final artistArt = <String, String>{};
    final hourMs = List.filled(24, 0);
    final days = <int>{};
    var total = 0;
    for (final e in _log) {
      if (from != null && e.at.isBefore(from)) continue;
      if (e.at.isAfter(n)) continue;
      total += e.ms;
      final played = e.ms >= 30000;
      if (played) r.plays++;
      songMs[e.id] = (songMs[e.id] ?? 0) + e.ms;
      if (played) songPlays[e.id] = (songPlays[e.id] ?? 0) + 1;
      hourMs[e.at.hour] += e.ms;
      days.add(_day(e.at));
      final t = _known[e.id];
      if (t == null) continue;
      for (final a in t.artists) {
        artistMs[a] = (artistMs[a] ?? 0) + e.ms;
        artistArt.putIfAbsent(a, () => t.art);
      }
      final album = t.album;
      if (album != null && album.isNotEmpty) {
        final k = '${album.toLowerCase()}|${t.mainArtist.toLowerCase()}';
        albumMs[k] = (albumMs[k] ?? 0) + e.ms;
        albumInfo.putIfAbsent(k, () => (album, t.mainArtist, t.art));
      }
    }
    r.minutes = total ~/ 60000;
    r.days = days.length;
    for (var h = 0; h < 24; h++) {
      r.byHour[h] = hourMs[h] ~/ 60000;
    }
    if (total > 0) {
      var best = 0;
      for (var h = 1; h < 24; h++) {
        if (hourMs[h] > hourMs[best]) best = h;
      }
      r.peakHour = best;
    }
    // The streak counts days in a row to today (or to yesterday, before you've listened today).
    final all = {for (final e in _log) if (e.ms >= 30000) _day(e.at)};
    var d = _day(n);
    if (!all.contains(d)) d--;
    while (all.contains(d)) {
      r.streak++;
      d--;
    }
    final songs = songMs.keys.where((id) => _known[id] != null).toList()..sort((a, b) => songMs[b]! - songMs[a]!);
    r.topSongs.addAll([for (final id in songs.take(10)) (_known[id]!, songPlays[id] ?? 0)]);
    final artists = artistMs.keys.toList()..sort((a, b) => artistMs[b]! - artistMs[a]!);
    r.topArtists.addAll([for (final a in artists.take(10)) (Artist(a, art: artistArt[a]), artistMs[a]! ~/ 60000)]);
    final albums = albumMs.keys.toList()..sort((a, b) => albumMs[b]! - albumMs[a]!);
    r.topAlbums.addAll([
      for (final k in albums.take(10)) (albumInfo[k]!.$1, albumInfo[k]!.$2, albumInfo[k]!.$3, albumMs[k]! ~/ 60000),
    ]);
    return r;
  }

  // ------------------------------------------------------------------ Local Music (your own files)

  final List<String> localFolders = [];
  final List<Track> localTracks = [];
  final Map<String, int> _localMtimes = {};

  /// Hides voice notes and other short recordings (under 45 seconds).
  bool hideShortLocal = true;
  bool scanningLocal = false;
  String? localError;

  bool get localSupported => io.scan != null || local.localMusicSupported;

  /// Your music files, without short recordings when [hideShortLocal] is on.
  List<Track> get localSongs =>
      hideShortLocal ? [for (final t in localTracks) if (t.duration == null || t.duration! >= const Duration(seconds: 45)) t] : localTracks;

  /// False if it's already there (or there are 200 folders).
  Future<bool> addLocalFolder(String path) async {
    if (localFolders.contains(path) || localFolders.length >= 200) return false;
    localFolders.add(path);
    _changed();
    await rescanLocal();
    return true;
  }

  Future<void> removeLocalFolder(String path) async {
    localFolders.remove(path);
    _changed();
    await rescanLocal();
  }

  void setHideShortLocal(bool on) {
    hideShortLocal = on;
    _changed();
  }

  /// Looks through your folders again, reading only files that changed.
  Future<void> rescanLocal() async {
    if (scanningLocal) return;
    scanningLocal = true;
    localError = null;
    notifyListeners();
    try {
      final covers = '${await io.musicFolder()}/covers';
      final r = await io.scanFolders([...localFolders], covers, Map.of(_localMtimes));
      final present = r.all.toSet();
      localTracks.removeWhere((t) => !present.contains(t.path));
      _localMtimes.removeWhere((k, _) => !present.contains(k));
      for (final f in r.changed) {
        final path = f['path'] as String;
        final d = f['duration'];
        final t = Track.local(
          path,
          title: f['title'] as String? ?? path,
          artist: f['artist'] as String? ?? '',
          album: f['album'] as String?,
          duration: d is int ? Duration(milliseconds: d) : null,
          year: f['year'] as int?,
          trackNo: f['trackNo'] as int?,
          art: f['art'] as String?,
        );
        final c = _canon(t);
        final i = localTracks.indexWhere((x) => x.id == t.id);
        if (i >= 0) {
          localTracks[i] = c;
        } else {
          localTracks.add(c);
        }
        if (f['mtime'] is int) _localMtimes[path] = f['mtime'] as int;
      }
      localTracks.sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
    } catch (e) {
      localError = '$e';
    }
    scanningLocal = false;
    _changed();
  }

  static String _folderOf(String path) {
    final i = path.lastIndexOf(RegExp(r'[\\/]'));
    return i < 0 ? '' : path.substring(0, i);
  }

  /// Your files grouped into albums (by album name and folder).
  List<TrackList> get localAlbums {
    final by = <String, TrackList>{};
    for (final t in localSongs) {
      final name = t.album;
      if (name == null || name.isEmpty) continue;
      final key = '${name.toLowerCase()}|${_folderOf(t.path!).toLowerCase()}';
      final a = by.putIfAbsent(key, () => TrackList(id: 'local-album:$key', title: name, subtitle: t.mainArtist, art: t.hasArt ? t.art : null));
      a.tracks.add(t);
      if (a.art == null && t.hasArt) a.art = t.art;
      if (a.subtitle != t.mainArtist && t.mainArtist.isNotEmpty) a.subtitle = 'Various artists';
    }
    for (final a in by.values) {
      a.tracks.sort((x, y) => (x.trackNo ?? 999).compareTo(y.trackNo ?? 999));
    }
    return by.values.toList()..sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
  }

  /// The artists on your files, with how many songs each.
  List<(Artist, int)> get localArtists {
    final count = <String, int>{};
    final art = <String, String>{};
    for (final t in localSongs) {
      for (final a in t.artists) {
        count[a] = (count[a] ?? 0) + 1;
        if (t.hasArt) art.putIfAbsent(a, () => t.art);
      }
    }
    final names = count.keys.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return [for (final n in names) (Artist(n, art: art[n]), count[n]!)];
  }

  // ------------------------------------------------------------------ importing and exporting playlists

  /// A song-list import running: songs looked up so far, of how many.
  (int, int)? importing;

  /// Makes a playlist from a list of songs ("Artist - Title" lines or a CSV), finding
  /// each on YouTube Music. Returns the playlist and the songs it couldn't find.
  Future<(TrackList, List<String>)> importSongList(String name, String text) async {
    final items = readSongList(text);
    if (items.isEmpty) {
      throw InkException('No songs in that list.', hint: 'Put one song on each line, like “Artist - Title”, or open a CSV with track and artist columns.');
    }
    final found = List<Track?>.filled(items.length, null);
    final missing = <String>[];
    var done = 0, next = 0;
    importing = (0, items.length);
    notifyListeners();
    Future<void> worker() async {
      while (next < items.length) {
        final i = next++;
        final (artist, title) = items[i];
        try {
          final r = await _findSongs([artist, title].where((x) => x.isNotEmpty).join(' '), limit: 5);
          final want = title.toLowerCase();
          found[i] = r.where((t) => t.title.toLowerCase().contains(want)).firstOrNull ?? r.firstOrNull;
        } catch (e) {
          debugPrint('Music: import ${items[i]}: $e');
        }
        if (found[i] == null) missing.add(artist.isEmpty ? title : '$artist - $title');
        importing = (++done, items.length);
        notifyListeners();
      }
    }

    try {
      await Future.wait([for (var w = 0; w < 3; w++) worker()]);
    } finally {
      importing = null;
    }
    final tracks = [for (final t in found) ?t];
    final pl = createPlaylist(name, tracks: tracks);
    fillDetails(tracks, limit: 20);
    return (pl, missing);
  }

  /// Makes a playlist from an .m3u/.m3u8 file or an Ink playlist (.json).
  Future<TrackList> importPlaylistFile(String fileName, String text) async {
    final s = text.trimLeft();
    final name = fileName.split(RegExp(r'[\\/]')).last.replaceFirst(RegExp(r'\.[^.]+$'), '');
    if (s.startsWith('{')) {
      Object? j;
      try {
        j = jsonDecode(s);
      } catch (_) {}
      final l = TrackList.fromJson(j);
      if (l == null) throw InkException('That isn’t an Ink playlist file.');
      return createPlaylist(l.title, tracks: l.tracks, description: l.description);
    }
    final (title, tracks) = fromM3u(text);
    if (tracks.isEmpty) return (await importSongList(name, text)).$1;
    final known = {for (final t in localTracks) t.id: t};
    final resolved = [for (final t in tracks) known[t.id] ?? t];
    final pl = createPlaylist(title ?? name, tracks: resolved);
    fillDetails(resolved, limit: 30);
    return pl;
  }

  /// A playlist as an .m3u8 file, or as JSON Ink can open again.
  String exportPlaylist(TrackList l, {required bool json}) => json ? const JsonEncoder.withIndent('  ').convert(l.toJson()) : toM3u(l);

  final Map<String, List<String>> _suggested = {};

  /// What to suggest as you type: your own searches first, then YouTube Music's.
  Future<List<String>> suggest(String q) async {
    final mine = suggestions(q);
    final s = q.trim().toLowerCase();
    if (ytm == null || s.length < 2) return mine;
    try {
      final theirs = _suggested[s] ??= await ytm!.suggest(s);
      final out = [...mine.take(3)];
      for (final x in [...theirs, ...mine.skip(3)]) {
        if (x.toLowerCase() != s && !out.any((o) => o.toLowerCase() == x.toLowerCase())) out.add(x);
      }
      if (_suggested.length > 200) _suggested.remove(_suggested.keys.first);
      return out.take(10).toList();
    } catch (_) {
      return mine;
    }
  }

  /// Searches to suggest as you type: your recent searches, artists and songs you know.
  List<String> suggestions(String q) {
    final s = q.trim().toLowerCase();
    if (s.isEmpty) return recentSearches.take(6).toList();
    final out = <String>[];
    void add(String v) {
      if (v.toLowerCase().contains(s) && v.toLowerCase() != s && !out.any((x) => x.toLowerCase() == v.toLowerCase())) out.add(v);
    }

    for (final r in recentSearches) {
      add(r);
    }
    for (final a in [...followed, ...topArtists, for (final (a, _) in localArtists) a]) {
      add(a.name);
    }
    for (final t in [...liked, ...recent, ...topTracks, ...localTracks]) {
      add(t.artist.isEmpty ? t.title : '${t.title} ${t.mainArtist}');
    }
    out.sort((a, b) => (b.toLowerCase().startsWith(s) ? 1 : 0) - (a.toLowerCase().startsWith(s) ? 1 : 0));
    return out.take(8).toList();
  }

  /// The one copy of a song Ink knows by [id], if any.
  Track? known(String id) => _known[id];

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
      if (t.isLocal) continue;
      final s = _streams[t.id];
      if (t.detailed && t.hasArt && (streams != null || (s != null && s.fresh))) continue;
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
        if (ytm != null) {
          // YouTube Music knows them all at once; yt-dlp only gets what it didn't.
          await Future.wait([
            for (final id in batch.toList())
              ytm!.song(id).then((t) {
                if (t == null) return;
                _canon(t);
                batch.remove(id);
              }, onError: (Object e) => debugPrint('Music: song $id: $e')),
          ]);
          notifyListeners();
          if (batch.isEmpty) continue;
        }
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

  /// Has [t]'s audio ready before it's needed.
  Future<void> _prepare(Track t) async {
    fillDetails([t], limit: 1);
    if (streams == null || t.isLocal) return;
    try {
      await _stream(t);
    } catch (e) {
      debugPrint('Music: prepare ${t.id}: $e');
    }
  }

  /// Lookups under way, so a song that's being prepared isn't looked up twice when you press it.
  final Map<String, Future<AudioStream>> _finding = {};

  /// Something to play for [t]. [attempt] goes up when what it gave last time didn't
  /// play: the stream in segments first, then yt-dlp's.
  Future<AudioStream> _stream(Track t, {int attempt = 0}) async {
    if (t.isLocal) {
      if (!await io.fileExists(t.path!)) throw InkException('“${t.title}” isn’t on this device any more.');
      return AudioStream(t.path!, expires: DateTime(9999));
    }
    final local = downloads[t.id];
    if (attempt == 0 && local != null && await io.fileExists(local)) return AudioStream(local, expires: DateTime(9999));
    final s = _streams[t.id];
    if (attempt == 0 && s != null && s.fresh) return s;
    if (attempt > 0) {
      _streams.remove(t.id);
      return _lookUp(t, direct: attempt == 1, segmented: true);
    }
    return _finding[t.id] ??= _lookUp(t).whenComplete(() {
      _finding.remove(t.id); // in braces: handing back what it removes would wait for itself
    });
  }

  Future<AudioStream> _lookUp(Track t, {bool direct = true, bool segmented = false}) async {
    final q = quality;
    AudioStream keep(AudioStream s) {
      if (q == quality) _streams[t.id] = s;
      return s;
    }

    if (direct) {
      final s = await streams?.find(t.id, q, segmented: segmented);
      if (s != null) return keep(s);
    }
    Object? why;
    try {
      final s = await _ytDlpStream(t.id, segmented: segmented);
      if (s != null) return keep(s);
    } catch (e) {
      why = e;
    }
    // Some videos can't play here (age limits, or blocked in this country); the song itself often can.
    try {
      final same = await _sameSong(t);
      if (same != null) {
        final s = await streams?.find(same.id, q) ?? await _ytDlpStream(same.id);
        if (s != null) return keep(s);
      }
    } catch (e) {
      debugPrint('Music: another version of ${t.id}: $e');
    }
    throw why ?? InkException('Couldn’t find audio for “${t.title}”.');
  }

  Future<AudioStream?> _ytDlpStream(String id, {bool segmented = false}) async {
    _detailQueue.remove(id);
    await for (final (d, st) in yt.details([id], format: segmented ? segmentedFormat(yt.format) : null)) {
      _canon(d);
      if (st != null) return st;
    }
    return null;
  }

  /// The same song under another id on YouTube Music (the song for a video), if there is one.
  Future<Track?> _sameSong(Track t) async {
    if (ytm == null || t.title.isEmpty) return null;
    final page = await ytm!.search('${t.mainArtist} ${t.title}'.trim(), filter: MusicFilter.songs);
    return page.songs.where((s) => s.id != t.id && sameSong(t, s)).firstOrNull;
  }

  /// Songs for [q]: from YouTube Music, or yt-dlp when that can't.
  Future<List<Track>> _findSongs(String q, {required int limit}) async {
    if (ytm != null) {
      try {
        final r = await ytm!.search(q, filter: MusicFilter.songs);
        if (r.songs.isNotEmpty) return r.songs.take(limit).toList();
      } catch (e) {
        debugPrint('Music: YouTube Music songs: $e');
      }
    }
    return yt.searchSongs(q, limit: limit);
  }

  /// Songs like [id], itself first.
  Future<List<Track>> _mix(String id, {int limit = 30}) async {
    if (ytm != null) {
      try {
        final r = await ytm!.radio(id);
        if (r.length > 1) return r.take(limit).toList();
      } catch (e) {
        debugPrint('Music: YouTube Music radio: $e');
      }
    }
    return yt.mix(id, limit: limit);
  }

  // ------------------------------------------------------------------ downloads

  /// Downloaded songs: song id → file.
  final Map<String, String> downloads = {};

  /// Songs downloading now: id → progress (0 to 1).
  final Map<String, double> downloading = {};
  final List<Track> _downloadQueue = [];
  bool _downloadingNow = false;

  bool isDownloaded(Track t) => t.isLocal || downloads.containsKey(t.id);
  bool isListDownloaded(TrackList l) => l.tracks.isNotEmpty && l.tracks.every(isDownloaded);
  List<Track> get downloadedTracks => [for (final id in downloads.keys) ?_known[id]];

  /// Downloads songs one at a time, so they play without a connection.
  void download(Iterable<Track> tracks) {
    for (final t in tracks) {
      if (t.isLocal || isDownloaded(t) || downloading.containsKey(t.id)) continue;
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
      while (_downloadQueue.isNotEmpty) {
        final dir = await downloadFolder();
        final t = _downloadQueue.removeAt(0);
        try {
          Future<String> get(String format) => yt.download(t.id, dir, format: format, onProgress: (p) {
                downloading[t.id] = p;
                notifyListeners();
              });
          try {
            downloads[t.id] = await get(downloadQuality.format);
          } catch (e) {
            // YouTube wouldn't send the whole file: get it in segments.
            debugPrint('Music: download ${t.id}: $e');
            downloads[t.id] = await get(segmentedFormat(downloadQuality.format));
          }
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
      if (path != null && !t.isLocal) await io.deleteFile(path);
    }
    _changed();
  }

  // ------------------------------------------------------------------ lyrics

  final Map<String, List<LyricLine>?> _lyrics = {};

  /// Which lyrics source each song's lyrics came from (its address's host).
  final Map<String, String> lyricsFrom = {};

  /// Your lyrics sources, one address per line, tried together.
  List<String> get lyricsSources => [for (final l in lyricsSource.split(RegExp(r'[\r\n]+'))) if (l.trim().isNotEmpty) l.trim()];

  /// Lyrics for [t] from your lyrics sources, preferring word timings, then line
  /// timings, then plain words; null when there are none (or no source).
  Future<List<LyricLine>?> lyrics(Track t) async {
    if (_lyrics.containsKey(t.id)) return _lyrics[t.id];
    final fetch = io.fetch;
    final sources = lyricsSources;
    if (sources.isEmpty || fetch == null) return null;
    final title = t.title.replaceAll(RegExp(r'\s*[\(\[](feat|ft|with|from|official|lyric|audio|video|remaster)[^\)\]]*[\)\]]', caseSensitive: false), '').trim();
    String q(String v) => Uri.encodeQueryComponent(v);
    Future<List<LyricLine>?> from(String template) async {
      final url = template
          .replaceAll('{artist}', q(t.mainArtist))
          .replaceAll('{title}', q(title))
          .replaceAll('{album}', q(t.album ?? ''))
          .replaceAll('{duration}', '${t.duration?.inSeconds ?? ''}');
      final u = Uri.tryParse(url);
      if (u == null || !u.hasScheme) return null;
      try {
        final body = await fetch(u);
        final lines = body == null ? null : _readLyrics(body);
        return lines == null || lines.isEmpty ? null : lines;
      } catch (e) {
        debugPrint('Music: lyrics from ${u.host}: $e');
        return null;
      }
    }

    final found = await Future.wait([for (final src in sources) from(src)]);
    List<LyricLine>? best;
    for (final (i, l) in found.indexed) {
      if (l == null) continue;
      if (best == null || lyricTiming(l).index > lyricTiming(best).index) {
        best = l;
        lyricsFrom[t.id] = Uri.tryParse(sources[i].replaceAll(RegExp(r'\{[a-z]+\}'), 'x'))?.host ?? 'your source';
      }
    }
    return _lyrics[t.id] = best;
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
    if (ytm != null && await _ytmSearch(q, gen)) return;
    if (gen != _searchGen) return;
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

  /// Searches YouTube Music: everything, and a full page of songs, together.
  /// False when it couldn't (then yt-dlp searches instead).
  Future<bool> _ytmSearch(String q, int gen) async {
    final r = results!;
    final songs = ytm!.search(q, filter: MusicFilter.songs);
    final only = filter == MusicFilter.all || filter == MusicFilter.songs ? null : _ytmFilter(r, filter, gen);
    try {
      final all = await ytm!.search(q);
      if (gen != _searchGen) return true;
      r.top = switch (all.top) { final Track t => _canon(t), final o => o };
      _addPage(r, MusicFilter.artists, all, more: false);
      _addPage(r, MusicFilter.albums, all, more: false);
      _addPage(r, MusicFilter.playlists, all, more: false);
      _addPage(r, MusicFilter.videos, all, more: false);
      _addPage(r, MusicFilter.songs, all, more: false);
      searching = false;
      notifyListeners();
    } catch (e) {
      debugPrint('Music: YouTube Music search: $e');
      if (r.isEmpty) {
        unawaited(songs.then((_) {}, onError: (_) {}));
        return false;
      }
    }
    try {
      final s = await songs;
      if (gen != _searchGen) return true;
      // The song search's order is better; songs only "everything" found go after.
      final rest = r.songs.toList();
      r.songs.clear();
      _addPage(r, MusicFilter.songs, s);
      for (final t in rest) {
        if (!r.songs.contains(t)) r.songs.add(t);
      }
      r.loaded.add(MusicFilter.songs);
    } catch (e) {
      debugPrint('Music: YouTube Music songs: $e');
    }
    await only;
    if (gen == _searchGen) {
      searching = false;
      notifyListeners();
    }
    return true;
  }

  /// Adds a page of [f]'s kind to the results, leaving out what's there already.
  void _addPage(MusicResults r, MusicFilter f, YtmPage page, {bool more = true}) {
    switch (f) {
      case MusicFilter.songs:
        for (final t in page.songs) {
          final c = _canon(t);
          if (!r.songs.contains(c)) r.songs.add(c);
        }
      case MusicFilter.videos:
        for (final t in page.videos) {
          final c = _canon(t);
          if (!r.videos.contains(c)) r.videos.add(c);
        }
      case MusicFilter.artists:
        for (final a in page.artists) {
          if (!r.found.any((x) => x.id == a.id)) r.found.add(a);
        }
      case MusicFilter.albums:
        for (final l in page.albums) {
          if (!r.albums.any((x) => x.id == l.id)) r.albums.add(_albums[l.id] ?? l);
        }
      case MusicFilter.playlists:
        for (final l in page.playlists) {
          if (!r.playlists.any((x) => x.id == l.id)) r.playlists.add(_albums[l.id] ?? l);
        }
      case MusicFilter.all:
        break;
    }
    if (!more) return;
    if (page.more != null) {
      r.more[f] = page.more!;
    } else {
      r.more.remove(f);
    }
  }

  /// The first page of one kind (YouTube Music's own playlists, then everyone's).
  Future<void> _ytmFilter(MusicResults r, MusicFilter f, int gen) async {
    if (r.loading.contains(f) || r.loaded.contains(f)) return;
    r.loading.add(f);
    notifyListeners();
    try {
      final first = await ytm!.search(r.query, filter: f);
      if (gen != _searchGen) return;
      _addPage(r, f, first);
      if (f == MusicFilter.playlists) {
        final community = await ytm!.search(r.query, params: YtMusic.communityPlaylists);
        if (gen != _searchGen) return;
        _addPage(r, f, community);
      }
    } catch (e) {
      debugPrint('Music: YouTube Music ${f.name}: $e');
    } finally {
      r.loading.remove(f);
      r.loaded.add(f);
      if (gen == _searchGen) notifyListeners();
    }
  }

  /// The next page of the kind you're looking at (as you scroll to the end).
  Future<void> loadMore([MusicFilter? kind]) async {
    final r = results;
    final f = kind ?? filter;
    final token = r?.more[f];
    if (r == null || ytm == null || token == null || r.loading.contains(f)) return;
    final gen = _searchGen;
    r.loading.add(f);
    notifyListeners();
    try {
      final page = await ytm!.more(token);
      if (gen != _searchGen) return;
      final before = r.songs.length + r.videos.length + r.albums.length + r.playlists.length + r.found.length;
      _addPage(r, f, page);
      final after = r.songs.length + r.videos.length + r.albums.length + r.playlists.length + r.found.length;
      if (after == before) r.more.remove(f);
    } catch (e) {
      debugPrint('Music: more ${f.name}: $e');
      r.more.remove(f);
    } finally {
      r.loading.remove(f);
      if (gen == _searchGen) notifyListeners();
    }
  }

  /// Narrows the search; looks up that kind the first time it's picked.
  void setFilter(MusicFilter f) {
    filter = f;
    final r = results;
    notifyListeners();
    if (r == null) return;
    if (ytm != null && f != MusicFilter.all && (r.top != null || r.found.isNotEmpty || r.loaded.contains(MusicFilter.songs))) {
      if (f != MusicFilter.songs || !r.loaded.contains(f)) unawaited(_ytmFilter(r, f, _searchGen));
      return;
    }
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
    if (cached != null && cached.loaded) return cached;
    if (ytm != null && (a.id.startsWith('MPREb') || a.id.startsWith('VL'))) {
      final full = await ytm!.list(a.id);
      for (var i = 0; i < full.tracks.length; i++) {
        full.tracks[i] = _canon(full.tracks[i]);
      }
      if (full.tracks.isEmpty) throw InkException('This ${a.kind == TrackListKind.online ? 'playlist' : 'album'} has no songs that can play.');
      if (full.title.isEmpty) full.title = a.title;
      full.art ??= a.art;
      return _albums[a.id] = full;
    }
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
    if (t.albumId != null && _albums[t.albumId] != null && _albums[t.albumId]!.loaded) return _albums[t.albumId];
    if (ytm != null && (t.albumId?.startsWith('MPREb') ?? false)) {
      try {
        return await album(TrackList(id: t.albumId!, title: t.album ?? '', subtitle: t.mainArtist));
      } catch (e) {
        debugPrint('Music: album: $e');
      }
    }
    final name = t.album;
    if (name == null) return null;
    if (ytm != null) {
      try {
        final r = await ytm!.search('$name ${t.mainArtist}', filter: MusicFilter.albums);
        final hit = r.albums.where((a) => a.title.toLowerCase() == name.toLowerCase()).firstOrNull;
        if (hit != null) return await album(hit);
      } catch (e) {
        debugPrint('Music: album search: $e');
      }
    }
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
      if (ytm != null && await _ytmArtist(info)) {
        info.loading = false;
        notifyListeners();
        return;
      }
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

  /// Fills [info] from the artist's YouTube Music page. False when it couldn't.
  Future<bool> _ytmArtist(ArtistInfo info) async {
    final name = info.artist.name;
    final key = name.toLowerCase();
    try {
      var id = ytmArtistIds[key] ?? followed.where((a) => a == info.artist).firstOrNull?.id;
      if (id == null) {
        final found = await ytm!.search(name, filter: MusicFilter.artists);
        id = (found.artists.where((a) => a.name.toLowerCase() == key).firstOrNull ?? found.artists.firstOrNull)?.id;
      }
      if (id == null) return false;
      final page = await ytm!.artist(id);
      info
        ..page = page
        ..artist.id = id
        ..artist.art = page.artist.art ?? info.artist.art;
      info.songs.addAll(page.top.map(_canon));
      for (final l in page.albums) {
        info.albums.add(_albums[l.id] ?? l);
      }
      // Remember their picture and channel for the artists you follow.
      for (final a in followed) {
        if (a == info.artist) {
          a.id = id;
          a.art = info.artist.art ?? a.art;
        }
      }
      notifyListeners();
      final all = page.allSongs;
      if (all != null) {
        try {
          final l = await ytm!.list(all, pages: 1);
          for (final t in l.tracks.map(_canon)) {
            if (!info.songs.contains(t)) info.songs.add(t);
          }
        } catch (e) {
          debugPrint('Music: all songs: $e');
        }
      }
      return true;
    } catch (e) {
      debugPrint('Music: YouTube Music artist: $e');
      return false;
    }
  }

  /// The YouTube song for [t]: itself, or for a file of yours, the song it is.
  Future<String?> _ytIdFor(Track t) async {
    if (!t.isLocal) return t.id;
    final r = await _findSongs([t.mainArtist, t.title].where((x) => x.isNotEmpty).join(' '), limit: 1);
    return r.firstOrNull?.id;
  }

  /// A radio of songs like [t].
  Future<TrackList> radio(Track t) async {
    final id = await _ytIdFor(t);
    if (id == null) throw InkException('Couldn’t find songs like “${t.title}”.');
    final songs = (await _mix(id)).map(_canon).where((x) => x.id == id || !skippedOften(x)).toList();
    if (songs.isEmpty || songs.first.id != t.id) songs.insert(0, _canon(t));
    return TrackList(id: 'mix-${t.id}', title: '${t.title} radio', subtitle: 'Songs like ${t.title}', art: t.art, tracks: songs, kind: TrackListKind.mix);
  }

  /// A radio built around an artist (from one of their songs).
  Future<TrackList> artistRadio(Artist a) async {
    var seed = topTracks.where((t) => t.artists.contains(a.name)).firstOrNull;
    seed ??= (await _findSongs(a.name, limit: 1)).map(_canon).firstOrNull;
    if (seed == null) throw InkException('Couldn’t find songs by ${a.name}.');
    final r = await radio(seed);
    return TrackList(id: 'mix-${a.name}', title: '${a.name} Radio', subtitle: 'With ${a.name} and artists like them', art: a.art ?? seed.art, tracks: r.tracks, kind: TrackListKind.mix);
  }

  /// Songs that would fit [list], not already in it.
  Future<List<Track>> recommend(TrackList list, {int count = 10}) async {
    if (list.tracks.isEmpty) return const [];
    final seed = list.tracks[Random().nextInt(list.tracks.length)];
    final id = await _ytIdFor(seed);
    if (id == null) return const [];
    final r = await _mix(id);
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

  /// Tells you when a song was skipped because it can't play.
  final notice = ValueNotifier<String?>(null);

  /// How many ways of playing this song have been tried.
  int _attempt = 0;

  /// Sound has started (its length or place is known).
  bool _started = false;

  /// What the player complained about since this song opened.
  String? _playerError;
  Timer? _startWatch;

  void _opening() {
    _started = false;
    _playerError = null;
    _startWatch?.cancel();
  }

  /// A link that gives neither sound nor an error counts as broken after a while.
  void _watchStart() {
    _startWatch?.cancel();
    if (_started) return;
    final gen = _playGen;
    _startWatch = Timer(const Duration(seconds: 20), () {
      if (gen == _playGen && !_started && playing && !loading) unawaited(_recover());
    });
  }

  void _soundStarted() {
    if (_started || loading) return;
    _started = true;
    _failures = 0;
    _startWatch?.cancel();
  }

  void _playerFailed(String e) {
    debugPrint('Music: player: $e');
    if (!RegExp('failed to open|http error|failed to recognize|loading failed|cannot open|no audio', caseSensitive: false).hasMatch(e)) return;
    _playerError = e;
    // While it's still opening, [_openCurrent] sees the error itself.
    if (!_started && !loading && !_fading) unawaited(_recover());
  }

  /// The song didn't start, or its link broke partway: gets it another way and carries on from there.
  Future<void> _recover() async {
    final t = current;
    if (t == null) return;
    final at = _started ? position.value : Duration.zero;
    final gen = ++_playGen;
    _attempt++;
    loading = true;
    notifyListeners();
    await _openCurrent(t, gen, at: at);
  }
  int _failures = 0;

  /// The player that's playing. A second one ([_spare]) takes over during a crossfade.
  AudioOut get _audio => _audioOut ??= _newAudio();
  AudioOut? _spare;
  bool _fading = false;
  int _fadeGen = 0;
  String? _noFadeFor;

  AudioOut _newAudio() {
    final made = _makeAudio();
    bool active() => identical(made, _audioOut);
    unawaited(made.setVolume(_outVolume));
    if (audioFilters.isNotEmpty) unawaited(made.setFilters(audioFilters));
    if (speed != 1) unawaited(made.setSpeed(speed));
    if (outputDevice != 'auto') unawaited(made.setDevice(outputDevice));
    _subs
      ..add(made.position.listen((p) {
        if (!active()) return;
        if (p > Duration.zero) _soundStarted();
        position.value = p;
        _countPlay(p);
        _listenTick(p);
        _maybeCrossfade(p);
      }))
      ..add(made.duration.listen((d) {
        if (!active() || d <= Duration.zero) return;
        length.value = d;
        _soundStarted();
      }))
      ..add(made.playing.listen((p) {
        if (!active() || p == playing) return;
        playing = p;
        notifyListeners();
      }))
      ..add(made.finished.listen((_) {
        if (!active() || _fading || loading) return;
        final left = length.value - position.value;
        if (_playerError != null && _attempt < 2 && (!_started || left > const Duration(seconds: 15))) {
          unawaited(_recover()); // the connection broke; that wasn't the end
          return;
        }
        _finished();
      }))
      ..add(made.errors.listen((e) {
        if (active()) _playerFailed(e);
      }));
    return made;
  }

  void _maybeCrossfade(Duration p) {
    if (crossfade <= 0 || _fading || loading || !playing) return;
    final cf = Duration(seconds: crossfade);
    final len = length.value;
    if (len < cf * 3 || p < len - cf) return;
    if (repeat == MusicRepeat.one || sleepAfterSong || index + 1 >= queue.length) return;
    if (queue[index + 1].id == _noFadeFor) return;
    unawaited(_crossfadeNext(cf));
  }

  /// Starts the next song on the other player and fades between the two.
  Future<void> _crossfadeNext(Duration cf) async {
    _fading = true;
    final fade = ++_fadeGen;
    final old = _audioOut!;
    final at = index + 1;
    final t = queue[at];
    final gen = _playGen;
    final AudioStream s;
    try {
      s = await _stream(t);
    } catch (_) {
      _noFadeFor = t.id; // let this song end and the next start the usual way
      _fading = false;
      return;
    }
    if (gen != _playGen || fade != _fadeGen) {
      _fading = false;
      return;
    }
    final fresh = _spare ?? _newAudio();
    _spare = null;
    await fresh.setVolume(0);
    _audioOut = fresh;
    _opening();
    _attempt = 0;
    await fresh.open(s.url, s.headers, segments: s.segments);
    _endListen();
    index = at;
    _playGen++;
    _counted = false;
    position.value = Duration.zero;
    length.value = t.duration ?? Duration.zero;
    playing = true;
    _remember(t);
    _startListen(t);
    notifyListeners();
    _prepareNext();
    const steps = 24;
    for (var i = 1; i <= steps; i++) {
      await Future<void>.delayed(cf ~/ steps);
      if (fade != _fadeGen) break;
      unawaited(fresh.setVolume(_outVolume * i / steps));
      unawaited(old.setVolume(_outVolume * (1 - i / steps)));
    }
    await old.stop();
    unawaited(old.setVolume(_outVolume));
    _spare = old;
    _fading = false;
    if (fade != _fadeGen) return;
    if (_playerError != null && !_started) {
      unawaited(_recover());
    } else {
      _watchStart();
    }
  }

  /// Stops a crossfade halfway (you picked another song).
  void _cancelFade() {
    if (!_fading) return;
    _fadeGen++;
    unawaited(_audioOut?.setVolume(_outVolume));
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
    _prepareNext();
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

  Future<void> next() {
    _endListen(skipped: true);
    return _advance(user: true);
  }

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
      final id = await _ytIdFor(c);
      if (id == null) return;
      final mix = (await _mix(id, limit: 25)).map(_canon).where((t) => !queue.contains(t) && !skippedOften(t)).take(8).toList();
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
    _cancelFade();
    _endListen();
    final gen = ++_playGen;
    loading = true;
    playError = null;
    _counted = false;
    position.value = Duration.zero;
    length.value = t.duration ?? Duration.zero;
    notifyListeners();
    _remember(t);
    _attempt = 0;
    if (!t.detailed || !t.hasArt) fillDetails([t], limit: 1);
    await _openCurrent(t, gen);
  }

  /// Plays [t], trying each way of getting its audio until one opens.
  Future<void> _openCurrent(Track t, int gen, {Duration at = Duration.zero}) async {
    Object? why;
    while (true) {
      try {
        if (_attempt > 2 || (_attempt > 0 && t.isLocal)) {
          throw why ?? InkException(t.isLocal ? 'This file can’t be played.' : '“${t.title}” can’t be played right now.');
        }
        final s = await _stream(t, attempt: _attempt);
        if (gen != _playGen) return;
        _opening();
        await _audio.open(s.url, s.headers, segments: s.segments);
        if (gen != _playGen) return;
        if (_playerError != null) {
          _attempt++;
          continue;
        }
        loading = false;
        playError = null;
        if (at > Duration.zero) {
          unawaited(_audio.seek(at));
        } else if (_now == null) {
          _startListen(t);
        }
        _watchStart();
        notifyListeners();
        _prepareNext();
        return;
      } catch (e) {
        if (gen != _playGen) return;
        why = e;
        playError = e is InkException ? e.message : '$e';
        _streams.remove(t.id);
        // A song that won't play shouldn't stop the music; a run of them should.
        if (++_failures < 3 && index + 1 < queue.length) {
          notice.value = null;
          notice.value = 'Skipped “${t.title}”. $playError';
          loading = false;
          notifyListeners();
          index++;
          await _playCurrent();
          return;
        }
        // Not the song before, still playing under this one's name.
        unawaited(_audioOut?.stop());
        loading = false;
        playing = false;
        notifyListeners();
        return;
      }
    }
  }

  /// Has the next song's audio ready before this one ends.
  void _prepareNext() {
    final n = index + 1 < queue.length ? queue[index + 1] : null;
    if (n != null) unawaited(_prepare(n));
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
    _startWatch?.cancel();
    queue.clear();
    index = -1;
    loading = false;
    playing = false;
    _cancelFade();
    _endListen();
    await _audioOut?.stop();
    await _spare?.stop();
    notifyListeners();
  }

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    _sleep?.cancel();
    _startWatch?.cancel();
    notice.dispose();
    unawaited(_audioOut?.dispose());
    unawaited(_spare?.dispose());
    super.dispose();
  }
}
