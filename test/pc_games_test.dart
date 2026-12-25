import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ink/core/models.dart' show InkException;
import 'package:ink/games/game.dart';
import 'package:ink/games/pc/pc_engine.dart';
import 'package:ink/games/pc/pc_files.dart';
import 'package:ink/games/pc/pc_tuning.dart';

const strong = PcDevice(gpu: 'Adreno (TM) 740', adreno: 740, vulkan: 103, ramMb: 11500);
const modest = PcDevice(gpu: 'Mali-G57', vulkan: 101, ramMb: 5700);

void main() {
  test('each kind of phone gets settings that suit it', () {
    expect(strong.tier, 2);
    expect(const PcDevice(gpu: 'Adreno (TM) 740', adreno: 740, ramMb: 5000).tier, 0);
    expect(const PcDevice(gpu: 'Adreno (TM) 660', adreno: 660, ramMb: 7800).tier, 1);
    expect(const PcDevice(gpu: 'Mali-G715', ramMb: 11000).tier, 1);
    expect(const PcDevice(gpu: 'Adreno (TM) 506', adreno: 506).turnip, isFalse);

    final a = tune(strong, PcSettings());
    expect((a.size, a.fps, a.turnip, a.translator), ('1600x900', 60, true, PcTranslator.dxvkNew));
    final b = tune(modest, PcSettings());
    expect((b.size, b.fps, b.turnip, b.translator), ('960x544', 30, false, PcTranslator.dxvkOld));
    expect(tune(modest, PcSettings(quality: PcQuality.smooth)).size, '854x480');
  });

  test('what you choose always wins', () {
    final s = PcSettings(size: '800x600', fps: 0, turnip: false, translator: PcTranslator.wine, cpu: PcCpu.performance);
    for (var i = 0; i <= PcSettings.attempts; i++) {
      final x = tune(strong, s..attempt = i);
      expect((x.size, x.fps, x.turnip, x.translator, x.cpu), ('800x600', 0, false, PcTranslator.wine, PcCpu.performance));
    }
  });

  test('every failed start tries something else', () {
    for (final d in [strong, modest]) {
      final seen = {for (var i = 0; i <= PcSettings.attempts; i++) '${tune(d, PcSettings(attempt: i)).launch(PcSettings())}'};
      expect(seen, hasLength(PcSettings.attempts + 1));
    }
  });

  test('the engine gets settings in its own form', () {
    final l = tune(strong, PcSettings()).launch(PcSettings(env: 'A=1  junk B=x'));
    expect(l['graphicsDriver'], 'turnip,gladio');
    expect(l['dxwrapper'], 'dxvk');
    expect(l['dxwrapperConfig'], 'version=2.4.1,framerate=60,maxDeviceMemory=4096|');
    expect(l['envVars'], 'A=1 B=x');
    expect(cleanEnv('X=1\nWINEPREFIX'), 'X=1');
  });

  test('settings and the game survive being saved', () {
    final g = Game(id: 'pc:/a/b.exe', source: GameSource.pc, name: 'B', exe: '/a/b.exe', pcSettings: PcSettings(quality: PcQuality.sharp, size: '800x600', fps: 0, own: true, attempt: 2));
    final back = Game.fromJson(g.toJson());
    expect(back.source, GameSource.pc);
    expect(back.pcSettings.toJson(), g.pcSettings.toJson());
    expect(PcSettings.fromJson({'size': '1;rm', 'hud': 9, 'attempt': 50}).toJson(), {'hud': 2, 'attempt': 3});
  });

  test('finds the game among the programs that come with it', () {
    const f = '/storage/emulated/0/Games/The Long Dark';
    final l = rankPrograms(const [
      (path: '$f/UnityCrashHandler64.exe', size: 1 << 20),
      (path: '$f/redist/vcredist_x64.exe', size: 20 << 20),
      (path: '$f/tld.exe', size: 600 << 10),
      (path: '$f/unins000.exe', size: 3 << 20),
      (path: '$f/tools/viewer.exe', size: 9 << 20),
    ], f);
    expect(l.first.path, '$f/tld.exe');
    expect(isLikelyGame('$f/redist/vcredist_x64.exe'), isFalse);
    expect(isInstaller('/x/setup_celeste_1.4.exe'), isTrue);
    expect(isInstaller('/x/unins000.exe'), isFalse);
  });

  test('names a game after its folder when the program says little', () {
    expect(gameNameFor('/s/Games/Hollow Knight/hollow_knight.exe'), 'Hollow Knight');
    expect(gameNameFor('/s/Games/The Long Dark/tld.exe'), 'The Long Dark');
    expect(gameNameFor('/s/Games/Portal 2/bin/win64/launcher.exe'), 'Portal 2');
    expect(gameNameFor('/s/Download/Celeste.exe'), 'Celeste');
    expect(gameNameFor('/s/Download/Stray-Win64-Shipping.exe'), 'Stray');
    expect(gameNameFor('/s/Download/game.exe'), 'game');
  });

  test('knows a crash from you closing the game', () {
    PcEnd end({int seconds = 100, bool shown = true, bool ended = true, bool byYou = false}) => (id: 'x', seconds: seconds, shown: shown, ended: ended, byYou: byYou);
    expect(pcFailed(end()), isFalse);
    expect(pcFailed(end(seconds: 4)), isTrue);
    expect(pcFailed(end(shown: false)), isTrue);
    expect(pcFailed(end(shown: false, byYou: true)), isFalse);
    // Killed without a word at the start is a crash; later, Android needed the memory.
    expect(pcFailed(end(ended: false, seconds: 0)), isTrue);
    expect(pcFailed(end(ended: false, seconds: 900)), isFalse);
  });

  group('files', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('ink_pc'));
    tearDown(() => dir.deleteSync(recursive: true));

    test('copies a whole game, and leaves nothing when stopped', () async {
      final from = Directory('${dir.path}/game/data/deep')..createSync(recursive: true);
      File('${dir.path}/game/a.exe').writeAsBytesSync(List.filled(3 << 20, 7));
      File('${from.path}/b.bin').writeAsBytesSync(List.filled(12 << 20, 9));
      await copyFolder('${dir.path}/game', '${dir.path}/copy', onProgress: (_) {}, cancelled: () => false);
      expect(File('${dir.path}/copy/data/deep/b.bin').lengthSync(), 12 << 20);
      expect(await folderSize('${dir.path}/copy'), 15 << 20);
      expect(Directory('${dir.path}/copy.part').existsSync(), isFalse);
      final l = await listFolder('${dir.path}/game');
      expect((l.folders.length, l.programs.length), (1, 1));

      File('${from.path}/big.bin').writeAsBytesSync(List.filled(300 << 20, 1));
      await expectLater(copyFolder('${dir.path}/game', '${dir.path}/copy2', onProgress: (_) {}, cancelled: () => true), throwsA(isA<InkException>()));
      expect(Directory('${dir.path}/copy2').existsSync() || Directory('${dir.path}/copy2.part').existsSync(), isFalse);
    });

    test('a dropped download carries on where it stopped', () async {
      final data = List.generate(400000, (i) => i % 251);
      final ranges = <String?>[];
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((r) async {
        final range = r.headers.value('range');
        ranges.add(range);
        final at = range == null ? 0 : int.parse(RegExp(r'\d+').firstMatch(range)!.group(0)!);
        r.response.statusCode = range == null ? 200 : 206;
        if (range == null) {
          // Says it will send everything, then hangs up part way.
          r.response.contentLength = data.length;
          final s = await r.response.detachSocket();
          s.add(data.sublist(0, 150000));
          await s.flush();
          await s.close();
          return;
        }
        r.response.add(data.sublist(at));
        await r.response.close();
      });
      final url = 'http://127.0.0.1:${server.port}/x', to = '${dir.path}/x.bin';
      Future<void> get() => downloadFile(url, to, size: data.length, onProgress: (_) {}, cancelled: () => false);
      await expectLater(get(), throwsA(isA<InkException>()));
      await get();
      expect(File(to).readAsBytesSync(), data);
      expect(ranges, [null, 'bytes=150000-']);
      await server.close(force: true);
    });
  });
}
