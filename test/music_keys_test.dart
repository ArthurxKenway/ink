import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink/music/music_widgets.dart';

void main() {
  testWidgets('Space types into a search box under a player shortcut, and plays elsewhere', (tester) async {
    var toggles = 0;
    final field = FocusNode();
    final button = FocusNode();
    final c = TextEditingController();
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Focus(
          onKeyEvent: (_, e) {
            if (e is KeyDownEvent && e.logicalKey == LogicalKeyboardKey.space && !isTyping()) {
              toggles++;
              return KeyEventResult.handled;
            }
            return KeyEventResult.ignored;
          },
          child: Column(children: [
            TextField(controller: c, focusNode: field),
            Focus(focusNode: button, child: const SizedBox(width: 10, height: 10)),
          ]),
        ),
      ),
    ));
    field.requestFocus();
    await tester.pump();
    expect(isTyping(), isTrue);
    await tester.enterText(find.byType(TextField), 'daft');
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    expect(toggles, 0, reason: 'the space went to the text box');

    button.requestFocus();
    await tester.pump();
    expect(isTyping(), isFalse);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    expect(toggles, 1);
  });
}
