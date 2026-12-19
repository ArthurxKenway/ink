import '../core/models.dart';
import '../platform/platform.dart';
import 'aniyomi.dart';

/// `type` the bridge routes Cloudstream installs by (the ink-cloudstream add-on's id).
const kCloudstreamType = 'cloudstream';

/// Prefix of a Cloudstream plugin's id, so it can't clash with an Aniyomi package name.
const kCloudstreamPrefix = 'cs3:';

/// Reads a Cloudstream repository the user added: a `repo.json` (with `pluginLists`), or
/// a plugin list (`plugins.json`) directly. Lists that fail are reported with the others kept.
Future<List<ExtensionListing>> fetchCloudstreamRepo(InkHttpClient http, String repoUrl) async {
  final json = (await http.get(repoUrl)).json();
  if (json is List) return parseCloudstreamPlugins(repoUrl, json);
  if (json is! Map || json['pluginLists'] is! List) {
    throw InkException('Not a Cloudstream repository', hint: 'Expected a repo.json with pluginLists, or a plugins.json list: $repoUrl');
  }
  final base = Uri.parse(repoUrl);
  final out = <ExtensionListing>[];
  final errors = <String>[];
  for (final l in (json['pluginLists'] as List).whereType<String>()) {
    final url = base.resolve(l).toString();
    try {
      out.addAll(parseCloudstreamPlugins(repoUrl, (await http.get(url)).json()));
    } catch (e) {
      errors.add('$url: $e');
    }
  }
  if (out.isEmpty && errors.isNotEmpty) throw InkException(errors.join('\n'));
  return out;
}

/// One Cloudstream plugin list (`plugins.json`) → listings. Plugins marked down (status 0) are left out.
List<ExtensionListing> parseCloudstreamPlugins(String repoUrl, dynamic json) {
  if (json is! List) throw InkException('Not a Cloudstream plugin list', hint: repoUrl);
  return [
    for (final raw in json)
      if (raw is Map && raw['internalName'] is String && raw['url'] is String && raw['status'] != 0)
        ExtensionListing(
          id: '$kCloudstreamPrefix${raw['internalName']}',
          name: (raw['name'] as String?)?.trim().isNotEmpty == true ? raw['name'] as String : raw['internalName'] as String,
          kind: MediaKind.anime,
          lang: aniyomiLangName((raw['language'] as String?) ?? 'all'),
          version: '${raw['version'] ?? 0}',
          downloadUrl: raw['url'] as String,
          repoUrl: repoUrl,
          iconUrl: (raw['iconUrl'] as String?)?.replaceAll('%size%', '128'),
          nsfw: (raw['tvTypes'] as List? ?? const []).contains('NSFW'),
          raw: {...Map<String, dynamic>.from(raw), 'type': kCloudstreamType},
        ),
  ];
}

bool isCloudstreamListing(ExtensionListing l) => l.raw['type'] == kCloudstreamType;
