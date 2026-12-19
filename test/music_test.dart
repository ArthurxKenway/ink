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
    if (last.contains('#videos')) return _Run([fixture('search_songs.json')]);
    if (last.contains('#community playlists')) {
      return _Run([jsonEncode({'entries': [{'url': 'https://music.youtube.com/browse/VLPLabc'}, {'url': 'https://music.youtube.com/browse/VLPLdef'}]})]);
    }
    if (args.contains('--print')) {
      // A download: progress, then where the file went.
      final id = Uri.parse(last).queryParameters['v'];
      final dir = args[args.indexOf('-o') + 1].replaceAll('/%(id)s.%(ext)s', '');
      return _Run([' 10.0%', ' 55.5%', '100.0%', '$dir/$id.webm']);
    }
    if (args.any((a) => a.contains('playlist?list='))) {
      return _Run([
        for (final a in args.where((a) => a.contains('playlist?list=')))
          jsonEncode({
            'title': 'Playlist ${Uri.parse(a).queryParameters['list']}',
            'uploader': 'Someone',
            'original_url': a,
            'entries': [
              {'id': 'aaaaaaaaaaa', 'title': 'One', 'channel': 'Band - Topic', 'duration': 200},
              {'id': 'bbbbbbbbbbb', 'title': 'Two', 'channel': 'Band - Topic', 'duration': 180},
            ],
          }),
      ]);
    }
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
  void at(Duration d) => _pos.add(d);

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
  String filters = '';
  @override
  Future<void> setFilters(String af) async => filters = af;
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

  group('more of the Music tab', () {
    late _MemKv kv;
    late _FakeHost host;
    late _FakeAudio audio;
    late MusicService m;
    final files = <String>{};
    String? lyricsBody;
    Uri? askedLyrics;

    MusicService make() => MusicService(
          Store(kv),
          YtDlp(host),
          audio: () => audio,
          io: MusicIo(
            folder: () async => 'C:/music',
            exists: (p) async => files.contains(p),
            delete: (p) async => files.remove(p),
            fetch: (u) async {
              askedLyrics = u;
              return lyricsBody;
            },
          ),
        );

    setUp(() async {
      kv = _MemKv();
      host = _FakeHost();
      audio = _FakeAudio();
      files.clear();
      lyricsBody = null;
      m = make();
      await m.open();
    });

    test('lyrics: LRC is synced and sorted, tags are dropped, plain text works too', () {
      final l = parseLyrics('[ar: Daft Punk]\n[00:12.50]Like the legend of the phoenix\n[00:05.00][01:00.00]Ooh\n');
      expect(l.map((x) => x.text), ['Ooh', 'Like the legend of the phoenix', 'Ooh']);
      expect(l[1].at, const Duration(milliseconds: 12500));
      final plain = parseLyrics('\nOne line\nTwo line');
      expect(plain.map((x) => x.text), ['One line', 'Two line']);
      expect(plain.first.at, isNull);
    });

    test('lyrics come from your own source, JSON or text; none without one', () async {
      final t = Track(id: '4D7u5KF7SP8', title: 'Get Lucky (feat. Pharrell Williams)', artist: 'Daft Punk, Pharrell Williams', duration: const Duration(seconds: 248));
      expect(await m.lyrics(t), isNull, reason: 'no source set');
      m.setLyricsSource('https://lyrics.example/get?a={artist}&t={title}&d={duration}');
      lyricsBody = jsonEncode({'syncedLyrics': '[00:01.00]Hi', 'plainLyrics': 'Hi'});
      final l = await m.lyrics(t);
      expect(l!.single.text, 'Hi');
      expect(askedLyrics!.queryParameters, {'a': 'Daft Punk', 't': 'Get Lucky', 'd': '248'});
    });

    test('equalizer presets become mpv filters, with normalizing', () async {
      expect(eqFilter(eqPresets['Flat']!), '');
      m.setEq(on: true, preset: 'Bass boost');
      m.setNormalize(true);
      await m.playTrack(Track(id: 'aaaaaaaaaaa', title: 'A'));
      expect(audio.filters, contains('lavfi-equalizer=f=60:width_type=o:width=1.2:g=6.0'));
      expect(audio.filters, endsWith('lavfi-loudnorm=I=-14:TP=-1.5:LRA=11'));
      m.setEq(gains: [1, 0, 0, 0, 0, 0]);
      expect(m.eqPreset, 'Custom');
      m.setEq(on: false);
      m.setNormalize(false);
      expect(audio.filters, '');
    });

    test('search filters: videos and playlists are looked up when picked', () async {
      await m.search('lofi');
      await settle();
      expect(m.results!.playlists.map((p) => p.title), ['Playlist PLabc', 'Playlist PLdef']);
      expect(m.results!.playlists.first.subtitle, 'Someone');
      expect(m.results!.videos, isEmpty);
      m.setFilter(MusicFilter.videos);
      await settle();
      expect(m.results!.videos, isNotEmpty);
      expect(m.results!.artists.first.name, isNotEmpty);
    });

    test('importing a playlist link makes your own copy', () async {
      await expectLater(m.importPlaylist('not a link'), throwsA(isA<Exception>()));
      final pl = await m.importPlaylist('https://music.youtube.com/playlist?list=PLxyz');
      expect(pl.mine, isTrue);
      expect(pl.title, 'Playlist PLxyz');
      expect(pl.tracks.map((t) => t.artist), ['Band', 'Band']);
      expect(m.playlists.first, pl);
      expect(playlistUrl('https://music.youtube.com/browse/VLPL123'), 'https://www.youtube.com/playlist?list=PL123');
    });

    test('downloads play from the file, and can be removed', () async {
      final t = Track(id: 'aaaaaaaaaaa', title: 'A');
      m.download([t]);
      expect(m.downloading.containsKey(t.id), isTrue);
      await settle();
      expect(m.downloads[t.id], 'C:/music/aaaaaaaaaaa.webm');
      files.add('C:/music/aaaaaaaaaaa.webm');
      final runs = host.runs.length;
      await m.playTrack(t);
      expect(audio.opened.single, 'C:/music/aaaaaaaaaaa.webm');
      expect(host.runs.length, runs, reason: 'nothing to look up for a downloaded song');
      await m.removeDownloads([t]);
      expect(files, isEmpty);
      expect(m.isDownloaded(t), isFalse);
    });

    test('the queue can be reordered and cleared; the sleep timer stops after the song', () async {
      final songs = [for (var i = 0; i < 5; i++) Track(id: 'id$i'.padRight(11, 'x'), title: '$i')];
      await m.playList(songs);
      m.moveInQueue(0, 3); // the first song after the current one moves to the end
      expect(m.upNext.map((t) => t.id), [songs[2].id, songs[3].id, songs[4].id, songs[1].id]);
      m.setSleepTimer(null, endOfSong: true);
      audio.finish();
      await settle();
      expect(m.current!.id, songs[0].id, reason: 'stopped instead of moving on');
      expect(m.sleepSet, isFalse);
      m.clearQueue();
      expect(m.upNext, isEmpty);
    });

    test('Smart Shuffle slips in songs and takes them out again', () async {
      final songs = [for (var i = 0; i < 8; i++) Track(id: 'id$i'.padRight(11, 'x'), title: '$i')];
      await m.playList(songs);
      m.cycleShuffle();
      expect(m.shuffle, isTrue);
      m.cycleShuffle();
      expect(m.smartShuffle, isTrue);
      await settle();
      expect(m.recommended, isNotEmpty);
      expect(m.queue.length, greaterThan(8));
      m.cycleShuffle();
      expect(m.shuffle || m.smartShuffle, isFalse);
      expect(m.queue.length, 8);
    });

    test('plays count after 30 seconds and make top songs and artists; follows are kept', () async {
      final t = Track(id: '4D7u5KF7SP8', title: 'Get Lucky', artist: 'Daft Punk, Pharrell Williams');
      await m.playTrack(t);
      audio.at(const Duration(seconds: 10));
      await settle();
      expect(m.plays(t), 0);
      audio.at(const Duration(seconds: 31));
      audio.at(const Duration(seconds: 32));
      await settle();
      expect(m.plays(t), 1);
      expect(m.topTracks.single.id, t.id);
      expect(m.topArtists.map((a) => a.name), containsAll(['Daft Punk', 'Pharrell Williams']));
      m.toggleFollow(Artist('Daft Punk'));
      final p = m.createPlaylist('Mine', tracks: [t]);
      m.togglePin(p);
      m.editPlaylist(p, description: 'Robots');
      await Future<void>.delayed(const Duration(milliseconds: 500));
      final again = make();
      await again.open();
      expect(again.isFollowing('daft punk'), isTrue);
      expect(again.plays(t), 1);
      expect(again.playlists.single.pinned, isTrue);
      expect(again.playlists.single.description, 'Robots');
      expect(again.playlists.single.added[t.id], isNotNull);
    });

    test('artist pages keep the artist\'s own songs', () async {
      final info = m.artist('Daft Punk');
      await settle();
      expect(info.loading, isFalse);
      expect(info.popular, isNotEmpty);
      expect(info.popular.every((t) => t.artist.isEmpty || t.artists.contains('Daft Punk')), isTrue);
      expect(info.albums, isNotEmpty);
      expect(identical(m.artist('daft punk'), info), isTrue);
    });
  });
}
