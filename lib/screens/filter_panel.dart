import 'package:flutter/material.dart';

import '../platform/form_factor.dart';
import '../sources/filters.dart';
import '../theme/ink_theme.dart';
import '../ui/primitives.dart';

/// Opens the filter panel over the right edge of the window. Returns the edited
/// filters when applied, or null when dismissed.
Future<List<SourceFilter>?> showFilterPanel(
  BuildContext context, {
  required String sourceName,
  required List<SourceFilter> current,
  required List<SourceFilter> defaults,
  bool appliesToSearch = true,
}) {
  return showGeneralDialog<List<SourceFilter>>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Close filters',
    barrierColor: Colors.black.withValues(alpha: .45),
    transitionDuration: const Duration(milliseconds: 320),
    pageBuilder: (context, _, _) => Align(
      alignment: Alignment.centerRight,
      child: _FilterPanel(
        sourceName: sourceName,
        working: [for (final f in current) f.clone()],
        defaults: defaults,
        appliesToSearch: appliesToSearch,
      ),
    ),
    transitionBuilder: (context, a, _, child) {
      final c = CurvedAnimation(parent: a, curve: Curves.easeOutCubic, reverseCurve: Curves.easeInCubic);
      return SlideTransition(
        position: Tween(begin: const Offset(.25, 0), end: Offset.zero).animate(c),
        child: FadeTransition(opacity: c, child: child),
      );
    },
  );
}

class _FilterPanel extends StatefulWidget {
  const _FilterPanel({required this.sourceName, required this.working, required this.defaults, required this.appliesToSearch});
  final String sourceName;
  final List<SourceFilter> working;
  final List<SourceFilter> defaults;
  final bool appliesToSearch;

  @override
  State<_FilterPanel> createState() => _FilterPanelState();
}

class _FilterPanelState extends State<_FilterPanel> {
  String _q = '';
  void _changed() => setState(() {});

  void _reset() {
    for (var i = 0; i < widget.working.length && i < widget.defaults.length; i++) {
      widget.working[i].copyStateFrom(widget.defaults[i]);
    }
    _changed();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    final active = activeFilterCount(widget.working, widget.defaults);
    final media = MediaQuery.of(context);
    final tight = media.size.height - media.viewInsets.bottom < 340;
    final side = isCompact(context) ? 20.0 : 32.0;
    return Material(
      type: MaterialType.transparency,
      child: Container(
        width: 440,
        height: double.infinity,
        // Clear of a phone's status and navigation bars, and of its keyboard.
        padding: EdgeInsets.only(top: media.padding.top, right: media.padding.right, bottom: media.viewInsets.bottom > 0 ? media.viewInsets.bottom : media.padding.bottom),
        decoration: BoxDecoration(
          color: p.canvas,
          boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: .6), blurRadius: 40)],
        ),
        child: Stack(children: [
          // A gold hairline down the panel's open edge.
          Positioned(
            left: 0,
            top: 0,
            bottom: 0,
            width: 1,
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Colors.white.withValues(alpha: 0), Colors.white.withValues(alpha: .12), Colors.white.withValues(alpha: 0)],
                ),
              ),
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Little room (a phone on its side with the keyboard up): only the controls.
              if (!tight) Padding(
                padding: EdgeInsets.fromLTRB(side, 34, side - 12, 0),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('Filters', style: InkType.display(p.ink, size: 30).copyWith(fontWeight: FontWeight.w800)),
                      const SizedBox(height: 8),
                      Text(
                        active == 0 ? widget.sourceName : '${widget.sourceName}  ·  $active in use',
                        style: InkType.caption(p.inkMuted).copyWith(fontSize: 13.5),
                      ),
                    ]),
                  ),
                  InkIconButton(icon: Icons.close_rounded, tooltip: 'Close (Esc)', onPressed: () => Navigator.of(context).pop()),
                ]),
              ),
              SizedBox(height: tight ? 10 : 18),
              Padding(
                padding: EdgeInsets.symmetric(horizontal: side),
                child: InkSearchField(
                  hint: 'Search filters, genres, options',
                  width: double.infinity,
                  onChanged: (v) => setState(() => _q = v.trim().toLowerCase()),
                ),
              ),
              if (!widget.appliesToSearch)
                Padding(
                  padding: EdgeInsets.fromLTRB(side, 14, side, 0),
                  child: Text('This source can filter its catalogue but not a search; a search ignores them.', style: InkType.caption(p.inkFaint)),
                ),
              Expanded(
                child: ListView(
                  padding: EdgeInsets.fromLTRB(side, 18, side, 24),
                  children: [
                    for (final f in widget.working)
                      if (filterMatches(f, _q)) _FilterControl(filter: f, onChanged: _changed, query: _q),
                    if (_q.isNotEmpty && !widget.working.any((f) => filterMatches(f, _q)))
                      Padding(
                        padding: const EdgeInsets.only(top: 30),
                        child: Center(child: Text('No filter or option matches “$_q”.', style: InkType.body(p.inkMuted))),
                      ),
                  ],
                ),
              ),
              Container(
                padding: EdgeInsets.fromLTRB(26, tight ? 6 : 14, 26, tight ? 8 : 22),
                decoration: BoxDecoration(border: Border(top: BorderSide(color: Colors.white.withValues(alpha: .08)))),
                child: Row(children: [
                  InkButton(label: 'Reset', style: InkButtonStyle.ghost, onPressed: active == 0 ? null : _reset),
                  const Spacer(),
                  InkButton(label: 'Apply', style: InkButtonStyle.primary, onPressed: () => Navigator.of(context).pop(widget.working)),
                ]),
              ),
            ],
          ),
        ]),
      ),
    );
  }
}

bool _hit(String s, String q) => s.toLowerCase().contains(q);

/// Whether a filter has anything to show for the search [q] (empty: everything).
bool filterMatches(SourceFilter f, String q) {
  if (q.isEmpty) return true;
  if (f.type == FilterType.header || f.type == FilterType.separator) return false;
  if (_hit(f.name, q)) return true;
  return switch (f.type) {
    FilterType.select || FilterType.sort => f.options.any((o) => _hit(o, q)),
    FilterType.group => f.children.any((c) => filterMatches(c, q)),
    _ => false,
  };
}

class _FilterControl extends StatelessWidget {
  const _FilterControl({required this.filter, required this.onChanged, this.query = ''});
  final SourceFilter filter;
  final VoidCallback onChanged;

  /// The panel's search; when the filter's own name doesn't match, only matching options show.
  final String query;

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    final f = filter;
    final narrow = query.isNotEmpty && !_hit(f.name, query);
    bool shows(String option) => !narrow || _hit(option, query);
    Widget labelled(Widget child) => Padding(
          padding: const EdgeInsets.only(bottom: 22),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(f.name, style: InkType.heading(p.ink, size: 17).copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 10),
            child,
          ]),
        );

    switch (f.type) {
      case FilterType.header:
        return f.name.trim().isEmpty
            ? const SizedBox(height: 8)
            : Padding(
                padding: const EdgeInsets.only(bottom: 14, top: 4),
                child: Text(f.name, style: InkType.caption(p.inkMuted)),
              );
      case FilterType.separator:
        return Padding(padding: const EdgeInsets.only(bottom: 20, top: 2), child: Divider(color: Colors.white.withValues(alpha: .08)));
      case FilterType.text:
        return labelled(InkTextField(controller: _TextHolder.of(f), hint: 'Any', onSubmitted: (_) => onChanged()));
      case FilterType.check:
        return Padding(
          padding: const EdgeInsets.only(bottom: 16),
          child: Row(children: [
            Expanded(child: Text(f.name, style: InkType.label(p.ink))),
            InkSwitch(
              value: f.checked,
              onChanged: (v) {
                f.checked = v;
                onChanged();
              },
            ),
          ]),
        );
      case FilterType.tri:
        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Align(alignment: Alignment.centerLeft, child: _Chip.tri(f, onChanged)),
        );
      case FilterType.select:
        if (f.options.length > 14 && !narrow) {
          return labelled(_SelectMenu(filter: f, onChanged: onChanged));
        }
        return labelled(Wrap(spacing: 6, runSpacing: 8, children: [
          for (var i = 0; i < f.options.length; i++)
            if (shows(f.options[i])) _Chip(
              label: f.options[i],
              on: f.index == i,
              onTap: () {
                f.index = i;
                onChanged();
              },
            ),
        ]));
      case FilterType.sort:
        return labelled(Wrap(spacing: 6, runSpacing: 8, children: [
          for (var i = 0; i < f.options.length; i++)
            if (shows(f.options[i])) _Chip(
              label: f.options[i],
              on: f.index == i,
              trailing: f.index == i ? (f.ascending ? Icons.arrow_upward_rounded : Icons.arrow_downward_rounded) : null,
              tooltip: f.index == i ? 'Click again to reverse' : null,
              onTap: () {
                if (f.index == i) {
                  f.ascending = !f.ascending;
                } else {
                  f.index = i;
                }
                onChanged();
              },
            ),
        ]));
      case FilterType.group:
        final q = narrow ? query : '';
        final chips = f.children.where((c) => (c.type == FilterType.check || c.type == FilterType.tri) && filterMatches(c, q)).toList();
        final others = f.children.where((c) => c.type != FilterType.check && c.type != FilterType.tri && filterMatches(c, q)).toList();
        final on = f.children.where((c) => (c.type == FilterType.check && c.checked) || (c.type == FilterType.tri && c.index != Tri.ignore)).length;
        final hasTri = chips.any((c) => c.type == FilterType.tri);
        return labelled(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (on > 0)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text('$on picked', style: InkType.caption(p.seal).copyWith(fontWeight: FontWeight.w600)),
            ),
          if (hasTri && !narrow)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Text(touchUi ? 'Tap once to include, twice to exclude.' : 'Click once to include, twice to exclude.', style: InkType.caption(p.inkFaint)),
            ),
          if (chips.isNotEmpty)
            Wrap(spacing: 6, runSpacing: 8, children: [
              for (final c in chips)
                c.type == FilterType.tri
                    ? _Chip.tri(c, onChanged)
                    : _Chip(
                        label: c.name,
                        on: c.checked,
                        onTap: () {
                          c.checked = !c.checked;
                          onChanged();
                        },
                      ),
            ]),
          if (others.isNotEmpty) ...[
            if (chips.isNotEmpty) const SizedBox(height: 14),
            for (final c in others) _FilterControl(filter: c, onChanged: onChanged, query: q),
          ],
        ]));
    }
  }
}

/// Keeps a TextEditingController per text filter for the life of the panel.
class _TextHolder {
  static final _map = Expando<TextEditingController>();
  static TextEditingController of(SourceFilter f) {
    final c = _map[f];
    if (c != null) return c;
    final n = TextEditingController(text: f.text);
    n.addListener(() => f.text = n.text);
    return _map[f] = n;
  }
}

/// A word you can pick: painted over when chosen, struck through in vermilion when excluded.
class _Chip extends StatelessWidget {
  const _Chip({required this.label, required this.on, required this.onTap, this.excluded = false, this.trailing, this.tooltip});
  final String label;
  final bool on;
  final bool excluded;
  final VoidCallback onTap;
  final IconData? trailing;
  final String? tooltip;

  factory _Chip.tri(SourceFilter f, VoidCallback changed) => _Chip(
        label: f.name,
        on: f.index == Tri.include,
        excluded: f.index == Tri.exclude,
        tooltip: switch (f.index) { Tri.include => 'Included · click to exclude', Tri.exclude => 'Excluded · click to clear', _ => 'Click to include' },
        onTap: () {
          f.index = (f.index + 1) % 3;
          changed();
        },
      );

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    final chip = Hover(
      onTap: onTap,
      ring: 99,
      cursor: SystemMouseCursors.click,
      builder: (context, h) {
        final fg = on ? p.onStroke : (excluded ? p.danger : (h ? p.ink : p.ink.withValues(alpha: .75)));
        return GestureDetector(
          onTap: onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            height: 32,
            padding: const EdgeInsets.symmetric(horizontal: 13),
            decoration: BoxDecoration(
              color: on ? p.stroke : (excluded ? p.danger.withValues(alpha: .16) : Colors.white.withValues(alpha: h ? .12 : .06)),
              borderRadius: BorderRadius.circular(99),
              border: Border.all(color: excluded ? p.danger.withValues(alpha: .6) : Colors.transparent),
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              if (on && trailing == null) ...[Icon(Icons.check_rounded, size: 14, color: fg), const SizedBox(width: 5)],
              if (excluded) ...[Icon(Icons.remove_rounded, size: 14, color: fg), const SizedBox(width: 5)],
              Text(
                label,
                style: InkType.label(fg).copyWith(
                  fontSize: 13,
                  fontWeight: on ? FontWeight.w700 : FontWeight.w500,
                  decoration: excluded ? TextDecoration.lineThrough : null,
                  decorationColor: p.danger,
                ),
              ),
              if (trailing != null) ...[const SizedBox(width: 5), Icon(trailing, size: 13, color: fg)],
            ]),
          ),
        );
      },
    );
    return tooltip == null ? chip : Tooltip(message: tooltip!, child: chip);
  }
}

/// Long option lists (countries, years): a box that opens a searchable picker.
class _SelectMenu extends StatelessWidget {
  const _SelectMenu({required this.filter, required this.onChanged});
  final SourceFilter filter;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    final f = filter;
    Future<void> pick() async {
      final i = await showDialog<int>(context: context, builder: (_) => _OptionPicker(title: f.name, options: f.options, selected: f.index));
      if (i != null) {
        f.index = i;
        onChanged();
      }
    }

    return Hover(
      onTap: pick,
      ring: 10,
      cursor: SystemMouseCursors.click,
      builder: (context, h) => GestureDetector(
        onTap: pick,
        child: Container(
          height: 40,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: h ? .1 : .06),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Row(children: [
            Expanded(child: Text(f.options.elementAtOrNull(f.index) ?? '', overflow: TextOverflow.ellipsis, style: InkType.label(p.ink))),
            Text('${f.options.length}', style: InkType.numeric(p.inkFaint, size: 12)),
            const SizedBox(width: 8),
            Icon(Icons.search_rounded, size: 18, color: p.inkMuted),
          ]),
        ),
      ),
    );
  }
}

/// A list of options with a search box on top. Type to narrow, arrows to move, Enter to pick.
class _OptionPicker extends StatefulWidget {
  const _OptionPicker({required this.title, required this.options, required this.selected});
  final String title;
  final List<String> options;
  final int selected;

  @override
  State<_OptionPicker> createState() => _OptionPickerState();
}

class _OptionPickerState extends State<_OptionPicker> {
  String _q = '';

  List<int> get _shown => [for (var i = 0; i < widget.options.length; i++) if (_q.isEmpty || _hit(widget.options[i], _q)) i];

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    final shown = _shown;
    return Dialog(
      backgroundColor: p.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440, maxHeight: 560),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 22, 22, 14),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(widget.title, style: InkType.heading(p.ink, size: 20).copyWith(fontWeight: FontWeight.w800)),
            const SizedBox(height: 14),
            InkSearchField(
              hint: 'Search ${widget.options.length} options',
              width: double.infinity,
              autofocus: true,
              onChanged: (v) => setState(() => _q = v.trim().toLowerCase()),
              onSubmitted: (_) {
                if (shown.isNotEmpty) Navigator.pop(context, shown.first);
              },
            ),
            const SizedBox(height: 10),
            Flexible(
              child: shown.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text('Nothing matches.', textAlign: TextAlign.center, style: InkType.body(p.inkMuted)),
                    )
                  : ListView.builder(
                      shrinkWrap: true,
                      itemCount: shown.length,
                      itemBuilder: (context, k) {
                        final i = shown[k];
                        final sel = i == widget.selected;
                        return Hover(
                          onTap: () => Navigator.pop(context, i),
                          ring: 8,
                          cursor: SystemMouseCursors.click,
                          builder: (context, h) => GestureDetector(
                            onTap: () => Navigator.pop(context, i),
                            child: Container(
                              height: 42,
                              padding: const EdgeInsets.symmetric(horizontal: 12),
                              decoration: BoxDecoration(
                                color: h ? Colors.white.withValues(alpha: .08) : Colors.transparent,
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Row(children: [
                                SizedBox(width: 26, child: sel ? Icon(Icons.check_rounded, size: 18, color: p.seal) : null),
                                Expanded(
                                  child: Text(widget.options[i],
                                      overflow: TextOverflow.ellipsis,
                                      style: InkType.label(sel ? p.ink : p.ink.withValues(alpha: .85)).copyWith(fontWeight: sel ? FontWeight.w700 : FontWeight.w500)),
                                ),
                              ]),
                            ),
                          ),
                        );
                      },
                    ),
            ),
          ]),
        ),
      ),
    );
  }
}
