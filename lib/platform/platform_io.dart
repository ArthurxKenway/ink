import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_js/flutter_js.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'android_native.dart';
import 'contracts.dart';

/// Windows, macOS or Linux (not Android or iOS).
final bool isDesktop = Platform.isWindows || Platform.isMacOS || Platform.isLinux;

// ------------------------------------------------------------------ storage

Future<KvBackend> openKv() async {
  final base = await getApplicationSupportDirectory();
  final dir = Directory(p.join(base.path, 'data'));
  await dir.create(recursive: true);
  return _FileKv(dir);
}

class _FileKv implements KvBackend {
  _FileKv(this.dir);
  final Directory dir;

  File _f(String name) => File(p.join(dir.path, '$name.json'));

  @override
  String? get location => dir.path;

  @override
  Future<String?> read(String name) async {
    final f = _f(name);
    return await f.exists() ? f.readAsString() : null;
  }

  @override
  Future<void> write(String name, String content) async {
    final f = _f(name);
    await f.parent.create(recursive: true);
    // Write-then-rename so a crash never leaves a half-written library.
    final tmp = File('${f.path}.tmp');
    await tmp.writeAsString(content, flush: true);
    await tmp.rename(f.path);
  }

  @override
  Future<void> delete(String name) async {
    final f = _f(name);
    if (await f.exists()) await f.delete();
  }

  @override
  Future<List<String>> list(String prefix) async {
    final d = Directory(p.join(dir.path, prefix));
    if (!await d.exists()) return [];
    return d
        .list()
        .where((e) => e is File && e.path.endsWith('.json'))
        .map((e) => '$prefix/${p.basenameWithoutExtension(e.path)}')
        .toList();
  }
}

// ------------------------------------------------------------------ files

Future<String?> saveTextFile(String suggestedName, String content,
    {List<String> extensions = const ['json'], String label = 'Ink backup'}) async {
  if (onAndroid) return await AndroidNative.save(suggestedName, utf8.encode(content)) ? suggestedName : null;
  final loc = await getSaveLocation(
      suggestedName: suggestedName, acceptedTypeGroups: [XTypeGroup(label: label, extensions: extensions)]);
  if (loc == null) return null;
  var path = loc.path;
  if (!extensions.any((e) => path.toLowerCase().endsWith('.$e'))) path = '$path.${extensions.first}';
  await File(path).writeAsString(content, flush: true);
  return path;
}

/// Android knows few file types by their ending (not .torrent, .m3u or .xml.gz), and
/// would grey the others out, so its file picker shows everything.
List<XTypeGroup>? pickTypes(String label, List<String> extensions) => onAndroid ? null : [XTypeGroup(label: label, extensions: extensions)];

/// Whether a saved file can be shown in its folder. Android's file picker doesn't say where it went.
bool get canRevealFiles => !onAndroid;

/// Writes [bytes] to [path], replacing what was there (even if it was read-only).
Future<void> writeFileBytes(String path, Uint8List bytes) async {
  final f = File(path);
  await f.parent.create(recursive: true);
  if (await f.exists()) await f.delete();
  await f.writeAsBytes(bytes, flush: true);
}

Uint8List gunzip(Uint8List b) => Uint8List.fromList(gzip.decode(b));

/// Reads a text file the user picks. Gzipped files (MyAnimeList's .xml.gz) are unpacked.
Future<String?> openTextFile({List<String> extensions = const ['json'], String label = 'Ink backup'}) async {
  final f = await openFile(acceptedTypeGroups: pickTypes(label, extensions) ?? const []);
  if (f == null) return null;
  var bytes = await f.readAsBytes();
  if (bytes.length > 2 && bytes[0] == 0x1f && bytes[1] == 0x8b) bytes = Uint8List.fromList(gzip.decode(bytes));
  return utf8.decode(bytes, allowMalformed: true);
}

/// A picture the user picks, copied into Ink's own folder so it stays when the
/// original moves. Returns its new path.
Future<String?> pickImageFile({String folder = 'art'}) async {
  final f = await openFile(acceptedTypeGroups: const [
    XTypeGroup(label: 'Pictures', extensions: ['png', 'jpg', 'jpeg', 'webp', 'gif', 'bmp']),
  ]);
  if (f == null) return null;
  final base = await getApplicationSupportDirectory();
  final dir = Directory(p.join(base.path, 'data', folder));
  await dir.create(recursive: true);
  final ext = p.extension(f.path).toLowerCase();
  final out = File(p.join(dir.path, '${DateTime.now().microsecondsSinceEpoch}$ext'));
  await out.writeAsBytes(await f.readAsBytes(), flush: true);
  return out.path;
}

Future<void> revealFile(String path) async {
  if (onAndroid) {
    await AndroidNative.open(path);
    return;
  }
  if (Platform.isWindows) {
    await Process.run('explorer.exe', ['/select,', path]);
  } else if (Platform.isMacOS) {
    await Process.run('open', ['-R', path]);
  } else {
    await Process.run('xdg-open', [p.dirname(path)]);
  }
}

// ------------------------------------------------------------------ http

InkHttpClient createHttp() {
  _installDnsOverrides();
  return _IoHttp();
}

// ------------------------------------------------------------------ DNS-over-HTTPS
//
// Every HttpClient in the app (our own, Image.network, packages) is created through
// HttpOverrides, so one hook resolves all host names with DoH when it is switched on.
// This gets past DNS-level blocking by the ISP; it does not help against IP or SNI
// blocking. The resolvers are reached by IP so they work even if their names are blocked.

const _dohEndpoints = {
  'cloudflare': 'https://1.1.1.1/dns-query',
  'google': 'https://8.8.8.8/resolve',
};

String? _dohProvider;
final Map<String, ({List<InternetAddress> addrs, DateTime expires})> _dohCache = {};
_DnsOverrides? _dnsOverrides;
HttpClient? _dohClient;

/// The port of Ink's proxy that splits the start of each connection, while Split
/// connection start is on. Every HttpClient then opens https:// sites through it.
int? _splitProxy;

void setSplitProxy(int? port) => _splitProxy = port;

void setDnsOverHttps(String? provider) {
  final next = _dohEndpoints.containsKey(provider) ? provider : null;
  if (next == _dohProvider) return;
  _dohProvider = next;
  _dohCache.clear();
}

void _installDnsOverrides() {
  if (_dnsOverrides != null) return;
  _dnsOverrides = _DnsOverrides();
  HttpOverrides.global = _dnsOverrides;
}

class _DnsOverrides extends HttpOverrides {
  /// A client that always uses the system resolver (for talking to the DoH server itself).
  HttpClient plainClient() => super.createHttpClient(null);

  @override
  HttpClient createHttpClient(SecurityContext? context) {
    final c = super.createHttpClient(context);
    c.findProxy = (uri) {
      final port = _splitProxy;
      final here = uri.host == 'localhost' || InternetAddress.tryParse(uri.host) != null;
      return port == null || here || uri.scheme != 'https' ? HttpClient.findProxyFromEnvironment(uri) : 'PROXY 127.0.0.1:$port';
    };
    c.connectionFactory = (uri, proxyHost, proxyPort) async {
      if (proxyHost != null && proxyPort != null) return Socket.startConnect(proxyHost, proxyPort);
      final secure = uri.scheme == 'https';
      final literal = InternetAddress.tryParse(uri.host);
      if (_dohProvider == null || literal != null || uri.host == 'localhost') {
        return secure
            ? SecureSocket.startConnect(uri.host, uri.port, context: context)
            : Socket.startConnect(uri.host, uri.port);
      }
      return ConnectionTask.fromSocket(_dohConnect(uri, secure, context), () {});
    };
    return c;
  }
}

Future<Socket> _dohConnect(Uri uri, bool secure, SecurityContext? context) async {
  final addrs = await _dohResolve(uri.host);
  Object? lastError;
  for (final a in addrs) {
    try {
      final raw = await Socket.connect(a, uri.port, timeout: const Duration(seconds: 15));
      if (!secure) return raw;
      // TLS against the real host name, so SNI and certificate checks are unchanged.
      return await SecureSocket.secure(raw, host: uri.host, context: context);
    } catch (e) {
      lastError = e;
    }
  }
  throw SocketException('Could not connect to ${uri.host} (${lastError ?? 'no addresses'})');
}

/// Asks [provider] directly, with no fallback to system DNS. Used by tests.
Future<List<InternetAddress>> checkDnsOverHttps(String provider, String host) async {
  _installDnsOverrides();
  final endpoint = _dohEndpoints[provider];
  if (endpoint == null) throw ArgumentError.value(provider, 'provider');
  return (await _dohQuery(endpoint, host, 'A')).addrs;
}

Future<List<InternetAddress>> _dohResolve(String host) async {
  final cached = _dohCache[host];
  if (cached != null && cached.expires.isAfter(DateTime.now())) return cached.addrs;
  final endpoint = _dohEndpoints[_dohProvider];
  if (endpoint != null) {
    try {
      for (final type in const ['A', 'AAAA']) {
        final r = await _dohQuery(endpoint, host, type);
        if (r.addrs.isNotEmpty) {
          _dohCache[host] = (addrs: r.addrs, expires: DateTime.now().add(Duration(seconds: r.ttl.clamp(60, 3600))));
          return r.addrs;
        }
      }
      throw SocketException('DNS-over-HTTPS found no address for $host');
    } on SocketException catch (e) {
      if (e.message.startsWith('DNS-over-HTTPS')) rethrow;
    } catch (_) {
      // The DoH server could not be reached: fall back to the system resolver below.
    }
  }
  return InternetAddress.lookup(host);
}

Future<({List<InternetAddress> addrs, int ttl})> _dohQuery(String endpoint, String host, String type) async {
  final client = _dohClient ??= (_dnsOverrides!.plainClient()..connectionTimeout = const Duration(seconds: 8));
  final req = await client.getUrl(Uri.parse(endpoint).replace(queryParameters: {'name': host, 'type': type}));
  req.headers.set(HttpHeaders.acceptHeader, 'application/dns-json');
  final res = await req.close().timeout(const Duration(seconds: 10));
  final text = await res.transform(utf8.decoder).join();
  if (res.statusCode != 200) throw HttpException('DoH ${res.statusCode}');
  final j = jsonDecode(text) as Map<String, dynamic>;
  final want = type == 'A' ? 1 : 28;
  final addrs = <InternetAddress>[];
  var ttl = 300;
  for (final a in (j['Answer'] as List? ?? const [])) {
    if (a is Map && a['type'] == want) {
      final ip = InternetAddress.tryParse('${a['data']}');
      if (ip != null) {
        addrs.add(ip);
        ttl = (a['TTL'] as num?)?.toInt() ?? ttl;
      }
    }
  }
  return (addrs: addrs, ttl: ttl);
}

class _IoHttp extends InkHttpClient {
  _IoHttp() {
    _client
      ..connectionTimeout = const Duration(seconds: 20)
      ..idleTimeout = const Duration(seconds: 30)
      ..autoUncompress = true;
  }

  final HttpClient _client = HttpClient();

  /// host -> cookie name -> value. Plugins often depend on session cookies.
  final Map<String, Map<String, String>> _jar = {};

  String? _cookieHeader(Uri uri) {
    final out = <String, String>{};
    _jar.forEach((domain, cookies) {
      if (uri.host == domain || uri.host.endsWith('.$domain')) out.addAll(cookies);
    });
    if (out.isEmpty) return null;
    return out.entries.map((e) => '${e.key}=${e.value}').join('; ');
  }

  void _storeCookies(Uri uri, HttpClientResponse res) {
    for (final c in res.cookies) {
      final domain = (c.domain ?? uri.host).replaceFirst(RegExp(r'^\.'), '');
      (_jar[domain] ??= {})[c.name] = c.value;
    }
  }

  @override
  Future<InkResponse> send(InkRequest r) async {
    var uri = Uri.parse(r.url);
    var method = r.method;
    var body = r.body;
    // Follow redirects manually so cookies set along the way are kept and the final URL is known.
    for (var hop = 0; hop < 10; hop++) {
      final req = await _client.openUrl(method, uri);
      req.followRedirects = false;
      r.headers.forEach((k, v) {
        final lk = k.toLowerCase();
        if (lk == 'connection' || lk == 'accept-encoding' || lk == 'content-length') return;
        req.headers.set(k, v, preserveHeaderCase: true);
      });
      final userCookie = r.headers.entries
          .where((e) => e.key.toLowerCase() == 'cookie')
          .map((e) => e.value)
          .firstOrNull;
      final jarCookie = _cookieHeader(uri);
      if (jarCookie != null || userCookie != null) {
        req.headers.set('cookie', [jarCookie, userCookie].whereType<String>().join('; '));
      }
      if (body != null) {
        req.contentLength = body.length;
        req.add(body);
      }
      final res = await req.close().timeout(const Duration(seconds: 45));
      _storeCookies(uri, res);
      if (res.isRedirect) {
        final loc = res.headers.value(HttpHeaders.locationHeader);
        await res.drain<void>();
        if (loc == null) break;
        uri = uri.resolve(loc);
        if (res.statusCode == 303 || ((res.statusCode == 301 || res.statusCode == 302) && method == 'POST')) {
          method = 'GET';
          body = null;
        }
        continue;
      }
      final bytes = await res.fold<BytesBuilder>(BytesBuilder(copy: false), (b, d) => b..add(d));
      final headers = <String, String>{};
      res.headers.forEach((k, v) => headers[k.toLowerCase()] = v.join(', '));
      return InkResponse(
        status: res.statusCode,
        statusText: res.reasonPhrase,
        url: uri.toString(),
        headers: headers,
        bytes: bytes.takeBytes(),
      );
    }
    throw const HttpException('Too many redirects');
  }
}

// ------------------------------------------------------------------ JavaScript

JsEngine createJsEngine() => _QuickJsEngine();

/// How much stack plugins may use: half of what this thread has, up to 8 MB. Past the
/// real end of the stack, deep recursion would close Ink instead of throwing.
int jsStackSize() {
  const mb = 1024 * 1024;
  var have = mb;
  try {
    have = _threadStack();
  } catch (_) {}
  return (have ~/ 2).clamp(mb ~/ 4, 8 * mb);
}

int _threadStack() {
  if (Platform.isWindows) {
    final limits = DynamicLibrary.open('kernel32.dll')
        .lookupFunction<Void Function(Pointer<IntPtr>, Pointer<IntPtr>), void Function(Pointer<IntPtr>, Pointer<IntPtr>)>('GetCurrentThreadStackLimits');
    final p = calloc<IntPtr>(2);
    try {
      limits(p, p + 1);
      return p[1] - p[0];
    } finally {
      calloc.free(p);
    }
  }
  final libc = DynamicLibrary.process();
  final self = libc.lookupFunction<IntPtr Function(), int Function()>('pthread_self');
  final read = libc.lookupFunction<Int Function(IntPtr, Pointer<Void>), int Function(int, Pointer<Void>)>('pthread_getattr_np');
  final size = libc.lookupFunction<Int Function(Pointer<Void>, Pointer<Size>), int Function(Pointer<Void>, Pointer<Size>)>('pthread_attr_getstacksize');
  final free = libc.lookupFunction<Int Function(Pointer<Void>), int Function(Pointer<Void>)>('pthread_attr_destroy');
  final attr = calloc<Uint8>(256).cast<Void>(); // pthread_attr_t is 56 bytes
  final out = calloc<Size>();
  try {
    if (read(self(), attr) != 0) throw StateError('no stack size');
    size(attr, out);
    free(attr);
    return out.value;
  } finally {
    calloc.free(attr);
    calloc.free(out);
  }
}

class _QuickJsEngine extends JsEngine {
  _QuickJsEngine() {
    // cheerio walks deep DOM trees recursively, so plugins get as much stack as there is.
    //
    // No memoryLimit: none of the libraries flutter_js ships has the function it calls,
    // so asking for one stops the engine from starting at all.
    _rt = QuickJsRuntime2(stackSize: jsStackSize());
    _rt.onMessage('__ink', (dynamic args) {
      final m = args as Map;
      onHost?.call(m['c'] as String, m['p'] as String);
      return null;
    });
    // flutter_js passes jsonDecode(message) to the handler, so wrap channel + payload.
    _check(_rt.evaluate(
        'globalThis.__inkHost = function(c, p) { sendMessage("__ink", JSON.stringify({c: c, p: p})); return ""; };'));
  }

  late final QuickJsRuntime2 _rt;

  @override
  String get description => 'QuickJS (flutter_js)';

  @override
  String eval(String code, {String name = '<eval>'}) {
    final r = _rt.evaluate(code, sourceUrl: name);
    _drain();
    return _check(r);
  }

  void _drain() {
    for (var i = 0; i < 10000; i++) {
      if (_rt.executePendingJob() <= 0) break;
    }
  }

  String _check(JsEvalResult r) {
    if (r.isError) throw JsEngineException(r.stringResult);
    return r.stringResult;
  }

  @override
  void dispose() => _rt.dispose();
}

// ------------------------------------------------------------------ Aniyomi bridge

BridgeLauncher createBridgeLauncher() => onAndroid ? _AndroidBridgeLauncher() : _IoBridgeLauncher();

/// On Android ink-bridge is part of the app: no Java to find, no process to start.
class _AndroidBridgeLauncher implements BridgeLauncher {
  @override
  bool get supported => true;
  @override
  Stream<String> get logs => AndroidNative.bridgeLog;
  @override
  Future<String?> findJava() async => '';
  @override
  Future<String?> defaultJar() async => '';

  @override
  Future<Uri> start({required String javaPath, required String jarPath, required String dataDir, required String token, String? dns, bool splitTls = false}) async {
    try {
      final url = await AndroidNative.call<String>('bridgeStart', {'data': dataDir, 'token': token, 'dns': dns == 'system' ? null : dns, 'split': splitTls});
      return Uri.parse(url!);
    } on PlatformException catch (e) {
      throw StateError(e.message ?? e.code);
    }
  }

  @override
  Future<void> stop() async => AndroidNative.call<void>('bridgeStop');
}

class _IoBridgeLauncher implements BridgeLauncher {
  Process? _proc;
  final _logs = StreamController<String>.broadcast();

  @override
  bool get supported => isDesktop;

  @override
  Stream<String> get logs => _logs.stream;

  @override
  Future<String?> findJava() async {
    final exeDir = p.dirname(Platform.resolvedExecutable);
    final exe = Platform.isWindows ? 'java.exe' : 'java';
    final home = Platform.environment['JAVA_HOME'];
    final candidates = [
      p.join(exeDir, 'jre', 'bin', exe),
      if (home != null) p.join(home, 'bin', exe),
      // Arch's java-runtime-common keeps the chosen JDK here.
      if (Platform.isLinux) '/usr/lib/jvm/default/bin/java',
      if (Platform.isLinux) '/usr/lib/jvm/default-runtime/bin/java',
    ];
    for (final c in candidates) {
      if (await File(c).exists()) return c;
    }
    try {
      final r = Platform.isWindows ? await Process.run('where', ['java'], runInShell: true) : await Process.run('which', ['java']);
      final first = (r.stdout as String).split(RegExp(r'\r?\n')).firstWhere((l) => l.trim().isNotEmpty, orElse: () => '');
      if (first.isNotEmpty) return first.trim();
    } catch (_) {}
    return null;
  }

  @override
  Future<String?> defaultJar() async {
    final exeDir = p.dirname(Platform.resolvedExecutable);
    final f = File(p.join(exeDir, 'bridge', 'ink-bridge.jar'));
    return await f.exists() ? f.path : null;
  }

  /// The bridge spends its time waiting on websites, so it's tuned to stay light:
  /// - the serial collector, not one with a thread per core, and a heap it hands back;
  /// - only the quick JIT compiler, on one thread, instead of hot compiler threads;
  /// - two cores' worth of worker threads for its thread pools.
  static const _jvmFlags = [
    '-Xms32m',
    '-Xmx512m',
    '-XX:+UseSerialGC',
    '-XX:MinHeapFreeRatio=10',
    '-XX:MaxHeapFreeRatio=30',
    '-XX:TieredStopAtLevel=1',
    '-XX:CICompilerCount=1',
    '-XX:ReservedCodeCacheSize=64m',
    '-XX:ActiveProcessorCount=2',
    '-Xss512k',
    '-XX:-UsePerfData',
    '-Xshare:auto',
  ];

  @override
  Future<Uri> start({required String javaPath, required String jarPath, required String dataDir, required String token, String? dns, bool splitTls = false}) async {
    await stop();
    final proc = await Process.start(javaPath, [..._jvmFlags, '-jar', jarPath, '--port', '0', '--data', dataDir],
        environment: {'INK_BRIDGE_TOKEN': token, if (dns != null && dns != 'system') 'INK_BRIDGE_DOH': dns, if (splitTls) 'INK_BRIDGE_SPLIT_TLS': '1'});
    _proc = proc;
    final ready = Completer<Uri>();
    void line(String l) {
      _logs.add(l);
      final m = RegExp(r'INK_BRIDGE_LISTENING (\S+)').firstMatch(l);
      if (m != null && !ready.isCompleted) ready.complete(Uri.parse(m.group(1)!));
    }

    proc.stdout.transform(utf8.decoder).transform(const LineSplitter()).listen(line);
    proc.stderr.transform(utf8.decoder).transform(const LineSplitter()).listen((l) => _logs.add('! $l'));
    unawaited(proc.exitCode.then((code) {
      _logs.add('bridge exited with code $code');
      if (!ready.isCompleted) ready.completeError(StateError('Bridge exited with code $code before it was ready'));
    }));
    return ready.future.timeout(const Duration(seconds: 60));
  }

  @override
  Future<void> stop() async {
    _proc?.kill();
    _proc = null;
  }
}

/// Looks [host] up the way Ink does everywhere: over DNS-over-HTTPS when Private
/// DNS is on, else with the system resolver.
Future<List<InternetAddress>> resolveHost(String host) => _dohResolve(host);

/// Looks [host] up with DNS-over-HTTPS whatever the DNS setting; empty if that fails.
Future<List<InternetAddress>> resolveWithDoh(String host) async {
  _installDnsOverrides();
  for (final endpoint in _dohEndpoints.values) {
    try {
      final r = await _dohQuery(endpoint, host, 'A');
      if (r.addrs.isNotEmpty) return r.addrs;
    } catch (_) {}
  }
  return const [];
}
