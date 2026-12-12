import 'package:flutter_test/flutter_test.dart';
import 'package:ink/sources/filters.dart';

void main() {
  group('LNReader filters', () {
    final raw = {
      'order': {
        'type': 'Picker',
        'label': 'Order by',
        'value': 'popular',
        'options': [
          {'label': 'Popular', 'value': 'popular'},
          {'label': 'Newest', 'value': 'new'},
        ],
      },
      'keyword': {'type': 'TextInput', 'label': 'Keyword', 'value': ''},
      'adult': {'type': 'Switch', 'label': 'Adult', 'value': false},
      'status': {
        'type': 'Checkbox',
        'label': 'Status',
        'value': <String>[],
        'options': [
          {'label': 'Ongoing', 'value': 'ongoing'},
          {'label': 'Completed', 'value': 'completed'},
        ],
      },
      'genres': {
        'type': 'XCheckbox',
        'label': 'Genres',
        'value': {'include': <String>[], 'exclude': <String>[]},
        'options': [
          {'label': 'Action', 'value': 'action'},
          {'label': 'Comedy', 'value': 'comedy'},
        ],
      },
    };

    test('parse, edit and serialize back in LNReader shape', () {
      final defaults = parseLnFilters(raw);
      final fs = [for (final f in defaults) f.clone()];
      expect(fs.map((f) => f.type), [FilterType.select, FilterType.text, FilterType.check, FilterType.group, FilterType.group]);
      expect(activeFilterCount(fs, defaults), 0);

      fs[0].index = 1;
      fs[1].text = 'dragon';
      fs[2].checked = true;
      fs[3].children[1].checked = true;
      fs[4].children[0].index = Tri.include;
      fs[4].children[1].index = Tri.exclude;
      expect(activeFilterCount(fs, defaults), 5);

      expect(lnFiltersJson(fs), {
        'order': {'type': 'Picker', 'value': 'new'},
        'keyword': {'type': 'TextInput', 'value': 'dragon'},
        'adult': {'type': 'Switch', 'value': true},
        'status': {'type': 'Checkbox', 'value': ['completed']},
        'genres': {
          'type': 'XCheckbox',
          'value': {'include': ['action'], 'exclude': ['comedy']},
        },
      });

      for (var i = 0; i < fs.length; i++) {
        fs[i].copyStateFrom(defaults[i]);
      }
      expect(activeFilterCount(fs, defaults), 0);
    });
  });

  group('Aniyomi filters', () {
    final raw = [
      {'name': 'Note: ignored with text search', 'type': 'Header'},
      {'name': '', 'type': 'Separator'},
      {'name': 'Type', 'type': 'Select', 'values': ['Any', 'TV', 'Movie'], 'state': 0},
      {'name': 'Year', 'type': 'Text', 'state': ''},
      {'name': 'Dubbed', 'type': 'CheckBox', 'state': false},
      {
        'name': 'Genres',
        'type': 'Group',
        'state': [
          {'name': 'Action', 'type': 'TriState', 'state': 0},
          {'name': 'Drama', 'type': 'TriState', 'state': 0},
        ],
      },
      {'name': 'Sort', 'type': 'Sort', 'values': ['Name', 'Score'], 'state': {'index': 0, 'ascending': true}},
    ];

    test('round-trips into the list ink-bridge applies', () {
      final defaults = parseAniyomiFilters(raw);
      final fs = [for (final f in defaults) f.clone()];
      fs[2].index = 2;
      fs[3].text = '2020';
      fs[4].checked = true;
      fs[5].children[1].index = Tri.exclude;
      fs[6].index = 1;
      fs[6].ascending = false;
      expect(activeFilterCount(fs, defaults), 5);

      final out = aniyomiFiltersJson(fs);
      expect(out.length, raw.length);
      expect(out[2], {'name': 'Type', 'state': 2});
      expect(out[3], {'name': 'Year', 'state': '2020'});
      expect(out[4], {'name': 'Dubbed', 'state': true});
      expect(out[5], {
        'name': 'Genres',
        'state': [
          {'name': 'Action', 'state': 0},
          {'name': 'Drama', 'state': 2},
        ],
      });
      expect(out[6], {'name': 'Sort', 'state': {'index': 1, 'ascending': false}});
    });

    test('a sort with no selection serializes to null', () {
      final fs = parseAniyomiFilters([
        {'name': 'Sort', 'type': 'Sort', 'values': ['A'], 'state': null},
      ]);
      expect(fs.single.index, -1);
      expect(aniyomiFiltersJson(fs).single['state'], isNull);
    });
  });
}
