import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink/screens/filter_panel.dart';
import 'package:ink/sources/filters.dart';
import 'package:ink/theme/ink_theme.dart';

List<SourceFilter> _filters() => [
      SourceFilter(type: FilterType.group, name: 'Genres', children: [
        for (final g in ['Action', 'Romance', 'Slice of Life', 'Isekai', 'Mystery', 'Martial Arts'])
          SourceFilter(type: FilterType.tri, name: g),
      ]),
      SourceFilter(type: FilterType.select, name: 'Country', options: [for (var i = 0; i < 30; i++) 'Country $i', 'Japan', 'Korea']),
      SourceFilter(type: FilterType.check, name: 'Completed only'),
    ];

void main() {
  testWidgets('search narrows filters and the long-list picker', (t) async {
    t.view.physicalSize = const Size(1400, 1000);
    t.view.devicePixelRatio = 1;
    List<SourceFilter>? result;
    await t.pumpWidget(MaterialApp(
      theme: buildInkTheme(InkLooks.deck),
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () async => result = await showFilterPanel(context, sourceName: 'Test', current: _filters(), defaults: _filters()),
            child: const Text('open'),
          ),
        ),
      ),
    ));
    await t.tap(find.text('open'));
    await t.pumpAndSettle();
    expect(find.text('Romance'), findsOneWidget);

    // Panel search: only matching genres stay.
    await t.enterText(find.byType(TextField).first, 'mar');
    await t.pumpAndSettle();
    expect(find.text('Martial Arts'), findsOneWidget);
    expect(find.text('Romance'), findsNothing);
    expect(find.text('Completed only'), findsNothing);

    await t.enterText(find.byType(TextField).first, '');
    await t.pumpAndSettle();

    // Long list opens a searchable picker; Enter picks the first match.
    await t.tap(find.text('Country 0'));
    await t.pumpAndSettle();
    expect(find.text('Search 32 options'), findsOneWidget);
    await t.enterText(find.byType(TextField).last, 'kor');
    await t.pumpAndSettle();
    expect(find.text('Japan'), findsNothing);
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pumpAndSettle();
    expect(find.text('Korea'), findsOneWidget);

    await t.tap(find.text('Apply'));
    await t.pumpAndSettle();
    expect(result![1].index, 31);
  });
}
