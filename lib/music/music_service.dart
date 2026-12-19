import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../core/models.dart' show InkException;
import '../core/store.dart';
import 'audio_out.dart';
import 'music_models.dart';
import 'yt_dlp.dart';

enum MusicSetup { checking, needed, installing, ready, unsupported, failed }

enum MusicRepeat { off, all, one }

/// The Music tab: your library, search, and the queue that's playing.
class MusicService extends ChangeNotifier {
  MusicService(this._store, this.yt, {AudioOut Function()? audio}) : _makeAudio = audio ?? MpvAudioOut.new;

  final Store _store;
  final YtDlp yt;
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

  // ------------------------------------------------------------------ library

  final List<Track> liked = [];
  final List<TrackList> playlists = [];
  final List<TrackList> savedAlbums = [];

  /// Most recent first.
  final List<Track> recent = [];
  final List<String> recentSearches = [];
  double volume = 80;
  bool autoplay = true;

  bool isLiked(Track t) => liked.contains(t);

  void toggleLike(Track t) {
    if (!liked.remove(t)) liked.insert(0, t);
    _save();
    notifyListeners();
  }

  bool isSaved(TrackList a) => savedAlbums.any((x) => x.id == a.id);

  void toggleSaved(TrackList a) {
    final i = savedAlbums.indexWhere((x) => x.id == a.id);
    if (i >= 0) {
      savedAlbums.removeAt(i);
    } else {
      savedAlbums.insert(0, a);
    }
    _save();
    notifyListeners();
  }

  TrackList createPlaylist(String name, {List<Track> tracks = const []}) {
    final p = TrackList(
      id: 'pl-${DateTime.now().microsecondsSinceEpoch}',
      title: name.trim().isEmpty ? 'My playlist ${playlists.length + 1}' : name.trim(),
      kind: TrackListKind.playlist,
      tracks: [...tracks],
    );
    playlists.insert(0, p);
    _save();
    notifyListeners();
    return p;
  }

  void renamePlaylist(TrackList p, String name) {
    if (name.trim().isEmpty) return;
    p.title = name.trim();
    _save();
    notifyListeners();
  }

  void deletePlaylist(TrackList p) {
    playlists.remove(p);
    _save();
    notifyListeners();
  }

  /// False if it was already there.
  bool addToPlaylist(TrackList p, Track t) {
    if (p.tracks.contains(t)) return false;
    p.tracks.add(t);
    _save();
    notifyListeners();
    return true;
  }

  void removeFromPlaylist(TrackList p, Track t) {
    p.tracks.remove(t);
    _save();
    notifyListeners();
  }

  void setVolume(double v) {
    volume = v.clamp(0, 100).toDouble();
    unawaited(_audioOut?.setVolume(volume));
    _save();
    notifyListeners();
  }

  void setAutoplay(bool on) {
    autoplay = on;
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
    recentSearches.addAll([for (final s in (j['searches'] is List ? j['searches'] as List : const [])) if (s is String) s]);
    if (j['volume'] is num) volume = (j['volume'] as num).toDouble().clamp(0, 100);
    if (j['autoplay'] is bool) autoplay = j['autoplay'];
    if (j['ytUpdated'] is String) _lastYtUpdate = DateTime.tryParse(j['ytUpdated']);
    for (final t in [...liked, ...recent, for (final l in [...playlists, ...savedAlbums]) ...l.tracks]) {
      _known.putIfAbsent(t.id, () => t);
    }
  }

  void _save() => _store.writeLater('music', () => {
        'liked': [for (final t in liked) t.toJson()],
        'recent': [for (final t in recent.take(60)) t.toJson()],
        'playlists': [for (final p in playlists) p.toJson()],
        'albums': [for (final a in savedAlbums) a.toJson()],
        'searches': recentSearches.take(12).toList(),
        'volume': volume,
        'autoplay': autoplay,
        if (_lastYtUpdate != null) 'ytUpdated': _lastYtUpdate!.toIso8601String(),
      });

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

  // ------------------------------------------------------------------ search

  MusicResults? results;
  bool searching = false;
  String? searchError;
  int _searchGen = 0;

  Future<void> search(String query) async {
    final q = query.trim();
    if (q.isEmpty) return;
    final gen = ++_searchGen;
    searching = true;
    searchError = null;
    results = MusicResults(q);
    recentSearches
      ..remove(q)
      ..insert(0, q);
    if (recentSearches.length > 12) recentSearches.removeRange(12, recentSearches.length);
    _save();
    notifyListeners();
    // Songs first (what you most likely want), albums alongside.
    final albums = _searchAlbums(q, gen);
    try {
      final songs = await yt.searchSongs(q);
      if (gen != _searchGen) return;
      results!.songs.addAll(songs.map(_canon));
      fillDetails(results!.songs);
    } catch (e) {
      if (gen == _searchGen) searchError = '$e';
    }
    if (gen == _searchGen) {
      searching = false;
      notifyListeners();
    }
    await albums;
  }

  Future<void> _searchAlbums(String q, int gen) async {
    try {
      final urls = await yt.searchAlbums(q, limit: 4);
      if (gen != _searchGen) return;
      await for (final a in yt.albums(urls)) {
        if (gen != _searchGen) return;
        _albums[a.id] = a;
        for (var i = 0; i < a.tracks.length; i++) {
          a.tracks[i] = _canon(a.tracks[i]);
        }
        results!.albums.add(a);
        notifyListeners();
      }
    } catch (e) {
      debugPrint('Music: albums: $e');
    }
  }

  /// An album's tracks (cached), looking them up when needed.
  Future<TrackList> album(TrackList a) async {
    if (a.loaded) return a;
    final cached = _albums[a.id];
    if (cached != null) return cached;
    await for (final full in yt.albums([a.id])) {
      for (var i = 0; i < full.tracks.length; i++) {
        full.tracks[i] = _canon(full.tracks[i]);
      }
      return _albums[a.id] = full;
    }
    throw InkException('Couldn’t open this album.');
  }

  /// A radio of songs like [t].
  Future<TrackList> radio(Track t) async {
    final songs = (await yt.mix(t.id)).map(_canon).toList();
    if (songs.isEmpty || songs.first.id != t.id) songs.insert(0, _canon(t));
    return TrackList(id: 'mix-${t.id}', title: '${t.title} radio', subtitle: 'Songs like ${t.title}', art: t.art, tracks: songs, kind: TrackListKind.mix);
  }

  // ------------------------------------------------------------------ playing

  final List<Track> queue = [];
  int index = -1;

  /// Where the queue came from, to show ("Playing from Liked Songs").
  String? playingFrom;
  bool shuffle = false;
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
    _subs
      ..add(made.position.listen((p) => position.value = p))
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
  Future<void> playList(List<Track> tracks, {int start = 0, String? from}) async {
    if (tracks.isEmpty) return;
    queue
      ..clear()
      ..addAll(tracks.map(_canon));
    _unshuffled = null;
    playingFrom = from;
    index = start.clamp(0, queue.length - 1);
    if (shuffle) _shuffleRest();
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

  void removeFromQueue(int i) {
    if (i <= index || i >= queue.length) return;
    queue.removeAt(i);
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
    } else if (_unshuffled != null) {
      final c = current;
      queue
        ..clear()
        ..addAll(_unshuffled!);
      _unshuffled = null;
      index = c == null ? -1 : queue.indexOf(c);
    }
    notifyListeners();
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

  Future<void> _finished() async {
    if (repeat == MusicRepeat.one) {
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
      // Like Spotify's autoplay: keep going with songs like the last one.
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
    if (recent.length > 60) recent.removeRange(60, recent.length);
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
    unawaited(_audioOut?.dispose());
    super.dispose();
  }
}
