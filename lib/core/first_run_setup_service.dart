import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;

import '../addons/stremio_addon_service.dart';
import '../downloads/site_rules.dart';
import 'backup.dart';
import 'store.dart';

/// The bundled starter setup: repositories, addons, news sources, site rules and
/// a few settings, applied the first time Ink opens so there's nothing to set up.
///
/// The file uses the same shape as a backup (`repos`, `addons`, `feeds`) plus
/// `siteRules` and `settings`. Every part is optional; a missing, empty or broken
/// file just means Ink starts with nothing added.
class FirstRunSetup {
  FirstRunSetup({
    required this.store,
    required this.settings,
    required this.backups,
    required this.addons,
    required Future<void> Function() syncRepositories,
    Future<String?> Function()? loadAsset,
  })  : _sync = syncRepositories,
        _loadAsset = loadAsset ?? _bundled;

  final Store store;
  final Settings settings;
  final Backups backups;
  final StremioAddonService addons;
  final Future<void> Function() _sync;
  final Future<String?> Function() _loadAsset;

  static const asset = 'assets/default_setup.json';
  static const doneKey = 'hasInitializedDefaults';

  /// Settings the file may set: Web ad blocking and the network options.
  static const settingKeys = {'adBlock', 'adBlockRecommended', 'adBlockAdult', 'adBlockLists', 'adBlockDomains', 'dns', 'splitTls'};
  static const _dnsChoices = {'system', 'cloudflare', 'google'};

  static Future<String?> _bundled() async {
    try {
      return await rootBundle.loadString(asset);
    } catch (_) {
      return null; // Not bundled.
    }
  }

  /// The setup in [text], or null when it's missing, empty or not a JSON object.
  static Map<String, dynamic>? parse(String? text) {
    if (text == null || text.trim().isEmpty) return null;
    try {
      final j = jsonDecode(text);
      return j is Map && j.isNotEmpty ? Map<String, dynamic>.from(j) : null;
    } catch (e) {
      debugPrint('FirstRunSetup: $asset is not valid JSON ($e)');
      return null;
    }
  }

  Future<Map<String, dynamic>?> load() async => parse(await _loadAsset());

  /// Applies the setup once, on a fresh install. An install that already has
  /// settings or titles is only marked as done, so nothing of yours changes.
  /// Never throws: a problem here must not stop Ink from starting.
  Future<void> runIfNeeded({required bool freshInstall}) async {
    try {
      if (await store.readJson(doneKey) == true) return;
      if (freshInstall) {
        final j = await load();
        if (j != null) apply(j, withSettings: true);
      }
      await store.writeNow(doneKey, true);
    } catch (e) {
      debugPrint('FirstRunSetup: $e');
    }
  }

  /// Re-applies the bundled sources (Settings → Your data). Your library,
  /// progress and settings stay as they are. Returns what was found, or null
  /// when there's no bundled setup.
  Future<DefaultSetupResult?> restoreSources() async {
    final j = await load();
    if (j == null) return null;
    return apply(j, withSettings: false);
  }

  /// Merges [j] in, then checks addons and fetches repository indexes in the background.
  DefaultSetupResult apply(Map<String, dynamic> j, {required bool withSettings}) {
    // Addons may be listed as manifest addresses or as saved manifests (as in a backup).
    final rawAddons = j['addons'] is List ? j['addons'] as List : const [];
    final addonUrls = [for (final a in rawAddons) if (a is String && a.trim().isNotEmpty) a.trim()];
    final stored = [for (final a in rawAddons) if (a is Map) a];
    final feeds = [
      for (final f in (j['feeds'] is List ? j['feeds'] as List : const []))
        if (f is String && f.trim().isNotEmpty) {'url': f.trim()} else if (f is Map && f['url'] is String) f,
    ];
    final repos = backups.restoreSources({
      if (j['repos'] is Map) 'repos': j['repos'],
      'addons': stored,
      'feeds': feeds,
    });
    final rules = applySiteRules(settings, j['siteRules']);
    if (withSettings && j['settings'] is Map) applySettings(settings, Map<String, dynamic>.from(j['settings'] as Map));
    if (feeds.isNotEmpty) unawaited(store.writeNow('news-seeded', true)); // The file chose the news sources.

    unawaited(_background([
      ...addonUrls,
      for (final a in stored)
        if (a['baseUrl'] is String) a['baseUrl'] as String,
    ]));
    return DefaultSetupResult(repositories: repos, addons: addonUrls.length + stored.length, feeds: feeds.length, siteRules: rules);
  }

  /// Fetches each addon's manifest (installing or refreshing it when it answers)
  /// and the repository indexes, so Browse and Movies & TV fill in right away.
  Future<void> _background(List<String> addonUrls) async {
    await Future.wait([
      for (final u in addonUrls)
        addons.fetchManifest(u).then(addons.install).catchError((Object e) => debugPrint('FirstRunSetup: addon $u: $e')),
      _sync().catchError((Object e) => debugPrint('FirstRunSetup: repositories: $e')),
    ]);
  }

  /// Adds rules for sites that have none yet. Returns how many were added.
  static int applySiteRules(Settings s, Object? raw) {
    if (raw is! List) return 0;
    final add = <SiteRule>[];
    for (final r in raw) {
      if (r is! Map || r['host'] is! String) continue;
      final host = SiteRule.hostOf(r['host'] as String);
      if (host == null || s.siteRules.any((e) => e.host == host) || add.any((e) => e.host == host)) continue;
      final rule = SiteRule(host: host, referer: r['referer'] as String?, userAgent: r['userAgent'] as String?);
      if (!rule.isEmpty) add.add(rule);
    }
    if (add.isNotEmpty) s.update((s) => s.siteRules = [...s.siteRules, ...add]);
    return add.length;
  }

  /// Sets the allowed keys ([settingKeys]); values of the wrong type are skipped.
  static void applySettings(Settings s, Map<String, dynamic> m) {
    List<String> strings(Object? v) => [for (final x in (v as List)) if (x is String && x.trim().isNotEmpty) x.trim()];
    s.update((s) {
      if (m['adBlock'] is bool) s.adBlock = m['adBlock'] as bool;
      if (m['adBlockRecommended'] is bool) s.adBlockRecommended = m['adBlockRecommended'] as bool;
      if (m['adBlockAdult'] is bool) s.adBlockAdult = m['adBlockAdult'] as bool;
      if (m['adBlockLists'] is List) s.adBlockLists = {...s.adBlockLists, ...strings(m['adBlockLists'])}.toList();
      if (m['adBlockDomains'] is List) s.adBlockDomains = {...s.adBlockDomains, ...strings(m['adBlockDomains'])};
      if (_dnsChoices.contains(m['dns'])) s.dns = m['dns'] as String;
      if (m['splitTls'] is bool) s.splitTls = m['splitTls'] as bool;
    });
  }
}

class DefaultSetupResult {
  const DefaultSetupResult({required this.repositories, required this.addons, required this.feeds, required this.siteRules});
  final int repositories, addons, feeds, siteRules;
  bool get isEmpty => repositories + addons + feeds + siteRules == 0;
}
