// ignore_for_file: avoid_print
// Live check against YouTube Music with a real yt-dlp. Skipped unless INK_YTDLP
// names the yt-dlp to use:  INK_YTDLP=path/to/yt-dlp flutter test test/music_live_test.dart

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ink/music/yt_dlp.dart';
import 'package:ink/music/yt_dlp_host_io.dart';

class _Host extends YtDlpHostImpl {
  _Host(this.exe);
  final String exe;
  @override
  Future<String?> installed() async => exe;
}

void main() {
  final exe = Platform.environment['INK_YTDLP'];
  final yt = YtDlp(_Host(exe ?? ''));
  final skip = exe == null ? 'set INK_YTDLP to run' : null;

  test('search, details with a playable stream, albums and radio', () async {
    final sw = Stopwatch()..start();
    final songs = await yt.searchSongs('daft punk get lucky', limit: 8);
    print('songs ${sw.elapsedMilliseconds} ms: ${songs.map((s) => s.title).take(3)}');
    expect(songs, isNotEmpty);

    sw.reset();
    final details = await yt.details(songs.take(2).map((s) => s.id).toList()).toList();
    print('details ${sw.elapsedMilliseconds} ms: ${details.map((d) => '${d.$1.title} — ${d.$1.artist} (${d.$1.album})')}');
    expect(details, hasLength(2));
    final stream = details.first.$2!;
    final c = HttpClient();
    final req = await c.getUrl(Uri.parse(stream.url));
    stream.headers.forEach(req.headers.set);
    req.headers.set('Range', 'bytes=0-65535');
    final res = await req.close();
    final bytes = await res.fold<int>(0, (n, b) => n + b.length);
    print('stream: HTTP ${res.statusCode}, ${res.headers.contentType}, $bytes bytes, expires ${stream.expires}');
    expect(res.statusCode, anyOf(200, 206));
    expect(bytes, greaterThan(1000));
    c.close();

    sw.reset();
    final albumUrls = await yt.searchAlbums('random access memories', limit: 2);
    final albums = await yt.albums(albumUrls).toList();
    print('albums ${sw.elapsedMilliseconds} ms: ${albums.map((a) => '${a.title} by ${a.subtitle}, ${a.tracks.length} tracks')}');
    expect(albums, isNotEmpty);
    expect(albums.first.id, startsWith('https://music.youtube.com/browse/'));

    sw.reset();
    final mix = await yt.mix(songs.first.id, limit: 10);
    print('radio ${sw.elapsedMilliseconds} ms: ${mix.map((t) => '${t.title} — ${t.artist}').take(4)}');
    expect(mix.length, greaterThan(3));
  }, skip: skip, timeout: const Timeout(Duration(minutes: 3)));

  test('videos, playlists and a download', () async {
    final sw = Stopwatch()..start();
    final videos = await yt.searchVideos('daft punk', limit: 4);
    print('videos ${sw.elapsedMilliseconds} ms: ${videos.map((v) => v.title).take(2)}');
    expect(videos, isNotEmpty);

    sw.reset();
    final urls = await yt.searchPlaylists('lofi', limit: 3);
    final lists = await yt.playlists(urls, limit: 20).toList();
    print('playlists ${sw.elapsedMilliseconds} ms: ${lists.map((l) => '${l.title} by ${l.subtitle} (${l.tracks.length})')}');
    expect(lists, isNotEmpty);

    sw.reset();
    final dir = Directory.systemTemp.createTempSync('ink-music-');
    final progress = <double>[];
    final path = await yt.download('4D7u5KF7SP8', dir.path.replaceAll(r'\', '/'), onProgress: progress.add);
    print('download ${sw.elapsedMilliseconds} ms: $path, ${File(path).lengthSync()} bytes, ${progress.length} progress updates');
    expect(File(path).existsSync(), isTrue);
    expect(progress.last, 1.0);
    dir.deleteSync(recursive: true);
  }, skip: skip, timeout: const Timeout(Duration(minutes: 3)));
}
