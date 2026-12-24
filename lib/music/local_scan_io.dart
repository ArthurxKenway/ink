import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/painting.dart';
import 'package:path/path.dart' as p;

import '../games/scan.dart' as scan;
import '../platform/android_native.dart';
import '../platform/platform_io.dart' show pickTypes;
import 'local_tags.dart';

bool get localMusicSupported => onAndroid || Platform.isWindows || Platform.isLinux || Platform.isMacOS;

/// Looks through [folders] (and the folders in them) for music. Files whose
/// modified time matches [known] (path → ms) aren't read again. Covers are
/// saved once each in [coverDir]. Runs on another thread.
Future<({List<String> all, List<Map<String, Object?>> changed})> scanMusicFolders(List<String> folders, String coverDir, Map<String, int> known) =>
    Isolate.run(() => _scan(folders, coverDir, known));

({List<String> all, List<Map<String, Object?>> changed}) _scan(List<String> folders, String coverDir, Map<String, int> known) {
  final all = <String>[];
  final changed = <Map<String, Object?>>[];
  Directory(coverDir).createSync(recursive: true);
  final folderCovers = <String, String?>{};

  void file(File f) {
    final ext = p.extension(f.path).replaceFirst('.', '').toLowerCase();
    if (!localAudioTypes.contains(ext)) return;
    all.add(f.path);
    final FileStat st;
    try {
      st = f.statSync();
    } catch (_) {
      return;
    }
    final mtime = st.modified.millisecondsSinceEpoch;
    if (known[f.path] == mtime) return;
    final size = st.size;
    RandomAccessFile? raf;
    LocalTags tags;
    try {
      raf = f.openSync();
      final r = raf;
      tags = readTags((offset, length) {
        if (offset >= size || offset < 0) return Uint8List(0);
        r.setPositionSync(offset);
        return r.readSync(min(length, size - offset));
      }, size, ext);
    } catch (_) {
      tags = LocalTags();
    } finally {
      raf?.closeSync();
    }
    String? art;
    final cover = tags.cover;
    if (cover != null && cover.length > 64) {
      final png = cover[0] == 0x89 && cover[1] == 0x50;
      final out = p.join(coverDir, '${md5.convert(cover)}.${png ? 'png' : 'jpg'}');
      try {
        final o = File(out);
        if (!o.existsSync()) o.writeAsBytesSync(cover);
        art = out;
      } catch (_) {}
    }
    art ??= folderCovers.putIfAbsent(f.parent.path, () {
      for (final n in const ['cover.jpg', 'folder.jpg', 'front.jpg', 'cover.png', 'folder.png', 'Cover.jpg', 'Folder.jpg']) {
        final c = File(p.join(f.parent.path, n));
        if (c.existsSync()) return c.path;
      }
      return null;
    });
    final (nameTitle, nameArtist) = titleFromFileName(p.basename(f.path));
    changed.add({
      'path': f.path,
      'mtime': mtime,
      'title': tags.title ?? nameTitle,
      'artist': tags.artist ?? tags.albumArtist ?? nameArtist ?? '',
      'album': tags.album,
      'year': tags.yearNumber,
      'trackNo': tags.trackNo,
      'duration': tags.duration?.inMilliseconds,
      'art': art,
    });
  }

  void dir(Directory d, int depth) {
    if (depth > 12) return;
    final List<FileSystemEntity> items;
    try {
      items = d.listSync(followLinks: false);
    } catch (_) {
      return; // a folder we can't open
    }
    for (final e in items) {
      if (e is File) {
        file(e);
      } else if (e is Directory && !p.basename(e.path).startsWith('.')) {
        dir(e, depth + 1);
      }
    }
  }

  for (final f in folders) {
    dir(Directory(f), 0);
  }
  return (all: all, changed: changed);
}

Future<String?> pickMusicFolder() async {
  if (onAndroid && !await AndroidNative.allow('music')) return null;
  return getDirectoryPath(confirmButtonText: 'Add this folder');
}

/// The folders phones keep music in, once you let Ink read them. Empty if you don't, and on a computer.
Future<List<String>> usualMusicFolders() async {
  if (!onAndroid || !await AndroidNative.allow('music')) return const [];
  return [for (final d in [AndroidNative.music, AndroidNative.downloads]) if (Directory(d).existsSync()) d];
}

/// Stands for "wherever you choose": Android asks for the place while saving.
const _ask = 'android-save:';

Future<String?> pickSaveFile(String suggestedName, List<String> extensions) async {
  if (onAndroid) return '$_ask$suggestedName';
  final loc = await getSaveLocation(
    suggestedName: suggestedName,
    acceptedTypeGroups: [XTypeGroup(label: extensions.join(', '), extensions: extensions)],
  );
  return loc?.path;
}

Future<String?> pickOpenFile(List<String> extensions) async {
  final f = await openFile(acceptedTypeGroups: pickTypes(extensions.join(', '), extensions) ?? const []);
  return f?.path;
}

Future<String?> readTextFile(String path) async {
  try {
    return await File(path).readAsString();
  } catch (_) {
    return null;
  }
}

Future<bool> writeTextFile(String path, String text) async {
  if (path.startsWith(_ask)) return writeBytesFile(path, utf8.encode(text));
  try {
    await File(path).writeAsString(text);
    return true;
  } catch (_) {
    return false;
  }
}

Future<bool> writeBytesFile(String path, List<int> bytes) async {
  try {
    if (path.startsWith(_ask)) return await AndroidNative.save(path.substring(_ask.length), Uint8List.fromList(bytes));
    await File(path).writeAsBytes(bytes);
    return true;
  } catch (_) {
    return false;
  }
}

ImageProvider? localCover(String path) => scan.localImage(path);

Future<void> revealFolder(String path) => scan.openFolder(path);
