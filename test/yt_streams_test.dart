import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ink/core/store.dart';
import 'package:ink/music/music_models.dart';
import 'package:ink/music/music_service.dart';
import 'package:ink/music/yt_dlp.dart';
import 'package:ink/music/yt_streams.dart';
import 'package:ink/music/ytmusic.dart';
import 'package:ink/platform/contracts.dart';

import 'music_test.dart' show MemKv, FakeHost, FakeAudio;

Map<String, dynamic> format(int itag, int rate, {String codec = 'opus', bool drc = false, bool? main, String url = ''}) => {
      'itag': itag,
      'mimeType': 'audio/${codec == 'opus' ? 'webm' : 'mp4'}; codecs="$codec"',
      'averageBitrate': rate,
      'url': url.isEmpty ? 'https://x.googlevideo.com/videoplayback?itag=$itag&expire=4102444800' : url,
      if (drc) 'isDrc': true,
      if (main != null) 'audioTrack': {'displayName': main ? 'English' : 'German', 'audioIsDefault': main},
    };

Map<String, dynamic> playable(List<Map<String, dynamic>> f) => {
      'playabilityStatus': {'status': 'OK'},
      'streamingData': <String, dynamic>{'adaptiveFormats': f},
    };

void main() {
  test('picks the sound for each quality, in the video’s own language', () {
    final j = playable([
      format(139, 48000, codec: 'mp4a.40.5'),
      format(140, 129000, codec: 'mp4a.40.2'),
      format(249, 51000),
      format(251, 134000),
      format(251, 139000, drc: true),
    ]);
    String tag(AudioQuality q) => Uri.parse(pickAudio(j, q)!.url).queryParameters['itag']!;
    expect(tag(AudioQuality.high), '251');
    expect(tag(AudioQuality.normal), '251');
    expect(tag(AudioQuality.low), '249');
    expect(pickAudio(j, AudioQuality.high)!.expires.year, 2100);

    final dubbed = playable([format(251, 150000, main: false, url: 'https://x/german'), format(251, 130000, main: true, url: 'https://x/english')]);
    expect(pickAudio(dubbed, AudioQuality.high)!.url, 'https://x/english');
    expect(pickAudio(playable([format(140, 129000, codec: 'mp4a.40.2')]), AudioQuality.low), isNotNull, reason: 'the only one there is');
    expect(pickAudio(playable([]), AudioQuality.high), isNull);
  });

  test('a live radio plays its sound-only stream', () async {
    final yt = YtStreams((e, b, h) async => e == 'visitor_id' ? {} : {'playabilityStatus': {'status': 'OK'}, 'videoDetails': {'isLive': true}, 'streamingData': {'hlsManifestUrl': 'https://x/master'}},
        get: (u, h) async => InkResponse(status: 200, url: u, headers: const {}, bytes: utf8.encode('#EXTM3U\n#EXT-X-MEDIA:URI="https://x/233",TYPE=AUDIO\n#EXT-X-MEDIA:URI="https://x/234",TYPE=AUDIO\n#EXT-X-STREAM-INF:X\nhttps://x/video\n')));
    expect((await yt.find('rFZHOHl-L8A', AudioQuality.high))!.url, 'https://x/234');
  });

  test('stops asking when YouTube says to, and leaves it to yt-dlp', () async {
    var asked = 0;
    var now = DateTime(2026);
    final yt = YtStreams((e, b, h) async {
      if (e == 'visitor_id') return {'responseContext': {'visitorData': 'v'}};
      asked++;
      return {'playabilityStatus': {'status': 'LOGIN_REQUIRED', 'reason': 'Sign in to confirm you’re not a bot'}};
    }, now: () => now);
    expect(await yt.find('aaaaaaaaaaa', AudioQuality.high), isNull);
    expect(await yt.find('aaaaaaaaaaa', AudioQuality.high), isNull);
    expect(asked, 1);
    now = now.add(const Duration(minutes: 20));
    await yt.find('aaaaaaaaaaa', AudioQuality.high);
    expect(asked, 2);
  });

  test('a session that only gets the start of files plays them in segments', () async {
    var sessions = 0;
    final tried = <String>[];
    final yt = YtStreams((e, b, h) async {
      if (e == 'visitor_id') return {'responseContext': {'visitorData': 'v${++sessions}'}};
      final j = playable([format(251, 130000, url: 'https://x/videoplayback?clen=5000000&id=${b['videoId']}')]);
      (j['streamingData'] as Map)['hlsManifestUrl'] = 'https://x/master';
      return j;
    }, get: (u, h) async {
      tried.add(u);
      if (u.contains('videoplayback')) {
        expect(h['Range'], 'bytes=1500000-1500001');
        return InkResponse(status: 403, url: u, headers: const {}, bytes: utf8.encode(''));
      }
      if (u.endsWith('/234')) return InkResponse(status: 200, url: u, headers: const {}, bytes: utf8.encode('#EXTM3U\nhttps://x/1.ts\n#EXT-X-ENDLIST'));
      if (u.endsWith('/233')) throw 'slow';
      return InkResponse(status: 200, url: u, headers: const {}, bytes: utf8.encode('#EXT-X-MEDIA:URI="https://x/233",TYPE=AUDIO\n#EXT-X-MEDIA:URI="https://x/234",TYPE=AUDIO\n'));
    });
    final a = (await yt.find('a', AudioQuality.high))!;
    expect(a.url, 'https://x/234');
    expect(a.segments, contains('1.ts'));
    final b = (await yt.find('b', AudioQuality.low))!;
    expect(b.url, 'https://x/233');
    expect(b.segments, isNull, reason: 'the player gets it itself');
    expect(tried.where((u) => u.contains('videoplayback')), hasLength(1), reason: 'known after the first song');
    expect(sessions, 1, reason: 'it doesn’t go looking for a session without the limit');
  });

  test('a radio list, with a song’s video left out', () {
    final q = ytmQueue(jsonDecode(File('test/fixtures/music/ytm/next.json').readAsStringSync()));
    expect(q, hasLength(2));
    expect(q.first.artist, 'Daft Punk, Pharrell Williams, Nile Rodgers');
    expect(q.first.album, 'Random Access Memories');
    expect(q.first.duration, const Duration(minutes: 6, seconds: 10));
    expect(q.first.hasArt, isTrue);
  });

  test('the song of a video, but not a live or slowed version', () {
    Track t(String title, String artist) => Track(id: title.padRight(11).substring(0, 11), title: title, artist: artist);
    expect(sameSong(t('Billie Eilish - bad guy (Lyrics)', 'Some Uploader'), t('bad guy', 'Billie Eilish')), isTrue);
    expect(sameSong(t('YOASOBI「アイドル」 Official Music Video', 'Ayase / YOASOBI'), t('アイドル', 'YOASOBI')), isTrue);
    expect(sameSong(t('bad guy (Live)', 'Billie Eilish'), t('bad guy', 'Billie Eilish')), isFalse);
    expect(sameSong(t('bad guy', 'Billie Eilish'), t('bad guy (slowed)', 'Billie Eilish')), isFalse);
    expect(sameSong(t('bad guy', 'Billie Eilish'), t('bad guy', 'Someone Else')), isFalse);
  });

  group('playing', () {
    late FakeHost host;
    late FakeAudio audio;
    late List<String> asked;
    late MusicService m;
    var links = 0;
    late bool Function(String id) has;
    Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 20));

    setUp(() {
      host = FakeHost();
      audio = FakeAudio();
      asked = [];
      links = 0;
      has = (_) => true;
      m = MusicService(Store(MemKv()), YtDlp(host), audio: () => audio, streams: YtStreams((e, b, h) async {
        if (e == 'visitor_id') return {'responseContext': {'visitorData': 'v'}};
        asked.add(b['videoId']);
        if (!has(b['videoId'])) return {'playabilityStatus': {'status': 'ERROR', 'reason': 'Video unavailable'}};
        return playable([format(251, 130000, url: 'https://x/${b['videoId']}/${++links}')]);
      }));
    });
    Track song(String c) => Track(id: c * 11, title: c, artist: 'X', duration: const Duration(minutes: 3), art: 'https://x/a.jpg');

    test('starts a song without yt-dlp, with the next one ready', () async {
      await m.playList([song('a'), song('b')]);
      await settle();
      expect(audio.opened, ['https://x/aaaaaaaaaaa/1']);
      expect(host.runs, isEmpty);
      await m.next();
      expect(asked, ['aaaaaaaaaaa', 'bbbbbbbbbbb'], reason: 'the second was looked up before it was needed');
      expect(audio.opened.last, 'https://x/bbbbbbbbbbb/2');
    });

    test('a link YouTube refuses is replaced, then left to yt-dlp', () async {
      await m.playList([song('a')]);
      audio.fail('Failed to open https://x/aaaaaaaaaaa/1.');
      await settle();
      expect(audio.opened.last, 'https://x/aaaaaaaaaaa/2');
      expect(m.playError, isNull);
      audio.fail('Failed to open https://x/aaaaaaaaaaa/2.');
      await settle();
      expect(host.runs, hasLength(1));
      expect(audio.opened, hasLength(3));
    });

    test('a link that breaks partway carries on from the same place', () async {
      await m.playList([song('a'), song('b')]);
      audio.len(const Duration(minutes: 3));
      audio.at(const Duration(seconds: 70));
      await settle();
      audio.fail('https: HTTP error 403 Forbidden');
      audio.finish();
      await settle();
      expect(m.current!.title, 'a');
      expect(audio.opened.where((u) => u.contains('aaa')), hasLength(2));
      expect(m.position.value, const Duration(seconds: 70));
    });

    test('a song that can’t play is skipped, and it says so', () async {
      has = (id) => id != 'aaaaaaaaaaa';
      host.failWith = 'ERROR: [youtube] Video unavailable';
      await m.playList([song('a'), song('b')]);
      expect(m.current!.title, 'b');
      expect(m.notice.value, contains('Skipped “a”'));
      await m.playList([song('a')]);
      expect(m.playError, contains('isn’t available'));
      expect(m.playing, isFalse);
      expect(m.loading, isFalse);
    });
  });
}
