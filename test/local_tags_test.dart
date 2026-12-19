import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ink/music/local_tags.dart';

/// Reads from bytes in memory, as the scanner reads from a file.
LocalTags tags(List<int> bytes, String ext) {
  final b = Uint8List.fromList(bytes);
  return readTags((o, l) => o >= b.length ? Uint8List(0) : Uint8List.sublistView(b, o, (o + l).clamp(0, b.length)), b.length, ext);
}

List<int> be(int v, int n) => [for (var i = n - 1; i >= 0; i--) (v >> (8 * i)) & 0xFF];
List<int> le(int v, int n) => [for (var i = 0; i < n; i++) (v >> (8 * i)) & 0xFF];
List<int> syncsafe(int v) => [(v >> 21) & 0x7F, (v >> 14) & 0x7F, (v >> 7) & 0x7F, v & 0x7F];
List<int> ascii(String s) => latin1.encode(s);

final jpeg = [0xFF, 0xD8, 0xFF, 0xE0, ...List.filled(80, 7)];

List<int> id3Frame(String id, List<int> body) => [...ascii(id), ...be(body.length, 4), 0, 0, ...body];
List<int> id3Text(String id, String text) => id3Frame(id, [3, ...utf8.encode(text)]);

/// An MPEG-1 Layer III frame header (128 kbps, 44.1 kHz, stereo) with a Xing header saying [frames].
List<int> mp3Frame(int frames) {
  final f = List.filled(417, 0);
  f.setAll(0, [0xFF, 0xFB, 0x90, 0x00]);
  f.setAll(4 + 32, [...ascii('Xing'), ...be(1, 4), ...be(frames, 4)]);
  return f;
}

void main() {
  test('MP3: ID3v2.3 tags, a cover and the length from the Xing header', () {
    final frames = [
      ...id3Text('TIT2', 'Get Lucky'),
      ...id3Text('TPE1', 'Daft Punk/Pharrell Williams'),
      ...id3Text('TALB', 'Random Access Memories'),
      ...id3Text('TYER', '2013'),
      ...id3Text('TRCK', '8/13'),
      ...id3Frame('APIC', [0, ...ascii('image/jpeg'), 0, 3, ...ascii('cover'), 0, ...jpeg]),
    ];
    final bytes = [...ascii('ID3'), 3, 0, 0, ...syncsafe(frames.length), ...frames, ...mp3Frame(9497)];
    final t = tags(bytes, 'mp3');
    expect(t.title, 'Get Lucky');
    expect(t.artist, 'Daft Punk, Pharrell Williams');
    expect(t.album, 'Random Access Memories');
    expect(t.yearNumber, 2013);
    expect(t.trackNo, 8);
    expect(t.cover, jpeg);
    expect(t.duration!.inSeconds, 248); // 9497 frames × 1152 samples / 44100
  });

  test('MP3 with UTF-16 text and only ID3v1 at the end', () {
    final utf16 = [0xFF, 0xFE, for (final c in 'Café'.codeUnits) ...le(c, 2)];
    final frames = id3Frame('TIT2', [1, ...utf16]);
    final v2 = tags([...ascii('ID3'), 3, 0, 0, ...syncsafe(frames.length), ...frames, ...mp3Frame(100)], 'mp3');
    expect(v2.title, 'Café');

    final v1 = List.filled(128, 0)
      ..setAll(0, ascii('TAG'))
      ..setAll(3, ascii('Old Song'))
      ..setAll(33, ascii('Old Band'))
      ..setAll(93, ascii('1999'));
    final t = tags([...mp3Frame(100), ...v1], 'mp3');
    expect(t.title, 'Old Song');
    expect(t.artist, 'Old Band');
    expect(t.yearNumber, 1999);
  });

  test('FLAC: Vorbis comments, a picture and the length from STREAMINFO', () {
    List<int> block(int type, List<int> body, {bool last = false}) => [(last ? 0x80 : 0) | type, ...be(body.length, 3), ...body];
    final info = List.filled(34, 0);
    // 44100 Hz, 441000 samples: 10 seconds.
    info[10] = 44100 >> 12;
    info[11] = (44100 >> 4) & 0xFF;
    info[12] = (44100 & 0x0F) << 4;
    info.setAll(14, be(441000, 4));
    List<int> comment(String s) => [...le(utf8.encode(s).length, 4), ...utf8.encode(s)];
    final comments = [...le(4, 4), ...ascii('test'), ...le(3, 4), ...comment('TITLE=Dreams'), ...comment('ARTIST=Fleetwood Mac'), ...comment('ALBUM=Rumours')];
    final picture = [...be(3, 4), ...be(10, 4), ...ascii('image/jpeg'), ...be(0, 4), ...List.filled(16, 0), ...be(jpeg.length, 4), ...jpeg];
    final t = tags([...ascii('fLaC'), ...block(0, info), ...block(4, comments), ...block(6, picture, last: true)], 'flac');
    expect(t.title, 'Dreams');
    expect(t.artist, 'Fleetwood Mac');
    expect(t.album, 'Rumours');
    expect(t.duration, const Duration(seconds: 10));
    expect(t.cover, jpeg);
  });

  test('M4A: iTunes tags in moov at the end of the file, and the length from mvhd', () {
    List<int> box(String type, List<int> body) => [...be(body.length + 8, 4), ...latin1.encode(type), ...body];
    List<int> item(String type, List<int> value, {int kind = 1}) => box(type, box('data', [...be(kind, 4), ...be(0, 4), ...value]));
    final mvhd = box('mvhd', [0, 0, 0, 0, ...be(0, 4), ...be(0, 4), ...be(1000, 4), ...be(185000, 4), ...List.filled(80, 0)]);
    final ilst = box('ilst', [
      ...item('\u00A9nam', utf8.encode('Midnight City')),
      ...item('\u00A9ART', utf8.encode('M83')),
      ...item('\u00A9alb', utf8.encode('Hurry Up, We’re Dreaming')),
      ...item('\u00A9day', utf8.encode('2011-08-19')),
      ...item('trkn', [0, 0, 0, 4, 0, 22, 0, 0], kind: 0),
      ...item('covr', jpeg, kind: 13),
    ]);
    final meta = box('meta', [0, 0, 0, 0, ...box('hdlr', List.filled(25, 0)), ...ilst]);
    final moov = box('moov', [...mvhd, ...box('udta', meta)]);
    final bytes = [...box('ftyp', ascii('M4A isom')), ...box('mdat', List.filled(300, 1)), ...moov];
    final t = tags(bytes, 'm4a');
    expect(t.title, 'Midnight City');
    expect(t.artist, 'M83');
    expect(t.album, 'Hurry Up, We’re Dreaming');
    expect(t.yearNumber, 2011);
    expect(t.trackNo, 4);
    expect(t.cover, jpeg);
    expect(t.duration, const Duration(seconds: 185));
  });

  test('WAV: INFO tags and the length from the data size', () {
    List<int> chunk(String id, List<int> body) => [...ascii(id), ...le(body.length, 4), ...body, if (body.length.isOdd) 0];
    final fmt = [...le(1, 2), ...le(2, 2), ...le(44100, 4), ...le(176400, 4), ...le(4, 2), ...le(16, 2)];
    final info = [...ascii('INFO'), ...chunk('INAM', ascii('Take Five\u0000')), ...chunk('IART', ascii('Dave Brubeck\u0000'))];
    final body = [...ascii('WAVE'), ...chunk('fmt ', fmt), ...chunk('LIST', info), ...chunk('data', List.filled(176400 * 2, 0))];
    final t = tags([...ascii('RIFF'), ...le(body.length, 4), ...body], 'wav');
    expect(t.title, 'Take Five');
    expect(t.artist, 'Dave Brubeck');
    expect(t.duration, const Duration(seconds: 2));
  });

  test('Opus: OpusTags and the length from the last page', () {
    List<int> page(List<int> packet, int granule, {int type = 0}) {
      final segs = <int>[];
      var left = packet.length;
      while (left >= 255) {
        segs.add(255);
        left -= 255;
      }
      segs.add(left);
      return [...ascii('OggS'), 0, type, ...le(granule, 8), ...le(1, 4), ...le(0, 4), ...le(0, 4), segs.length, ...segs, ...packet];
    }

    List<int> comment(String s) => [...le(utf8.encode(s).length, 4), ...utf8.encode(s)];
    final head = [...ascii('OpusHead'), 1, 2, ...le(312, 2), ...le(48000, 4), 0, 0, 0];
    final tagsPacket = [...ascii('OpusTags'), ...le(3, 4), ...ascii('ink'), ...le(2, 4), ...comment('TITLE=Holocene'), ...comment('ARTIST=Bon Iver')];
    final bytes = [...page(head, 0, type: 2), ...page(tagsPacket, 0), ...page(List.filled(100, 9), 48000 * 30 + 312, type: 4)];
    final t = tags(bytes, 'opus');
    expect(t.title, 'Holocene');
    expect(t.artist, 'Bon Iver');
    expect(t.duration, const Duration(seconds: 30));
  });

  test('broken files give empty tags, and names stand in for titles', () {
    expect(tags([1, 2, 3], 'mp3').title, isNull);
    expect(tags(ascii('fLaC'), 'flac').duration, isNull);
    expect(titleFromFileName('Daft Punk - Get Lucky.mp3'), ('Get Lucky', 'Daft Punk'));
    expect(titleFromFileName('03 Veridis Quo.flac'), ('Veridis Quo', null));
    expect(titleFromFileName('voice_note_12.m4a'), ('voice note 12', null));
  });
}
