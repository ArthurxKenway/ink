import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../core/services.dart';
import 'ad_block.dart';
import '../platform/platform_io.dart' show resolveHost, resolveWithDoh;

/// A small web proxy on 127.0.0.1 for the Web tab (and the downloads it hands
/// to aria2), so they get past site blocking the same way extensions do:
///  * Private DNS: host names are looked up over DNS-over-HTTPS.
///  * Split connection start: the first bytes of each connection (the TLS
///    ClientHello, which names the site) go out as many tiny TCP segments.
/// Both follow the Network settings as they are when each connection opens.
class UnblockProxy {
  UnblockProxy._({this.blockAds = true});

  /// For the Web tab and downloads.
  static final instance = UnblockProxy._();

  /// For Ink's own requests, videos and music: the same, but it never refuses a site as an ad.
  static final direct = UnblockProxy._(blockAds: false);

  final bool blockAds;

  ServerSocket? _server;
  Future<int?>? _starting;

  int? get port => _server?.port;

  /// Connections handled so far.
  int served = 0;
  String? get url => port == null ? null : 'http://127.0.0.1:$port';

  /// Starts the proxy (once) and returns its port.
  Future<int?> start() => _starting ??= () async {
        try {
          _server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
          _server!.listen((c) => unawaited(_serve(c)));
          return _server!.port;
        } catch (_) {
          return null;
        }
      }();

  /// How the bridge does it: the first 1 KB goes out as one byte, then 64-byte
  /// pieces, with a 1 ms pause between them. Linux merges back-to-back small
  /// writes into one packet even with Nagle off (TCP autocorking); the pause
  /// keeps them apart.
  static const splitBytes = 1024, chunk = 64;

  static bool get _split => App.settings.splitTls;

  Future<void> _serve(Socket client) async {
    served++;
    client.setOption(SocketOption.tcpNoDelay, true);
    final reader = _HeadReader(client);
    try {
      final head = await reader.head().timeout(const Duration(seconds: 30));
      if (head == null) {
        client.destroy();
        return;
      }
      final lines = head.split('\r\n');
      final parts = lines.first.split(' ');
      if (parts.length < 3) return await _fail(client, 400);
      final method = parts[0].toUpperCase();
      if (method == 'CONNECT') {
        final (host, port) = _hostPort(parts[1], 443);
        if (blockAds && AdBlocker.instance.blocks(host)) {
          AdBlocker.instance.countBlocked();
          return await _fail(client, 403);
        }
        final Socket remote;
        try {
          remote = await _connect(host, port);
        } catch (e) {
          return await _fail(client, 502, '$e');
        }
        client.add(ascii.encode('HTTP/1.1 200 Connection Established\r\n\r\n'));
        await client.flush();
        return await _pipe(client, reader, remote, rest: reader.rest, split: _split);
      }
      // Plain http://: the request line names the whole address.
      final target = Uri.tryParse(parts[1]);
      if (target == null || !target.hasAuthority) return await _fail(client, 400);
      if (blockAds && AdBlocker.instance.blocks(target.host)) {
        AdBlocker.instance.countBlocked();
        return await _fail(client, 403);
      }
      final Socket remote;
      try {
        remote = await _connect(target.host, target.hasPort ? target.port : 80);
      } catch (e) {
        return await _fail(client, 502, '$e');
      }
      final upgrade = lines.any((l) => l.toLowerCase().startsWith('upgrade:'));
      final headers = [
        for (final l in lines.skip(1))
          if (l.isNotEmpty && !RegExp(r'^(proxy-connection|connection|keep-alive):', caseSensitive: false).hasMatch(l)) l,
        // One request per connection, so a reused proxy connection can't reach the wrong site.
        upgrade ? 'Connection: Upgrade' : 'Connection: close',
      ];
      final path = target.hasQuery ? '${target.path.isEmpty ? '/' : target.path}?${target.query}' : (target.path.isEmpty ? '/' : target.path);
      final out = ascii.encode('${parts[0]} $path ${parts[2]}\r\n${headers.join('\r\n')}\r\n\r\n');
      return await _pipe(client, reader, remote, rest: Uint8List.fromList([...out, ...reader.rest]), split: false);
    } catch (_) {
      client.destroy();
    }
  }

  static (String, int) _hostPort(String s, int fallback) {
    final i = s.lastIndexOf(':');
    if (i > 0 && !s.endsWith(']')) return (s.substring(0, i).replaceAll(RegExp(r'^\[|\]$'), ''), int.tryParse(s.substring(i + 1)) ?? fallback);
    return (s.replaceAll(RegExp(r'^\[|\]$'), ''), fallback);
  }

  static Future<Socket> _connect(String host, int port) async {
    final literal = InternetAddress.tryParse(host);
    final addrs = literal != null ? [literal] : await resolveHost(host).catchError((Object e) async {
      // Many providers block a site by refusing to look it up; ask DNS-over-HTTPS then.
      final viaDoh = await resolveWithDoh(host);
      if (viaDoh.isEmpty) throw e;
      return viaDoh;
    });
    Object? last;
    for (final a in addrs) {
      try {
        final s = await Socket.connect(a, port, timeout: const Duration(seconds: 15));
        s.setOption(SocketOption.tcpNoDelay, true);
        return s;
      } catch (e) {
        last = e;
      }
    }
    throw SocketException('Could not connect to $host ($last)');
  }

  static Future<void> _fail(Socket c, int code, [String? why]) async {
    try {
      final reason = why == null ? '' : 'X-Ink-Reason: ${why.replaceAll(RegExp(r'[^\x20-\x7e]'), ' ')}\r\n';
      c.add(ascii.encode('HTTP/1.1 $code ${switch (code) { 400 => 'Bad Request', 403 => 'Blocked', _ => 'Bad Gateway' }}\r\n${reason}Content-Length: 0\r\nConnection: close\r\n\r\n'));
      await c.flush();
    } catch (_) {}
    c.destroy();
  }

  /// Copies both ways. With [split], the first [splitBytes] going out are sent
  /// as separate small segments.
  static Future<void> _pipe(Socket client, _HeadReader reader, Socket remote, {required Uint8List rest, required bool split}) async {
    var toSplit = split ? splitBytes : 0;
    var piece = 1;
    var queue = Future<void>.value();

    Future<void> send(Uint8List data) async {
      var i = 0;
      while (i < data.length && toSplit > 0) {
        final n = [piece, data.length - i, toSplit].reduce((a, b) => a < b ? a : b);
        remote.add(data.sublist(i, i + n));
        await remote.flush();
        i += n;
        toSplit -= n;
        piece = chunk;
        if (toSplit > 0) await Future<void>.delayed(const Duration(milliseconds: 1));
      }
      if (i < data.length) remote.add(i == 0 ? data : data.sublist(i));
    }

    // With split on, the TLS hello is also cut into many small TLS records. That
    // still works if the pieces above get merged back into one packet on the way.
    var hello = split;
    final held = BytesBuilder(copy: false);
    void sendOn(Uint8List d) => queue = queue.then((_) => send(d)).catchError((_) {});
    void up(Uint8List d) {
      if (!hello) return sendOn(d);
      held.add(d);
      final out = splitHello(held.toBytes());
      if (out == null) return;
      hello = false;
      held.clear();
      sendOn(out);
    }

    void flushHeld() {
      if (held.isEmpty) return;
      hello = false;
      sendOn(held.takeBytes());
    }

    if (rest.isNotEmpty) up(rest);
    final done = Completer<void>();
    void close() {
      if (done.isCompleted) return;
      done.complete();
      client.destroy();
      remote.destroy();
    }

    reader.forward(up, onDone: () => Future(flushHeld).then((_) => queue).then((_) => remote.flush()).then((_) => remote.close()).catchError((_) {}), onError: close);
    // addStream reads only as fast as the client does, so a paused video doesn't pile up in memory.
    unawaited(client.addStream(remote).then((_) => client.flush()).catchError((_) {}).whenComplete(close));
    await done.future;
  }
}

/// Rewrites the first TLS record in [b] (the ClientHello, which names the site)
/// as records of at most [size] bytes each, which servers put back together but
/// simple filters can't read. Returns null while the record is still arriving,
/// and [b] unchanged when it isn't TLS.
Uint8List? splitHello(Uint8List b, {int size = 32}) {
  if (b.isEmpty) return null;
  if (b[0] != 0x16) return b;
  if (b.length < 5) return null;
  final len = (b[3] << 8) | b[4];
  if (b[1] != 3 || len == 0 || len > 16384) return b;
  if (b.length < 5 + len) return null;
  final out = BytesBuilder(copy: false);
  for (var i = 0; i < len; i += size) {
    final n = len - i < size ? len - i : size;
    out
      ..add([0x16, b[1], b[2], n >> 8, n & 0xff])
      ..add(Uint8List.sublistView(b, 5 + i, 5 + i + n));
  }
  out.add(Uint8List.sublistView(b, 5 + len));
  return out.takeBytes();
}

/// Reads a request head off a socket, then hands the rest of the stream on.
class _HeadReader {
  _HeadReader(this.socket) {
    _sub = socket.listen(_data, onDone: _end, onError: (Object e) => _onError?.call(), cancelOnError: true);
  }
  final Socket socket;
  late final StreamSubscription<Uint8List> _sub;
  final _buf = BytesBuilder(copy: false);
  final _head = Completer<String?>();
  Uint8List rest = Uint8List(0);
  void Function(Uint8List)? _onData;
  void Function()? _onDone, _onError;

  Future<String?> head() => _head.future;

  void _data(Uint8List d) {
    if (_head.isCompleted) return _onData?.call(d);
    _buf.add(d);
    final all = _buf.toBytes();
    final end = _find(all);
    if (end >= 0) {
      rest = all.sublist(end + 4);
      _head.complete(latin1.decode(all.sublist(0, end)));
      _sub.pause();
    } else if (all.length > 64 * 1024) {
      _head.complete(null);
    }
  }

  static int _find(Uint8List b) {
    for (var i = 0; i + 3 < b.length; i++) {
      if (b[i] == 13 && b[i + 1] == 10 && b[i + 2] == 13 && b[i + 3] == 10) return i;
    }
    return -1;
  }

  void _end() {
    if (!_head.isCompleted) _head.complete(null);
    _onDone?.call();
  }

  void forward(void Function(Uint8List) onData, {required void Function() onDone, required void Function() onError}) {
    _onData = onData;
    _onDone = onDone;
    _onError = onError;
    _sub.resume();
  }
}
