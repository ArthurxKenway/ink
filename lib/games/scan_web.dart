import 'package:flutter/painting.dart';

import 'game.dart';

/// Finding and starting games needs the Windows app.
bool get gamesSupported => false;

ImageProvider? localImage(String path) => null;

Future<List<Game>> scanInstalled() async => const [];

Future<Game?> pickGameExe({String? initialDirectory}) async => null;

Future<void> launchGame(Game g) async => throw UnsupportedError('Games start from the Windows app.');

Future<bool> gameRunning(Game g) async => false;

Future<Map<int, (int, DateTime?)>> steamPlaytime() async => const {};

Future<void> openFolder(String path) async {}
