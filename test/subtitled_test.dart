import 'package:flutter_test/flutter_test.dart';
import 'package:ink/core/models.dart';
import 'package:ink/sources/filters.dart';
import 'package:ink/sources/subtitled.dart';

void main() {
  test('how sources mark subtitled videos', () {
    for (final (text, want) in const [
      ('[English Sub] Some Video', 'English'),
      ('ABC-123 ENG SUB', 'English'),
      ('abc-123-english-subtitle', 'English'),
      ('Some Show (Subbed)', anySubs),
      ('Some Show [SUB]', anySubs),
      ('Some Show Subtitle Indonesia', 'Indonesian'),
      ('Some Show Sub Indo', 'Indonesian'),
      ('Some Show Sub Español', 'Spanish'),
      ('Some Show Vietsub', 'Vietnamese'),
      ('Some Show VOSTFR', 'French'),
      ('ABC-123 中文字幕', 'Chinese'),
      ('abc-123-chinese-subtitle', 'Chinese'),
      ('english_subbed', 'English'),
    ]) {
      expect(subtitlesNamed(text), {want}, reason: text);
    }
    for (final text in const ['Submarine 707', 'Subaru', 'Dom and Sub', 'Some Show (Dub)', 'No Subtitles', 'Unsubbed raw', 'without english subtitles', 'Suburban English', '无字幕']) {
      expect(subtitlesNamed(text), isEmpty, reason: text);
    }
  });

  test('looks at the address and genres too', () {
    Entry e(String path, [List<String> genres = const []]) => Entry(sourceId: 's', kind: MediaKind.anime, path: path, title: 'ABC-123', genres: genres);
    expect(subtitlesOf(e('/en/abc-123-english-subtitle')), {'English'});
    expect(subtitlesOf(e('/en/abc-123')), isEmpty);
    expect(subtitlesOf(e('/en/abc-123', const ['English Subtitle'])), {'English'});
    expect(hasSubtitles({'English'}, anySubs), isTrue);
    expect(hasSubtitles({'English'}, 'Chinese'), isFalse);
  });

  test('finds the source’s own subtitle choice and flips only that', () {
    List<SourceFilter> make() => [
          SourceFilter(type: FilterType.select, name: 'Genre', options: const ['All', 'Comedy', 'Sub', 'English Subtitle']),
          SourceFilter(type: FilterType.group, name: 'Subtitles', children: [
            SourceFilter(type: FilterType.check, name: 'Chinese'),
            SourceFilter(type: FilterType.tri, name: 'Korean'),
          ]),
          SourceFilter(type: FilterType.select, name: 'Language', options: const ['Any', 'Sub', 'Dub']),
        ];
    final defaults = make(), now = make();
    final all = {for (final o in subtitleOptions(defaults)) o.language: o};
    expect(all.keys, unorderedEquals(['English', 'Chinese', 'Korean', anySubs]));
    expect((all['English']!.filter, all['English']!.option), (0, 3));
    expect((all[anySubs]!.filter, all[anySubs]!.option), (2, 1), reason: '“Sub” among genres isn’t about subtitles');
    for (final o in all.values) {
      expect(o.isOn(now), isFalse);
      o.turnOn(now);
      expect(o.isOn(now), isTrue);
      expect(activeFilterCount(now, defaults), 1);
      o.turnOff(now, defaults);
      expect(activeFilterCount(now, defaults), 0);
    }
    expect(subtitleOptions([SourceFilter(type: FilterType.select, name: 'Genre', options: const ['All', 'Submarine'])]), isEmpty);
  });
}
