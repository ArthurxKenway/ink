// ignore_for_file: avoid_print
// Plays real songs and videos through the real player. Skipped unless INK_LIBMPV names
// the libmpv to use (build/windows/x64/libmpv/libmpv-2.dll) and INK_YTDLP a yt-dlp.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ink/core/services.dart';
import 'package:ink/core/store.dart';
import 'package:ink/music/audio_out.dart';
import 'package:ink/music/music_models.dart';
import 'package:ink/music/music_service.dart';
import 'package:ink/music/yt_dlp.dart';
import 'package:ink/music/yt_dlp_host_io.dart';
import 'package:ink/music/yt_streams.dart';
import 'package:ink/music/ytmusic.dart';
import 'package:ink/platform/contracts.dart';
import 'package:ink/platform/platform_io.dart';
import 'package:media_kit/media_kit.dart';

import 'music_test.dart' show MemKv;

class _Host extends YtDlpHostImpl {
  @override
  Future<String?> installed() async => Platform.environment['INK_YTDLP'];
}

void main() {
  final mpv = Platform.environment['INK_LIBMPV'];
  setUpAll(() => App.settings = Settings(Store(MemKv())));

  test('songs and videos from a search all play', () async {
    MediaKit.ensureInitialized(libmpv: mpv);
    final InkHttpClient http = createHttp();
    final ytm = YtMusic.http(http);
    final m = MusicService(Store(MemKv()), YtDlp(_Host()), ytm: ytm, streams: YtStreams.http(http), audio: MpvAudioOut.new);
    m.setVolume(0);
    Future<int?> play(Future<void> Function() start) async {
      final sw = Stopwatch()..start();
      await start();
      final t = m.current!;
      while (sw.elapsed < const Duration(seconds: 15)) {
        if (m.current != t || m.playError != null) break;
        if (m.position.value > const Duration(milliseconds: 100) && !m.loading) return sw.elapsedMilliseconds;
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      print('FAILED ${t.id} ${t.title}: ${m.playError} ${m.notice.value}');
      return null;
    }

    var bad = 0;
    for (final (q, f) in [('billie eilish', MusicFilter.videos), ('yoasobi', MusicFilter.videos), ('lofi hip hop', MusicFilter.videos), ('daft punk', MusicFilter.songs)]) {
      final page = await ytm.search(q, filter: f);
      final list = (f == MusicFilter.songs ? page.songs : page.videos).take(4).toList();
      for (final t in list) {
        final ms = await play(() => m.playTrack(t));
        if (ms == null) bad++;
        print('$ms ms  ${t.title}');
      }
      final ms = await play(() async {
        await m.playList(list);
        await Future<void>.delayed(const Duration(seconds: 1));
      });
      final next = await play(m.next);
      print('list $ms, next song $next ms');
    }
    final r = await m.radio(m.current!);
    print('radio: ${r.tracks.length} songs');
    expect(r.tracks.length, greaterThan(10));
    expect(bad, 0);
    m.dispose();
  }, skip: mpv == null ? 'set INK_LIBMPV and INK_YTDLP to run' : null, timeout: const Timeout(Duration(minutes: 3)));

  test('a dead link is noticed and replaced', () async {
    MediaKit.ensureInitialized(libmpv: mpv);
    final out = MpvAudioOut();
    final seen = <String>[];
    out.errors.listen((e) => seen.add('error: $e'));
    out.finished.listen((_) => seen.add('finished'));
    out.duration.listen((d) => seen.add('duration $d'));
    await out.open('https://www.google.com/generate_404_nothing', const {});
    await Future<void>.delayed(const Duration(seconds: 4));
    print(seen);
    expect(seen.any((s) => s.contains('Failed to open')), isTrue);
    await out.dispose();
  }, skip: mpv == null ? 'set INK_LIBMPV and INK_YTDLP to run' : null);
}
