import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ink/anime/aniyomi.dart';
import 'package:ink/core/models.dart';
import 'package:ink/ln/shosetsu.dart';
import 'package:ink/platform/platform.dart';

/// Answers bridge requests from a table of `METHOD path` → JSON, and records them.
class _FakeBridge extends InkHttpClient {
  _FakeBridge(this.answers);
  final Map<String, Object?> answers;
  final List<(String, String, Object?)> calls = [];

  @override
  Future<InkResponse> send(InkRequest r) async {
    final uri = Uri.parse(r.url);
    final body = r.body == null ? null : jsonDecode(utf8.decode(r.body!));
    calls.add((r.method, uri.path, body));
    final key = '${r.method} ${uri.path}';
    if (!answers.containsKey(key)) {
      return InkResponse(status: 404, url: r.url, headers: const {}, bytes: Uint8List.fromList(utf8.encode('{"error":"no route","kind":"notfound"}')));
    }
    return InkResponse(status: 200, url: r.url, headers: const {}, bytes: Uint8List.fromList(utf8.encode(jsonEncode(answers[key]))));
  }
}

void main() {
  group('shosetsuIndexUrl', () {
    test('adds index.json to a repository folder', () {
      expect(shosetsuIndexUrl('https://repo.example/raw/dev/'), 'https://repo.example/raw/dev/index.json');
      expect(shosetsuIndexUrl('https://repo.example/raw/dev'), 'https://repo.example/raw/dev/index.json');
    });
    test('keeps a .json URL as it is', () {
      expect(shosetsuIndexUrl('https://repo.example/index.json'), 'https://repo.example/index.json');
    });
  });

  group('parseShosetsuIndex', () {
    test('reads scripts as novel listings', () {
      final listings = parseShosetsuIndex('https://repo.example/raw/dev/index.json', {
        'libraries': [
          {'name': 'Madara', 'ver': '2.0.0'},
        ],
        'scripts': [
          {'id': 42, 'name': 'Example Novels', 'fileName': 'ExampleNovels', 'imageURL': 'https://repo.example/icons/ex.png', 'lang': 'en', 'ver': '1.3.0', 'libVer': '1.0.0', 'md5': 'abc'},
          {'name': 'broken'},
        ],
      });
      expect(listings, hasLength(1));
      final l = listings.single;
      expect(l.id, 'shosetsu:42');
      expect(l.name, 'Example Novels');
      expect(l.kind, MediaKind.novel);
      expect(l.lang, 'English');
      expect(l.version, '1.3.0');
      expect(l.downloadUrl, 'https://repo.example/raw/dev/src/en/ExampleNovels.lua');
      expect(l.iconUrl, 'https://repo.example/icons/ex.png');
      expect(isShosetsuListing(l), isTrue);
      expect(shosetsuId(l.id), 42);
      final body = shosetsuInstallBody(l);
      expect(body['id'], 42);
      expect(body['repoUrl'], 'https://repo.example/raw/dev/index.json');
      expect(body['md5'], 'abc');
    });

    test('rejects something that is not an index', () {
      expect(() => parseShosetsuIndex('https://repo.example/index.json', [1, 2]), throwsA(isA<InkException>()));
    });
  });

  group('ShosetsuSource', () {
    final ref = shosetsuRef({'id': 42, 'name': 'Example Novels', 'lang': 'en', 'baseUrl': 'https://site.example', 'supportsLatest': false});

    test('the source ref', () {
      expect(ref.id, 'shosetsu:42');
      expect(ref.extensionId, 'shosetsu:42');
      expect(ref.kind, MediaKind.novel);
      expect(ref.supportsLatest, isFalse);
    });

    test('browses, reads details and chapters through the bridge', () async {
      final http = _FakeBridge({
        'GET /shosetsu/42/popular': {
          'novels': [
            {'link': '/n/one', 'title': ' One ', 'imageURL': 'https://site.example/c1.png', 'webUrl': 'https://site.example/n/one'},
            {'link': '', 'title': 'no link'},
          ],
          'hasNextPage': true,
        },
        'POST /shosetsu/42/details': {
          'title': 'Novel One',
          'description': 'Desc',
          'status': 2,
          'genres': ['Action', 'Drama'],
          'authors': ['A', 'B'],
          'artists': [],
          'chapters': [
            {'link': '/c/1', 'title': 'Chapter 1', 'release': '2024-01-01'},
            {'link': '/c/2', 'title': 'Chapter 2'},
          ],
        },
        'POST /shosetsu/42/passage': {'html': '<p>Hello</p>'},
      });
      final src = ShosetsuSource(BridgeClient(http, Uri.parse('http://127.0.0.1:1'), 't'), ref);

      final page = await src.popular(1);
      expect(page.hasNextPage, isTrue);
      expect(page.entries, hasLength(1));
      final e = page.entries.single;
      expect(e.title, 'One');
      expect(e.path, '/n/one');
      expect(src.webUrl(e), 'https://site.example/n/one');

      final (d, units) = await src.details(e);
      expect(d.title, 'Novel One');
      expect(d.author, 'A, B');
      expect(d.artist, isNull);
      expect(d.genres, ['Action', 'Drama']);
      expect(d.status, EntryStatus.completed);
      expect(units.map((u) => u.path), ['/c/1', '/c/2']);
      expect(units.first.date, '2024-01-01');
      expect(http.calls[1].$3, {'link': '/n/one'});

      expect(await src.chapter(units.first), '<p>Hello</p>');
    });

    test('an empty chapter is an error', () async {
      final http = _FakeBridge({'POST /shosetsu/42/passage': {'html': '  '}});
      final src = ShosetsuSource(BridgeClient(http, Uri.parse('http://127.0.0.1:1'), 't'), ref);
      expect(() => src.chapter(Unit(path: '/c/1', name: 'c')), throwsA(isA<InkException>()));
    });
  });
}
