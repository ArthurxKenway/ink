/// Shows the song that's playing on your Discord profile, through the Discord app on
/// this computer. Nothing is sent unless it's turned on.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import '../music_models.dart';
import '../music_service.dart';
import 'discord_pipe.dart' as pipes;

/// Ink's application on Discord, which gives the status its name and icon. Public, not a
/// secret: discord.com/developers/applications > Ink > Application ID.
const discordAppId = String.fromEnvironment('INK_DISCORD_APP');

/// Whether this build and device can show songs on Discord.
bool get discordAvailable => discordAppId.isNotEmpty && pipes.discordSupported;

/// A two-way connection to Discord. [input] ends when Discord closes.
abstract class DiscordPipe {
  Stream<Uint8List> get input;
  void send(Uint8List bytes);
  void close();
}

/// One message: what it is, its length, then JSON.
Uint8List discordFrame(int op, Map<String, dynamic> body) {
  final json = utf8.encode(jsonEncode(body));
  final out = Uint8List(8 + json.length)..setAll(8, json);
  ByteData.sublistView(out)
    ..setUint32(0, op, Endian.little)
    ..setUint32(4, json.length, Endian.little);
  return out;
}

/// What Discord shows for [t], at [position] in it.
Map<String, dynamic> discordActivity(Track t, {required Duration position, required Duration length, required DateTime now, double speed = 1}) {
  // Discord turns down text under 2 or over 128 characters.
  String fit(String s) => s.length < 2 ? s.padRight(2, '\u200b') : (s.length > 128 ? '${s.substring(0, 127)}…' : s);
  final start = now.subtract(position * (1 / speed));
  final album = t.album ?? '';
  final art = t.art;
  return {
    'type': 2, // "Listening to"
    'status_display_type': 2, // the song in the member list, rather than "Ink"
    'details': fit(t.title),
    if (t.artist.isNotEmpty) 'state': fit(t.artist),
    'timestamps': {
      'start': start.millisecondsSinceEpoch,
      if (length > Duration.zero) 'end': start.add(length * (1 / speed)).millisecondsSinceEpoch,
    },
    // A cover from this computer's files can't be shown there.
    if (art.startsWith('https://') && art.length <= 256)
      'assets': {'large_image': art, if (album.isNotEmpty) 'large_text': fit(album)},
    if (!t.isLocal)
      'buttons': [
        {'label': 'Listen on YouTube Music', 'url': t.pageUrl},
      ],
  };
}

class DiscordPresence {
  DiscordPresence(this.music, {required this.enabled, this.appId = discordAppId, Future<DiscordPipe?> Function()? open, this.gap = const Duration(seconds: 4)})
      : _open = open ?? pipes.openDiscord;

  final MusicService music;
  final bool Function() enabled;
  final String appId;
  final Future<DiscordPipe?> Function() _open;

  /// Discord takes five updates in 20 seconds.
  final Duration gap;

  DiscordPipe? _pipe;
  bool _ready = false, _connecting = false, _refused = false;
  BytesBuilder _buffer = BytesBuilder();
  Timer? _next;
  DateTime? _sentAt, _triedAt;

  /// The song on show and when it began, to tell whether anything changed.
  (String, String, String, int)? _shown;
  DateTime? _shownStart;
  int _nonce = 0;

  void start() {
    music
      ..addListener(changed)
      ..position.addListener(_moved)
      ..length.addListener(changed);
  }

  void dispose() {
    music
      ..removeListener(changed)
      ..position.removeListener(_moved)
      ..length.removeListener(changed);
    _drop();
  }

  bool get _on => enabled() && music.playing && !music.loading && music.current != null;

  /// Call when the song, or whether to show it, may have changed.
  void changed() {
    if (!enabled()) return _drop(); // Discord clears the status itself
    if (_next != null || (_pipe == null && !_on)) return;
    final since = _sentAt == null ? gap : DateTime.now().difference(_sentAt!);
    // A moment, so a skip through several songs is one update.
    const settle = Duration(milliseconds: 400);
    final wait = gap - since;
    _next = Timer(wait > settle ? wait : (gap < settle ? gap : settle), () {
      _next = null;
      unawaited(_update());
    });
  }

  /// The position moves all the time: only a jump matters, or Discord opening later.
  void _moved() {
    if (!enabled() || _next != null) return;
    final shown = _shownStart;
    if (shown == null) {
      if (_on) changed();
    } else if (_start().difference(shown).abs() > const Duration(seconds: 3)) {
      changed();
    }
  }

  DateTime _start() => DateTime.now().subtract(music.position.value * (1 / music.speed));

  Future<void> _update() async {
    if (!enabled()) return _drop();
    if (_on && _pipe == null) await _connect();
    if (!_ready) return; // READY calls back here
    if (!_on) {
      if (_shown != null) _send(null);
      _shown = null;
      _shownStart = null;
      return;
    }
    final t = music.current!;
    final now = (t.id, t.title, t.artist, music.length.value.inSeconds);
    final start = _start();
    if (now == _shown && _shownStart != null && start.difference(_shownStart!).abs() <= const Duration(seconds: 3)) return;
    _shown = now;
    _shownStart = start;
    _send(discordActivity(t, position: music.position.value, length: music.length.value, now: DateTime.now(), speed: music.speed));
  }

  void _send(Map<String, dynamic>? activity) {
    _sentAt = DateTime.now();
    _pipe?.send(discordFrame(1, {
      'cmd': 'SET_ACTIVITY',
      'args': {'pid': pipes.ownPid, 'activity': ?activity},
      'nonce': '${++_nonce}',
    }));
  }

  Future<void> _connect() async {
    final tried = _triedAt;
    if (_connecting || _refused || appId.isEmpty) return;
    // Discord isn't open: look again now and then.
    if (tried != null && DateTime.now().difference(tried) < const Duration(seconds: 20)) return;
    _connecting = true;
    _triedAt = DateTime.now();
    try {
      final p = await _open();
      if (p == null) return;
      if (!enabled()) return p.close();
      _pipe = p;
      _buffer = BytesBuilder();
      void gone() {
        if (identical(p, _pipe)) _drop();
      }

      p.input.listen((b) => _received(p, b), onDone: gone, onError: (Object _) => gone());
      p.send(discordFrame(0, {'v': 1, 'client_id': appId}));
    } catch (e) {
      debugPrint('Discord: $e');
    } finally {
      _connecting = false;
    }
  }

  void _received(DiscordPipe from, Uint8List bytes) {
    if (!identical(from, _pipe)) return;
    _buffer.add(bytes);
    var all = _buffer.takeBytes();
    while (all.length >= 8) {
      final head = ByteData.sublistView(all);
      final op = head.getUint32(0, Endian.little), size = head.getUint32(4, Endian.little);
      if (all.length < 8 + size) break;
      final body = all.sublist(8, 8 + size);
      all = all.sublist(8 + size);
      Object? j;
      try {
        j = jsonDecode(utf8.decode(body));
      } catch (_) {}
      if (op == 3 && j is Map<String, dynamic>) from.send(discordFrame(4, j));
      if (op == 2) {
        // It doesn't know Ink's application: asking again won't help.
        debugPrint('Discord: closed: $j');
        if (j is Map && j['code'] == 4000) _refused = true;
        return _drop();
      }
      if (op == 1 && j is Map) {
        if (j['evt'] == 'READY') {
          _ready = true;
          unawaited(_update());
        } else if (j['evt'] == 'ERROR') {
          debugPrint('Discord: ${j['data']}');
        }
      }
    }
    _buffer.add(all);
  }

  void _drop() {
    _next?.cancel();
    _next = null;
    final p = _pipe;
    _pipe = null;
    _ready = false;
    _shown = null;
    _shownStart = null;
    p?.close();
  }
}
