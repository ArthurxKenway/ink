import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ink/core/extensions.dart';
import 'package:ink/core/store.dart';
import 'package:ink/ln/ln_plugins.dart';
import 'package:ink/ln/ln_runtime.dart';
import 'package:ink/platform/contracts.dart';

class _MemKv implements KvBackend {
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
  Future<List<String>> list(String prefix) async => m.keys.where((k) => k.startsWith('$prefix/')).toList();
}

/// A bridge that answers /health, /extensions and one source's popular list.
class _FakeBridge extends InkHttpClient {
  final calls = <String>[];
  @override
  Future<InkResponse> send(InkRequest r) async {
    final path = Uri.parse(r.url).path;
    calls.add(path);
    final Object body = switch (path) {
      '/health' => {'version': '0.1.0'},
      '/extensions' => [
          {
            'pkg': 'eu.test.anime',
            'name': 'Test Anime',
            'versionName': '1.0',
            'sources': [
              {'id': '42', 'name': 'Test', 'lang': 'en', 'baseUrl': 'https://anime.test'},
            ],
          }
        ],
      _ => {'animes': [], 'hasNextPage': false},
    };
    return InkResponse(status: 200, url: r.url, headers: const {}, bytes: Uint8List.fromList(utf8.encode(jsonEncode(body))));
  }
}

class _FakeLauncher implements BridgeLauncher {
  int starts = 0, stops = 0;
  @override
  bool get supported => true;
  @override
  Future<Uri> start({required String javaPath, required String jarPath, required String dataDir, required String token, String? dns, bool splitTls = false}) async {
    starts++;
    return Uri.parse('http://127.0.0.1:${40000 + starts}');
  }

  @override
  Future<void> stop() async => stops++;
  @override
  Stream<String> get logs => const Stream.empty();
  @override
  Future<String?> findJava() async => 'java';
  @override
  Future<String?> defaultJar() async => 'ink-bridge.jar';
}

void main() {
  late _MemKv kv;
  late _FakeBridge http;
  late _FakeLauncher launcher;

  Future<Extensions> open() async {
    final store = Store(kv);
    final settings = Settings(store);
    await settings.load();
    final x = Extensions(http, store, settings, LnPlugins(http, store, LnRuntime(http, store)), launcher);
    await x.init();
    return x;
  }

  setUp(() {
    kv = _MemKv();
    http = _FakeBridge();
    launcher = _FakeLauncher();
  });

  test('the bridge does not start with Ink, only when an anime source needs it', () async {
    final x = await open();
    expect(launcher.starts, 0);
    expect(x.bridgeState, BridgeState.stopped);

    await x.startBridge();
    expect(x.sources.map((s) => s.id), ['ani:42']);
    await Future<void>.delayed(const Duration(milliseconds: 500)); // the installed list is saved
    await x.stopBridge();

    // Next launch: the sources are known from last time, and nothing has started.
    final y = await open();
    expect(launcher.starts, 1);
    expect(y.sources.map((s) => s.id), ['ani:42']);

    final src = await y.source('ani:42');
    expect(launcher.starts, 1, reason: 'getting the source alone starts nothing');
    await (src as dynamic).popular(1);
    expect(launcher.starts, 2);
    expect(y.bridgeState, BridgeState.running);
    expect(http.calls.last, '/sources/42/popular');
  });

  test('the bridge stops when unused and starts again on the next request', () async {
    final x = await open();
    await x.startBridge();
    final src = await x.source('ani:42');
    await (src as dynamic).popular(1);
    expect(x.bridgeState, BridgeState.running);

    x.checkIdle();
    expect(x.bridgeState, BridgeState.running, reason: 'used just now');

    x.idleStop = Duration.zero;
    x.checkIdle();
    await Future<void>.delayed(Duration.zero);
    expect(x.bridgeState, BridgeState.stopped);
    expect(launcher.stops, greaterThan(0));

    final before = launcher.starts;
    await (src as dynamic).popular(1);
    expect(launcher.starts, before + 1);
    expect(x.bridgeState, BridgeState.running);
  });

  test('an existing "start with Ink" setting is not carried over', () async {
    kv.m['settings'] = jsonEncode({'autoStartBridge': true});
    await open();
    expect(launcher.starts, 0);
  });
}
