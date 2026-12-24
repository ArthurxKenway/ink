import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../ui/phone_full_screen.dart';
import '../platform/form_factor.dart';
import '../core/models.dart';
import '../core/services.dart';
import '../core/store.dart';
import '../reader/chapter_document.dart';
import '../sources/source.dart';
import '../theme/ink_theme.dart';
import '../ui/brand.dart';
import '../ui/primitives.dart';

/// Full-window novel reader.
class ReaderScreen extends StatefulWidget {
  const ReaderScreen({super.key, required this.entry, required this.units, required this.start});
  final Entry entry;
  final List<Unit> units;
  final Unit start;

  @override
  State<ReaderScreen> createState() => _ReaderScreenState();
}

class _ReaderScreenState extends State<ReaderScreen> {
  late int index = widget.units.indexWhere((u) => u.path == widget.start.path).clamp(0, widget.units.length - 1);
  final Map<int, Future<ChapterDocument>> _cache = {};
  final _scroll = ScrollController();
  final _focus = FocusNode();
  bool chrome = true;
  bool settingsOpen = false;
  double fraction = 0;
  Timer? _saveTimer;
  Timer? _hideTimer;
  NovelSource? _source;

  Unit get unit => widget.units[index];
  ReaderPrefs get prefs => App.settings.reader;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    _open(index, restore: true);
  }

  @override
  void dispose() {
    _saveProgress();
    _saveTimer?.cancel();
    _hideTimer?.cancel();
    _scroll.dispose();
    _focus.dispose();
    super.dispose();
  }

  /// Cached per chapter; failed loads are evicted by the retry button / prefetch handler.
  Future<ChapterDocument> _doc(int i) => _cache[i] ??= _fetch(i);

  Future<ChapterDocument> _fetch(int i) async {
    final s = _source ??= await App.extensions.source(widget.entry.sourceId) as NovelSource;
    final htmlText = await s.chapter(widget.units[i]);
    return ChapterDocument.parse(htmlText, baseUrl: App.extensions.refOf(widget.entry.sourceId)?.site, title: widget.units[i].name);
  }

  Future<void> _open(int i, {bool restore = false}) async {
    _saveProgress();
    setState(() {
      index = i;
      fraction = 0;
    });
    App.library.markOpened(widget.entry, unit, widget.units);
    if (_scroll.hasClients) _scroll.jumpTo(0);
    final saved = App.library[widget.entry.key]?.progress[unit.path];
    try {
      await _doc(i);
      if (restore && saved != null && !saved.read && saved.position > .02) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (_scroll.hasClients) _scroll.jumpTo(_scroll.position.maxScrollExtent * saved.position);
        });
      }
    } catch (_) {}
    // Warm the next chapter.
    if (i + 1 < widget.units.length) {
      unawaited(_doc(i + 1).then((_) {}, onError: (_) {
        _cache.remove(i + 1);
      }));
    }
    if (mounted) _focus.requestFocus();
  }

  void _onScroll() {
    if (!_scroll.hasClients) return;
    final max = _scroll.position.maxScrollExtent;
    final f = max <= 0 ? 1.0 : (_scroll.offset / max).clamp(0.0, 1.0);
    if ((f - fraction).abs() > .002) setState(() => fraction = f);
    if (chrome && _scroll.offset > 80 && !settingsOpen) setState(() => chrome = false);
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 800), _saveProgress);
  }

  void _saveProgress() {
    if (!mounted && fraction == 0) return;
    App.library.setProgress(widget.entry, unit, position: fraction, read: fraction > .97 ? true : null);
  }

  void _go(int delta) {
    final n = index + delta;
    if (n < 0 || n >= widget.units.length) return;
    if (delta > 0) App.library.setProgress(widget.entry, unit, position: 1, read: true);
    _open(n);
  }

  void _page(int dir) {
    if (!_scroll.hasClients) return;
    final h = _scroll.position.viewportDimension * .88;
    _scroll.animateTo((_scroll.offset + dir * h).clamp(0, _scroll.position.maxScrollExtent),
        duration: const Duration(milliseconds: 220), curve: Curves.easeOutCubic);
  }

  void _showChrome() {
    if (!chrome) setState(() => chrome = true);
    _hideTimer?.cancel();
    _hideTimer = Timer(const Duration(seconds: 3), () {
      if (mounted && !settingsOpen && _scroll.hasClients && _scroll.offset > 80) setState(() => chrome = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: App.settings,
      builder: (context, _) {
        final bg = Color(prefs.theme.bg), fg = Color(prefs.theme.fg);
        final dark = ThemeData.estimateBrightnessForColor(bg) == Brightness.dark;
        final look = InkType.look;
        final pal = look.dark == dark ? look.palette : (dark ? InkPalette.night : InkPalette.paper);
        return Theme(
          data: buildInkTheme(look, palette: pal),
          child: CallbackShortcuts(
            bindings: {
              const SingleActivator(LogicalKeyboardKey.arrowRight): () => _go(1),
              const SingleActivator(LogicalKeyboardKey.arrowLeft): () => _go(-1),
              const SingleActivator(LogicalKeyboardKey.space): () => _page(1),
              const SingleActivator(LogicalKeyboardKey.space, shift: true): () => _page(-1),
              const SingleActivator(LogicalKeyboardKey.pageDown): () => _page(1),
              const SingleActivator(LogicalKeyboardKey.pageUp): () => _page(-1),
              const SingleActivator(LogicalKeyboardKey.escape): () => settingsOpen ? setState(() => settingsOpen = false) : Navigator.of(context).maybePop(),
            },
            child: Focus(
              focusNode: _focus,
              autofocus: true,
              child: PhoneFullScreen(background: bg, child: Scaffold(
                backgroundColor: bg,
                body: MouseRegion(
                  onHover: (e) {
                    if (e.position.dy < 90) _showChrome();
                  },
                  child: Stack(
                    children: [
                      Positioned.fill(child: _body(context, fg, bg)),
                      // Reading progress along the top edge.
                      Positioned(top: 0, left: 0, right: 0, child: ProgressLine(fraction, height: 2, track: Colors.transparent)),
                      AnimatedPositioned(
                        duration: const Duration(milliseconds: 200),
                        curve: Curves.easeOutCubic,
                        top: chrome ? 0 : -64,
                        left: 0,
                        right: 0,
                        child: _topBar(context, fg, bg),
                      ),
                      if (settingsOpen)
                        Positioned(top: 60, right: 20, child: _ReaderSettings(onClose: () => setState(() => settingsOpen = false))),
                    ],
                  ),
                ),
              )),
            ),
          ),
        );
      },
    );
  }

  Widget _topBar(BuildContext context, Color fg, Color bg) {
    final muted = fg.withValues(alpha: .55);
    return Container(
      height: 56,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      decoration: BoxDecoration(
        color: bg.withValues(alpha: .94),
        border: Border(bottom: BorderSide(color: context.ink.gold.withValues(alpha: .16))),
      ),
      child: Row(
        children: [
          InkIconButton(icon: Icons.arrow_back_rounded, tooltip: 'Back (Esc)', color: fg, onPressed: () => Navigator.of(context).maybePop()),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(widget.entry.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: InkType.caption(muted)),
                Text(unit.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: InkType.title(fg)),
              ],
            ),
          ),
          if (!isCompact(context)) Text('${index + 1} / ${widget.units.length}', style: InkType.numeric(muted)),
          if (!isCompact(context)) const SizedBox(width: 14),
          InkIconButton(icon: Icons.chevron_left_rounded, tooltip: 'Previous chapter (←)', color: fg, onPressed: index > 0 ? () => _go(-1) : null),
          InkIconButton(icon: Icons.chevron_right_rounded, tooltip: 'Next chapter (→)', color: fg, onPressed: index + 1 < widget.units.length ? () => _go(1) : null),
          const SizedBox(width: 6),
          InkIconButton(icon: Icons.text_fields_rounded, tooltip: 'Reading settings', color: fg, active: settingsOpen, onPressed: () => setState(() => settingsOpen = !settingsOpen)),
        ],
      ),
    );
  }

  Widget _body(BuildContext context, Color fg, Color bg) {
    return FutureBuilder<ChapterDocument>(
      key: ValueKey(index),
      future: _doc(index),
      builder: (context, snap) {
        if (snap.hasError) {
          return Theme(
            data: Theme.of(context),
            child: ErrorNotice(
              error: snap.error!,
              title: 'This chapter didn’t load',
              onRetry: () {
                _cache.remove(index);
                setState(() {});
              },
            ),
          );
        }
        if (!snap.hasData) {
          return Center(
            child: SizedBox(
              width: prefs.width,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final w in [.9, 1.0, .95, .7, 1.0, .85]) ...[
                    FractionallySizedBox(widthFactor: w, child: Container(height: 12, color: fg.withValues(alpha: .07))),
                    const SizedBox(height: 14),
                  ],
                ],
              ),
            ),
          );
        }
        final doc = snap.data!;
        final family = prefs.serif ? InkType.serif : InkType.ui;
        final base = InkType.prose(fg, size: prefs.fontSize, height: prefs.lineHeight).copyWith(fontFamily: family);
        final minutes = (doc.wordCount / 230).ceil();
        return SelectionArea(
          child: Scrollbar(
            controller: _scroll,
            child: SingleChildScrollView(
              controller: _scroll,
              padding: const EdgeInsets.only(top: 96, bottom: 80),
              child: Center(
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: prefs.width),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 24),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        // A chapter opens like one in a printed book: centred, a numeral, an ornament.
                        Text('${index + 1}', textAlign: TextAlign.center, style: InkType.numeral(context.ink.gold.withValues(alpha: .85), size: prefs.fontSize * 2.6)),
                        const SizedBox(height: 18),
                        Text(unit.name, textAlign: TextAlign.center, style: InkType.hero(fg, size: prefs.fontSize * 1.45).copyWith(fontStyle: FontStyle.italic)),
                        const SizedBox(height: 18),
                        Center(child: Flourish(width: 160, color: context.ink.gold)),
                        const SizedBox(height: 12),
                        Text('${doc.wordCount} words  ·  about $minutes min', textAlign: TextAlign.center, style: InkType.caption(fg.withValues(alpha: .45))),
                        SizedBox(height: prefs.fontSize * 2.6),
                        for (final b in doc.blocks) _block(b, base, fg),
                        const SizedBox(height: 56),
                        _chapterEnd(fg),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _block(Block b, TextStyle base, Color fg) {
    final gap = prefs.fontSize * .9;
    switch (b) {
      case Para():
        final t = Text.rich(
          TextSpan(children: [
            for (final r in b.runs)
              TextSpan(
                text: r.text,
                style: TextStyle(
                  fontStyle: r.italic ? FontStyle.italic : null,
                  fontWeight: r.bold ? FontWeight.w600 : null,
                  fontVariations: r.bold ? const [FontVariation('wght', 620)] : null,
                ),
              ),
          ]),
          style: base,
          textAlign: b.center ? TextAlign.center : (prefs.justify ? TextAlign.justify : TextAlign.start),
        );
        return Padding(
          padding: EdgeInsets.only(bottom: gap),
          child: b.quote
              ? Container(
                  padding: const EdgeInsets.only(left: 18),
                  decoration: BoxDecoration(border: Border(left: BorderSide(color: fg.withValues(alpha: .2), width: 2))),
                  child: DefaultTextStyle.merge(style: TextStyle(color: fg.withValues(alpha: .8)), child: t),
                )
              : t,
        );
      case Heading():
        return Padding(
          padding: EdgeInsets.only(top: gap, bottom: gap),
          child: Text(b.text, style: base.copyWith(fontSize: prefs.fontSize * 1.15, fontWeight: FontWeight.w600, fontVariations: const [FontVariation('wght', 600)])),
        );
      case SceneBreak():
        return Padding(
          padding: EdgeInsets.symmetric(vertical: gap * 1.2),
          child: Center(child: Text('⁂', style: base.copyWith(color: fg.withValues(alpha: .4)))),
        );
      case Picture():
        return Padding(
          padding: EdgeInsets.only(bottom: gap),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: Image.network(App.http.imageUrl(b.src, const {}), errorBuilder: (_, _, _) => const SizedBox.shrink()),
          ),
        );
    }
  }

  Widget _chapterEnd(Color fg) {
    final hasNext = index + 1 < widget.units.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Center(child: Container(width: 40, height: 1, color: fg.withValues(alpha: .25))),
        const SizedBox(height: 40),
        if (hasNext)
          Hover(
            onTap: () => _go(1),
            cursor: SystemMouseCursors.click,
            builder: (context, h) => GestureDetector(
              onTap: () => _go(1),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 120),
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: fg.withValues(alpha: h ? .3 : .14)),
                ),
                child: Row(children: [
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('Next chapter'.caps, style: InkType.overline(context.ink.gold)),
                      const SizedBox(height: 6),
                      Text(widget.units[index + 1].name, style: InkType.heading(fg)),
                    ]),
                  ),
                  Icon(Icons.arrow_forward_rounded, color: fg.withValues(alpha: .6)),
                ]),
              ),
            ),
          )
        else
          Column(children: [
            Enso(size: 52, color: fg.withValues(alpha: .35)),
            const SizedBox(height: Gap.lg),
            Text('You’re caught up.', textAlign: TextAlign.center, style: InkType.heading(fg.withValues(alpha: .7))),
            const SizedBox(height: 6),
            Text('New chapters show up when you check for updates in the Library.', textAlign: TextAlign.center, style: InkType.caption(fg.withValues(alpha: .45))),
          ]),
      ],
    );
  }
}

class _ReaderSettings extends StatelessWidget {
  const _ReaderSettings({required this.onClose});
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    final r = App.settings.reader;
    void set(void Function(ReaderPrefs r) f) => App.settings.update((s) => f(s.reader));
    Widget row(String label, Widget child, [String? value]) => Padding(
          padding: const EdgeInsets.only(bottom: 14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Text(label, style: InkType.caption(p.inkMuted)),
              const Spacer(),
              if (value != null) Text(value, style: InkType.numeric(p.inkFaint, size: 11)),
            ]),
            const SizedBox(height: 10),
            child,
          ]),
        );
    return Material(
      color: p.surface,
      elevation: 12,
      shadowColor: Colors.black54,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        width: 300,
        padding: const EdgeInsets.fromLTRB(18, 16, 18, 6),
        decoration: BoxDecoration(borderRadius: BorderRadius.circular(8), border: Border.all(color: p.hairline)),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              Text('Reading', style: InkType.title(p.ink)),
              const Spacer(),
              InkIconButton(icon: Icons.close_rounded, tooltip: 'Close', size: 26, onPressed: onClose),
            ]),
            const SizedBox(height: 10),
            row(
              'Theme',
              Row(children: [
                for (final t in ReaderTheme.values)
                  Expanded(
                    child: GestureDetector(
                      onTap: () => set((r) => r.theme = t),
                      child: MouseRegion(
                        cursor: SystemMouseCursors.click,
                        child: Container(
                          height: 38,
                          margin: const EdgeInsets.only(right: 6),
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: Color(t.bg),
                            borderRadius: BorderRadius.circular(5),
                            border: Border.all(color: r.theme == t ? p.seal : p.hairline, width: r.theme == t ? 1.6 : 1),
                          ),
                          child: Text('Aa', style: InkType.prose(Color(t.fg), size: 15, height: 1)),
                        ),
                      ),
                    ),
                  ),
              ]),
            ),
            row('Size', Slider(value: r.fontSize, min: 14, max: 28, divisions: 14, onChanged: (v) => set((r) => r.fontSize = v)), '${r.fontSize.round()}px'),
            row('Line spacing', Slider(value: r.lineHeight, min: 1.3, max: 2.2, divisions: 9, onChanged: (v) => set((r) => r.lineHeight = v)), r.lineHeight.toStringAsFixed(1)),
            row('Column width', Slider(value: r.width, min: 520, max: 960, divisions: 11, onChanged: (v) => set((r) => r.width = v)), '${r.width.round()}'),
            const SizedBox(height: 4),
            Row(children: [
              Expanded(child: Text('Serif typeface', style: InkType.label(p.ink))),
              InkSwitch(value: r.serif, onChanged: (v) => set((r) => r.serif = v)),
            ]),
            Row(children: [
              Expanded(child: Text('Justify text', style: InkType.label(p.ink))),
              InkSwitch(value: r.justify, onChanged: (v) => set((r) => r.justify = v)),
            ]),
            const SizedBox(height: 12),
          ],
        ),
      ),
    );
  }
}
