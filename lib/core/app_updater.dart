import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'app_update_host.dart';
import 'store.dart';

/// Where updates come from: the GitHub repository ("owner/name") the release
/// workflow built this copy from. Empty in builds made by hand, which then never
/// look for updates.
const updateRepo = String.fromEnvironment('INK_UPDATE_REPO');

/// The GitHub API. Only tests point it somewhere else.
const updateApi = String.fromEnvironment('INK_UPDATE_API', defaultValue: 'https://api.github.com');

/// The version the release workflow stamped into this build, if any.
const builtVersion = String.fromEnvironment('INK_VERSION');

/// Compares "1.2.10" with "v1.2.9" and the like: numbers part by part, so 10 > 9.
/// Anything after a "-" or "+" is ignored.
int compareVersions(String a, String b) {
  List<int> parts(String v) {
    var s = v.trim();
    if (s.startsWith('v') || s.startsWith('V')) s = s.substring(1);
    s = s.split(RegExp(r'[-+]')).first;
    return s.split('.').map((x) => int.tryParse(x) ?? 0).toList();
  }

  final x = parts(a), y = parts(b);
  for (var i = 0; i < x.length || i < y.length; i++) {
    final d = (i < x.length ? x[i] : 0) - (i < y.length ? y[i] : 0);
    if (d != 0) return d.sign;
  }
  return 0;
}

/// A published release, reduced to what the updater needs.
class ReleaseInfo {
  const ReleaseInfo({
    required this.version,
    required this.assetName,
    required this.assetUrl,
    required this.size,
    this.sha256,
    this.sha256Url,
    this.notes = '',
    this.pageUrl,
  });
  final String version;
  final String assetName;
  final String assetUrl;
  final int size;

  /// The installer's SHA-256, from GitHub's own record of the upload.
  final String? sha256;

  /// Or an "InkSetup-x.y.z.exe.sha256" file next to it, when GitHub's record is missing.
  final String? sha256Url;
  final String notes;
  final String? pageUrl;
}

/// Which of a release's files this copy of Ink updates from.
enum UpdateKind {
  windows(r'^InkSetup-[\w.\-]+\.exe$'),
  linux(r'^Ink-[\w.\-]+-linux-x64\.tar\.gz$'),
  android(r'^Ink-[\w.\-]+-android-arm64\.apk$');

  const UpdateKind(this._file);
  final String _file;
  bool matches(String name) => RegExp(_file, caseSensitive: false).hasMatch(name);
}

/// HTTPS only; plain HTTP just to this computer, for tests.
bool _safe(String url) => url.startsWith('https://') || url.startsWith('http://127.0.0.1:');

/// Reads one release from the GitHub API. Null for drafts, pre-releases and
/// releases without a file for [kind].
ReleaseInfo? parseRelease(Object? json, {UpdateKind kind = UpdateKind.windows}) {
  if (json is! Map) return null;
  if (json['draft'] == true || json['prerelease'] == true) return null;
  final tag = json['tag_name'];
  if (tag is! String || tag.isEmpty) return null;
  final assets = (json['assets'] as List? ?? const []).whereType<Map>().toList();
  final exe = assets.where((a) => kind.matches('${a['name']}')).firstOrNull;
  if (exe == null) return null;
  final url = exe['browser_download_url'];
  if (url is! String || !_safe(url)) return null;
  String? sha;
  final digest = exe['digest'];
  if (digest is String && digest.startsWith('sha256:')) sha = digest.substring(7).toLowerCase();
  final sumFile = assets.where((a) => '${a['name']}'.toLowerCase() == '${exe['name']}.sha256'.toLowerCase()).firstOrNull;
  final sumUrl = sumFile?['browser_download_url'];
  return ReleaseInfo(
    version: tag.startsWith('v') || tag.startsWith('V') ? tag.substring(1) : tag,
    assetName: '${exe['name']}',
    assetUrl: url,
    size: (exe['size'] as num?)?.toInt() ?? 0,
    sha256: sha,
    sha256Url: sumUrl is String && _safe(sumUrl) ? sumUrl : null,
    notes: (json['body'] as String?)?.trim() ?? '',
    pageUrl: json['html_url'] as String?,
  );
}

/// The first hex SHA-256 in a ".sha256" file (the hash, then maybe the file name).
String? parseShaFile(String text) => RegExp(r'\b[0-9a-fA-F]{64}\b').firstMatch(text)?.group(0)?.toLowerCase();

enum UpdateState {
  /// This copy can't update itself: not installed with the installer, or built by hand.
  off,
  idle,
  checking,
  upToDate,
  downloading,

  /// Downloaded and checked; it installs when Ink restarts or closes.
  ready,
  installing,
  failed,
}

/// Looks for new releases on GitHub, downloads the update in the background
/// and installs it when Ink closes (or right away, from "Restart to update").
class AppUpdater extends ChangeNotifier {
  AppUpdater({required this.host, required this.settings, this.repo = updateRepo, this.api = updateApi});
  final AppUpdateHost host;
  final Settings settings;
  final String repo;
  final String api;

  UpdateState state = UpdateState.idle;
  double progress = 0;
  ReleaseInfo? release;
  String? error;
  DateTime? lastChecked;
  String? _file;
  Timer? _timer;

  bool get _android => host.kind == UpdateKind.android;

  static const checkEvery = Duration(hours: 4);

  /// The version running now.
  String get currentVersion => builtVersion.isNotEmpty ? builtVersion : (host.installedVersion ?? 'dev');

  bool get supported => repo.isNotEmpty && host.installDir != null;

  /// Starts the background checks. Does nothing in copies that can't update.
  void start() {
    if (!supported) {
      state = UpdateState.off;
      return;
    }
    unawaited(host.cleanOld(currentVersion));
    _timer?.cancel();
    Timer(const Duration(seconds: 20), () => check());
    _timer = Timer.periodic(checkEvery, (_) => check());
  }

  /// Asks GitHub for the latest release and, if it's newer, downloads it.
  Future<void> check() async {
    if (!supported) return;
    if (state == UpdateState.checking || state == UpdateState.downloading || state == UpdateState.installing) return;
    if (state == UpdateState.ready) return;
    state = UpdateState.checking;
    error = null;
    notifyListeners();
    try {
      final text = await host.getText(Uri.parse('$api/repos/$repo/releases/latest'));
      lastChecked = DateTime.now();
      final r = parseRelease(jsonDecode(text), kind: host.kind);
      if (r == null || compareVersions(r.version, currentVersion) <= 0) {
        state = UpdateState.upToDate;
        notifyListeners();
        return;
      }
      release = r;
      // On mobile data it waits for you too: it's a big download.
      if (!settings.autoUpdate || (_android && await host.metered())) {
        // Found, but downloading waits for the button.
        state = UpdateState.idle;
        notifyListeners();
        return;
      }
      await download();
    } catch (e) {
      state = UpdateState.failed;
      error = _plain(e);
      notifyListeners();
    }
  }

  /// Downloads [release] and checks it against its SHA-256.
  Future<void> download() async {
    final r = release;
    if (r == null || state == UpdateState.downloading) return;
    state = UpdateState.downloading;
    progress = 0;
    error = null;
    notifyListeners();
    try {
      var want = r.sha256;
      if (want == null && r.sha256Url != null) want = parseShaFile(await host.getText(Uri.parse(r.sha256Url!)));
      if (want == null) throw const UpdateError('The release has no checksum, so Ink won’t install it.');
      final file = await host.download(Uri.parse(r.assetUrl), r.assetName, want, (got, total) {
        final t = total > 0 ? total : r.size;
        if (t > 0) progress = (got / t).clamp(0.0, 1.0);
        notifyListeners();
      });
      _file = file;
      state = UpdateState.ready;
      progress = 1;
      notifyListeners();
    } catch (e) {
      state = UpdateState.failed;
      error = _plain(e);
      notifyListeners();
    }
  }

  /// Closes Ink, installs the update with its progress window, and opens Ink again.
  /// [close] closes the window the normal way, so Ink saves everything first.
  Future<bool> installNow(Future<void> Function() close) async {
    final f = _file, dir = host.installDir;
    if (state != UpdateState.ready || f == null || dir == null) return false;
    state = UpdateState.installing;
    notifyListeners();
    try {
      await host.runInstaller(f, dir, silent: false, relaunch: true);
    } catch (e) {
      // On Android the update is still here: you may only have to allow it.
      state = _android ? UpdateState.ready : UpdateState.failed;
      error = _plain(e);
      notifyListeners();
      return false;
    }
    if (_android) {
      // Android's installer asks you, then closes Ink itself.
      state = UpdateState.ready;
      error = null;
      notifyListeners();
      return true;
    }
    await close();
    return true;
  }

  /// Android: installs a waiting update while you're not using Ink. Android closes Ink to do
  /// it. Where Android wants to ask you first, nothing happens and the button stays.
  Future<void> installInBackground() async {
    final f = _file, dir = host.installDir;
    if (!_android || state != UpdateState.ready || f == null || dir == null || !settings.autoUpdate) return;
    try {
      await host.runInstaller(f, dir, silent: true, relaunch: false);
    } catch (_) {}
  }

  /// Android refused an update it had started on.
  void installFailed(String message) {
    if (state != UpdateState.ready) return;
    error = message;
    notifyListeners();
  }

  /// Back in Ink after a while away, when the timer didn't run.
  void resumed() {
    final last = lastChecked;
    if (last != null && DateTime.now().difference(last) > checkEvery) unawaited(check());
  }

  /// When Ink closes with an update waiting, it installs quietly in the background.
  Future<void> onExit() async {
    final f = _file, dir = host.installDir;
    if (state != UpdateState.ready || f == null || dir == null || !settings.autoUpdate) return;
    state = UpdateState.installing;
    try {
      await host.runInstaller(f, dir, silent: true, relaunch: false);
    } catch (_) {}
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  static String _plain(Object e) {
    if (e is UpdateError) return e.message;
    final s = '$e';
    if (s.contains('SocketException') || s.contains('Failed host lookup') || s.contains('Proxy failed')) return 'Couldn’t reach GitHub.';
    if (s.contains('HTTP 403') || s.contains('HTTP 429')) return 'GitHub asked Ink to slow down. It tries again later.';
    if (s.contains('HTTP 404')) return 'No release has been published yet.';
    return s.replaceFirst(RegExp(r'^\w*(Exception|Error): ?'), '');
  }
}

class UpdateError implements Exception {
  const UpdateError(this.message);
  final String message;
  @override
  String toString() => message;
}
