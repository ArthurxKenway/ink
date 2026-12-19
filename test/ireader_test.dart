import 'package:flutter_test/flutter_test.dart';
import 'package:ink/core/models.dart';
import 'package:ink/ln/ireader.dart';

void main() {
  group('parseIReaderIndex', () {
    test('reads IReader index entries as novel listings', () {
      final listings = parseIReaderIndex('https://repo.example/index.min.json', [
        {
          'name': 'IReader: Example Novels',
          'pkg': 'ireader.example.en',
          'version': '2.1',
          'code': 3,
          'lang': 'en',
          'apk': 'ireader-en-example-v2.1.apk',
          'id': 123,
          'description': 'A test source',
          'nsfw': false,
        },
        {'name': 'broken'},
      ]);
      expect(listings, hasLength(1));
      final l = listings.single;
      expect(l.id, 'ireader.example.en');
      expect(l.name, 'Example Novels');
      expect(l.kind, MediaKind.novel);
      expect(l.lang, 'English');
      expect(l.version, '2.1');
      expect(l.downloadUrl, 'https://repo.example/apk/ireader-en-example-v2.1.apk');
      expect(l.iconUrl, 'https://repo.example/icon/ireader-en-example-v2.1.png');
      expect(isIReaderListing(l), isTrue);
    });

    test('rejects something that is not an index', () {
      expect(() => parseIReaderIndex('https://repo.example/index.min.json', {'not': 'a list'}), throwsA(isA<InkException>()));
    });
  });

  group('readingOrder', () {
    Unit u(String name, {double? n, String? d}) => Unit(path: name, name: name, number: n, date: d);

    test('flips a newest-first list by chapter number', () {
      final r = readingOrder([u('c3', n: 3), u('c2', n: 2), u('c1', n: 1)]);
      expect(r.map((x) => x.name), ['c1', 'c2', 'c3']);
    });

    test('keeps a list already in reading order', () {
      final r = readingOrder([u('c1', n: 1), u('c2', n: 2)]);
      expect(r.map((x) => x.name), ['c1', 'c2']);
    });

    test('falls back to dates when there are no numbers', () {
      final r = readingOrder([u('b', d: '2024-02-01'), u('a', d: '2024-01-01')]);
      expect(r.map((x) => x.name), ['a', 'b']);
    });
  });
}
