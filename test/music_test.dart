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
import 'package:ink/music/ytmusic.dart';
import 'package:ink/platform/contracts.dart';

String fixture(String name) => File('test/fixtures/music/$name').readAsStringSync();

class MemKv implements KvBackend {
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
class FakeHost implements YtDlpHost {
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

class FakeAudio implements AudioOut {
  final opened = <String>[];
  final _pos = StreamController<Duration>.broadcast();
  final _dur = StreamController<Duration>.broadcast();
  final _playing = StreamController<bool>.broadcast();
  final _buf = StreamController<bool>.broadcast();
  final _done = StreamController<void>.broadcast();
  final _err = StreamController<String>.broadcast();
  double volume = -1;

  void finish() => _done.add(null);
  void fail(String e) => _err.add(e);
  void at(Duration d) => _pos.add(d);
  void len(Duration d) => _dur.add(d);
  bool stopped = false;

  @override
  Future<void> open(String url, Map<String, String> headers, {String? segments}) async {
    opened.add(url);
    _playing.add(true);
  }

  @override
  Future<void> play() async => _playing.add(true);
  @override
  Future<void> pause() async => _playing.add(false);
  @override
  Future<void> stop() async {
    stopped = true;
    _playing.add(false);
  }
  @override
  Future<void> seek(Duration to) async => _pos.add(to);
  @override
  Future<void> setVolume(double v) async => volume = v;
  String filters = '';
  @override
  Future<void> setFilters(String af) async => filters = af;
  double speed = 1;
  String device = 'auto';
  @override
  Future<void> setSpeed(double v) async => speed = v;
  @override
  Future<List<(String, String)>> devices() async => const [('auto', 'System default'), ('wasapi/speakers', 'Speakers')];
  @override
  Future<void> setDevice(String id) async => device = id;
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
    late MemKv kv;
    late FakeHost host;
    late FakeAudio audio;
    late MusicService m;

    MusicService make() => MusicService(Store(kv), YtDlp(host), audio: () => audio);

    setUp(() {
      kv = MemKv();
      host = FakeHost();
      audio = FakeAudio();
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
    late MemKv kv;
    late FakeHost host;
    late FakeAudio audio;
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
      kv = MemKv();
      host = FakeHost();
      audio = FakeAudio();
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
      expect(audio.filters, contains('lavfi-equalizer=f=31:width_type=o:width=1:g=6.0'));
      expect(audio.filters, endsWith('lavfi-loudnorm=I=-14:TP=-1.5:LRA=11'));
      m.setEq(gains: [1, 0, 0, 0, 0, 0, 0, 0, 0, 0]);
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

  group('Local Music, Replay, crossfade and the rest', () {
    late MemKv kv;
    late FakeHost host;
    late List<FakeAudio> players;
    late MusicService m;
    final files = <String>{};
    var scanned = <String>[];
    var changed = <Map<String, Object?>>[];
    Map<String, int>? knownAtScan;
    final lyricsBodies = <String, String>{};

    MusicService make() => MusicService(
          Store(kv),
          YtDlp(host),
          audio: () {
            final a = FakeAudio();
            players.add(a);
            return a;
          },
          io: MusicIo(
            folder: () async => 'C:/music',
            exists: (p) async => files.contains(p),
            delete: (p) async => files.remove(p),
            fetch: (u) async => lyricsBodies[u.host],
            scan: (folders, covers, known) async {
              knownAtScan = known;
              return (all: [...scanned], changed: [...changed]);
            },
          ),
        );

    Map<String, Object?> file(String path, String title, {String artist = 'Band', String? album, int? no, int secs = 200, int mtime = 1}) =>
        {'path': path, 'mtime': mtime, 'title': title, 'artist': artist, 'album': album, 'trackNo': no, 'duration': secs * 1000, 'art': null, 'year': 2020};

    setUp(() async {
      kv = MemKv();
      host = FakeHost();
      players = [];
      files.clear();
      lyricsBodies.clear();
      scanned = [];
      changed = [];
      m = make();
      await m.open();
    });

    test('folders of music files become songs, albums and artists, and play from the file', () async {
      scanned = ['D:/Music/A/2.mp3', 'D:/Music/A/1.mp3', 'D:/Music/voice.m4a'];
      changed = [
        file('D:/Music/A/2.mp3', 'Second', album: 'Album A', no: 2),
        file('D:/Music/A/1.mp3', 'First', album: 'Album A', no: 1),
        file('D:/Music/voice.m4a', 'Voice note', artist: '', secs: 12),
      ];
      expect(await m.addLocalFolder('D:/Music'), isTrue);
      expect(await m.addLocalFolder('D:/Music'), isFalse, reason: 'already there');
      expect(m.localTracks.length, 3);
      expect(m.localSongs.map((t) => t.title), ['First', 'Second'], reason: 'the short recording is hidden');
      m.setHideShortLocal(false);
      expect(m.localSongs.length, 3);
      final album = m.localAlbums.single;
      expect(album.title, 'Album A');
      expect(album.tracks.map((t) => t.trackNo), [1, 2]);
      expect(m.localArtists.single.$1.name, 'Band');

      files.add('D:/Music/A/1.mp3');
      final first = m.localTracks.firstWhere((t) => t.title == 'First');
      expect(first.isLocal, isTrue);
      expect(m.isDownloaded(first), isTrue, reason: 'a file plays without a connection');
      final runs = host.runs.length;
      await m.playTrack(first);
      expect(players.single.opened.single, 'D:/Music/A/1.mp3');
      expect(host.runs.length, runs, reason: 'nothing to look up for a file');

      // A file that's gone is dropped; unchanged files aren't read again.
      scanned = ['D:/Music/A/1.mp3', 'D:/Music/voice.m4a'];
      changed = [];
      await m.rescanLocal();
      expect(m.localTracks.map((t) => t.title), containsAll(['First', 'Voice note']));
      expect(m.localTracks.length, 2);
      expect(knownAtScan!['D:/Music/A/1.mp3'], 1);

      await Future<void>.delayed(const Duration(milliseconds: 500));
      final again = make();
      await again.open();
      expect(again.localFolders, ['D:/Music']);
      expect(again.localTracks.length, 2);
    });

    test('Replay counts minutes, plays, streaks and the hour; skips teach mixes', () async {
      final a = Track(id: 'aaaaaaaaaaa', title: 'A', artist: 'Band', album: 'LP');
      final b = Track(id: 'bbbbbbbbbbb', title: 'B', artist: 'Other');
      await m.playList([a, b, a, b, a]);
      final p = players.single;
      for (var s = 1; s <= 130; s++) {
        p.at(Duration(seconds: s));
      }
      await settle();
      await m.next(); // B
      p.at(const Duration(seconds: 1));
      p.at(const Duration(seconds: 2));
      await settle();
      await m.next(); // skipped B early
      final r = m.replay(ReplayPeriod.week);
      expect(r.minutes, 2);
      expect(r.plays, 1);
      expect(r.streak, 1);
      expect(r.days, 1);
      expect(r.peakHour, DateTime.now().hour);
      expect(r.topSongs.first.$1.id, a.id);
      // Looking the song up filled in its real artist and album.
      expect(r.topArtists.first.$1.name, m.known(a.id)!.mainArtist);
      expect(r.topAlbums.first.$1, m.known(a.id)!.album);
      expect(m.skippedOften(m.known(b.id)!), isFalse, reason: 'one skip is not a habit');
      await m.next(); // A
      await m.next(); // B again
      p.at(const Duration(seconds: 1));
      p.at(const Duration(seconds: 2));
      await settle();
      await m.next();
      expect(m.skippedOften(m.known(b.id)!), isTrue);
      expect(m.replay(ReplayPeriod.all, now: DateTime.now().add(const Duration(days: 3))).streak, 0, reason: 'the streak ended');
    });

    test('crossfade starts the next song on a second player and fades between them', () async {
      final songs = [Track(id: 'aaaaaaaaaaa', title: 'A'), Track(id: 'bbbbbbbbbbb', title: 'B')];
      m.setCrossfade(1);
      await m.playList(songs);
      final first = players.single;
      first.len(const Duration(seconds: 60));
      first.at(const Duration(seconds: 58));
      await settle();
      expect(m.current!.id, songs[0].id);
      first.at(const Duration(seconds: 59, milliseconds: 100));
      await Future<void>.delayed(const Duration(milliseconds: 1400));
      expect(players.length, 2);
      expect(m.current!.id, songs[1].id);
      expect(players[1].opened, isNotEmpty);
      expect(players[1].volume, m.volume);
      expect(first.stopped, isTrue);
      // The first player's end no longer moves the queue on.
      first.finish();
      await settle();
      expect(m.current!.id, songs[1].id);
    });

    test('mute, speed and the sound output go to the player', () async {
      await m.playTrack(Track(id: 'aaaaaaaaaaa', title: 'A'));
      final p = players.single;
      m.toggleMute();
      expect(p.volume, 0);
      m.toggleMute();
      expect(p.volume, m.volume);
      m.setSpeed(1.25);
      expect(p.speed, 1.25);
      expect(await m.outputDevices(), hasLength(2));
      m.setOutputDevice('wasapi/speakers');
      expect(p.device, 'wasapi/speakers');
      m.setSkipSilence(true);
      expect(p.filters, startsWith('lavfi-silenceremove'));
    });

    test('lyrics: the best timing wins across sources, word by word, with an offset per song', () async {
      final l = parseLyrics('[00:01.00]<00:01.00>Hello <00:01.50>there\n[00:03.00]Plain line');
      expect(l.first.words!.map((w) => w.text.trim()), ['Hello', 'there']);
      expect(l.first.words![1].at, const Duration(milliseconds: 1500));
      expect(l[1].words, isNull);
      expect(lyricTiming(l), LyricTiming.words);

      lyricsBodies['plain.example'] = 'Just words';
      lyricsBodies['lines.example'] = '[00:01.00]Timed';
      lyricsBodies['words.example'] = '[00:01.00]<00:01.00>Word <00:01.40>timed';
      m.setLyricsSource('https://plain.example/?t={title}\nhttps://words.example/?t={title}\nhttps://lines.example/?t={title}');
      final t = Track(id: 'aaaaaaaaaaa', title: 'Song', artist: 'Band');
      final got = await m.lyrics(t);
      expect(lyricTiming(got), LyricTiming.words);
      expect(m.lyricsFrom[t.id], 'words.example');
      m.nudgeLyrics(t, 500);
      m.nudgeLyrics(t, 500);
      expect(m.lyricsOffset(t), const Duration(seconds: 1));
      m.nudgeLyrics(t, 0);
      expect(m.lyricsOffset(t), Duration.zero);
    });

    test('playlists go out as .m3u8 or JSON and come back in, with files and links', () async {
      final pl = m.createPlaylist('Road trip', tracks: [
        Track(id: 'aaaaaaaaaaa', title: 'One', artist: 'Band', duration: const Duration(seconds: 200)),
        Track.local('C:\\Music\\two.mp3', title: 'Two', artist: 'Local band'),
      ]);
      final m3u = m.exportPlaylist(pl, json: false);
      expect(m3u, contains('#EXTINF:200,Band - One'));
      expect(m3u, contains('https://music.youtube.com/watch?v=aaaaaaaaaaa'));
      expect(m3u, contains('C:\\Music\\two.mp3'));
      final (title, tracks) = fromM3u(m3u);
      expect(title, 'Road trip');
      expect(tracks.map((t) => t.id), ['aaaaaaaaaaa', 'file:C:\\Music\\two.mp3']);
      expect(tracks.first.artist, 'Band');

      final back = await m.importPlaylistFile('C:/x/Road trip.m3u8', m3u);
      expect(back.tracks.length, 2);
      final json = await m.importPlaylistFile('road.json', m.exportPlaylist(pl, json: true));
      expect(json.title, 'Road trip');
      expect(json.tracks.last.isLocal, isTrue);
    });

    test('a pasted song list or a CSV export becomes a playlist', () async {
      expect(readSongList('Daft Punk - Get Lucky\n2. Fleetwood Mac – Dreams\nHoloceneby\n'), [
        ('Daft Punk', 'Get Lucky'),
        ('Fleetwood Mac', 'Dreams'),
        ('', 'Holoceneby'),
      ]);
      const csv = 'Track URI,Track Name,Artist Name(s),Album Name\n'
          'spotify:track:1,"Get Lucky (feat. Pharrell Williams, Nile Rodgers)","Daft Punk, Pharrell Williams",Random Access Memories\n'
          'spotify:track:2,Dreams,Fleetwood Mac,Rumours\n';
      expect(readSongList(csv), [('Daft Punk', 'Get Lucky (feat. Pharrell Williams, Nile Rodgers)'), ('Fleetwood Mac', 'Dreams')]);
      final (pl, missing) = await m.importSongList('From elsewhere', csv);
      expect(pl.tracks.length, 2);
      expect(missing, isEmpty);
      expect(m.importing, isNull);
      await expectLater(m.importSongList('x', '\n\n'), throwsA(isA<Exception>()));
    });

    test('search suggestions come from what you searched and know', () async {
      await m.search('daft punk');
      await settle();
      m.toggleFollow(Artist('Fleetwood Mac'));
      expect(m.suggestions('daf'), contains('daft punk'));
      expect(m.suggestions('fleet'), contains('Fleetwood Mac'));
      expect(m.suggestions(''), ['daft punk']);
    });
  });

  group('with YouTube Music search', () {
    late FakeHost host;
    late MusicService m;
    final calls = <String>[];
    Map<String, dynamic> ytm(String name) => jsonDecode(fixture('ytm/$name.json')) as Map<String, dynamic>;

    setUp(() async {
      host = FakeHost();
      calls.clear();
      m = MusicService(
        Store(MemKv()),
        YtDlp(host),
        audio: FakeAudio.new,
        ytm: YtMusic((endpoint, body, {query}) async {
          final params = body['params'] as String?;
          final id = body['browseId'] as String?;
          if (endpoint == 'browse' && id == null) return <String, dynamic>{}; // no further pages
          final what = switch (endpoint) {
            'music/get_search_suggestions' => 'suggest',
            'search' when query?['ctoken'] != null => 'search_songs_more',
            'search' when params == null => 'search_all',
            'search' when params!.startsWith('EgWKAQII') => 'search_songs',
            'search' when params!.startsWith('EgWKAQIQ') => 'search_videos',
            'search' when params!.startsWith('EgWKAQIg') => 'search_all',
            'search' => 'search_all',
            'browse' when id!.startsWith('UC') => 'artist',
            'browse' when id!.startsWith('MPREb') => 'album',
            'browse' => 'playlist',
            _ => throw Exception('unexpected $endpoint'),
          };
          calls.add(what);
          return ytm(what);
        }),
      );
      await m.open();
    });

    test('a search shows the top result, songs, artists, albums, videos and playlists, without yt-dlp', () async {
      final runs = host.runs.length;
      await m.search('get lucky');
      final r = m.results!;
      expect((r.top as Track).id, '4D7u5KF7SP8');
      expect(r.songs.length, greaterThanOrEqualTo(20));
      expect(r.songs.first.album, 'Random Access Memories');
      expect(r.artists.first.name, 'Daft Punk');
      expect(r.albums, isNotEmpty);
      expect(r.videos, isNotEmpty);
      expect(r.playlists, isNotEmpty);
      expect(host.runs.where((x) => x.contains('ytsearch20:get lucky') || x.any((a) => a.contains('search'))).length, 0, reason: 'yt-dlp didn’t search');
      expect(host.runs.length - runs, lessThanOrEqualTo(8), reason: 'only stream look-ups for the first songs');

      final before = r.songs.length;
      m.setFilter(MusicFilter.songs);
      await m.loadMore();
      expect(r.songs.length, greaterThan(before + 10));
      expect(r.songs.toSet().length, r.songs.length, reason: 'no song twice');

      m.setFilter(MusicFilter.videos);
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(r.videos.length, greaterThan(10));
    });

    test('artist pages come from YouTube Music, with all their songs', () async {
      await m.search('get lucky');
      final info = m.artist('Daft Punk');
      for (var i = 0; i < 50 && info.loading; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(info.page, isNotNull);
      expect(info.artist.id, 'UCRr1xG_2WIDs18a6cIiCxeA');
      expect(info.popular.length, greaterThan(5), reason: 'the top five, then the rest from the all-songs playlist');
      expect(info.albums.map((a) => a.title), contains('Random Access Memories'));
      expect(calls, contains('artist'));
    });

    test('albums open from YouTube Music; suggestions mix yours with theirs', () async {
      final al = await m.album(TrackList(id: 'MPREb_d4qo52OmMjS', title: 'Get Lucky'));
      expect(al.tracks.single.id, '3Bizf3RNcEE');
      expect(m.known('3Bizf3RNcEE'), same(al.tracks.single));
      await m.search('daft punk');
      final s = await m.suggest('daft pu');
      expect(s.first, 'daft punk');
      expect(s, contains('daft punk instant crush'));
    });
  });
}
