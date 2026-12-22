import 'dart:convert';
import 'dart:typed_data';

import '../core/models.dart';
import '../platform/platform.dart';
import 'aniyomi.dart';

/// Loads an extension repository in any of the forms Mihon accepts. The body
/// decides which one it is, not the address:
///  * index.min.json, the older list;
///  * repo.json, which leads to one of the others;
///  * Mihon's extension store (index.pb), as protobuf or as JSON.
Future<List<ExtensionListing>> fetchExtensionRepo(InkHttpClient http, String repo, {required MediaKind kind}) =>
    _fetch(http, repo, repo, kind, 0);

Future<List<ExtensionListing>> _fetch(InkHttpClient http, String repo, String url, MediaKind kind, int depth) async {
  if (depth > 3) throw InkException('This repository keeps pointing to another one', hint: repo);
  final body = await _get(http, url);
  final json = _json(body);
  if (json is List) {
    // Listings keep the address you added; apk and icon links follow the list itself.
    return parseAniyomiIndex(url, json, kind: kind);
  }
  if (json is Map && json['meta'] is Map) {
    final next = json['index_v2'];
    final to = next is String && next.isNotEmpty ? next : 'index.min.json';
    return _fetch(http, repo, Uri.parse(url).resolve(to).toString(), kind, depth + 1);
  }
  final store = json is Map ? _storeFromJson(json) : decodeMihonStore(body);
  var items = store.extensions;
  final listUrl = store.listUrl;
  if (listUrl != null && listUrl.isNotEmpty) {
    final list = await _get(http, Uri.parse(url).resolve(listUrl).toString());
    final j = _json(list);
    items = j is Map ? _listFromJson(j) : decodeMihonList(list);
  }
  if (items == null) throw InkException('Not an extension repository', hint: url);
  return [for (final e in items) if (e.pkg.isNotEmpty && e.apkUrl.isNotEmpty) e.toListing(repo, url, kind)];
}

Future<Uint8List> _get(InkHttpClient http, String url) async {
  final res = await http.get(url);
  if (!res.ok) throw InkException('Repository returned HTTP ${res.status}', hint: url);
  final b = res.bytes;
  return b.length > 2 && b[0] == 0x1f && b[1] == 0x8b ? gunzip(b) : b;
}

/// The body as JSON, or null when it doesn't start like JSON.
dynamic _json(Uint8List b) {
  final bom = b.length > 2 && b[0] == 0xef && b[1] == 0xbb && b[2] == 0xbf;
  if (b.isEmpty || !(bom || b[0] == 0x5b || b[0] == 0x7b)) return null;
  return jsonDecode(utf8.decode(bom ? Uint8List.sublistView(b, 3) : b));
}

/// One extension in a Mihon extension store.
class MihonExtension {
  const MihonExtension({
    required this.name,
    required this.pkg,
    required this.apkUrl,
    this.iconUrl = '',
    this.lib = '',
    this.versionCode = 0,
    this.version = '',
    this.contentWarning = 0,
    this.sources = const [],
  });

  final String name, pkg, apkUrl, iconUrl, lib, version;
  final int versionCode;

  /// 0 unspecified, 1 safe, 2 mixed, 3 NSFW.
  final int contentWarning;
  final List<({String name, String lang, String homeUrl})> sources;

  ExtensionListing toListing(String repo, String indexUrl, MediaKind kind) {
    final base = Uri.parse(indexUrl);
    final langs = {for (final s in sources) s.lang};
    return ExtensionListing(
      id: pkg,
      name: name.replaceFirst(RegExp(r'^(Aniyomi|Tachiyomi|Mihon):\s*'), ''),
      kind: kind,
      lang: aniyomiLangName(langs.length == 1 ? langs.first : 'all'),
      version: version.isEmpty ? '$versionCode' : version,
      downloadUrl: base.resolve(apkUrl).toString(),
      repoUrl: repo,
      iconUrl: iconUrl.isEmpty ? null : base.resolve(iconUrl).toString(),
      // "Mixed" sites have adult titles too, which the older format also marked.
      nsfw: contentWarning >= 2,
      site: sources.map((s) => s.homeUrl).where((u) => u.isNotEmpty).firstOrNull,
      raw: {'pkg': pkg, 'code': versionCode, 'lib': lib},
    );
  }
}

typedef MihonStore = ({String name, List<MihonExtension>? extensions, String? listUrl});

// Field numbers are those of Mihon's NetworkExtensionStore (Apache-2.0).

MihonStore decodeMihonStore(Uint8List b) => _decoding(() {
      final m = _Message(b);
      final list = m.message(101);
      if (m.text(1).isEmpty || (list == null && m.text(102).isEmpty)) throw const FormatException();
      return (name: m.text(1), extensions: list == null ? null : _extensions(list), listUrl: m.text(102).isEmpty ? null : m.text(102));
    });

List<MihonExtension> decodeMihonList(Uint8List b) => _decoding(() => _extensions(_Message(b)));

T _decoding<T>(T Function() read) {
  try {
    return read();
  } on FormatException {
    throw InkException('Not an extension repository');
  }
}

List<MihonExtension> _extensions(_Message list) => [
      for (final e in list.messages(1))
        MihonExtension(
          name: e.text(1),
          pkg: e.text(2),
          apkUrl: e.message(3)?.text(1) ?? '',
          iconUrl: e.message(3)?.text(2) ?? '',
          lib: e.text(4),
          versionCode: e.number(5),
          version: e.text(6),
          contentWarning: e.number(7),
          sources: [for (final s in e.messages(8)) (name: s.text(2), lang: s.text(3), homeUrl: s.text(4))],
        ),
    ];

MihonStore _storeFromJson(Map j) => (
      name: '${j['name'] ?? ''}',
      extensions: j['extensionList'] is Map ? _listFromJson(j['extensionList'] as Map) : null,
      listUrl: j['extensionListUrl'] as String?,
    );

List<MihonExtension> _listFromJson(Map j) => [
      for (final e in (j['extensions'] as List? ?? const []).whereType<Map>())
        MihonExtension(
          name: '${e['name'] ?? ''}',
          pkg: '${e['packageName'] ?? ''}',
          apkUrl: '${(e['resources'] as Map?)?['apkUrl'] ?? ''}',
          iconUrl: '${(e['resources'] as Map?)?['iconUrl'] ?? ''}',
          lib: '${e['extensionLib'] ?? ''}',
          versionCode: int.tryParse('${e['versionCode']}') ?? 0,
          version: '${e['versionName'] ?? ''}',
          contentWarning: switch ('${e['contentWarning']}'.replaceFirst('CONTENT_WARNING_', '')) { 'SAFE' || '1' => 1, 'MIXED' || '2' => 2, 'NSFW' || '3' => 3, _ => 0 },
          sources: [
            for (final s in (e['sources'] as List? ?? const []).whereType<Map>())
              (name: '${s['name'] ?? ''}', lang: '${s['language'] ?? ''}', homeUrl: '${s['homeUrl'] ?? ''}'),
          ],
        ),
    ];

/// Just enough protobuf to read a message: its fields by number. Unknown
/// fields are kept and ignored; malformed input is a [FormatException].
class _Message {
  _Message(this._b) {
    while (_i < _b.length) {
      final tag = _varint();
      final Object v;
      switch (tag & 7) {
        case 0:
          v = _varint();
        case 1:
          v = _take(8);
        case 2:
          v = _take(_varint());
        case 5:
          v = _take(4);
        default:
          throw const FormatException('Unknown protobuf wire type');
      }
      if (tag >> 3 == 0) throw const FormatException('Bad protobuf field');
      (_fields[tag >> 3] ??= []).add(v);
    }
  }

  final Uint8List _b;
  int _i = 0;
  final _fields = <int, List<Object>>{};

  int _varint() {
    var r = 0;
    for (var shift = 0; shift < 70; shift += 7) {
      if (_i >= _b.length) throw const FormatException('Protobuf ends early');
      final x = _b[_i++];
      if (shift < 64) r |= (x & 0x7f) << shift;
      if (x < 0x80) return r;
    }
    throw const FormatException('Protobuf number too long');
  }

  Uint8List _take(int n) {
    if (n < 0 || n > _b.length - _i) throw const FormatException('Protobuf ends early');
    return Uint8List.sublistView(_b, _i, _i += n);
  }

  String text(int field) => switch (_fields[field]?.last) { final Uint8List b => utf8.decode(b), _ => '' };
  int number(int field) => switch (_fields[field]?.last) { final int n => n, _ => 0 };
  _Message? message(int field) => messages(field).lastOrNull;
  List<_Message> messages(int field) => [for (final v in _fields[field] ?? const []) if (v is Uint8List) _Message(v)];
}
