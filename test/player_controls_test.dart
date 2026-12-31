import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink/screens/player_controls.dart';

class _Log implements PlayerActions {
  final calls = <String>[];
  @override
  void playPause() => calls.add('playPause');
  @override
  void play() => calls.add('play');
  @override
  void pause() => calls.add('pause');
  @override
  void seekBy(Duration by) => calls.add('seek ${by.inSeconds}');
  @override
  void changeVolume(double by) => calls.add('volume ${by.round()}');
  @override
  void toggleMute() => calls.add('mute');
  @override
  void toggleFullScreen() => calls.add('full');
  @override
  void nextEpisode() => calls.add('next');
  @override
  void previousEpisode() => calls.add('previous');
  @override
  void back() => calls.add('back');
}

void main() {
  testWidgets('keys work with a button focused, and holding space toggles once', (t) async {
    final log = _Log();
    final button = FocusNode();
    await t.pumpWidget(MaterialApp(
      home: CallbackShortcuts(
        bindings: playerKeys(log),
        child: FocusScope(autofocus: true, child: Scaffold(body: IconButton(focusNode: button, onPressed: () => log.calls.add('button'), icon: const Icon(Icons.tune)))),
      ),
    ));
    button.requestFocus();
    await t.pump();
    for (final k in [LogicalKeyboardKey.arrowRight, LogicalKeyboardKey.arrowLeft, LogicalKeyboardKey.arrowUp, LogicalKeyboardKey.arrowDown, LogicalKeyboardKey.keyM, LogicalKeyboardKey.keyF, LogicalKeyboardKey.escape]) {
      await t.sendKeyEvent(k);
    }
    await t.sendKeyDownEvent(LogicalKeyboardKey.space);
    await t.sendKeyRepeatEvent(LogicalKeyboardKey.space);
    await t.sendKeyUpEvent(LogicalKeyboardKey.space);
    await t.sendKeyDownEvent(LogicalKeyboardKey.arrowRight);
    await t.sendKeyRepeatEvent(LogicalKeyboardKey.arrowRight);
    await t.sendKeyUpEvent(LogicalKeyboardKey.arrowRight);
    expect(log.calls.take(8), ['seek 10', 'seek -10', 'volume 5', 'volume -5', 'mute', 'full', 'back', 'playPause']);
    expect(log.calls.skip(8), containsAllInOrder(['seek 10', 'seek 10']));
    expect(log.calls, isNot(contains('button')));
    button.dispose();
  });

  testWidgets('a click plays or pauses, a double click is full screen, buttons keep theirs', (t) async {
    final calls = <String>[];
    await t.pumpWidget(MaterialApp(
      home: PlayerTapArea(
        onClick: () => calls.add('click'),
        onDoubleClick: () => calls.add('double'),
        onWheel: (d) => calls.add('wheel $d'),
        child: Stack(children: [
          const Positioned.fill(child: ColoredBox(color: Colors.black)),
          Positioned(top: 0, left: 0, child: GestureDetector(onTap: () => calls.add('button'), child: const SizedBox(width: 50, height: 50, child: ColoredBox(color: Colors.red)))),
        ]),
      ),
    ));
    await t.tapAt(const Offset(400, 300), kind: PointerDeviceKind.mouse);
    expect(calls, ['click']);
    await t.tapAt(const Offset(400, 300), kind: PointerDeviceKind.mouse);
    expect(calls, ['click', 'click', 'double']);
    calls.clear();
    await t.tapAt(const Offset(20, 20), kind: PointerDeviceKind.mouse);
    // The seek bar and volume slider are down here.
    await t.tapAt(const Offset(400, 580), kind: PointerDeviceKind.mouse);
    expect(calls, ['button']);
    await t.sendEventToBinding(const PointerScrollEvent(position: Offset(400, 300), scrollDelta: Offset(0, -20)));
    expect(calls.last, 'wheel 1');
  });

  test('quick skips add up and stay inside the video', () {
    const m = Duration(minutes: 1), long = Duration(minutes: 24);
    final s = SeekSteps();
    expect(s.next(m, long, seekStep), const Duration(seconds: 70));
    // The player still says 1:00.
    expect(s.next(m, long, seekStep), const Duration(seconds: 80));
    s.reset();
    expect(s.next(const Duration(seconds: 4), long, -seekStep), Duration.zero);
    s.reset();
    expect(s.next(const Duration(minutes: 23, seconds: 55), long, seekStep), const Duration(minutes: 23, seconds: 59));
  });
}
