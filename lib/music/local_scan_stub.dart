import 'package:flutter/painting.dart';

bool get localMusicSupported => false;

Future<({List<String> all, List<Map<String, Object?>> changed})> scanMusicFolders(List<String> folders, String coverDir, Map<String, int> known) async =>
    (all: const <String>[], changed: const <Map<String, Object?>>[]);

Future<String?> pickMusicFolder() async => null;

Future<List<String>> usualMusicFolders() async => const [];

Future<String?> pickSaveFile(String suggestedName, List<String> extensions) async => null;

Future<String?> pickOpenFile(List<String> extensions) async => null;

Future<String?> readTextFile(String path) async => null;

Future<bool> writeTextFile(String path, String text) async => false;

Future<bool> writeBytesFile(String path, List<int> bytes) async => false;

ImageProvider? localCover(String path) => null;

Future<void> revealFolder(String path) async {}
