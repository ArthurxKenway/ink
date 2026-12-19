import 'package:flutter_test/flutter_test.dart';
import 'package:ink/anime/cloudstream.dart';
import 'package:ink/core/models.dart';

void main() {
  test('Cloudstream plugin lists become anime listings', () {
    final l = parseCloudstreamPlugins('https://example.test/repo.json', [
      {
        'url': 'https://example.test/builds/Sample.cs3',
        'status': 1,
        'version': 7,
        'name': 'Sample',
        'internalName': 'SampleProvider',
        'language': 'en',
        'iconUrl': 'https://example.test/icon?sz=%size%',
        'tvTypes': ['Movie', 'TvSeries'],
      },
      {'url': 'https://example.test/builds/Down.cs3', 'status': 0, 'internalName': 'Down'},
      {'url': 'https://example.test/builds/Adult.cs3', 'status': 1, 'internalName': 'Adult', 'tvTypes': ['NSFW']},
      {'name': 'broken entry'},
    ]);
    expect(l.map((e) => e.id), ['cs3:SampleProvider', 'cs3:Adult']);
    final s = l.first;
    expect(s.kind, MediaKind.anime);
    expect(s.name, 'Sample');
    expect(s.version, '7');
    expect(s.lang, 'English');
    expect(s.downloadUrl, 'https://example.test/builds/Sample.cs3');
    expect(s.iconUrl, 'https://example.test/icon?sz=128');
    expect(s.nsfw, isFalse);
    expect(isCloudstreamListing(s), isTrue);
    expect(l.last.nsfw, isTrue);
    expect(l.last.name, 'Adult');
  });

  test('a non-list plugin file is rejected', () {
    expect(() => parseCloudstreamPlugins('https://example.test/p.json', {'name': 'x'}), throwsA(isA<InkException>()));
  });
}
