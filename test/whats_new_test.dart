import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink/core/app_updater.dart';
import 'package:ink/theme/ink_theme.dart';
import 'package:ink/ui/whats_new.dart';

void main() {
  test('the version being released has patch notes', () {
    final version = RegExp(r'^version:\s*([\d.]+)', multiLine: true).firstMatch(File('pubspec.yaml').readAsStringSync())!.group(1)!;
    expect(compareVersions(patchNotes.first.version, version), greaterThanOrEqualTo(0), reason: 'Add notes for $version to lib/ui/whats_new.dart');
    for (var i = 1; i < patchNotes.length; i++) {
      expect(compareVersions(patchNotes[i - 1].version, patchNotes[i].version), greaterThan(0), reason: 'newest first');
    }
  });

  test('shows every version since the last one seen', () {
    expect(unseenNotes(patchNotes.first.version), isEmpty);
    expect(unseenNotes(null), [patchNotes.first]);
    expect(unseenNotes('music'), patchNotes);
    expect(unseenNotes('1.0.10').last.version, '1.0.11');
  });

  for (final size in const [Size(1280, 800), Size(420, 640)]) {
    testWidgets('fits a ${size.width.toInt()} px window', (t) async {
      t.view
        ..physicalSize = size
        ..devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(MaterialApp(theme: buildInkTheme(InkLooks.deck), home: Scaffold(body: const WhatsNewDialog(notes: patchNotes))));
      expect(t.takeException(), isNull);
      expect(find.text(patchNotes.first.headline), findsOneWidget);
      expect(find.text('Got it'), findsOneWidget);
    });
  }
}
