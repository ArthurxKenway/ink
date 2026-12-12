/// What the updater needs from the computer. The preview (web) build has none of it.
class AppUpdateHost {
  /// The folder Ink was installed in by its installer; null when it wasn't.
  String? get installDir => null;

  /// The version the installer recorded.
  String? get installedVersion => null;

  Future<String> getText(Uri url) => throw UnsupportedError('updates');

  /// Downloads [url] to a file named [name], checks it against [sha256] and
  /// returns its path.
  Future<String> download(Uri url, String name, String sha256, void Function(int got, int total) onProgress) =>
      throw UnsupportedError('updates');

  Future<void> runInstaller(String file, String dir, {required bool silent, required bool relaunch}) =>
      throw UnsupportedError('updates');

  /// Removes downloaded installers that are no newer than [current].
  Future<void> cleanOld(String current) async {}
}
