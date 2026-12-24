import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ink/core/store.dart';
import 'package:ink/ln/ln_plugins.dart';
import 'package:ink/ln/ln_runtime.dart';
import 'package:ink/platform/platform.dart';

/// The JavaScript engine novel extensions run in: the same library the app ships.
/// Set INK_LIVE=1 to also install and read from a real plugin.
class _Kv implements KvBackend {
  final m = <String, String>{};
  @override
  String? get location => null;
  @override
  Future<String?> read(String name) async => m[name];
  @override
  Future<void> write(String name, String content) async => m[name] = content;
  @override
  Future<void> delete(String name) async => m.remove(name);
  @override
  Future<List<String>> list(String prefix) async => [];
}

/// Answers every request with [body].
class _Http extends InkHttpClient {
  _Http(this.body);
  final String body;
  @override
  Future<InkResponse> send(InkRequest r) async => InkResponse(
      status: 200, statusText: 'OK', url: r.url, headers: const {'content-type': 'text/html'}, bytes: utf8.encode(body));
}

const _plugin = '''
var cheerio = require('cheerio'), fetchApi = require('@libs/fetch').fetchApi;
exports.default = {
  id: 'test', name: 'Test', version: '1.0.0', site: 'https://example.com/',
  popularNovels: async function (page) {
    var \$ = cheerio.load(await (await fetchApi('https://example.com/' + page)).text());
    return \$('a').map(function (i, e) { return { name: \$(e).text(), path: \$(e).attr('href') }; }).get();
  },
  parseNovel: async function () {}, parseChapter: async function () {}, searchNovels: async function () { return []; },
};
''';

bool _load() {
  final config = File('.dart_tool/package_config.json');
  final root = (jsonDecode(config.readAsStringSync())['packages'] as List).firstWhere((p) => p['name'] == 'flutter_js')['rootUri'] as String;
  try {
    // flutter_js opens it by name, which finds the copy already loaded.
    if (Platform.isWindows) DynamicLibrary.open(Uri.parse('$root/windows/shared/quickjs_c_bridge.dll').toFilePath());
    if (Platform.isLinux) return Platform.environment['LIBQUICKJSC_TEST_PATH'] != null;
    return Platform.isWindows;
  } catch (_) {
    return false;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final skip = _load() ? null : 'the JavaScript library isn’t here';

  test('a plugin loads, fetches and returns novels', () async {
    final rt = LnRuntime(_Http('<a href="/one">One</a><a href="/two">Two</a>'), Store(_Kv()));
    await rt.load('test', _plugin);
    final r = await rt.call('test', 'popularNovels', [1]) as List;
    expect([for (final n in r) '${n['name']} ${n['path']}'], ['One /one', 'Two /two']);
  }, skip: skip);

  test('runaway recursion is an error, not a crash', () {
    final e = createJsEngine();
    expect(() => e.eval('(function f(n) { return f(n + 1) + 1; })(0)'), throwsA(isA<JsEngineException>()));
    expect(e.eval('(function f(n) { return n ? f(n - 1) + 1 : 0; })(100)'), '100');
  }, skip: skip);

  test('real plugins work', () async {
    final http = createHttp();
    final plugins = LnPlugins(http, Store(_Kv()), LnRuntime(http, Store(_Kv())));
    final all = await plugins.fetchRepo('https://raw.githubusercontent.com/LNReader/lnreader-plugins/plugins/v3.0.0/.dist/plugins.min.json');
    final report = <String>[];
    var worked = 0;
    await Future.wait([
      for (final id in (Platform.environment['INK_LN'] ?? '').split(',').where((x) => x.isNotEmpty).followedBy(Platform.environment['INK_LN'] == null ? [for (final x in all.where((x) => x.lang == 'English').take(30)) x.id.toLowerCase()] : const []))
        () async {
          final l = all.where((x) => x.id.toLowerCase() == id).firstOrNull;
          if (l == null) return report.add('$id: not in the repository');
          var step = 'install';
          try {
            await plugins.install(l);
            final s = await plugins.source(l.id);
            step = 'list';
            final list = await s.popular(1).timeout(const Duration(seconds: 20));
            step = 'details';
            final (d, units) = await s.details(list.entries.first).timeout(const Duration(seconds: 20));
            step = 'chapter';
            final text = await s.chapter(units.first).timeout(const Duration(seconds: 20));
            report.add('$id: ${list.entries.length} novels, "${d.title}" ${units.length} chapters, ${text.length} characters');
            worked++;
          } catch (e) {
            report.add('$id: $step: $e');
          }
        }(),
    ]);
    printOnFailure(report.join('\n'));
    // ignore: avoid_print
    print(report.join('\n'));
    expect(worked, greaterThan(0));
  }, skip: Platform.environment['INK_LIVE'] == '1' ? skip : 'set INK_LIVE=1', timeout: const Timeout(Duration(minutes: 2)));
}
