/// Tells which videos of a source come with subtitles in the picture, for sources that
/// list the same video with and without: from the source's own filters, or from how it
/// names things ("[English Sub]", "中文字幕", "Sub Indo").
library;

import '../core/models.dart';
import 'filters.dart';

/// Subtitles in any language, or in one the source doesn't name.
const anySubs = 'Any';

const _languages = <String, String>{
  'English': r'english|eng?|inglés|ingles',
  'Chinese': r'chinese|chi|中文|中国語|简体|繁體|繁体',
  'Japanese': r'japanese|jpn?|日本語',
  'Korean': r'korean|kor|한글|한국어',
  'Indonesian': r'indonesian?|indo|bahasa',
  'Spanish': r'spanish|español|espanol|castellano|esp?',
  'Portuguese': r'portuguese|português|portugues|pt[ -]?br|ptbr',
  'French': r'french|français|francais|fr',
  'German': r'german|deutsch|ger',
  'Italian': r'italian|italiano|ita',
  'Vietnamese': r'vietnamese|viet|tiếng việt',
  'Thai': r'thai|ไทย',
  'Arabic': r'arabic|عربي',
  'Russian': r'russian|rus|русские',
};

const _word = r'(?:soft|hard)?sub(?:s|bed|titles?|titled)?';
// Letters of any script, so "subs" isn't found inside another word.
const _before = r'(?<![\p{L}\p{N}])', _after = r'(?![\p{L}\p{N}])';

final _byLanguage = {
  for (final l in _languages.entries)
    l.key: RegExp('$_before(?:(?:${l.value})[\\s:-]*$_word|$_word[\\s:-]*(?:in )?(?:${l.value}))$_after|(?:${l.value})\\s*字幕', caseSensitive: false, unicode: true),
};
final _names = {for (final l in _languages.entries) l.key: RegExp('^(?:${l.value})\$', caseSensitive: false, unicode: true)};

/// Words that say it on their own.
final _own = {
  'Chinese': RegExp('中字|中文字幕'),
  'Vietnamese': RegExp('${_before}vietsub$_after', caseSensitive: false, unicode: true),
  'French': RegExp('${_before}vostfr$_after', caseSensitive: false, unicode: true),
  'Portuguese': RegExp('${_before}legendad[oa]s?$_after', caseSensitive: false, unicode: true),
};

// "Sub" alone means other things too, so it has to be in brackets.
final _plain = RegExp('$_before(?:(?:soft|hard)?sub(?:bed|titles?|titled)|(?:soft|hard)subs?)$_after|[\\[(【]\\s*subs?\\s*[\\])】]|字幕', caseSensitive: false, unicode: true);
final _without = RegExp('$_before(?:no|non|without|un)[\\s-]*(?:(?:${_languages.values.join('|')})[\\s-]+)?$_word$_after|(?:无|無)字幕|字幕(?:なし|无|無)', caseSensitive: false, unicode: true);

/// The subtitle languages [text] mentions; [anySubs] when it doesn't say which. Empty for none.
Set<String> subtitlesNamed(String text) {
  final t = text.replaceAll('_', ' ').replaceAll(_without, ' ');
  final found = {
    for (final l in _byLanguage.entries)
      if (l.value.hasMatch(t)) l.key,
    for (final l in _own.entries)
      if (l.value.hasMatch(t)) l.key,
  };
  return found.isEmpty && _plain.hasMatch(t) ? {anySubs} : found;
}

/// The subtitles [e]'s title, address or genres name.
Set<String> subtitlesOf(Entry e) {
  var path = e.path;
  try {
    path = Uri.decodeFull(path);
  } catch (_) {}
  return subtitlesNamed([e.title, path.replaceAll(RegExp(r'[/?=&.]'), ' '), ...e.genres].join(' | '));
}

bool hasSubtitles(Set<String> found, String wanted) => wanted == anySubs ? found.isNotEmpty : found.contains(wanted);

/// Sites that can pick out subtitled videos although their extension has no filter for it,
/// by language: how to change the extension's requests so the site does (see the bridge's
/// Adjust). It goes with the site's lists, categories, sorting and search alike.
Map<String, Map<String, dynamic>> siteSubtitles(SourceRef source) {
  final site = '${source.name} ${Uri.tryParse(source.site ?? '')?.host ?? ''}'.toLowerCase();
  if (!site.contains('missav')) return const {};
  Map<String, dynamic> only(String l) => {
        // Its Popular and Latest lists can't be filtered, but the subtitled list can be sorted the same ways.
        'paths': {'en/today-hot': 'en/$l-subtitle?sort=today_views', 'en/new': 'en/$l-subtitle?sort=published_at'},
        'query': {'filters': '$l-subtitle'},
        'search': {'filter': "'has_${l}_subtitle'"},
      };
  return {'English': only('english'), 'Chinese': only('chinese')};
}

/// Sets the source's own sorting to its most popular or newest first. False when it has none.
bool sortFilters(List<SourceFilter> filters, {required bool popular}) {
  final sorts = RegExp(r'sort|order', caseSensitive: false);
  final wanted = popular
      ? [RegExp(r'popular|trending|\bhot\b', caseSensitive: false), RegExp(r'view|watched', caseSensitive: false)]
      : [RegExp(r'latest|newest|recent', caseSensitive: false), RegExp(r'\bnew\b|updated?|added|released?|\bdate\b', caseSensitive: false)];
  for (final f in filters) {
    if (f.type != FilterType.sort && !(f.type == FilterType.select && sorts.hasMatch(f.name))) continue;
    for (final w in wanted) {
      final i = f.options.indexWhere(w.hasMatch);
      if (i < 0) continue;
      f.index = i;
      f.ascending = false;
      return true;
    }
  }
  return false;
}

/// A choice in a source's own filters that asks its site for subtitled videos.
class SubtitleOption {
  const SubtitleOption(this.language, this.filter, {this.child, this.option});
  final String language;

  /// Where it is: the filter, then the box inside it or the option to pick.
  final int filter;
  final int? child, option;

  void turnOn(List<SourceFilter> filters) {
    final f = filters[filter];
    if (option != null) {
      f.index = option!;
      return;
    }
    final box = child == null ? f : f.children[child!];
    if (box.type == FilterType.tri) box.index = Tri.include;
    if (box.type == FilterType.check) box.checked = true;
  }

  /// Puts back what the source starts with.
  void turnOff(List<SourceFilter> filters, List<SourceFilter> defaults) {
    if (child == null) {
      filters[filter].copyStateFrom(defaults[filter]);
    } else {
      filters[filter].children[child!].copyStateFrom(defaults[filter].children[child!]);
    }
  }

  bool isOn(List<SourceFilter> filters) {
    if (filter >= filters.length) return false;
    final f = filters[filter];
    if (option != null) return f.index == option;
    final box = child == null ? f : f.children[child!];
    return box.type == FilterType.tri ? box.index == Tri.include : box.checked;
  }
}

/// The subtitle choices among a source's filters, one for each language.
List<SubtitleOption> subtitleOptions(List<SourceFilter> filters) {
  final out = <String, SubtitleOption>{};
  final about = RegExp(r'\bsub(s|bed|titles?|titled)?\b|字幕', caseSensitive: false);
  final topics = RegExp(r'genre|tag|categor|theme', caseSensitive: false);
  final yes = RegExp(r'^(yes|with|only|available|has)\b', caseSensitive: false);
  final alone = RegExp(r'^\W*(soft|hard)?subs?\W*$', caseSensitive: false);

  String? language(String name, String parent) {
    final named = subtitlesNamed(name);
    if (named.isNotEmpty) return named.first;
    if (alone.hasMatch(name) && !topics.hasMatch(parent)) return anySubs;
    if (!about.hasMatch(parent)) return null;
    if (yes.hasMatch(name.trim())) return anySubs;
    for (final l in _names.entries) {
      if (l.value.hasMatch(name.trim())) return l.key;
    }
    return null;
  }

  bool box(SourceFilter f) => f.type == FilterType.check || f.type == FilterType.tri;
  for (var i = 0; i < filters.length; i++) {
    final f = filters[i];
    void add(String name, String parent, {int? child, int? option}) {
      final l = language(name, parent);
      if (l != null) out.putIfAbsent(l, () => SubtitleOption(l, i, child: child, option: option));
    }

    if (box(f)) add(f.name, '');
    if (f.type == FilterType.group) {
      for (var c = 0; c < f.children.length; c++) {
        if (box(f.children[c])) add(f.children[c].name, f.name, child: c);
      }
    }
    if (f.type == FilterType.select) {
      for (var o = 0; o < f.options.length; o++) {
        add(f.options[o], f.name, option: o);
      }
    }
  }
  return out.values.toList();
}
