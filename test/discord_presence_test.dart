import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ink/core/store.dart';
import 'package:ink/music/music_models.dart';
import 'package:ink/music/music_service.dart';
import 'package:ink/music/presence/discord_pipe.dart';
import 'package:ink/music/presence/discord_presence.dart';
import 'package:ink/music/yt_dlp.dart';

import 'music_test.dart' show FakeAudio, FakeHost, MemKv;

class _Pipe implements DiscordPipe {
  final _in = StreamController<Uint8List>();
  final sent = <(int, Map)>[];
  bool closed = false;
  @override
  Stream<Uint8List> get input => _in.stream;
  @override
  void send(Uint8List b) {
    final d = ByteData.sublistView(b);
    expect(d.getUint32(4, Endian.little), b.length - 8);
    sent.add((d.getUint32(0, Endian.little), jsonDecode(utf8.decode(b.sublist(8))) as Map));
  }

  @override
  void close() => closed = true;
  void answer(int op, Map<String, dynamic> j) => _in.add(discordFrame(op, j));
  void quit() => unawaited(_in.close());
  List<Map?> get activities => [for (final (op, j) in sent) if (op == 1) (j['args'] as Map)['activity'] as Map?];
}

Future<void> _soon([int ms = 40]) => Future<void>.delayed(Duration(milliseconds: ms));

void main() {
  final track = Track(id: 'aaaaaaaaaaa', title: 'One More Time', artist: 'Daft Punk', album: 'Discovery');

  test('what Discord is told about a song', () {
    final now = DateTime(2026, 12, 25, 12);
    final a = discordActivity(track, position: const Duration(minutes: 1), length: const Duration(minutes: 5), now: now);
    expect((a['type'], a['details'], a['state']), (2, 'One More Time', 'Daft Punk'));
    expect(a['timestamps'], {'start': DateTime(2026, 12, 25, 11, 59).millisecondsSinceEpoch, 'end': DateTime(2026, 12, 25, 12, 4).millisecondsSinceEpoch});
    expect((a['assets'] as Map)['large_text'], 'Discovery');
    // At double speed it's over in half the time.
    final fast = discordActivity(track, position: Duration.zero, length: const Duration(minutes: 4), now: now, speed: 2);
    expect((fast['timestamps'] as Map)['end'], DateTime(2026, 12, 25, 12, 2).millisecondsSinceEpoch);
  });

  test('a file on this computer says nothing about where it is', () {
    final a = discordActivity(Track.local(r'C:\Users\me\Music\x.mp3', title: 'X', art: r'C:\Users\me\cover.jpg'), position: Duration.zero, length: Duration.zero, now: DateTime(2026));
    expect(jsonEncode(a), isNot(contains('Users')));
    expect((a['details'] as String).length, 2, reason: 'Discord turns down a single letter');
    expect(discordActivity(Track(id: 'a', title: 'y' * 300), position: Duration.zero, length: Duration.zero, now: DateTime(2026))['details'], hasLength(128));
  });

  group('with music playing', () {
    late FakeAudio audio;
    late MusicService m;
    late DiscordPresence d;
    late List<_Pipe> pipes;
    late bool on;
    late Directory dir;
    late Track a, b;

    setUp(() async {
      dir = Directory.systemTemp.createTempSync('ink_discord');
      Track file(String n) => Track.local((File('${dir.path}/$n.mp3')..writeAsStringSync('x')).path, title: n, artist: 'Someone');
      a = file('First');
      b = file('Second');
      audio = FakeAudio();
      m = MusicService(Store(MemKv()), YtDlp(FakeHost()), audio: () => audio);
      pipes = [];
      on = true;
      d = DiscordPresence(m, enabled: () => on, appId: '1', gap: const Duration(milliseconds: 10), open: () async {
        pipes.add(_Pipe());
        return pipes.last;
      })..start();
    });
    tearDown(() {
      d.dispose();
      m.dispose();
      dir.deleteSync(recursive: true);
    });

    Future<_Pipe> playing() async {
      await m.playList([a, b]);
      await _soon();
      final p = pipes.single;
      expect(p.sent.single.$1, 0);
      expect(p.sent.single.$2, {'v': 1, 'client_id': '1'});
      p.answer(1, {'cmd': 'DISPATCH', 'evt': 'READY'});
      await _soon();
      return p;
    }

    test('shows the song, the next one, and clears when paused', () async {
      final p = await playing();
      expect(p.activities.single!['details'], 'First');
      audio.at(const Duration(milliseconds: 500));
      await _soon();
      expect(p.activities, hasLength(1), reason: 'playing on changes nothing');
      await m.next();
      await _soon();
      expect(p.activities.last!['details'], 'Second');
      final n = p.activities.length;
      await m.seek(const Duration(minutes: 1));
      await _soon();
      expect(p.activities, hasLength(n + 1), reason: 'a jump moves the time shown');
      await audio.pause();
      await _soon();
      expect(p.activities.last, isNull);
      await audio.play();
      await _soon();
      expect(p.activities.last!['details'], 'Second');
    });

    test('turning it off disconnects, and off means never connecting', () async {
      final p = await playing();
      on = false;
      d.changed();
      expect(p.closed, isTrue);
      await m.next();
      await _soon();
      expect(pipes, hasLength(1));
    });

    test('answers pings, and survives Discord closing', () async {
      final p = await playing();
      p.answer(3, {'x': 1});
      await _soon();
      expect(p.sent.last.$1, 4);
      expect(p.sent.last.$2, {'x': 1});
      p.quit();
      await _soon();
      await m.next();
      await _soon();
      expect(p.closed, isTrue);
      expect(m.playing, isTrue);
    });
  });

  // Asks the real Discord with an application that doesn't exist: it has to say so.
  test('the real Discord answers', () async {
    final p = await openDiscord();
    expect(p, isNotNull);
    final got = p!.input.first.timeout(const Duration(seconds: 5));
    p.send(discordFrame(0, {'v': 1, 'client_id': '1'}));
    final f = await got;
    // ignore: avoid_print
    print(utf8.decode(f.sublist(8), allowMalformed: true));
    expect(ByteData.sublistView(f).getUint32(0, Endian.little), 2);
    p.close();
  }, skip: Platform.environment['INK_DISCORD'] == null ? 'set INK_DISCORD with Discord open to run' : null);
}
