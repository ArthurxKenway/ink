import 'dart:async';

import 'package:flutter/foundation.dart';

import 'extensions.dart';
import 'models.dart';
import 'store.dart';

/// Checks every title in the library for new chapters or episodes.
class LibraryUpdater extends ChangeNotifier {
  LibraryUpdater(this._library, this._extensions);
  final Library _library;
  final Extensions _extensions;

  bool running = false;
  int done = 0;
  int total = 0;
  String? current;

  /// Returns (titles with something new, new units in total, titles that failed).
  Future<({int titles, int units, int failed})> run(MediaKind kind) async {
    if (running) return (titles: 0, units: 0, failed: 0);
    final items = _library.items(kind).where((i) => !i.entry.isListOnly && !i.entry.isAddon).toList();
    running = true;
    done = 0;
    total = items.length;
    notifyListeners();
    var titles = 0, units = 0, failed = 0;
    final queue = List.of(items);

    Future<void> worker() async {
      while (queue.isNotEmpty) {
        final it = queue.removeAt(0);
        current = it.entry.title;
        notifyListeners();
        try {
          final s = await _extensions.source(it.entry.sourceId);
          final (d, u) = await s.details(it.entry).timeout(const Duration(seconds: 60));
          final added = _library.applyFetchedUnits(it.entry.merge(d), u);
          if (added > 0) {
            titles++;
            units += added;
          }
        } catch (e) {
          failed++;
          debugPrint('Update check failed for ${it.entry.title}: $e');
        }
        done++;
        notifyListeners();
      }
    }

    // A few at a time: fast, without hammering one site.
    await Future.wait([for (var i = 0; i < 3; i++) worker()]);
    running = false;
    current = null;
    notifyListeners();
    return (titles: titles, units: units, failed: failed);
  }
}
