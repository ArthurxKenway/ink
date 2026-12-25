import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;

import '../../core/models.dart' show InkException;

typedef PcFile = ({String path, int size});

final _program = RegExp(r'\.(exe|msi|bat)$', caseSensitive: false);

int _byName(String a, String b) => p.basename(a).toLowerCase().compareTo(p.basename(b).toLowerCase());

/// The folders and Windows programs directly inside [path].
Future<({List<String> folders, List<PcFile> programs})> listFolder(String path) => Isolate.run(() {
      final folders = <String>[];
      final programs = <PcFile>[];
      for (final e in Directory(path).listSync(followLinks: false)) {
        if (p.basename(e.path).startsWith('.')) continue;
        if (e is Directory) {
          folders.add(e.path);
        } else if (e is File && _program.hasMatch(e.path)) {
          programs.add((path: e.path, size: e.lengthSync()));
        }
      }
      folders.sort(_byName);
      return (folders: folders, programs: programs);
    });

/// Every Windows program in [folder], some levels down.
Future<List<PcFile>> findPrograms(String folder, {int depth = 5}) => Isolate.run(() {
      final out = <PcFile>[];
      void walk(Directory d, int left) {
        List<FileSystemEntity> all;
        try {
          all = d.listSync(followLinks: false);
        } on FileSystemException {
          return;
        }
        for (final e in all) {
          // Windows' own programs aren't yours.
          if (e is Directory && left > 0 && p.basename(e.path).toLowerCase() != 'windows') walk(e, left - 1);
          if (e is File && e.path.toLowerCase().endsWith('.exe') && out.length < 2000) out.add((path: e.path, size: e.lengthSync()));
        }
      }

      walk(Directory(folder), depth);
      return out;
    });

int _size(String path) {
  var n = 0;
  for (final e in Directory(path).listSync(recursive: true, followLinks: false)) {
    if (e is File) n += e.lengthSync();
  }
  return n;
}

Future<int> folderSize(String path) => Isolate.run(() => _size(path));

bool fileExists(String? path) => path != null && File(path).existsSync();

Future<void> deleteFolder(String path) => Isolate.run(() {
      final d = Directory(path);
      if (d.existsSync()) d.deleteSync(recursive: true);
    });

Future<void> _copy((SendPort, String, String) a) async {
  final (out, from, to) = a;
  // Asked to stop between pieces rather than killed, which would leave files open.
  var stop = false;
  final orders = ReceivePort()..listen((_) => stop = true);
  out.send(orders.sendPort);
  final total = _size(from);
  var done = 0, told = 0;
  for (final e in Directory(from).listSync(recursive: true, followLinks: false)) {
    final target = p.join(to, p.relative(e.path, from: from));
    if (e is Directory) {
      Directory(target).createSync(recursive: true);
    } else if (e is File) {
      Directory(p.dirname(target)).createSync(recursive: true);
      final r = e.openSync(), w = File(target).openSync(mode: FileMode.write);
      try {
        while (true) {
          final b = r.readSync(1 << 20);
          if (b.isEmpty) break;
          w.writeFromSync(b);
          done += b.length;
          if (done - told > 8 << 20) {
            told = done;
            out.send(done / total);
            await Future<void>.delayed(Duration.zero);
            if (stop) break;
          }
        }
      } finally {
        r.closeSync();
        w.closeSync();
      }
    }
    if (stop) break;
  }
  orders.close();
  out.send(stop ? 'stopped' : 'done');
}

/// Copies a game's folder off the main thread. Leaves nothing behind when it's stopped or fails.
Future<void> copyFolder(String from, String to, {required void Function(double) onProgress, required bool Function() cancelled}) async {
  // Under another name until it's whole, so half a game is never taken for one.
  final part = '$to.part';
  await deleteFolder(part);
  Directory(part).createSync(recursive: true);
  final port = ReceivePort();
  final finished = Completer<void>();
  SendPort? orders;
  await Isolate.spawn(_copy, (port.sendPort, from, part), onError: port.sendPort, onExit: port.sendPort);
  final watch = Timer.periodic(const Duration(milliseconds: 200), (_) {
    if (cancelled()) orders?.send(null);
  });
  port.listen((m) {
    if (finished.isCompleted) return;
    if (m is SendPort) orders = m;
    if (m is double) onProgress(m);
    if (m == 'stopped') finished.completeError(InkException('Stopped.'));
    if (m == 'done') finished.complete();
    if (m is List) finished.completeError(InkException('Couldn’t copy the game. Is there enough free space?', hint: '${m.first}'));
    if (m == null) finished.completeError(InkException('Couldn’t copy the game.'));
  });
  try {
    await finished.future;
    if (cancelled()) throw InkException('Stopped.'); // asked just as the last piece was copied
    await deleteFolder(to);
    Directory(part).renameSync(to);
  } catch (_) {
    await deleteFolder(part);
    rethrow;
  } finally {
    watch.cancel();
    port.close();
  }
}

/// Downloads [url] to [to], carrying on from where an earlier try stopped.
Future<void> downloadFile(String url, String to, {required int size, required void Function(int bytes) onProgress, required bool Function() cancelled}) async {
  final part = File('$to.part');
  part.parent.createSync(recursive: true);
  var have = part.existsSync() ? part.lengthSync() : 0;
  if (have > size) {
    part.deleteSync();
    have = 0;
  }
  if (have < size) {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 20);
    try {
      final request = await client.getUrl(Uri.parse(url));
      request.headers.set(HttpHeaders.userAgentHeader, 'Ink');
      if (have > 0) request.headers.set(HttpHeaders.rangeHeader, 'bytes=$have-');
      final r = await request.close();
      if (r.statusCode != 200 && r.statusCode != 206) throw InkException('The download didn’t start (${r.statusCode}). Try again later.');
      if (r.statusCode == 200) have = 0;
      final out = part.openSync(mode: have == 0 ? FileMode.write : FileMode.append);
      try {
        await for (final b in r.timeout(const Duration(seconds: 40))) {
          if (cancelled()) throw InkException('Stopped.');
          out.writeFromSync(b);
          have += b.length;
          onProgress(have);
        }
      } finally {
        out.closeSync();
      }
      if (have < size) throw InkException('The connection dropped. Try again to carry on from here.');
    } on SocketException {
      throw InkException('No connection. Try again to carry on from here.');
    } on HttpException {
      throw InkException('The connection dropped. Try again to carry on from here.');
    } on TimeoutException {
      throw InkException('The connection is too slow. Try again to carry on from here.');
    } on FileSystemException {
      throw InkException('Couldn’t save the download. Is there enough free space?');
    } finally {
      client.close(force: true);
    }
  }
  part.renameSync(to);
}
