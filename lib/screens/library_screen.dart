import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/models.dart';
import '../core/services.dart';
import '../platform/form_factor.dart';
import '../theme/ink_theme.dart';
import '../ui/cover.dart';
import '../ui/primitives.dart';
import '../ui/shell.dart';

enum _Sort { recent, added, title, unread, score }

class LibraryScreen extends StatefulWidget {
  const LibraryScreen({super.key});
  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen> {
  /// null: everything.
  MediaKind? kind;

  /// null: every status.
  ListStatus? status;
  String filter = '';
  _Sort sort = _Sort.recent;
  final Set<String> selected = {};

  bool get selecting => selected.isNotEmpty;

  List<LibraryItem> _sorted(List<LibraryItem> items) {
    final q = filter.toLowerCase();
    final l = items.where((i) => q.isEmpty || i.entry.title.toLowerCase().contains(q) || (i.entry.author ?? '').toLowerCase().contains(q)).toList();
    switch (sort) {
      case _Sort.recent:
        break; // Library.items already orders by last opened.
      case _Sort.added:
        l.sort((a, b) => b.addedAt.compareTo(a.addedAt));
      case _Sort.title:
        l.sort((a, b) => a.entry.title.toLowerCase().compareTo(b.entry.title.toLowerCase()));
      case _Sort.unread:
        l.sort((a, b) => b.unreadCount.compareTo(a.unreadCount));
      case _Sort.score:
        l.sort((a, b) => (b.tracking.score ?? 0).compareTo(a.tracking.score ?? 0));
    }
    return l;
  }

  void _toggle(String key) => setState(() => selected.contains(key) ? selected.remove(key) : selected.add(key));

  void _remove(BuildContext context, Iterable<String> keys) {
    final n = keys.length;
    final title = n == 1 ? App.library[keys.first]?.entry.title : null;
    final snap = App.library.removeMany(keys.toList());
    setState(selected.clear);
    toast(
      context,
      title != null ? 'Removed “$title”' : 'Removed $n titles',
      action: 'Undo',
      onAction: () => App.library.restore(snap),
    );
  }

  Future<void> _checkUpdates(BuildContext context) async {
    var r = (titles: 0, units: 0, failed: 0);
    for (final k in kind == null ? MediaKind.values : [kind!]) {
      final x = await App.updater.run(k);
      r = (titles: r.titles + x.titles, units: r.units + x.units, failed: r.failed + x.failed);
    }
    if (!context.mounted) return;
    final what = kind == null ? 'update' : (kind!.reads ? 'chapter' : 'episode');
    final msg = r.units == 0
        ? 'Nothing new.'
        : '${r.units} new $what${r.units == 1 ? '' : 's'} in ${r.titles} title${r.titles == 1 ? '' : 's'}.';
    toast(context, r.failed == 0 ? msg : '$msg ${r.failed} couldn’t be checked.');
  }

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () => setState(selected.clear),
      },
      child: ListenableBuilder(
        listenable: Listenable.merge([App.library, App.updater]),
        builder: (context, _) {
          // Movies and shows from addons live under Movies & TV.
          final everything = App.library.all(kind: kind).where((i) => !i.entry.isAddon).toList();
          final all = status == null ? everything : everything.where((i) => i.listStatus == status).toList();
          final items = _sorted(all);
          selected.removeWhere((k) => App.library[k]?.inLibrary != true);
          final counts = <ListStatus, int>{};
          for (final i in everything) {
            counts[i.listStatus] = (counts[i.listStatus] ?? 0) + 1;
          }
          String statusLabel(ListStatus s) => kind == null ? s.shortLabel : s.label(kind!);
          return CustomScrollView(
            slivers: [
              SliverToBoxAdapter(
                child: PageHeader(
                  title: 'Library',
                  subtitle: App.updater.running ? _checking() : (everything.isEmpty ? null : _summary(everything)),
                  trailing: selecting ? _selectionBar(context, items) : _tools(context),
                  bottom: Wrap(spacing: Gap.lg, runSpacing: Gap.sm, crossAxisAlignment: WrapCrossAlignment.center, children: [
                    Segmented<String>(
                      items: {'all': 'All', for (final k in MediaKind.values) k.name: k.label},
                      value: kind?.name ?? 'all',
                      onChanged: (v) => setState(() {
                        kind = v == 'all' ? null : MediaKind.values.byName(v);
                        selected.clear();
                      }),
                    ),
                    TextTabs<String>(
                      items: {'all': 'All', for (final st in ListStatus.values) st.name: statusLabel(st)},
                      counts: {'all': everything.length, for (final st in ListStatus.values) st.name: counts[st] ?? 0},
                      value: status?.name ?? 'all',
                      onChanged: (v) => setState(() {
                        status = v == 'all' ? null : ListStatus.values.byName(v);
                        selected.clear();
                      }),
                    ),
                  ]),
                ),
              ),
              // While checking for updates the divider becomes the progress bar, so nothing moves.
              SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: Gap.page),
                  child: App.updater.running
                      ? Padding(
                          padding: const EdgeInsets.symmetric(vertical: 7.5),
                          child: ProgressLine(App.updater.total == 0 ? 0 : App.updater.done / App.updater.total, height: 1),
                        )
                      : Divider(color: p.hairline),
                ),
              ),
              if (everything.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: Notice(
                    title: 'Your list is empty',
                    body: 'Add titles from Browse, or bring in your MyAnimeList list from Settings → Your data. Ink tracks what you watch and read, your scores and dates.',
                    action: InkButton(
                      label: 'Go to Browse',
                      icon: Icons.explore_outlined,
                      style: InkButtonStyle.primary,
                      onPressed: () => AppShell.of(context).go(Destination.browse),
                    ),
                  ),
                )
              else ...[
                SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(Gap.page, Gap.xl + 4, Gap.page, Gap.lg),
                    child: SectionLabel(
                      filter.isNotEmpty
                          ? '${items.length} matching'
                          : (selecting ? (touchUi ? 'Tap covers to select' : 'Click covers to select') : '${status == null ? 'Everything' : statusLabel(status!)}  ·  ${items.length}'),
                    ),
                  ),
                ),
                if (items.isEmpty)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: EdgeInsets.symmetric(horizontal: Gap.page, vertical: Gap.xl),
                      child: Text(filter.isEmpty ? 'Nothing here yet.' : 'Nothing matches “$filter”.', style: InkType.body(p.inkMuted)),
                    ),
                  ),
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(Gap.page, 0, Gap.page, Gap.page),
                  sliver: SliverGrid.builder(
                    gridDelegate: coverGridDelegate(),
                    itemCount: items.length,
                    itemBuilder: (context, i) {
                      final it = items[i];
                      final key = it.entry.key;
                      final unread = it.unreadCount;
                      return CoverTile(
                        entry: it.entry,
                        badge: unread > 0 && it.units.isNotEmpty && it.lastOpenedAt != null ? '$unread' : null,
                        fresh: App.library.freshUnits[key] ?? 0,
                        progress: it.lastOpenedAt == null ? null : it.completion,
                        subtitle: [
                          statusLabel(it.listStatus),
                          if (it.totalCount != null || it.doneCount > 0) '${it.doneCount}/${it.totalCount ?? '?'}',
                          if (it.tracking.score != null) '★ ${it.tracking.score}',
                        ].join('  ·  '),
                        selected: selected.contains(key),
                        selecting: selecting,
                        onSelect: () => _toggle(key),
                        onTap: () {
                          if (HardwareKeyboard.instance.isControlPressed) return _toggle(key);
                          App.library.clearFresh(key);
                          AppShell.of(context).openEntry(it.entry);
                        },
                        onSecondaryTap: (pos) => _itemMenu(context, it, pos),
                      );
                    },
                  ),
                ),
              ],
            ],
          );
        },
      ),
    );
  }

  String _summary(List<LibraryItem> all) {
    final eps = all.where((i) => i.entry.kind == MediaKind.anime).fold<int>(0, (n, i) => n + i.doneCount);
    final chs = all.where((i) => i.entry.kind.reads).fold<int>(0, (n, i) => n + i.doneCount);
    final scored = all.where((i) => i.tracking.score != null).toList();
    final mean = scored.isEmpty ? null : scored.fold<int>(0, (n, i) => n + i.tracking.score!) / scored.length;
    final fresh = all.where((i) => (App.library.freshUnits[i.entry.key] ?? 0) > 0).length;
    return [
      '${all.length} title${all.length == 1 ? '' : 's'}',
      if (eps > 0) '$eps episode${eps == 1 ? '' : 's'} watched',
      if (chs > 0) '$chs chapter${chs == 1 ? '' : 's'} read',
      if (mean != null) 'mean score ${mean.toStringAsFixed(1)}',
      if (fresh > 0) '$fresh with new releases',
    ].join('  ·  ');
  }

  String _checking() {
    final u = App.updater;
    return 'Checking for new releases  ·  ${u.done} of ${u.total}';
  }

  Widget _tools(BuildContext context) {
    final u = App.updater;
    return HeaderTools(children: [
      InkSearchField(hint: 'Filter your list', width: 220, onChanged: (v) => setState(() => filter = v)),
      const SizedBox(width: Gap.sm),
      _SortMenu(value: sort, onChanged: (s) => setState(() => sort = s)),
      const SizedBox(width: Gap.xs),
      InkIconButton(
        icon: Icons.sync_rounded,
        tooltip: 'Check for new episodes and chapters',
        onPressed: u.running || App.library.all(kind: kind).isEmpty ? null : () => _checkUpdates(context),
      ),
    ]);
  }

  Widget _selectionBar(BuildContext context, List<LibraryItem> shown) {
    final p = context.ink;
    final allSelected = shown.every((i) => selected.contains(i.entry.key));
    return Row(children: [
      Text('${selected.length} selected', style: InkType.title(p.ink)),
      const SizedBox(width: Gap.lg),
      InkButton(
        label: allSelected ? 'Select none' : 'Select all',
        dense: true,
        style: InkButtonStyle.ghost,
        onPressed: () => setState(() => allSelected ? selected.clear() : selected.addAll(shown.map((i) => i.entry.key))),
      ),
      InkButton(
        label: 'Mark read',
        dense: true,
        style: InkButtonStyle.ghost,
        onPressed: () {
          App.library.markReadMany(selected, true);
          setState(selected.clear);
        },
      ),
      InkButton(
        label: 'Mark unread',
        dense: true,
        style: InkButtonStyle.ghost,
        onPressed: () {
          App.library.markReadMany(selected, false);
          setState(selected.clear);
        },
      ),
      const SizedBox(width: Gap.xs),
      InkButton(label: 'Remove', icon: Icons.delete_outline_rounded, dense: true, style: InkButtonStyle.danger, onPressed: () => _remove(context, Set.of(selected))),
      const SizedBox(width: Gap.xs),
      InkIconButton(icon: Icons.close_rounded, tooltip: 'Done (Esc)', onPressed: () => setState(selected.clear)),
    ]);
  }

  Future<void> _itemMenu(BuildContext context, LibraryItem it, Offset pos) async {
    final r = await showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(pos.dx, pos.dy, pos.dx, pos.dy),
      items: [
        const PopupMenuItem(value: 'open', child: Text('Open')),
        const PopupMenuItem(value: 'select', child: Text('Select')),
        const PopupMenuDivider(),
        for (final st in ListStatus.values)
          CheckedPopupMenuItem(value: 'status:${st.name}', checked: it.listStatus == st, child: Text(st.label(it.entry.kind))),
        const PopupMenuDivider(),
        const PopupMenuItem(value: 'read', child: Text('Mark all as read')),
        const PopupMenuItem(value: 'unread', child: Text('Mark all as unread')),
        const PopupMenuItem(value: 'reset', child: Text('Reset progress')),
        const PopupMenuDivider(),
        PopupMenuItem(value: 'remove', child: Text('Remove from library', style: InkType.label(context.ink.danger))),
      ],
    );
    if (!context.mounted) return;
    if (r != null && r.startsWith('status:')) {
      App.library.editTracking(it.entry, (t) => t.status = ListStatus.values.byName(r.substring(7)));
      return;
    }
    switch (r) {
      case 'open':
        AppShell.of(context).openEntry(it.entry);
      case 'select':
        _toggle(it.entry.key);
      case 'read':
        App.library.markReadMany([it.entry.key], true);
      case 'unread':
        App.library.markReadMany([it.entry.key], false);
      case 'reset':
        final snap = App.library.resetProgress(it.entry.key);
        toast(context, 'Progress reset for “${it.entry.title}”', action: 'Undo', onAction: () => App.library.restore(snap));
      case 'remove':
        _remove(context, [it.entry.key]);
    }
  }
}

class _SortMenu extends StatelessWidget {
  const _SortMenu({required this.value, required this.onChanged});
  final _Sort value;
  final ValueChanged<_Sort> onChanged;

  static const _labels = {
    _Sort.recent: 'Recently opened',
    _Sort.added: 'Date added',
    _Sort.title: 'Title',
    _Sort.unread: 'Most unread',
    _Sort.score: 'Score',
  };

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<_Sort>(
      tooltip: 'Sort',
      onSelected: onChanged,
      position: PopupMenuPosition.under,
      itemBuilder: (_) => [
        for (final e in _labels.entries)
          CheckedPopupMenuItem(value: e.key, checked: e.key == value, child: Text(e.value)),
      ],
      child: IgnorePointer(
        child: isCompact(context)
            ? InkIconButton(icon: Icons.swap_vert_rounded, tooltip: '', onPressed: () {})
            : InkButton(label: _labels[value]!, icon: Icons.swap_vert_rounded, onPressed: () {}),
      ),
    );
  }
}

