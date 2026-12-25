/// Finds a song's audio by asking YouTube's player service directly, which takes a
/// fraction of a second. yt-dlp asks the same service, but starting it and having it
/// load the whole page takes several seconds a song, so it's only used when this can't.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show debugPrint;

import '../platform/contracts.dart';
import 'music_models.dart';

/// Sends one request to YouTube and gives back its JSON answer.
typedef YtPost = Future<Map<String, dynamic>> Function(String endpoint, Map<String, dynamic> body, Map<String, String> headers);

class YtStreams {
  YtStreams(this._post, {this._get, DateTime Function()? now}) : _now = now ?? DateTime.now;

  factory YtStreams.http(InkHttpClient http) => YtStreams(
        (endpoint, body, headers) async {
          final r = await http
              .send(InkRequest(
                'https://www.youtube.com/youtubei/v1/$endpoint?prettyPrint=false',
                method: 'POST',
                headers: {'Content-Type': 'application/json', 'Origin': 'https://www.youtube.com', 'User-Agent': userAgent, ...headers},
                body: Uint8List.fromList(utf8.encode(jsonEncode(body))),
              ))
              .timeout(const Duration(seconds: 10));
          if (r.status != 200) throw FormatException('YouTube answered ${r.status}');
          return jsonDecode(utf8.decode(r.bytes, allowMalformed: true)) as Map<String, dynamic>;
        },
        get: (url, headers) => http.get(url, headers: headers).timeout(const Duration(seconds: 8)),
      );

  final YtPost _post;
  final Future<InkResponse> Function(String url, Map<String, String> headers)? _get;
  final DateTime Function() _now;

  // The same player yt-dlp asks as by default: it needs no script from the page.
  static const userAgent = 'Mozilla/5.0 (Macintosh; Intel Mac OS X 15_7_3) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15';
  static const _version = '1.02';
  static const _client = {
    'clientName': 'VISIONOS',
    'clientVersion': _version,
    'deviceMake': 'Apple',
    'deviceModel': 'RealityDevice17,1',
    'userAgent': userAgent,
    'osName': 'visionOS',
    'osVersion': '26.5.23O471',
    'hl': 'en',
    'timeZone': 'UTC',
    'utcOffsetMinutes': 0,
  };

  Future<String?>? _session;
  DateTime? _sessionAt;

  /// Set when YouTube turned this way of asking down: yt-dlp does it all for a while.
  DateTime? _restUntil;
  int _misses = 0;

  bool get resting => _restUntil != null && _now().isBefore(_restUntil!);

  /// Whether this session may read whole files. YouTube limits some sessions to the
  /// first megabyte of a file, and serves them the audio in segments (HLS) instead.
  /// Null until a song has told.
  bool? _whole;

  Future<String?> _visitor() {
    final at = _sessionAt;
    if (_session == null || at == null || _now().difference(at) > const Duration(hours: 3)) {
      _sessionAt = _now();
      _whole = null;
      final s = _session = _post('visitor_id', {
        'context': {
          'client': {'clientName': 'WEB', 'clientVersion': '2.20261201.00.00', 'hl': 'en'},
        },
      }, const {}).then((j) {
        final r = j['responseContext'];
        return r is Map ? r['visitorData'] as String? : null;
      });
      s.then((_) {}, onError: (Object _) {
        if (identical(_session, s)) _session = null;
      });
    }
    return _session!;
  }

  /// Gets ready for the first song, so it starts as quickly as the rest.
  Future<void> warmUp() async {
    try {
      await _visitor();
    } catch (_) {}
  }

  /// The audio for [id], or null when yt-dlp should look for it instead. [segmented]
  /// asks for the stream in segments, after the whole file didn't play.
  Future<AudioStream?> find(String id, AudioQuality quality, {bool segmented = false}) async {
    if (resting) return null;
    try {
      final visitor = await _visitor();
      final j = await _post('player', {
        'context': {
          'client': {..._client, 'visitorData': ?visitor},
        },
        'videoId': id,
        'playbackContext': {
          'contentPlaybackContext': {'html5Preference': 'HTML5_PREF_WANTS'},
        },
        'contentCheckOk': true,
        'racyCheckOk': true,
      }, {'X-YouTube-Client-Name': '101', 'X-YouTube-Client-Version': _version, 'X-Goog-Visitor-Id': ?visitor});
      final status = (j['playabilityStatus'] as Map?) ?? const {};
      if ('${status['reason']}'.contains('not a bot')) {
        // YouTube wants this connection to slow down: don't keep asking.
        _restUntil = _now().add(const Duration(minutes: 15));
        return null;
      }
      final details = j['videoDetails'];
      final live = details is Map && details['isLive'] == true;
      final file = live ? null : pickAudio(j, quality);
      if (segmented) _whole = false;
      if (file != null && _whole == null) _whole = await _readsPast(file);
      final s = file != null && _whole != false ? file : (await _segments(j, quality, live: live) ?? file);
      if (s != null) {
        _misses = 0;
        return s;
      }
      debugPrint('Music: $id: ${status['status']} ${status['reason'] ?? ''}');
      // It says this one can play but gives nothing to play: YouTube changed something.
      if (status['status'] == 'OK') _miss();
    } catch (e) {
      debugPrint('Music: player $id: $e');
      _miss();
    }
    return null;
  }

  void _miss() {
    if (++_misses < 3) return;
    _misses = 0;
    _session = null;
    _restUntil = _now().add(const Duration(minutes: 10));
  }

  /// The sound-only stream in segments: what a live radio has, and any other song too.
  Future<AudioStream?> _segments(Map<String, dynamic> j, AudioQuality quality, {required bool live}) async {
    final data = j['streamingData'];
    final url = data is Map ? data['hlsManifestUrl'] : null;
    if (url is! String) return null;
    const headers = {'User-Agent': userAgent};
    var play = url;
    try {
      final r = await _get?.call(url, headers);
      if (r != null && r.status == 200) play = hlsAudio(r.decode(), low: quality == AudioQuality.low) ?? url;
    } catch (_) {}
    String? list;
    if (!live && play != url) {
      try {
        final r = await _get?.call(play, headers);
        final text = r != null && r.status == 200 ? r.decode() : '';
        if (text.contains('#EXT-X-ENDLIST') && text.contains('\nhttps://') && text.length < 48 << 20) list = text;
      } catch (_) {} // the player can still get it itself
    }
    // A broadcast moves on: look again each time.
    return AudioStream(play, segments: list, headers: headers, expires: _now().add(live ? const Duration(minutes: 30) : const Duration(hours: 5)));
  }

  /// Whether [s] can be read past its first megabyte. Null when it's too short to tell.
  Future<bool?> _readsPast(AudioStream s) async {
    final get = _get;
    final size = int.tryParse(Uri.parse(s.url).queryParameters['clen'] ?? '') ?? 0;
    const at = 1500000;
    if (get == null || size <= at + 1) return null;
    try {
      final r = await get(s.url, {...s.headers, 'Range': 'bytes=$at-${at + 1}'});
      return r.status < 400;
    } catch (_) {
      return null; // slow, not refused
    }
  }
}

/// The best sound-only stream of a player answer for [quality].
AudioStream? pickAudio(Map<String, dynamic> j, AudioQuality quality) {
  final data = j['streamingData'];
  final list = data is Map ? data['adaptiveFormats'] : null;
  if (list is! List) return null;
  final all = [
    for (final f in list)
      if (f is Map && f['url'] is String && '${f['mimeType']}'.startsWith('audio/') && f['isDrc'] != true) f,
  ];
  // Videos with dubs list every language: keep to the one they were made in.
  final original = all.where((f) => f['audioTrack'] is! Map || (f['audioTrack'] as Map)['audioIsDefault'] == true).toList();
  final from = original.isEmpty ? all : original;
  if (from.isEmpty) return null;
  num rate(Map f) => (f['averageBitrate'] ?? f['bitrate'] ?? 0) as num;
  bool opus(Map f) => '${f['mimeType']}'.contains('opus');
  Map best(Iterable<Map> x) => x.reduce((a, b) => rate(b) > rate(a) ? b : a);
  final limit = switch (quality) { AudioQuality.low => 70000, AudioQuality.normal => 145000, AudioQuality.high => 1 << 30 };
  final fits = from.where((f) => rate(f) <= limit).toList();
  final Map f;
  if (fits.isEmpty) {
    f = from.reduce((a, b) => rate(b) < rate(a) ? b : a);
  } else {
    final o = fits.where(opus);
    f = best(o.isEmpty ? fits : o);
  }
  final url = f['url'] as String;
  return AudioStream(url, headers: const {'User-Agent': YtStreams.userAgent}, expires: streamExpiry(url));
}

/// The sound-only stream named in a list of segmented ones: they go from low to high quality.
String? hlsAudio(String m3u8, {bool low = false}) {
  final all = [
    for (final l in m3u8.split('\n'))
      if (l.startsWith('#EXT-X-MEDIA') && l.contains('TYPE=AUDIO')) l,
  ];
  // Videos with dubs list every language: keep to the one they were made in.
  final original = all.where((l) => l.contains('DEFAULT=YES')).toList();
  final urls = [for (final l in original.isEmpty ? all : original) ?RegExp('URI="([^"]+)"').firstMatch(l)?.group(1)];
  return low ? urls.firstOrNull : urls.lastOrNull;
}
