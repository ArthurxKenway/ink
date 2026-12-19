import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ink/core/store.dart';
import 'package:ink/music/audio_out.dart';
import 'package:ink/music/music_models.dart';
import 'package:ink/music/music_service.dart';
import 'package:ink/music/yt_dlp.dart';
import 'package:ink/music/yt_dlp_host_io.dart' show parseSha256Sums;
import 'package:ink/platform/contracts.dart';

String fixture(String name) => File('test/fixtures/music/$name').readAsStringSync();

class _MemKv implements KvBackend {
  final m = <String, String>{};
  @override
  String? get location => null;
  @override
  Future<String?> read(String name) async => m[name];
  @override
  Future<void> write(String name, String content) async => m[name] = content;
  @override
  Future<void> delete(String name) async => m.remove(name);
  @override
  Future<List<String>> list(String prefix) async => m.keys.where((k) => k.startsWith('$prefix/')).toList();
}

class _Run implements YtRun {
  _Run(List<String> out, {this.code = 0, this.errors = ''}) : lines = Stream.fromIterable(out);
  @override
  final Stream<String> lines;
  final int code;
  @override
  final String errors;
  @override
  Future<int> get exitCode async => code;
  @override
  void kill() {}
}

/// Answers like yt-dlp did for real (the fixtures are its saved output).
class _FakeHost implements YtDlpHost {
  bool installedYet = true;
  final runs = <List<String>>[];
  String? failWith;

  @override
  bool get supported => true;
  @override
  Future<String?> installed() async => installedYet ? 'yt-dlp' : null;
  @override
  Future<String> install({void Function(double progress)? onProgress}) async {
    onProgress?.call(.5);
    onProgress?.call(1);
    installedYet = true;
    return 'yt-dlp';
  }

  @override
  Future<bool> update(String exe) async => true;

  @override
  YtRun run(String exe, List<String> args) {
    runs.add(args);
    if (failWith != null) return _Run(const [], code: 1, errors: failWith!);
    final last = args.last;
    if (last.contains('#songs')) return _Run([fixture('search_songs.json')]);
    if (last.contains('#albums')) return _Run([fixture('search_albums.json')]);
    if (last.contains('list=RDAMVM')) return _Run([fixture('mix.json')]);
    if (args.contains('-j')) {
      // One line per song asked for, each with its own id.
      final base = jsonDecode(fixture('song_full.json')) as Map;
      return _Run([
        for (final a in args.where((a) => a.contains('watch?v=')))
          jsonEncode({...base, 'id': Uri.parse(a).queryParameters['v'], 'title': 'Song ${Uri.parse(a).queryParameters['v']}'}),
      ]);
    }
    if (args.any((a) => a.contains('/browse/'))) {
      final base = jsonDecode(fixture('album.json')) as Map;
      return _Run([
        for (final a in args.where((a) => a.contains('/browse/'))) jsonEncode({...base, 'original_url': a}),
      ]);
    }
    return _Run(const [], code: 1, errors: 'ERROR: unexpected $args');
  }
}

class _FakeAudio implements AudioOut {
  final opened = <String>[];
  final _pos = StreamController<Duration>.broadcast();
  final _dur = StreamController<Duration>.broadcast();
  final _playing = StreamController<bool>.broadcast();
  final _buf = StreamController<bool>.broadcast();
  final _done = StreamController<void>.broadcast();
  final _err = StreamController<String>.broadcast();
  double volume = -1;

  void finish() => _done.add(null);

  @override
  Future<void> open(String url, Map<String, String> headers) async {
    opened.add(url);
    _playing.add(true);
  }

  @override
  Future<void> play() async => _playing.add(true);
  @override
  Future<void> pause() async => _playing.add(false);
  @override
  Future<void> stop() async => _playing.add(false);
  @override
  Future<void> seek(Duration to) async => _pos.add(to);
  @override
  Future<void> setVolume(double v) async => volume = v;
  @override
  Stream<Duration> get position => _pos.stream;
  @override
  Stream<Duration> get duration => _dur.stream;
  @override
  Stream<bool> get playing => _playing.stream;
  @override
  Stream<bool> get buffering => _buf.stream;
  @override
  Stream<void> get finished => _done.stream;
  @override
  Stream<String> get errors => _err.stream;
  @override
  Future<void> dispose() async {}
}

Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 20));

void main() {
  group('reading yt-dlp output', () {
    test('a YouTube Music song search', () {
      final j = jsonDecode(fixture('search_songs.json')) as Map;
      final songs = [for (final e in j['entries'] as List) ?trackFromFlat(e as Map)];
      expect(songs.first.id, '4D7u5KF7SP8');
      expect(songs.first.title, startsWith('Get Lucky'));
      expect(songs.first.art, 'https://i.ytimg.com/vi/4D7u5KF7SP8/hqdefault.jpg');
      expect(songs.first.detailed, isFalse);
    });

    test('a song with its details and audio stream', () {
      final (t, s) = trackFromFull(jsonDecode(fixture('song_full.json')) as Map)!;
      expect(t.artist, 'Daft Punk, Pharrell Williams, Nile Rodgers');
      expect(t.album, 'Random Access Memories');
      expect(t.duration, const Duration(seconds: 370));
      expect(t.detailed, isTrue);
      expect(s!.url, startsWith('https://'));
      expect(s.expires.year, 2100);
      expect(s.headers['User-Agent'], contains('Mozilla'));
    });

    test('an album, with "Album - " taken off its title', () {
      final a = albumFromFlat(jsonDecode(fixture('album.json')) as Map, id: 'https://music.youtube.com/browse/MPREb_K8qWMWVqXGi')!;
      expect(a.title, 'Random Access Memories');
      expect(a.subtitle, 'Daft Punk');
      expect(a.tracks.map((t) => t.title).take(2), ['Give Life Back to Music', 'The Game of Love']);
      expect(a.tracks.first.album, 'Random Access Memories');
      expect(a.tracks.first.duration, const Duration(seconds: 276));
    });

    test('a radio mix lists artists from their channels', () {
      final j = jsonDecode(fixture('mix.json')) as Map;
      final songs = [for (final e in j['entries'] as List) ?trackFromFlat(e as Map)];
      expect(songs[1].title, 'Blinding Lights');
      expect(songs[1].artist, 'The Weeknd');
    });

    test('durations', () {
      expect(formatDuration(const Duration(seconds: 225)), '3:45');
      expect(formatDuration(const Duration(seconds: 3723)), '1:02:03');
      expect(formatDuration(null), '');
    });

    test('checksum lists', () {
      final sums = parseSha256Sums('${'a' * 64}  yt-dlp\n${'B' * 64}  yt-dlp.exe\nnot a line\n');
      expect(sums['yt-dlp.exe'], 'b' * 64);
      expect(sums.length, 2);
    });

    test('a YouTube bot check becomes a plain message, not a workaround', () {
      final e = explainError('ERROR: [youtube] abc: Sign in to confirm you’re not a bot. Use --cookies');
      expect(e.message, contains('sign in'));
      expect(e.hint, isNot(contains('cookies')));
    });
  });

  group('the Music service', () {
    late _MemKv kv;
    late _FakeHost host;
    late _FakeAudio audio;
    late MusicService m;

    MusicService make() => MusicService(Store(kv), YtDlp(host), audio: () => audio);

    setUp(() {
      kv = _MemKv();
      host = _FakeHost();
      audio = _FakeAudio();
      m = make();
    });

    test('asks to set up yt-dlp when it is missing, then downloads it', () async {
      host.installedYet = false;
      await m.open();
      expect(m.setup, MusicSetup.needed);
      await m.install();
      expect(m.setup, MusicSetup.ready);
      expect(m.setupProgress, 1);
    });

    test('nothing runs until Music is used', () async {
      expect(host.runs, isEmpty);
      await m.open();
      expect(host.runs, isEmpty, reason: 'opening only finds yt-dlp');
    });

    test('search finds songs, fills in their details, and finds albums', () async {
      await m.open();
      await m.search('daft punk');
      await settle();
      final r = m.results!;
      expect(r.songs, hasLength(5));
      expect(r.songs.first.artist, 'Daft Punk, Pharrell Williams, Nile Rodgers', reason: 'details filled in afterwards');
      expect(r.albums.map((a) => a.title), everyElement('Random Access Memories'));
      expect(r.albums, hasLength(4));
      expect(m.recentSearches.first, 'daft punk');
    });

    test('a song found by search plays straight away, from its fetched stream', () async {
      await m.open();
      await m.search('daft punk');
      await settle();
      final runsBefore = host.runs.length;
      await m.playList(m.results!.songs, start: 1, from: 'Search');
      expect(audio.opened, hasLength(1));
      expect(host.runs.length, lessThanOrEqualTo(runsBefore + 1), reason: 'no lookup before playing (maybe one to prefetch the next)');
      expect(m.current!.id, m.results!.songs[1].id);
      expect(m.playing, isTrue);
      expect(m.recent.first.id, m.current!.id);
    });

    test('the queue moves on when a song ends, and repeat one replays it', () async {
      await m.open();
      final songs = [Track(id: 'aaaaaaaaaaa', title: 'A'), Track(id: 'bbbbbbbbbbb', title: 'B')];
      await m.playList(songs);
      audio.finish();
      await settle();
      expect(m.current!.id, 'bbbbbbbbbbb');
      expect(m.current!.artist, isNotEmpty, reason: 'details came with the stream');
      m.cycleRepeat();
      m.cycleRepeat();
      expect(m.repeat, MusicRepeat.one);
      audio.finish();
      await settle();
      expect(m.current!.id, 'bbbbbbbbbbb');
    });

    test('autoplay keeps going with a radio of similar songs', () async {
      await m.open();
      await m.playTrack(Track(id: '4D7u5KF7SP8', title: 'Get Lucky'));
      audio.finish();
      await settle();
      expect(m.queue.length, greaterThan(1));
      expect(m.current!.id, 'J7p4bzqLvCw');
    });

    test('a song that fails is skipped; the error is kept when none work', () async {
      await m.open();
      host.failWith = 'ERROR: [youtube] x: Video unavailable';
      await m.playList([Track(id: 'aaaaaaaaaaa', title: 'A'), Track(id: 'bbbbbbbbbbb', title: 'B')]);
      expect(m.index, 1);
      expect(m.playError, contains('isn’t available'));
      expect(audio.opened, isEmpty);
    });

    test('shuffle keeps the current song and can be undone', () async {
      await m.open();
      final songs = [for (var i = 0; i < 12; i++) Track(id: 'id$i'.padRight(11, 'x'), title: '$i')];
      await m.playList(songs, start: 2);
      m.toggleShuffle();
      expect(m.current!.id, songs[2].id);
      expect(m.queue.toSet().length, 12);
      m.toggleShuffle();
      expect(m.queue.map((t) => t.id), songs.map((t) => t.id));
      expect(m.index, 2);
    });

    test('likes, playlists, saved albums and volume are kept', () async {
      await m.open();
      final t = Track(id: '4D7u5KF7SP8', title: 'Get Lucky', artist: 'Daft Punk');
      m.toggleLike(t);
      final p = m.createPlaylist('Road trip', tracks: [t]);
      expect(m.addToPlaylist(p, t), isFalse);
      m.toggleSaved(TrackList(id: 'alb', title: 'Discovery'));
      m.setVolume(35);
      await Future<void>.delayed(const Duration(milliseconds: 500));

      final again = make();
      await again.open();
      expect(again.liked.single.artist, 'Daft Punk');
      expect(again.playlists.single.title, 'Road trip');
      expect(again.playlists.single.tracks.single.id, t.id);
      expect(again.savedAlbums.single.title, 'Discovery');
      expect(again.volume, 35);
      expect(again.isLiked(Track(id: '4D7u5KF7SP8', title: 'x')), isTrue);
    });
  });
}
