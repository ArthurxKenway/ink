import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ink/anime/mihon_index.dart';
import 'package:ink/core/models.dart';
import 'package:ink/platform/platform.dart';

List<int> _v(int n) => n < 0x80 ? [n] : [(n & 0x7f) | 0x80, ..._v(n >> 7)];
List<int> _n(int f, int n) => [..._v(f << 3), ..._v(n)];
List<int> _m(int f, List<int> b) => [..._v(f << 3 | 2), ..._v(b.length), ...b];
List<int> _s(int f, String s) => _m(f, utf8.encode(s));

List<int> _ext(String name, String pkg, int warning, List<String> langs) => _m(1, [
      ..._s(1, name),
      ..._s(2, pkg),
      ..._m(3, [..._s(1, 'https://cdn.example/$pkg.apk'), ..._s(2, 'https://cdn.example/$pkg.png')]),
      ..._s(4, '1.6'),
      ..._n(5, 300),
      ..._s(6, '1.6.3'),
      ..._n(7, warning),
      for (final l in langs) ..._m(8, [..._n(1, 1234567890123456789), ..._s(2, name), ..._s(3, l), ..._s(4, 'https://site.example')]),
      ..._s(99, 'a field from the future'),
    ]);

final _list = [..._ext('Mihon: Example', 'x.en', 1, ['en']), ..._ext('Many', 'x.all', 3, ['en', 'fr']), ..._ext('Mixed', 'x.mix', 2, ['fr'])];
List<int> _store(List<int> tail) => [..._s(1, 'Store'), ..._s(2, 'ST'), ..._s(3, 'key'), ..._m(4, _s(1, 'https://e.example')), ...tail];

class _Http extends InkHttpClient {
  _Http(this.pages);
  final Map<String, List<int>> pages;
  @override
  Future<InkResponse> send(InkRequest r) async {
    final b = pages[r.url];
    return InkResponse(status: b == null ? 404 : 200, url: r.url, headers: const {}, bytes: Uint8List.fromList(b ?? const []));
  }

}

void main() {
  const pb = 'https://repo.example/r/index.pb';
  Future<List<ExtensionListing>> load(Map<String, List<int>> pages, [String url = pb]) => fetchExtensionRepo(_Http(pages), url, kind: MediaKind.manga);

  void check(List<ExtensionListing> l) {
    expect(l.map((e) => e.id), ['x.en', 'x.all', 'x.mix']);
    expect(l.first.name, 'Example');
    expect(l.first.version, '1.6.3');
    expect(l.first.lang, 'English');
    expect(l.first.kind, MediaKind.manga);
    expect(l.first.downloadUrl, 'https://cdn.example/x.en.apk');
    expect(l.first.iconUrl, 'https://cdn.example/x.en.png');
    expect(l.first.site, 'https://site.example');
    expect(l.first.repoUrl, pb);
    expect(l[1].lang, 'Multi');
    expect(l.map((e) => e.nsfw), [false, true, true]);
  }

  test('index.pb', () async => check(await load({pb: _store(_m(101, _list))})));
  test('gzipped index.pb', () async => check(await load({pb: gzip.encode(_store(_m(101, _list)))})));
  test('index.pb with its list at another address', () async =>
      check(await load({pb: _store(_s(102, 'list.pb')), 'https://repo.example/r/list.pb': _list})));

  test('repo.json leads to the newer index, or to index.min.json', () async {
    const repo = 'https://repo.example/r/repo.json';
    final v2 = await load({repo: utf8.encode(jsonEncode({'index_v2': pb, 'meta': {'name': 'x'}})), pb: _store(_m(101, _list))}, repo);
    expect(v2, hasLength(3));
    final old = await load({
      repo: utf8.encode(jsonEncode({'meta': {'name': 'x'}})),
      'https://repo.example/r/index.min.json': utf8.encode(jsonEncode([{'name': 'Tachiyomi: Old', 'pkg': 'o', 'apk': 'o.apk', 'lang': 'en', 'version': '1.4.1', 'nsfw': 0}])),
    }, repo);
    expect(old.single.name, 'Old');
    expect(old.single.downloadUrl, 'https://repo.example/r/apk/o.apk');
  });

  test('web pages, cut-off files and errors are refused', () async {
    final whole = _store(_m(101, _list));
    for (final bad in [utf8.encode('<!DOCTYPE html><html></html>'), whole.sublist(0, whole.length - 5), <int>[]]) {
      await expectLater(load({pb: bad}), throwsA(isA<InkException>()));
    }
    await expectLater(load({}), throwsA(isA<InkException>()));
  });
}
