import 'package:flutter/material.dart';

import '../core/models.dart';
import '../core/services.dart';
import '../theme/ink_theme.dart';
import '../ui/primitives.dart';

/// Your record of one title: list status, score, progress, dates, rewatches, notes.
class TrackPanel extends StatelessWidget {
  const TrackPanel({super.key, required this.entry, required this.units});
  final Entry entry;
  final List<Unit> units;

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    return ListenableBuilder(
      listenable: App.library,
      builder: (context, _) {
        final it = App.library[entry.key];
        final t = it?.tracking ?? Tracking();
        final current = (it?.inLibrary ?? false) ? it!.listStatus : null;
        void edit(void Function(Tracking t) f) => App.library.editTracking(entry, f);
        final done = it?.doneCount ?? 0;
        final total = it?.totalCount ?? (units.isEmpty ? null : units.length);
        final kind = entry.kind;

        Widget stepper(String label, String value, VoidCallback? minus, VoidCallback? plus) => Row(mainAxisSize: MainAxisSize.min, children: [
              Text(label, style: InkType.caption(p.inkMuted)),
              const SizedBox(width: 8),
              InkIconButton(icon: Icons.remove_rounded, tooltip: 'Less', size: 30, onPressed: minus),
              ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 44),
                child: Text(value, textAlign: TextAlign.center, style: InkType.numeric(p.ink, size: 15).copyWith(fontWeight: FontWeight.w700)),
              ),
              InkIconButton(icon: Icons.add_rounded, tooltip: 'More', size: 30, onPressed: plus),
            ]);

        Future<void> pickDate(bool start) async {
          final now = DateTime.now();
          final d = await showDatePicker(
            context: context,
            firstDate: DateTime(1960),
            lastDate: now.add(const Duration(days: 1)),
            initialDate: (start ? t.startedAt : t.finishedAt) ?? now,
          );
          if (d != null) edit((t) => start ? t.startedAt = d : t.finishedAt = d);
        }

        Future<void> notes() async {
          final c = TextEditingController(text: t.notes);
          final r = await showDialog<String>(
            context: context,
            builder: (context) => AlertDialog(
              title: const Text('Notes'),
              content: SizedBox(
                width: 420,
                child: TextField(controller: c, autofocus: true, maxLines: 6, minLines: 3, decoration: const InputDecoration(hintText: 'Anything you want to remember')),
              ),
              actions: [
                TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
                FilledButton(onPressed: () => Navigator.pop(context, c.text), child: const Text('Save')),
              ],
            ),
          );
          c.dispose();
          if (r != null) edit((t) => t.notes = r.trim());
        }

        String date(DateTime? d) => d == null ? 'Not set' : '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

        return Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: p.surface.withValues(alpha: .78),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: p.hairline),
          ),
          child: FocusTraversalGroup(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Text('Your list', style: InkType.heading(p.ink, size: 16).copyWith(fontWeight: FontWeight.w700)),
                const Spacer(),
                if (t.malId != null) Text('MAL #${t.malId}', style: InkType.caption(p.inkFaint)),
              ]),
              const SizedBox(height: 12),
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (final s in ListStatus.values)
                  ChoicePill(
                    label: s.label(kind),
                    selected: current == s,
                    onTap: () => edit((t) => t.status = s),
                  ),
              ]),
              const SizedBox(height: 14),
              Wrap(spacing: 26, runSpacing: 10, crossAxisAlignment: WrapCrossAlignment.center, children: [
                stepper(
                  'Score',
                  t.score == null ? '–' : '★ ${t.score}',
                  t.score == null ? null : () => edit((t) => t.score = t.score! <= 1 ? null : t.score! - 1),
                  (t.score ?? 0) >= 10 ? null : () => edit((t) => t.score = (t.score ?? 0) + 1),
                ),
                stepper(
                  kind == MediaKind.anime ? 'Episodes' : 'Chapters',
                  '$done / ${total ?? '?'}',
                  done <= 0 ? null : () => edit((t) => t.manualProgress = done - 1),
                  total != null && done >= total ? null : () => edit((t) => t.manualProgress = done + 1),
                ),
                stepper(
                  kind == MediaKind.anime ? 'Rewatched' : 'Reread',
                  '${t.repeats}×',
                  t.repeats <= 0 ? null : () => edit((t) => t.repeats--),
                  () => edit((t) => t.repeats++),
                ),
              ]),
              const SizedBox(height: 10),
              Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
                InkButton(label: 'Started ${date(t.startedAt)}', icon: Icons.event_rounded, dense: true, style: InkButtonStyle.ghost, onPressed: () => pickDate(true)),
                InkButton(label: 'Finished ${date(t.finishedAt)}', icon: Icons.event_available_rounded, dense: true, style: InkButtonStyle.ghost, onPressed: () => pickDate(false)),
                InkButton(label: t.notes.isEmpty ? 'Add notes' : 'Notes', icon: Icons.notes_rounded, dense: true, style: InkButtonStyle.ghost, onPressed: notes),
              ]),
              if (t.notes.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(t.notes, maxLines: 3, overflow: TextOverflow.ellipsis, style: InkType.caption(p.inkMuted)),
              ],
            ]),
          ),
        );
      },
    );
  }
}
