import 'package:flutter_test/flutter_test.dart';
import 'package:ink/games/game.dart';

void main() {
  test('parses Valve KeyValues', () {
    const s = r'''
"libraryfolders"
{
	"0"
	{
		"path"		"C:\\Program Files (x86)\\Steam"
		"apps"
		{
			"228980"		"187578160"
		}
	}
	"1" { "path" "F:\\SteamLibrary" }
}''';
    final v = parseVdf(s);
    expect(vdfPath(v, ['libraryfolders', '0', 'path']), r'C:\Program Files (x86)\Steam');
    expect(vdfPath(v, ['LIBRARYFOLDERS', '1', 'Path']), r'F:\SteamLibrary');
    expect(vdfPath(v, ['libraryfolders', '0', 'apps', '228980']), '187578160');
  });

  test('game round-trips and keeps your list on rescan', () {
    final g = Game(id: 'steam:1', source: GameSource.steam, name: 'A', platformMinutes: 30)
      ..status = GameStatus.completed
      ..score = 9
      ..notes = 'good';
    final back = Game.fromJson(g.toJson());
    expect(back.status, GameStatus.completed);
    expect(back.score, 9);
    back.absorb(Game(id: 'steam:1', source: GameSource.steam, name: 'A2', platformMinutes: 90));
    expect(back.name, 'A2');
    expect(back.minutes, 90);
    expect(back.notes, 'good');
    expect(back.playtimeLabel, '1.5 hours');
  });

  test('skips Steam tools', () {
    expect(isSteamTool(228980, 'Steamworks Common Redistributables'), isTrue);
    expect(isSteamTool(1091500, 'Cyberpunk 2077'), isFalse);
  });

  test('your own look for a game survives saving and a rescan, and resets', () {
    final g = Game(id: 'steam:1', source: GameSource.steam, name: 'Old Name', hero: 'h.jpg', cover: 'c.jpg', logo: 'l.png')
      ..myName = 'Mine'
      ..myHero = 'C:/art/bg.gif'
      ..heroY = 0
      ..dim = .4
      ..accent = 0xFF3D8BFF
      ..textTitle = true;
    final back = Game.fromJson(g.toJson());
    expect(back.title, 'Mine');
    expect(back.heroArt, 'C:/art/bg.gif');
    expect(back.coverArt, 'c.jpg');
    expect(back.heroY, 0);
    expect(back.dim, .4);
    expect(back.accent, 0xFF3D8BFF);
    expect(back.textTitle, isTrue);
    back.absorb(Game(id: 'steam:1', source: GameSource.steam, name: 'New Name', hero: 'h2.jpg'));
    expect(back.title, 'Mine');
    expect(back.heroArt, 'C:/art/bg.gif');
    back.resetLook();
    expect(back.customized, isFalse);
    expect(back.title, 'New Name');
    expect(back.heroArt, 'h2.jpg');
  });
}
