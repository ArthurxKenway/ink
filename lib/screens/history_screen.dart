import 'package:flutter/material.dart';

import '../platform/form_factor.dart';
import '../core/models.dart';
import '../core/services.dart';
import '../theme/ink_theme.dart';
import '../ui/art.dart';
import '../ui/cover.dart';
import '../ui/primitives.dart';
import '../ui/shell.dart';
import 'unit_opener.dart';

class HistoryScreen extends StatelessWidget {
  const HistoryScreen({super.key});

  String _day(DateTime t) {
    final now = DateTime.now();
    final d = DateTime(now.year, now.month, now.day).difference(DateTime(t.year, t.month, t.day)).inDays;
    if (d == 0) return 'Today';
    if (d == 1) return 'Yesterday';
    if (d < 7) return const ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'][t.weekday - 1];
    return relativeTime(t);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: App.library,
      builder: (context, _) {
        final items = App.library.history();
        final groups = <String, List<LibraryItem>>{};
        for (final i in items) {
          (groups[_day(i.lastOpenedAt!)] ??= []).add(i);
        }
        return CustomScrollView(
          slivers: [
            SliverToBoxAdapter(
              child: PageHeader(
                title: 'History',
                subtitle: items.isEmpty ? null : '${items.length} title${items.length == 1 ? '' : 's'}, newest first',
                trailing: items.isEmpty
                    ? null
                    : InkButton(
                        label: 'Clear history',
                        icon: Icons.delete_sweep_outlined,
                        style: InkButtonStyle.ghost,
                        onPressed: () {
                          final snap = App.library.clearHistory();
                          toast(context, 'History cleared', action: 'Undo', onAction: () => App.library.restore(snap));
                        },
                      ),
              ),
            ),
            if (items.isEmpty)
              const SliverFillRemaining(
                hasScrollBody: false,
                child: Notice(
                  title: 'A clean page',
                  body: 'Every chapter and episode you open lands here, newest on top, so you can pick up the thread.',
                ),
              )
            else
              SliverPadding(
                padding: EdgeInsets.fromLTRB(Gap.page, Gap.lg, Gap.page, Gap.page),
                sliver: SliverList.list(
                  children: [
                    for (final g in groups.entries) ...[
                      Padding(padding: const EdgeInsets.only(top: Gap.xl, bottom: Gap.sm, left: 12), child: SectionLabel(g.key, count: g.value.length)),
                      for (final it in g.value) _HistoryRow(item: it),
                    ],
                  ],
                ),
              ),
          ],
        );
      },
    );
  }
}

class _HistoryRow extends StatelessWidget {
  const _HistoryRow({required this.item});
  final LibraryItem item;

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    final unit = item.lastUnit;
    final t = item.lastOpenedAt!;
    void open() => AppShell.of(context).openEntry(item.entry);
    return Hover(
      onTap: open,
      ring: 12,
      onFocus: () => Spotlight.entry(item.entry),
      cursor: SystemMouseCursors.click,
      builder: (context, h) => GestureDetector(
        onTap: open,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          height: 88,
          margin: const EdgeInsets.only(bottom: 4),
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(color: p.ink.withValues(alpha: h ? .08 : 0), borderRadius: BorderRadius.circular(12)),
          child: Row(children: [
            SizedBox(
              width: 52,
              child: Text(
                '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}',
                style: InkType.numeric(p.inkFaint, size: 13.5),
              ),
            ),
            const SizedBox(width: 12),
            SizedBox(width: 46, height: 68, child: CoverImage(entry: item.entry, radius: 8)),
            const SizedBox(width: 18),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(item.entry.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: InkType.title(p.ink).copyWith(fontSize: 16.5, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 4),
                  Text(
                    [unit?.name ?? '', App.extensions.refOf(item.entry.sourceId)?.name ?? ''].where((s) => s.isNotEmpty).join('  ·  '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: InkType.caption(p.inkMuted).copyWith(fontSize: 13),
                  ),
                ],
              ),
            ),
            AnimatedOpacity(
              opacity: h || touchUi ? 1 : 0,
              duration: const Duration(milliseconds: 120),
              child: Row(children: [
                // A tap on the row opens it too; phones have no room for the button.
                if (unit != null && !isCompact(context))
                  InkButton(
                    label: 'Resume',
                    dense: true,
                    icon: item.entry.kind.reads ? Icons.menu_book_rounded : Icons.play_arrow_rounded,
                    onPressed: () => openUnit(context, item.entry, unit, item.units),
                  ),
                const SizedBox(width: 6),
                InkIconButton(
                  icon: Icons.close_rounded,
                  tooltip: 'Remove from history',
                  onPressed: () {
                    final snap = App.library.snapshot([item.entry.key]);
                    App.library.removeFromHistory(item);
                    toast(context, 'Removed from history', action: 'Undo', onAction: () => App.library.restore(snap));
                  },
                ),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}
