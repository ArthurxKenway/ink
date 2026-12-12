import 'package:flutter_test/flutter_test.dart';
import 'package:ink/screens/player_options.dart';

void main() {
  test('remembered subtitle and audio choices match tracks by name or language', () {
    expect(prefMatches('English', 'English', null), isTrue);
    expect(prefMatches('eng', null, 'eng'), isTrue);
    expect(prefMatches('English', 'English (CC)', null), isTrue);
    expect(prefMatches('jpn', 'Japanese', 'jpn'), isTrue);
    expect(prefMatches('Spanish', 'English', 'eng'), isFalse);
    expect(prefMatches(null, 'English', 'eng'), isFalse);
    expect(trackName('3', 'Signs', 'eng'), 'Signs · ENG');
    expect(trackName('2', null, null), 'Track 2');
  });
}
