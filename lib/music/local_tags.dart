/// Reads the tags (title, artist, album, year, cover) and length of your own music
/// files: MP3 (ID3), FLAC, M4A/AAC, OGG/Opus and WAV. Pure Dart, so it's tested
/// on bytes; the scanner hands it a file to read from.
library;

import 'dart:convert';
import 'dart:typed_data';

/// Reads [length] bytes at [offset] (fewer at the end of the file).
typedef ReadAt = Uint8List Function(int offset, int length);

/// Audio files Local Music plays.
const localAudioTypes = {'mp3', 'm4a', 'aac', 'mp4', 'flac', 'wav', 'ogg', 'oga', 'opus'};

class LocalTags {
  String? title, artist, album, albumArtist, year;
  int? trackNo;
  Duration? duration;
  Uint8List? cover;

  int? get yearNumber => int.tryParse((year ?? '').padRight(4).substring(0, 4));
}

/// The tags of a file of [size] bytes with extension [ext] ("mp3"). Never throws:
/// a file it can't read gives empty tags.
LocalTags readTags(ReadAt read, int size, String ext) {
  final t = LocalTags();
  try {
    final head = read(0, 12);
    if (_is(head, 0, 'fLaC')) {
      _flac(read, size, t);
    } else if (_is(head, 0, 'OggS')) {
      _ogg(read, size, t);
    } else if (_is(head, 0, 'RIFF') && _is(head, 8, 'WAVE')) {
      _wav(read, size, t);
    } else if (head.length >= 8 && _is(head, 4, 'ftyp')) {
      _mp4(read, size, t);
    } else if (_is(head, 0, 'ID3') || ext == 'mp3' || (head.length > 1 && head[0] == 0xFF && head[1] & 0xE0 == 0xE0)) {
      _mp3(read, size, t);
    }
  } catch (_) {
    // A broken file plays (or doesn't) as it is; its name stands in for the title.
  }
  t.title = _clean(t.title);
  t.artist = _clean(t.artist);
  t.album = _clean(t.album);
  t.albumArtist = _clean(t.albumArtist);
  return t;
}

String? _clean(String? s) {
  final v = s?.replaceAll('\u0000', '').trim();
  return v == null || v.isEmpty ? null : v;
}

bool _is(Uint8List b, int at, String s) {
  if (b.length < at + s.length) return false;
  for (var i = 0; i < s.length; i++) {
    if (b[at + i] != s.codeUnitAt(i)) return false;
  }
  return true;
}

int _be(Uint8List b, int at, int n) {
  var v = 0;
  for (var i = 0; i < n; i++) {
    v = (v << 8) | b[at + i];
  }
  return v;
}

int _le(Uint8List b, int at, int n) {
  var v = 0;
  for (var i = n - 1; i >= 0; i--) {
    v = (v << 8) | b[at + i];
  }
  return v;
}

int _syncsafe(Uint8List b, int at) => (b[at] & 0x7F) << 21 | (b[at + 1] & 0x7F) << 14 | (b[at + 2] & 0x7F) << 7 | (b[at + 3] & 0x7F);

String _latin1(Uint8List b) => latin1.decode(b, allowInvalid: true);
String _utf8(Uint8List b) => utf8.decode(b, allowMalformed: true);

String _utf16(Uint8List b, {bool? bigEndian}) {
  var at = 0;
  var be = bigEndian ?? false;
  if (bigEndian == null && b.length >= 2) {
    if (b[0] == 0xFE && b[1] == 0xFF) {
      be = true;
      at = 2;
    } else if (b[0] == 0xFF && b[1] == 0xFE) {
      at = 2;
    }
  }
  final units = <int>[];
  for (; at + 1 < b.length; at += 2) {
    units.add(be ? b[at] << 8 | b[at + 1] : b[at + 1] << 8 | b[at]);
  }
  return String.fromCharCodes(units);
}

// ---------------------------------------------------------------------------- ID3 + MP3

void _mp3(ReadAt read, int size, LocalTags t) {
  var audioStart = 0;
  final h = read(0, 10);
  if (_is(h, 0, 'ID3') && h.length == 10) {
    final major = h[3];
    final flags = h[5];
    final len = _syncsafe(h, 6);
    audioStart = 10 + len + (flags & 0x10 != 0 ? 10 : 0);
    _id3v2(read(10, len), major, flags, t);
  }
  if (size >= 128) {
    final v1 = read(size - 128, 128);
    if (_is(v1, 0, 'TAG')) {
      t.title ??= _clean(_latin1(v1.sublist(3, 33)));
      t.artist ??= _clean(_latin1(v1.sublist(33, 63)));
      t.album ??= _clean(_latin1(v1.sublist(63, 93)));
      t.year ??= _clean(_latin1(v1.sublist(93, 97)));
      if (v1[125] == 0 && v1[126] != 0) t.trackNo ??= v1[126];
    }
  }
  t.duration ??= _mp3Length(read, size, audioStart);
}

void _id3v2(Uint8List b, int major, int flags, LocalTags t) {
  var at = 0;
  // An extended header comes first when the flag says so.
  if (flags & 0x40 != 0 && b.length >= 4) at += major == 4 ? _syncsafe(b, 0) : _be(b, 0, 4) + 4;
  final idLen = major == 2 ? 3 : 4;
  final headLen = major == 2 ? 6 : 10;
  while (at + headLen <= b.length) {
    final id = _latin1(b.sublist(at, at + idLen));
    if (id.codeUnitAt(0) == 0) break;
    final len = major == 2 ? _be(b, at + 3, 3) : (major == 4 ? _syncsafe(b, at + 4) : _be(b, at + 4, 4));
    final start = at + headLen;
    if (len <= 0 || start + len > b.length) break;
    final data = b.sublist(start, start + len);
    at = start + len;
    String text() => _id3Text(data);
    switch (id) {
      case 'TIT2' || 'TT2':
        t.title ??= text();
      case 'TPE1' || 'TP1':
        t.artist ??= text().replaceAll('/', ', ');
      case 'TPE2' || 'TP2':
        t.albumArtist ??= text();
      case 'TALB' || 'TAL':
        t.album ??= text();
      case 'TYER' || 'TDRC' || 'TYE' || 'TDOR':
        t.year ??= text();
      case 'TRCK' || 'TRK':
        t.trackNo ??= int.tryParse(text().split('/').first.trim());
      case 'TLEN' || 'TLE':
        final ms = int.tryParse(text().trim());
        if (ms != null && ms > 0) t.duration ??= Duration(milliseconds: ms);
      case 'APIC' || 'PIC':
        t.cover ??= _id3Picture(data, old: id == 'PIC');
    }
  }
}

String _id3Text(Uint8List d) {
  if (d.isEmpty) return '';
  final body = d.sublist(1);
  final s = switch (d[0]) {
    1 => _utf16(body),
    2 => _utf16(body, bigEndian: true),
    3 => _utf8(body),
    _ => _latin1(body),
  };
  // Several values are separated by nulls; take the first.
  return s.split('\u0000').where((x) => x.isNotEmpty).firstOrNull ?? '';
}

Uint8List? _id3Picture(Uint8List d, {required bool old}) {
  if (d.length < 4) return null;
  final enc = d[0];
  var at = 1;
  if (old) {
    at += 3; // "JPG" / "PNG"
  } else {
    while (at < d.length && d[at] != 0) {
      at++;
    }
    at++;
  }
  at++; // picture type
  // The description ends in one null, or two for UTF-16.
  if (enc == 1 || enc == 2) {
    while (at + 1 < d.length && !(d[at] == 0 && d[at + 1] == 0)) {
      at += 2;
    }
    at += 2;
  } else {
    while (at < d.length && d[at] != 0) {
      at++;
    }
    at++;
  }
  return at < d.length ? d.sublist(at) : null;
}

const _mp3Rates1 = [0, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320];
const _mp3Rates2 = [0, 8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160];

Duration? _mp3Length(ReadAt read, int size, int start) {
  final b = read(start, 64 * 1024);
  for (var i = 0; i + 4 < b.length; i++) {
    if (b[i] != 0xFF || b[i + 1] & 0xE0 != 0xE0) continue;
    final version = (b[i + 1] >> 3) & 3; // 3 MPEG-1, 2 MPEG-2, 0 MPEG-2.5
    final layer = (b[i + 1] >> 1) & 3; // 1 is Layer III
    final rateIndex = b[i + 2] >> 4;
    final srIndex = (b[i + 2] >> 2) & 3;
    if (version == 1 || layer != 1 || rateIndex == 0 || rateIndex == 15 || srIndex == 3) continue;
    final mpeg1 = version == 3;
    final sr = [44100, 48000, 32000][srIndex] ~/ (mpeg1 ? 1 : (version == 2 ? 2 : 4));
    final samples = mpeg1 ? 1152 : 576;
    final mono = (b[i + 3] >> 6) == 3;
    final xing = i + 4 + (mpeg1 ? (mono ? 17 : 32) : (mono ? 9 : 17));
    if (xing + 12 <= b.length && (_is(b, xing, 'Xing') || _is(b, xing, 'Info'))) {
      final flags = _be(b, xing + 4, 4);
      if (flags & 1 != 0) {
        final frames = _be(b, xing + 8, 4);
        return Duration(microseconds: frames * samples * 1000000 ~/ sr);
      }
    }
    if (i + 36 + 18 <= b.length && _is(b, i + 36, 'VBRI')) {
      final frames = _be(b, i + 36 + 14, 4);
      return Duration(microseconds: frames * samples * 1000000 ~/ sr);
    }
    final kbps = (mpeg1 ? _mp3Rates1 : _mp3Rates2)[rateIndex];
    final bytes = size - start - i;
    return Duration(milliseconds: bytes * 8 ~/ kbps);
  }
  return null;
}

// ---------------------------------------------------------------------------- FLAC + Vorbis comments

void _flac(ReadAt read, int size, LocalTags t) {
  var at = 4;
  for (var n = 0; n < 64 && at + 4 <= size; n++) {
    final h = read(at, 4);
    if (h.length < 4) break;
    final last = h[0] & 0x80 != 0;
    final type = h[0] & 0x7F;
    final len = _be(h, 1, 3);
    if (type == 0 || type == 4 || (type == 6 && t.cover == null)) {
      final b = read(at + 4, len);
      if (type == 0 && b.length >= 18) {
        final sr = (b[10] << 12) | (b[11] << 4) | (b[12] >> 4);
        final samples = ((b[13] & 0x0F) << 32) | _be(b, 14, 4);
        if (sr > 0 && samples > 0) t.duration = Duration(microseconds: samples * 1000000 ~/ sr);
      } else if (type == 4) {
        _vorbisComments(b, 0, t);
      } else if (type == 6) {
        t.cover = _flacPicture(b);
      }
    }
    at += 4 + len;
    if (last) break;
  }
}

void _vorbisComments(Uint8List b, int at, LocalTags t) {
  final vendor = _le(b, at, 4);
  at += 4 + vendor;
  final count = _le(b, at, 4);
  at += 4;
  final artists = <String>[];
  for (var i = 0; i < count && at + 4 <= b.length; i++) {
    final len = _le(b, at, 4);
    at += 4;
    if (at + len > b.length) break;
    final s = _utf8(b.sublist(at, at + len));
    at += len;
    final eq = s.indexOf('=');
    if (eq <= 0) continue;
    final k = s.substring(0, eq).toUpperCase();
    final v = s.substring(eq + 1);
    switch (k) {
      case 'TITLE':
        t.title ??= v;
      case 'ARTIST':
        artists.add(v);
      case 'ALBUMARTIST' || 'ALBUM ARTIST':
        t.albumArtist ??= v;
      case 'ALBUM':
        t.album ??= v;
      case 'DATE' || 'YEAR':
        t.year ??= v;
      case 'TRACKNUMBER':
        t.trackNo ??= int.tryParse(v.split('/').first.trim());
      case 'METADATA_BLOCK_PICTURE':
        try {
          t.cover ??= _flacPicture(base64.decode(v.trim()));
        } catch (_) {}
    }
  }
  if (artists.isNotEmpty) t.artist ??= artists.join(', ');
}

Uint8List? _flacPicture(Uint8List b) {
  var at = 4;
  final mime = _be(b, at, 4);
  at += 4 + mime;
  final desc = _be(b, at, 4);
  at += 4 + desc + 16;
  final len = _be(b, at, 4);
  at += 4;
  return at + len <= b.length && len > 0 ? b.sublist(at, at + len) : null;
}

// ---------------------------------------------------------------------------- OGG (Vorbis, Opus)

void _ogg(ReadAt read, int size, LocalTags t) {
  final b = read(0, 512 * 1024);
  // Join the first pages into packets.
  final packets = <BytesBuilder>[BytesBuilder()];
  var at = 0;
  while (at + 27 <= b.length && _is(b, at, 'OggS') && packets.length < 4) {
    final segs = b[at + 26];
    var data = at + 27 + segs;
    for (var i = 0; i < segs; i++) {
      final l = b[at + 27 + i];
      if (data + l > b.length) break;
      packets.last.add(b.sublist(data, data + l));
      data += l;
      if (l < 255) packets.add(BytesBuilder());
    }
    at = data;
  }
  final ps = [for (final p in packets) p.toBytes()];
  var rate = 0, preSkip = 0;
  for (final p in ps) {
    if (_is(p, 0, '\u0001vorbis') && p.length >= 16) rate = _le(p, 12, 4);
    if (_is(p, 0, 'OpusHead') && p.length >= 12) {
      rate = 48000;
      preSkip = _le(p, 10, 2);
    }
    if (_is(p, 0, '\u0003vorbis')) _vorbisComments(p, 7, t);
    if (_is(p, 0, 'OpusTags')) _vorbisComments(p, 8, t);
  }
  // The last page says how many samples there are.
  final tailStart = size > 65536 ? size - 65536 : 0;
  final tail = read(tailStart, size - tailStart);
  for (var i = tail.length - 14; i >= 0; i--) {
    if (_is(tail, i, 'OggS')) {
      final granule = _le(tail, i + 6, 8);
      if (rate > 0 && granule > preSkip) t.duration = Duration(microseconds: (granule - preSkip) * 1000000 ~/ rate);
      break;
    }
  }
}

// ---------------------------------------------------------------------------- WAV

void _wav(ReadAt read, int size, LocalTags t) {
  var at = 12;
  var byteRate = 0;
  for (var n = 0; n < 64 && at + 8 <= size; n++) {
    final h = read(at, 8);
    if (h.length < 8) break;
    final id = _latin1(h.sublist(0, 4));
    final len = _le(h, 4, 4);
    if (id == 'fmt ') {
      final f = read(at + 8, 16);
      if (f.length >= 12) byteRate = _le(f, 8, 4);
    } else if (id == 'data' && byteRate > 0) {
      t.duration = Duration(microseconds: len * 1000000 ~/ byteRate);
    } else if (id == 'LIST') {
      final l = read(at + 8, len);
      if (_is(l, 0, 'INFO')) {
        var i = 4;
        while (i + 8 <= l.length) {
          final k = _latin1(l.sublist(i, i + 4));
          final sl = _le(l, i + 4, 4);
          if (i + 8 + sl > l.length) break;
          final v = _clean(_utf8(l.sublist(i + 8, i + 8 + sl)));
          switch (k) {
            case 'INAM':
              t.title ??= v;
            case 'IART':
              t.artist ??= v;
            case 'IPRD':
              t.album ??= v;
            case 'ICRD':
              t.year ??= v;
          }
          i += 8 + sl + (sl.isOdd ? 1 : 0);
        }
      }
    }
    at += 8 + len + (len.isOdd ? 1 : 0);
  }
}

// ---------------------------------------------------------------------------- MP4 / M4A

void _mp4(ReadAt read, int size, LocalTags t) {
  // Find moov among the top-level boxes (it can sit at the end of the file).
  var at = 0;
  for (var n = 0; n < 256 && at + 8 <= size; n++) {
    final h = read(at, 16);
    if (h.length < 8) break;
    var len = _be(h, 0, 4);
    var head = 8;
    if (len == 1 && h.length >= 16) {
      len = _be(h, 8, 8);
      head = 16;
    } else if (len == 0) {
      len = size - at;
    }
    if (len < head) break;
    if (_is(h, 4, 'moov')) {
      if (len > 64 << 20) return;
      _mp4Boxes(read(at + head, len - head), t, const []);
      return;
    }
    at += len;
  }
}

/// Walks the boxes in [b]; [path] is where they sit ("moov", "udta", …).
void _mp4Boxes(Uint8List b, LocalTags t, List<String> path) {
  var at = 0;
  while (at + 8 <= b.length) {
    var len = _be(b, at, 4);
    final type = _latin1(b.sublist(at + 4, at + 8));
    var head = 8;
    if (len == 1 && at + 16 <= b.length) {
      len = _be(b, at + 8, 8);
      head = 16;
    } else if (len == 0) {
      len = b.length - at;
    }
    if (len < head || at + len > b.length) break;
    final body = b.sublist(at + head, at + len);
    switch (type) {
      case 'mvhd' when body.length >= 20:
        final v1 = body[0] == 1;
        final scale = _be(body, v1 ? 20 : 12, 4);
        final dur = v1 ? _be(body, 24, 8) : _be(body, 16, 4);
        if (scale > 0) t.duration = Duration(microseconds: dur * 1000000 ~/ scale);
      case 'udta' || 'ilst':
        _mp4Boxes(body, t, [...path, type]);
      case 'meta' when body.length > 4:
        _mp4Boxes(body.sublist(4), t, [...path, type]); // a full box: version and flags first
      default:
        if (path.isNotEmpty && path.last == 'ilst') _mp4Item(type, body, t);
    }
    at += len;
  }
}

void _mp4Item(String type, Uint8List b, LocalTags t) {
  // The value is in a "data" box: type (4), locale (4), then the value.
  if (b.length < 16 || !_is(b, 4, 'data')) return;
  final len = _be(b, 0, 4);
  if (len > b.length || len < 16) return;
  final v = b.sublist(16, len);
  String s() => _utf8(v);
  switch (type) {
    case '\u00A9nam':
      t.title ??= s();
    case '\u00A9ART':
      t.artist ??= s();
    case 'aART':
      t.albumArtist ??= s();
    case '\u00A9alb':
      t.album ??= s();
    case '\u00A9day':
      t.year ??= s();
    case 'trkn' when v.length >= 4:
      t.trackNo ??= _be(v, 2, 2);
    case 'covr':
      t.cover ??= v;
  }
}

/// A title and artist from a file name like "Daft Punk - Get Lucky.mp3" or "03 Get Lucky.flac".
(String title, String? artist) titleFromFileName(String name) {
  var base = name.replaceFirst(RegExp(r'\.[A-Za-z0-9]+$'), '').replaceAll('_', ' ').trim();
  base = base.replaceFirst(RegExp(r'^\d{1,3}[\s.\-]+'), '');
  final dash = base.indexOf(' - ');
  if (dash > 0) return (base.substring(dash + 3).trim(), base.substring(0, dash).trim());
  return (base, null);
}
