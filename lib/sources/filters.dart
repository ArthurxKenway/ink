/// Source filters, one model for both extension formats.
///
/// Aniyomi extensions describe filters as a list of typed objects (Select, Text,
/// CheckBox, TriState, Group, Sort, Header, Separator); ink-bridge sends them as
/// JSON and applies a list of the same shape back. LNReader plugins describe them
/// as a map of key → {type, label, value, options} (Picker, TextInput, Switch,
/// Checkbox, XCheckbox) and receive `{key: {type, value}}` back.
///
/// Both become a tree of [SourceFilter]s, which the filter panel edits in place.
library;

enum FilterType { header, separator, select, text, check, tri, group, sort }

/// Tri-state values, as Aniyomi numbers them.
class Tri {
  static const ignore = 0, include = 1, exclude = 2;
}

class SourceFilter {
  SourceFilter({
    required this.type,
    required this.name,
    this.options = const [],
    this.optionValues,
    this.children = const [],
    this.key,
    this.lnType,
    this.index = 0,
    this.checked = false,
    this.ascending = false,
    this.text = '',
  });

  final FilterType type;
  final String name;

  /// Labels for select and sort.
  final List<String> options;

  /// LNReader: the value sent back for each option (pickers, checkbox groups).
  final List<String>? optionValues;

  final List<SourceFilter> children;

  /// LNReader: the filter's key in the plugin's map, or a checkbox option's value.
  final String? key;

  /// LNReader: the original type name, sent back with the value.
  final String? lnType;

  // State. [index] is the selected option (select), the tri-state (tri), or the
  // sorted-by option (sort; -1 for none).
  int index;
  bool checked;
  bool ascending;
  String text;

  SourceFilter clone() => SourceFilter(
        type: type,
        name: name,
        options: options,
        optionValues: optionValues,
        children: [for (final c in children) c.clone()],
        key: key,
        lnType: lnType,
        index: index,
        checked: checked,
        ascending: ascending,
        text: text,
      );

  /// Same state as [o] (which must be a clone of the same filter).
  bool sameAs(SourceFilter o) {
    if (index != o.index || checked != o.checked || text != o.text) return false;
    if (type == FilterType.sort && index >= 0 && ascending != o.ascending) return false;
    for (var i = 0; i < children.length && i < o.children.length; i++) {
      if (!children[i].sameAs(o.children[i])) return false;
    }
    return true;
  }

  void copyStateFrom(SourceFilter o) {
    index = o.index;
    checked = o.checked;
    ascending = o.ascending;
    text = o.text;
    for (var i = 0; i < children.length && i < o.children.length; i++) {
      children[i].copyStateFrom(o.children[i]);
    }
  }

  bool get isControl => type != FilterType.header && type != FilterType.separator;
}

/// How many top-level filters differ from their defaults.
int activeFilterCount(List<SourceFilter> now, List<SourceFilter> defaults) {
  var n = 0;
  for (var i = 0; i < now.length && i < defaults.length; i++) {
    if (now[i].isControl && !now[i].sameAs(defaults[i])) n++;
  }
  return n;
}

// ───────────────────────────────────────────────────────────── Aniyomi

List<SourceFilter> parseAniyomiFilters(dynamic json) =>
    json is List ? [for (final f in json) if (f is Map) _ani(f)] : const [];

SourceFilter _ani(Map f) {
  final name = (f['name'] ?? '').toString();
  final st = f['state'];
  List<String> strs(dynamic v) => v is List ? v.map((e) => e.toString()).toList() : const [];
  switch (f['type']) {
    case 'Header':
      return SourceFilter(type: FilterType.header, name: name);
    case 'Separator':
      return SourceFilter(type: FilterType.separator, name: name);
    case 'Select':
      return SourceFilter(type: FilterType.select, name: name, options: strs(f['values']), index: st is num ? st.toInt() : 0);
    case 'Text':
      return SourceFilter(type: FilterType.text, name: name, text: st?.toString() ?? '');
    case 'CheckBox':
      return SourceFilter(type: FilterType.check, name: name, checked: st == true);
    case 'TriState':
      return SourceFilter(type: FilterType.tri, name: name, index: st is num ? st.toInt() : 0);
    case 'Group':
      return SourceFilter(type: FilterType.group, name: name, children: [for (final c in (st as List? ?? const [])) if (c is Map) _ani(c)]);
    case 'Sort':
      final sel = st is Map ? st : null;
      return SourceFilter(
        type: FilterType.sort,
        name: name,
        options: strs(f['values']),
        index: sel == null ? -1 : (sel['index'] as num? ?? 0).toInt(),
        ascending: sel?['ascending'] == true,
      );
  }
  return SourceFilter(type: FilterType.header, name: name);
}

/// The list ink-bridge applies by position and name.
List<Map<String, Object?>> aniyomiFiltersJson(List<SourceFilter> fs) => [for (final f in fs) _aniJson(f)];

Map<String, Object?> _aniJson(SourceFilter f) => {
      'name': f.name,
      'state': switch (f.type) {
        FilterType.select || FilterType.tri => f.index,
        FilterType.text => f.text,
        FilterType.check => f.checked,
        FilterType.group => [for (final c in f.children) _aniJson(c)],
        FilterType.sort => f.index < 0 ? null : {'index': f.index, 'ascending': f.ascending},
        _ => 0,
      },
    };

// ───────────────────────────────────────────────────────────── LNReader

List<SourceFilter> parseLnFilters(dynamic json) {
  if (json is! Map) return const [];
  final out = <SourceFilter>[];
  for (final e in json.entries) {
    final f = e.value;
    if (f is! Map) continue;
    final key = e.key.toString();
    final label = (f['label'] ?? key).toString();
    final type = f['type']?.toString();
    final opts = (f['options'] as List? ?? const []).whereType<Map>().toList();
    final labels = [for (final o in opts) (o['label'] ?? o['value'] ?? '').toString()];
    final values = [for (final o in opts) (o['value'] ?? '').toString()];
    final v = f['value'];
    switch (type) {
      case 'Picker':
        out.add(SourceFilter(type: FilterType.select, name: label, key: key, lnType: type, options: labels, optionValues: values, index: values.indexOf(v?.toString() ?? '').clamp(0, values.isEmpty ? 0 : values.length - 1)));
      case 'TextInput':
        out.add(SourceFilter(type: FilterType.text, name: label, key: key, lnType: type, text: v?.toString() ?? ''));
      case 'Switch':
        out.add(SourceFilter(type: FilterType.check, name: label, key: key, lnType: type, checked: v == true));
      case 'Checkbox':
        final on = (v is List ? v : const []).map((e) => e.toString()).toSet();
        out.add(SourceFilter(type: FilterType.group, name: label, key: key, lnType: type, children: [
          for (var i = 0; i < values.length; i++) SourceFilter(type: FilterType.check, name: labels[i], key: values[i], checked: on.contains(values[i])),
        ]));
      case 'XCheckbox':
        final inc = ((v is Map ? v['include'] : null) as List? ?? const []).map((e) => e.toString()).toSet();
        final exc = ((v is Map ? v['exclude'] : null) as List? ?? const []).map((e) => e.toString()).toSet();
        out.add(SourceFilter(type: FilterType.group, name: label, key: key, lnType: type, children: [
          for (var i = 0; i < values.length; i++)
            SourceFilter(
              type: FilterType.tri,
              name: labels[i],
              key: values[i],
              index: inc.contains(values[i]) ? Tri.include : (exc.contains(values[i]) ? Tri.exclude : Tri.ignore),
            ),
        ]));
    }
  }
  return out;
}

/// `{key: {type, value}}`, the shape LNReader passes to popularNovels.
Map<String, Object?> lnFiltersJson(List<SourceFilter> fs) => {
      for (final f in fs)
        if (f.key != null)
          f.key!: {
            'type': f.lnType,
            'value': switch (f.lnType) {
              'Picker' => (f.optionValues ?? const []).elementAtOrNull(f.index) ?? '',
              'TextInput' => f.text,
              'Switch' => f.checked,
              'Checkbox' => [for (final c in f.children) if (c.checked) c.key],
              'XCheckbox' => {
                  'include': [for (final c in f.children) if (c.index == Tri.include) c.key],
                  'exclude': [for (final c in f.children) if (c.index == Tri.exclude) c.key],
                },
              _ => null,
            },
          },
    };
