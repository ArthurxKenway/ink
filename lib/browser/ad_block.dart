import 'package:flutter/foundation.dart';

import '../core/models.dart';
import '../core/services.dart';

/// Blocks the Web tab's requests to ad and tracker sites. Ink's unblocking
/// proxy asks [blocks] for every connection, so this works on whole sites
/// (domains and their subdomains), not on parts of a page.
class AdBlocker extends ChangeNotifier {
  AdBlocker._();
  static final instance = AdBlocker._();

  /// Well-known ad, pop-up and tracking networks.
  static const builtIn = {
    'doubleclick.net', 'googlesyndication.com', 'googleadservices.com', 'adservice.google.com', 'googletagservices.com', //
    'google-analytics.com', 'googletagmanager.com', 'adnxs.com', 'adsrvr.org', 'amazon-adsystem.com', 'criteo.com', 'criteo.net',
    'taboola.com', 'outbrain.com', 'pubmatic.com', 'rubiconproject.com', 'openx.net', 'casalemedia.com', 'moatads.com',
    'scorecardresearch.com', 'quantserve.com', 'adform.net', 'smartadserver.com', 'bidswitch.net', '33across.com', 'sharethrough.com',
    'teads.tv', 'yieldmo.com', 'media.net', 'revcontent.com', 'mgid.com', 'zedo.com', 'serving-sys.com', 'doubleverify.com',
    'adsafeprotected.com', 'advertising.com', 'ads.yahoo.com', 'adcolony.com', 'popads.net', 'popcash.net', 'propellerads.com',
    'exoclick.com', 'juicyads.com', 'adsterra.com', 'hilltopads.net', 'onclickads.net', 'adcash.com', 'trafficjunky.net',
    'trafficstars.com', 'clickadu.com', 'a-ads.com', 'adskeeper.com', 'hotjar.com', 'facebook.net', 'ads-twitter.com', 'adroll.com',
    'zemanta.com', 'yandexadexchange.net', 'an.yandex.ru', 'mc.yandex.ru',
    // Pop-under, redirect and adult ad networks.
    'exosrv.com', 'realsrv.com', 'magsrv.com', 'exdynsrv.com', 'exoclick.net', 'trafficjunky.com', 'tsyndicate.com', 'plugrush.com',
    'ero-advertising.com', 'trafficfactory.biz', 'adxxx.com', 'juicyads.me', 'twinrdsrv.com', 'adspyglass.com', 'crakrevenue.com',
    'traffichaus.com', 'trafficforce.com', 'admaven.com', 'ad-maven.com', 'popmyads.com', 'popunder.net', 'poponclick.com',
    'popadscdn.net', 'adsterra.network', 'adsterratech.com', 'highperformanceformat.com', 'highperformancecpmgate.com',
    'profitablegatecpm.com', 'effectivecpmgate.com', 'propellerclick.com', 'propu.sh', 'onclickalgo.com', 'onclkds.com',
    'clickaine.com', 'adtng.com', 'adnium.com', 'mobiprotect.net', 'pemsrv.com', 'xlivrdr.com', 'awempire.com', 'dditscdn.com',
    'hornyspots.com', 'adultforce.com', 'reporo.net', 'adk2.co', 'monetag.com', 'galaksion.com', 'richpush.co', 'pushame.com',
    'evadav.com', 'bidvertiser.com', 'infolinks.com', 'adversal.com',
  };

  /// Well-known public block lists, used unless you turn them off in Settings.
  static const recommendedLists = [
    'https://adguardteam.github.io/AdGuardSDNSFilter/Filters/filter.txt',
    'https://raw.githubusercontent.com/StevenBlack/hosts/master/hosts',
  ];

  /// Blocks adult sites as well (they are where many pop-up ads lead).
  static const adultList = 'https://raw.githubusercontent.com/StevenBlack/hosts/master/alternates/porn-only/hosts';

  /// Every list in use now.
  static List<String> get activeLists => [
        if (App.settings.adBlockRecommended) ...recommendedLists,
        if (App.settings.adBlockAdult) adultList,
        ...App.settings.adBlockLists,
      ];

  bool get enabled => App.settings.adBlock;

  Set<String> _fromLists = {}, _allowed = {};
  DateTime? updatedAt;
  List<String> _fetched = const [];

  /// Domains from your block lists.
  int get listDomains => _fromLists.length;

  /// Requests blocked since Ink started.
  int blocked = 0;

  /// Whether a connection to [host] should be refused.
  bool blocks(String host) {
    if (!enabled) return false;
    var h = host.toLowerCase();
    if (h.endsWith('.')) h = h.substring(0, h.length - 1);
    final extra = App.settings.adBlockDomains;
    while (true) {
      // The most specific rule wins: a list can allow one subdomain of a blocked site.
      if (extra.contains(h)) return true;
      if (_allowed.contains(h)) return false;
      if (builtIn.contains(h) || _fromLists.contains(h)) return true;
      final dot = h.indexOf('.');
      if (dot < 0 || h.indexOf('.', dot + 1) < 0) return false;
      h = h.substring(dot + 1);
    }
  }

  void countBlocked() {
    blocked++;
    // Many blocks can arrive at once; one repaint is enough.
    if (!_notifyQueued) {
      _notifyQueued = true;
      Future<void>.delayed(const Duration(milliseconds: 500), () {
        _notifyQueued = false;
        notifyListeners();
      });
    }
  }

  bool _notifyQueued = false;

  /// Reads the lists downloaded last time, and fetches them again when they're
  /// a week old or the choice of lists changed.
  Future<void> load() async {
    final j = await App.store.readJson('adblock-lists');
    if (j is List) _fromLists = {for (final d in j) if (d is String) d};
    if (j is Map) {
      _fromLists = {for (final d in (j['block'] as List? ?? const [])) if (d is String) d};
      _allowed = {for (final d in (j['allow'] as List? ?? const [])) if (d is String) d};
      updatedAt = DateTime.tryParse('${j['at']}');
      _fetched = [for (final u in (j['lists'] as List? ?? const [])) if (u is String) u];
    }
    notifyListeners();
    App.settings.addListener(_maybeUpdate);
    _maybeUpdate();
  }

  bool _updating = false;
  bool get updating => _updating;

  void _maybeUpdate() {
    if (_updating || !enabled) return;
    final stale = updatedAt == null || DateTime.now().difference(updatedAt!) > const Duration(days: 7);
    if (stale || !listEquals(_fetched, activeLists)) update().catchError((_) => 0);
  }

  /// Fetches every list in Settings again. Returns how many domains they hold.
  Future<int> update() async {
    final lists = activeLists;
    _updating = true;
    notifyListeners();
    final all = <String>{}, allow = <String>{};
    final failed = <String>[];
    try {
      for (final url in lists) {
        try {
          final r = await App.http.get(url).timeout(const Duration(seconds: 60));
          if (!r.ok) throw InkException('HTTP ${r.status}');
          final text = r.decode();
          all.addAll(parseBlockList(text));
          allow.addAll(parseAllowList(text));
        } catch (_) {
          failed.add(url);
        }
      }
    } finally {
      _updating = false;
    }
    // Keep what we had when nothing could be downloaded.
    if (failed.length == lists.length && lists.isNotEmpty) {
      notifyListeners();
      throw InkException('Couldn’t download the block lists. Check your connection.');
    }
    _fromLists = all;
    _allowed = allow;
    _fetched = lists;
    updatedAt = DateTime.now();
    App.store.writeLater('adblock-lists', () => {'at': updatedAt!.toIso8601String(), 'lists': _fetched, 'block': _fromLists.toList(), 'allow': _allowed.toList()});
    notifyListeners();
    if (failed.isNotEmpty) throw InkException('Couldn’t download ${failed.length == 1 ? failed.first : '${failed.length} lists'}.');
    return all.length;
  }
}

/// The sites a list makes exceptions for (`@@||cdn.example^`).
Set<String> parseAllowList(String text) => {
      for (final m in RegExp(r'^@@\|\|([a-z0-9.-]+)\^(\$important)?\s*$', multiLine: true).allMatches(text.toLowerCase())) m.group(1)!,
    };

/// The domains in a block list: hosts files (`0.0.0.0 ads.example`), plain
/// domain lists, and the simple `||ads.example^` rules of adblock lists.
/// Rules that block only parts of a page are skipped.
Set<String> parseBlockList(String text) {
  final out = <String>{};
  final domain = RegExp(r'^[a-z0-9]([a-z0-9-]*[a-z0-9])?(\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)+$');
  for (var line in text.split(RegExp(r'\r?\n'))) {
    line = line.trim().toLowerCase();
    if (line.isEmpty || line.startsWith('#') || line.startsWith('!') || line.startsWith('[')) continue;
    // Rules that hide parts of a page (site##.ad, site#@#…, site#?#…) aren't site blocks.
    if (RegExp(r'#[@?$%]?#').hasMatch(line)) continue;
    final note = line.indexOf(RegExp(r'\s#'));
    if (note > 0) line = line.substring(0, note).trim();
    String? d;
    if (line.startsWith('||')) {
      final m = RegExp(r'^\|\|([a-z0-9.-]+)\^(\$(.*))?$').firstMatch(line);
      // Rules limited to some pages or kinds of request aren't whole-site blocks.
      final mods = m?.group(3) ?? '';
      if (m != null && mods.split(',').every((x) => const {'', 'third-party', '3p', 'important', 'all', 'document', 'popup'}.contains(x))) d = m.group(1);
    } else {
      final parts = line.split(RegExp(r'\s+'));
      if (parts.length == 2 && RegExp(r'^(0\.0\.0\.0|127\.0\.0\.1|::1?|::)$').hasMatch(parts[0])) {
        d = parts[1];
      } else if (parts.length == 1) {
        d = parts[0];
      }
    }
    if (d != null && domain.hasMatch(d) && d != 'localhost' && d != 'localhost.localdomain') out.add(d);
  }
  return out;
}

/// Runs in every page and frame while ad blocking is on: hides common ad boxes
/// and notes which link you last clicked, so a window a page opens on your click
/// can be told apart from a pop-under.
const adBlockPageScript = r'''
(() => {
  if (window.__inkAdBlock) return;
  window.__inkAdBlock = true;
  const note = (e) => {
    const a = e.target && e.target.closest ? e.target.closest('a[href]') : null;
    window.__inkLink = a ? a.href : '';
    window.__inkClickAt = Date.now();
  };
  for (const t of ['pointerdown', 'click', 'auxclick']) addEventListener(t, note, true);
  const css = `
    ins.adsbygoogle, .adsbygoogle, [id^="google_ads_"], [id^="div-gpt-ad"], iframe[id^="google_ads_iframe"],
    div[data-ad-slot], div[data-ad-unit], div[data-adzone], [aria-label="Advertisement"], [aria-label="Ads"],
    .ad-banner, .ad-container, .ad-wrapper, .ad-slot, .adsbox, .advertisement, .advert, .banner-ad, .sponsored-ad,
    .adsbyvli, [id*="ScriptRoot"], [id^="exo_"], [class^="exo-"], [id^="ts_ad_"], [class*="popunder"],
    iframe[src*="exoclick"], iframe[src*="exosrv"], iframe[src*="juicyads"], iframe[src*="trafficjunky"], iframe[src*="adsterra"],
    iframe[src*="/ads/"], iframe[src*="doubleclick"], iframe[data-src*="exosrv"], a[href*="exoclick.com"], a[href*="juicyads"]
    { display: none !important; visibility: hidden !important; }`;
  const add = () => {
    const s = document.createElement('style');
    s.id = '__ink_adblock';
    s.textContent = css;
    (document.head || document.documentElement).appendChild(s);
  };
  if (document.documentElement) add(); else document.addEventListener('DOMContentLoaded', add);
})();
''';

/// Whether a window the page opened on a click goes where you clicked: the
/// link's address, clicked within the last few seconds.
bool openedByYourClick(String url, Object? lastClick) {
  if (lastClick is! List || lastClick.length < 2) return false;
  final href = '${lastClick[0]}', age = lastClick[1];
  if (href.isEmpty || age is! num || age < 0 || age > 3000) return false;
  String norm(String u) => u.split('#').first.replaceFirst(RegExp(r'/$'), '');
  return norm(href) == norm(url);
}
