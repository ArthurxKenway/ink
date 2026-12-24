import 'dart:async';
import 'dart:collection';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter/services.dart';

import '../ui/phone_full_screen.dart';
import '../platform/form_factor.dart';
import '../core/models.dart';
import '../core/services.dart';
import '../sources/source.dart';
import '../theme/ink_theme.dart';
import '../ui/primitives.dart';

/// How manga pages are laid out.
enum MangaMode {
  strip('Long strip', Icons.view_day_outlined),
  pages('Pages, left to right', Icons.auto_stories_outlined),
  pagesRtl('Pages, right to left', Icons.auto_stories_rounded);

  const MangaMode(this.label, this.icon);
  final String label;
  final IconData icon;

  static MangaMode byName(String? n) => values.where((m) => m.name == n).firstOrNull ?? strip;
}

/// Full-window manga reader: a long strip or one page at a time.
class MangaReaderScreen extends StatefulWidget {
  const MangaReaderScreen({super.key, required this.entry, required this.units, required this.start});
  final Entry entry;
  final List<Unit> units;
  final Unit start;

  @override
  State<MangaReaderScreen> createState() => _MangaReaderScreenState();
}

class _MangaReaderScreenState extends State<MangaReaderScreen> {
  late int index = widget.units.indexWhere((u) => u.path == widget.start.path).clamp(0, widget.units.length - 1);
  MangaSource? _source;
  List<MangaPage>? _pages;
  Object? _error;
  int page = 0;
  bool chrome = true;
  final _focus = FocusNode();
  final _scroll = ScrollController();
  PageController? _pager;
  final Map<int, GlobalKey> _keys = {};
  Timer? _save;
  Timer? _hide;

  /// Pictures already loaded, newest last; the oldest go first.
  final LinkedHashMap<String, Future<Uint8List>> _images = LinkedHashMap();

  Unit get unit => widget.units[index];
  MangaMode get mode => MangaMode.byName(App.settings.mangaMode);
  double get width => App.settings.mangaWidth;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    _open(index, restore: true);
  }

  @override
  void dispose() {
    _saveNow();
    _save?.cancel();
    _hide?.cancel();
    _scroll.dispose();
    _pager?.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _open(int i, {bool restore = false, bool atEnd = false}) async {
    if (_pages != null) _saveNow();
    setState(() {
      index = i;
      _pages = null;
      _error = null;
      page = 0;
      _keys.clear();
    });
    App.library.markOpened(widget.entry, unit, widget.units);
    try {
      final s = _source ??= await App.extensions.source(widget.entry.sourceId) as MangaSource;
      final pages = await s.pages(unit);
      if (!mounted || index != i) return;
      var start = 0;
      final saved = App.library[widget.entry.key]?.progress[unit.path];
      if (restore && saved != null && !saved.read && pages.length > 1) start = (saved.position * (pages.length - 1)).round();
      if (atEnd) start = pages.length - 1;
      _pager?.dispose();
      _pager = PageController(initialPage: start);
      setState(() {
        _pages = pages;
        page = start;
      });
      if (mode == MangaMode.strip && start > 0) WidgetsBinding.instance.addPostFrameCallback((_) => _jumpStrip(start));
      _prefetch(start);
    } catch (e) {
      if (mounted && index == i) setState(() => _error = e);
    }
    if (mounted) _focus.requestFocus();
  }

  String _key(MangaPage p) => '${unit.path}#${p.index}#${p.url}#${p.imageUrl}';

  Future<Uint8List> _image(MangaPage p) {
    final k = _key(p);
    final have = _images.remove(k);
    if (have != null) return _images[k] = have;
    final f = _source!.image(p);
    _images[k] = f;
    f.catchError((_) {
      _images.remove(k);
      return Uint8List(0);
    });
    while (_images.length > 40) {
      _images.remove(_images.keys.first);
    }
    return f;
  }

  /// Loads a few pages ahead of [from].
  void _prefetch(int from) {
    final pages = _pages;
    if (pages == null || _source == null) return;
    for (var i = from; i < from + 4 && i < pages.length; i++) {
      unawaited(_image(pages[i]).then((_) {}, onError: (_) {}));
    }
  }

  void _setPage(int p) {
    if (p == page) return;
    setState(() => page = p);
    _prefetch(p + 1);
    _save?.cancel();
    _save = Timer(const Duration(milliseconds: 800), _saveNow);
  }

  void _saveNow() {
    final n = _pages?.length ?? 0;
    if (n == 0) return;
    final f = n <= 1 ? 1.0 : page / (n - 1);
    App.library.setProgress(widget.entry, unit, position: f, read: page >= n - 1 ? true : null);
  }

  void _chapter(int delta, {bool atEnd = false}) {
    final n = index + delta;
    if (n < 0 || n >= widget.units.length) return;
    if (delta > 0) App.library.setProgress(widget.entry, unit, position: 1, read: true);
    _open(n, atEnd: atEnd);
  }

  // ------------------------------------------------------------ strip

  void _onScroll() {
    final pages = _pages;
    if (pages == null || !_scroll.hasClients) return;
    // The page whose top has passed a third of the way down the window.
    final line = MediaQuery.sizeOf(context).height / 3;
    var current = 0;
    for (var i = 0; i < pages.length; i++) {
      final box = _keys[i]?.currentContext?.findRenderObject() as RenderBox?;
      if (box == null || !box.attached) continue;
      final y = box.localToGlobal(Offset.zero).dy;
      if (y <= line) current = i;
      if (y > line) break;
    }
    _setPage(current);
    if (chrome && _scroll.offset > 120) setState(() => chrome = false);
  }

  void _jumpStrip(int i) {
    // Page heights aren't known until their pictures load, so step toward it.
    final ctx = _keys[i]?.currentContext;
    if (ctx != null) {
      Scrollable.ensureVisible(ctx, duration: const Duration(milliseconds: 200));
    } else if (_scroll.hasClients) {
      _scroll.jumpTo((_scroll.position.maxScrollExtent * i / ((_pages?.length ?? 1) - 1).clamp(1, 1 << 20)).clamp(0, _scroll.position.maxScrollExtent));
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final c = _keys[i]?.currentContext;
        if (c != null) Scrollable.ensureVisible(c);
      });
    }
  }

  void _stripBy(double screens) {
    if (!_scroll.hasClients) return;
    final h = _scroll.position.viewportDimension * screens;
    _scroll.animateTo((_scroll.offset + h).clamp(0, _scroll.position.maxScrollExtent), duration: const Duration(milliseconds: 200), curve: Curves.easeOutCubic);
  }

  // ------------------------------------------------------------ pages

  void _turn(int dir) {
    final pages = _pages;
    if (pages == null) return;
    if (mode == MangaMode.strip) return _stripBy(dir * .85);
    final n = page + dir;
    if (n < 0) return _chapter(-1, atEnd: true);
    if (n >= pages.length) return _chapter(1);
    _pager?.animateToPage(n, duration: const Duration(milliseconds: 180), curve: Curves.easeOutCubic);
  }

  void _showChrome() {
    if (!chrome) setState(() => chrome = true);
    _hide?.cancel();
    _hide = Timer(const Duration(seconds: 3), () {
      if (mounted) setState(() => chrome = false);
    });
  }

  void _setMode(MangaMode m) {
    App.settings.update((s) => s.mangaMode = m.name);
    final p = page;
    _pager?.dispose();
    _pager = PageController(initialPage: p);
    setState(() {});
    if (m == MangaMode.strip) WidgetsBinding.instance.addPostFrameCallback((_) => _jumpStrip(p));
  }

  @override
  Widget build(BuildContext context) {
    final rtl = mode == MangaMode.pagesRtl;
    // Arrow keys follow the page order you'd read in.
    final left = rtl ? 1 : -1, right = rtl ? -1 : 1;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.arrowRight): () => _turn(right),
        const SingleActivator(LogicalKeyboardKey.arrowLeft): () => _turn(left),
        const SingleActivator(LogicalKeyboardKey.arrowDown): () => mode == MangaMode.strip ? _stripBy(.25) : _turn(1),
        const SingleActivator(LogicalKeyboardKey.arrowUp): () => mode == MangaMode.strip ? _stripBy(-.25) : _turn(-1),
        const SingleActivator(LogicalKeyboardKey.space): () => _turn(1),
        const SingleActivator(LogicalKeyboardKey.space, shift: true): () => _turn(-1),
        const SingleActivator(LogicalKeyboardKey.pageDown): () => _turn(1),
        const SingleActivator(LogicalKeyboardKey.pageUp): () => _turn(-1),
        const SingleActivator(LogicalKeyboardKey.bracketRight): () => _chapter(1),
        const SingleActivator(LogicalKeyboardKey.bracketLeft): () => _chapter(-1),
        const SingleActivator(LogicalKeyboardKey.equal, control: true): () => App.settings.update((s) => s.mangaWidth = (s.mangaWidth + 100).clamp(400, 2000)),
        const SingleActivator(LogicalKeyboardKey.minus, control: true): () => App.settings.update((s) => s.mangaWidth = (s.mangaWidth - 100).clamp(400, 2000)),
        const SingleActivator(LogicalKeyboardKey.escape): () => Navigator.of(context).maybePop(),
      },
      child: Focus(
        focusNode: _focus,
        autofocus: true,
        child: PhoneFullScreen(child: Scaffold(
          backgroundColor: const Color(0xFF0B0B0D),
          body: MouseRegion(
            onHover: (e) {
              if (e.position.dy < 90 || e.position.dy > MediaQuery.sizeOf(context).height - 70) _showChrome();
            },
            child: ListenableBuilder(
              listenable: App.settings,
              builder: (context, _) => Stack(children: [
                Positioned.fill(child: _body()),
                AnimatedPositioned(
                  duration: const Duration(milliseconds: 180),
                  top: chrome ? 0 : -80,
                  left: 0,
                  right: 0,
                  child: _topBar(),
                ),
                if (_pages != null && _pages!.isNotEmpty)
                  AnimatedPositioned(
                    duration: const Duration(milliseconds: 180),
                    bottom: chrome ? 16 : -60,
                    left: 0,
                    right: 0,
                    child: Center(child: _pill('${page + 1} / ${_pages!.length}')),
                  ),
              ]),
            ),
          ),
        )),
      ),
    );
  }

  Widget _pill(String text) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        decoration: BoxDecoration(color: Colors.black.withValues(alpha: .7), borderRadius: BorderRadius.circular(99)),
        child: Text(text, style: InkType.numeric(Colors.white70, size: 13)),
      );

  Widget _topBar() {
    const fg = Colors.white;
    return Container(
      height: 64,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Colors.black.withValues(alpha: .85), Colors.transparent]),
      ),
      child: Row(children: [
        InkIconButton(icon: Icons.arrow_back_rounded, tooltip: 'Back (Esc)', color: fg, onPressed: () => Navigator.of(context).maybePop()),
        const SizedBox(width: 8),
        Expanded(
          child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(widget.entry.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: InkType.label(fg).copyWith(fontWeight: FontWeight.w700)),
            Text(unit.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: InkType.caption(Colors.white60)),
          ]),
        ),
        if (isCompact(context))
          PopupMenuButton<MangaMode>(
            tooltip: 'How pages are shown',
            icon: Icon(mode.icon, color: fg, size: 20),
            onSelected: _setMode,
            itemBuilder: (_) => [
              for (final m in MangaMode.values)
                PopupMenuItem(value: m, child: Row(children: [Icon(m.icon, size: 18), const SizedBox(width: 12), Text(m.label)])),
            ],
          )
        else
        for (final m in MangaMode.values)
          InkIconButton(icon: m.icon, tooltip: m.label, active: mode == m, color: fg, onPressed: () => _setMode(m)),
        if (mode == MangaMode.strip && !isCompact(context)) ...[
          InkIconButton(icon: Icons.zoom_out_rounded, tooltip: 'Narrower (Ctrl −)', color: fg, onPressed: () => App.settings.update((s) => s.mangaWidth = (s.mangaWidth - 100).clamp(400, 2000))),
          InkIconButton(icon: Icons.zoom_in_rounded, tooltip: 'Wider (Ctrl +)', color: fg, onPressed: () => App.settings.update((s) => s.mangaWidth = (s.mangaWidth + 100).clamp(400, 2000))),
        ],
        const SizedBox(width: 8),
        InkIconButton(icon: Icons.skip_previous_rounded, tooltip: 'Previous chapter ([)', color: fg, onPressed: index > 0 ? () => _chapter(-1) : null),
        InkIconButton(icon: Icons.skip_next_rounded, tooltip: 'Next chapter (])', color: fg, onPressed: index + 1 < widget.units.length ? () => _chapter(1) : null),
      ]),
    );
  }

  Widget _body() {
    if (_error != null) {
      return Center(
        child: Notice(
          title: 'Couldn’t open this chapter',
          body: '$_error',
          action: InkButton(label: 'Try again', style: InkButtonStyle.primary, onPressed: () => _open(index)),
        ),
      );
    }
    final pages = _pages;
    if (pages == null) return const Center(child: CircularProgressIndicator(color: Colors.white38, strokeWidth: 2.5));
    if (pages.isEmpty) {
      return Center(child: Notice(title: 'No pages', body: 'The source found no pages in this chapter.', action: _nextButton()));
    }
    return GestureDetector(
      onTap: _showChrome,
      child: mode == MangaMode.strip ? _strip(pages) : _paged(pages),
    );
  }

  Widget? _nextButton() => index + 1 < widget.units.length
      ? InkButton(label: 'Next chapter', icon: Icons.skip_next_rounded, style: InkButtonStyle.primary, onPressed: () => _chapter(1))
      : null;

  Widget _strip(List<MangaPage> pages) {
    return Scrollbar(
      controller: _scroll,
      child: ListView.builder(
        controller: _scroll,
        scrollCacheExtent: const ScrollCacheExtent.pixels(2400),
        itemCount: pages.length + 1,
        itemBuilder: (context, i) {
          if (i == pages.length) return _chapterEnd();
          return Center(
            key: _keys.putIfAbsent(i, GlobalKey.new),
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: width),
              child: _PageImage(load: () => _image(pages[i]), fit: BoxFit.fitWidth, placeholderAspect: .7),
            ),
          );
        },
      ),
    );
  }

  Widget _chapterEnd() {
    final next = _nextButton();
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 48),
      child: Column(children: [
        Text(next == null ? 'You’ve reached the last chapter.' : 'End of ${unit.name}', textAlign: TextAlign.center, style: InkType.label(Colors.white70)),
        if (next != null) ...[const SizedBox(height: 16), next],
      ]),
    );
  }

  Widget _paged(List<MangaPage> pages) {
    return PageView.builder(
      controller: _pager,
      reverse: mode == MangaMode.pagesRtl,
      itemCount: pages.length + (index + 1 < widget.units.length ? 1 : 0),
      onPageChanged: (p) {
        if (p >= pages.length) {
          _setPage(pages.length - 1);
          return;
        }
        _setPage(p);
      },
      itemBuilder: (context, i) {
        if (i >= pages.length) return Center(child: _chapterEnd());
        return InteractiveViewer(
          maxScale: 5,
          child: Center(child: _PageImage(load: () => _image(pages[i]), fit: BoxFit.contain, placeholderAspect: .7)),
        );
      },
    );
  }
}

/// One page's picture; tap the error to try again.
class _PageImage extends StatefulWidget {
  const _PageImage({required this.load, required this.fit, required this.placeholderAspect});
  final Future<Uint8List> Function() load;
  final BoxFit fit;
  final double placeholderAspect;

  @override
  State<_PageImage> createState() => _PageImageState();
}

class _PageImageState extends State<_PageImage> {
  late Future<Uint8List> _f = widget.load();

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Uint8List>(
      future: _f,
      builder: (context, snap) {
        if (snap.hasData && snap.data!.isNotEmpty) {
          return Image.memory(
            snap.data!,
            fit: widget.fit,
            width: double.infinity,
            gaplessPlayback: true,
            filterQuality: FilterQuality.medium,
            errorBuilder: (_, _, _) => _placeholder(error: true),
          );
        }
        return _placeholder(error: snap.hasError || (snap.hasData && snap.data!.isEmpty));
      },
    );
  }

  Widget _placeholder({bool error = false}) => AspectRatio(
        aspectRatio: widget.placeholderAspect,
        child: Center(
          child: error
              ? TextButton.icon(
                  onPressed: () => setState(() => _f = widget.load()),
                  icon: const Icon(Icons.refresh_rounded, color: Colors.white54),
                  label: const Text('Couldn’t load this page. Try again', style: TextStyle(color: Colors.white54)),
                )
              : const SizedBox(width: 28, height: 28, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white24)),
        ),
      );
}
