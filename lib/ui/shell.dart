import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../platform/android_native.dart';
import '../addons/addon_title_screen.dart';
import '../addons/addons_screen.dart';
import '../browser/web_browser_screen.dart';
import '../downloads/downloads_drawer.dart';
import '../downloads/incoming_link.dart';
import '../downloads/link_handler.dart';
import '../downloads/local_download_engine.dart' show DownloadEngineState;
import '../music/music_screen.dart';
import '../music/music_widgets.dart' show MusicNav;
import '../music/now_playing_bar.dart';
import '../news/news_screen.dart';
import 'package:file_selector/file_selector.dart' show XFile;
import 'package:flutter/services.dart';
import 'package:window_manager/window_manager.dart';

import '../core/app_updater.dart' show UpdateState;
import '../core/models.dart';
import '../core/services.dart';
import '../platform/form_factor.dart';
import '../screens/browse_screen.dart';
import '../screens/entry_screen.dart';
import '../screens/games_screen.dart';
import '../screens/history_screen.dart';
import '../screens/home_screen.dart';
import '../screens/library_screen.dart';
import '../screens/settings_screen.dart';
import '../theme/ink_theme.dart';
import 'art.dart';
import 'brand.dart';
import 'gamepad.dart';
import 'primitives.dart';
import 'places.dart';
import 'whats_new.dart';

enum Destination {
  home('Home', Icons.home_rounded),
  library('Library', Icons.video_library_rounded),
  games('Games', Icons.sports_esports_rounded),
  watch('Movies & TV', Icons.movie_rounded),
  music('Music', Icons.library_music_rounded),
  feeds('News', Icons.newspaper_rounded),
  web('Web', Icons.public_rounded),
  browse('Browse', Icons.explore_rounded),
  history('History', Icons.history_rounded),
  settings('Settings', Icons.settings_rounded);

  const Destination(this.label, this.icon);
  final String label;
  final IconData icon;

  /// The places this device shows (games need the Windows app; the web preview shows them too).
  static List<Destination> get shown => [
        for (final d in values)
          if ((d != games || App.games.supported || kIsWeb) && (d != web || webBrowserSupported) && (d != music || App.music.yt.supported)) d,
      ];
}

class AppShell extends StatefulWidget {
  const AppShell({super.key});

  static AppShellState of(BuildContext context) => context.findAncestorStateOfType<AppShellState>()!;

  @override
  State<AppShell> createState() => AppShellState();
}

class AppShellState extends State<AppShell> with SingleTickerProviderStateMixin {
  Destination current = Destination.home;

  /// Tabs opened so far. A tab is built the first time you open it and kept after,
  /// so launch doesn't load every screen (and the Web tab's browser) at once.
  final Set<Destination> _opened = {Destination.home};
  final Map<Destination, GlobalKey<NavigatorState>> _navs = {for (final d in Destination.values) d: GlobalKey<NavigatorState>()};
  final Map<Destination, FocusScopeNode> _scopes = {for (final d in Destination.values) d: FocusScopeNode(debugLabel: d.name)};

  /// Fades the page in when you switch tabs.
  late final AnimationController _fade = AnimationController(vsync: this, duration: const Duration(milliseconds: 240), value: 1);

  @override
  void initState() {
    super.initState();
    final pad = Pad.instance..start();
    pad.handlers
      ..back = _back
      ..tab = _step
      ..search = _search
      ..start = () => go(Destination.settings);
    _linkSub = incomingLinks.listen(_onLink);
    App.music.notice.addListener(_musicNotice);
    MusicNav.show = () {
      if (mounted) go(Destination.music);
    };
    if (Destination.shown.contains(Destination.music)) {
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        await Future<void>.delayed(const Duration(milliseconds: 600));
        if (!mounted) return;
        final to = await maybeShowWhatsNew(context);
        if (mounted && to != null) go(to);
      });
    }
  }

  void _musicNotice() {
    final s = App.music.notice.value;
    if (s != null && mounted) toast(context, s);
  }

  StreamSubscription<String>? _linkSub;
  Future<void> _linkQueue = Future.value();

  /// A link from the browser: bring Ink forward and ask before downloading it.
  void _onLink(String link) {
    _linkQueue = _linkQueue.then((_) async {
      if (hasWindowChrome) {
        try {
          if (await windowManager.isMinimized()) await windowManager.restore();
          await windowManager.show();
          await windowManager.focus();
        } catch (_) {}
      }
      // Right after Ink starts, the download engine may still be starting.
      for (var i = 0; i < 60 && App.downloads.state == DownloadEngineState.starting; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
      if (!mounted) return;
      if (link.startsWith(torrentFileLink)) return _openTorrentFile(XFile(link.substring(torrentFileLink.length)));
      await showAddDownload(context, link: link, fromBrowser: true);
    });
  }

  Future<void> _openTorrentFile(XFile f) async {
    final ok = await confirm(context, title: 'Download this torrent?', body: 'Its files go to ${App.downloadDir}.', action: 'Download');
    if (!ok || !mounted) return;
    try {
      await App.downloads.addTorrent(await f.readAsBytes(), App.downloadDir);
      if (mounted) toast(context, 'Added to Downloads', action: 'Show', onAction: () => showDownloadsDrawer(context));
    } catch (e) {
      if (mounted) toast(context, e is InkException ? [e.message, ?e.hint].join(' ') : '$e');
    }
  }

  @override
  void dispose() {
    _linkSub?.cancel();
    App.music.notice.removeListener(_musicNotice);
    _fade.dispose();
    for (final s in _scopes.values) {
      s.dispose();
    }
    super.dispose();
  }

  void go(Destination d) {
    if (d == current) {
      _navs[d]!.currentState?.popUntil((r) => r.isFirst);
      return;
    }
    setState(() {
      current = d;
      _opened.add(d);
    });
    if (d == Destination.home) {
      HomeScreen.restoreSpotlight();
    } else {
      Spotlight.soften();
    }
    if (App.settings.motion) _fade.forward(from: 0);
    // Land focus inside the new page so the D-pad works straight away.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final s = _scopes[d]!;
      s.requestFocus();
      if (s.focusedChild == null) _firstNonText(s);
    });
  }

  /// Focuses the first control in a page that isn't a text box (those would swallow the arrows).
  void _firstNonText(FocusScopeNode s) {
    for (final n in s.traversalDescendants) {
      if (!n.canRequestFocus || n.skipTraversal) continue;
      if (n.context?.findAncestorWidgetOfExactType<EditableText>() != null || n.context?.widget is EditableText) continue;
      if (n.context?.findAncestorStateOfType<EditableTextState>() != null) continue;
      n.requestFocus();
      return;
    }
  }

  void _search() {
    go(Destination.browse);
    BrowseScreen.focusSearch();
  }

  /// Bumpers / PageUp / PageDown: the next or previous tab.
  void _step(int delta) {
    final all = Destination.shown;
    go(all[(all.indexOf(current) + delta) % all.length]);
  }

  /// Opens an entry inside the current destination's pane.
  void openEntry(Entry e) {
    push(e.isAddon ? AddonTitleScreen(entry: e) : EntryScreen(entry: e));
  }

  /// Opens a page inside the current destination's pane.
  void push(Widget page) {
    _navs[current]!.currentState?.push(inkRoute(page));
  }

  Widget _root(Destination d) => switch (d) {
        Destination.home => const HomeScreen(),
        Destination.library => const LibraryScreen(),
        Destination.games => const GamesScreen(),
        Destination.watch => const AddonsScreen(),
        Destination.music => const MusicScreen(),
        Destination.feeds => const NewsScreen(),
        Destination.web => const WebBrowserScreen(),
        Destination.history => const HistoryScreen(),
        Destination.browse => const BrowseScreen(),
        Destination.settings => const SettingsScreen(),
      };

  /// B button, Escape, Android back: close a dialog or page, then return Home, then leave.
  void _back() {
    // The Web tab: back a page first.
    final dialog = Navigator.of(context, rootNavigator: true).canPop();
    if (onAndroid && !dialog && current == Destination.music && MusicScreen.back()) return;
    if (current == Destination.web && !Navigator.of(context, rootNavigator: true).canPop() && WebBrowserScreen.back()) return;
    final root = Navigator.of(context, rootNavigator: true);
    if (root.canPop()) {
      root.maybePop();
      return;
    }
    final nav = _navs[current]!.currentState;
    if (nav != null && nav.canPop()) {
      nav.maybePop();
    } else if (current != Destination.home) {
      go(Destination.home);
    } else if (!hasWindowChrome) {
      SystemNavigator.pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    return CallbackShortcuts(
      bindings: {
        for (final (i, d) in Destination.shown.indexed)
          SingleActivator(LogicalKeyboardKey(LogicalKeyboardKey.digit1.keyId + i), control: true): () => go(d),
        const SingleActivator(LogicalKeyboardKey.comma, control: true): () => go(Destination.settings),
        const SingleActivator(LogicalKeyboardKey.pageDown): () => _step(1),
        const SingleActivator(LogicalKeyboardKey.pageUp): () => _step(-1),
        const SingleActivator(LogicalKeyboardKey.tab, control: true): () => _step(1),
        const SingleActivator(LogicalKeyboardKey.tab, control: true, shift: true): () => _step(-1),
        const SingleActivator(LogicalKeyboardKey.escape): _back,
        const SingleActivator(LogicalKeyboardKey.goBack): _back,
        const SingleActivator(LogicalKeyboardKey.f11): () async {
          if (hasWindowChrome) await windowManager.setFullScreen(!await windowManager.isFullScreen());
        },
      },
      // Same keys on every platform (browsers otherwise scroll with the arrows).
      child: Shortcuts(
        shortcuts: const {
          SingleActivator(LogicalKeyboardKey.arrowUp): DirectionalFocusIntent(TraversalDirection.up),
          SingleActivator(LogicalKeyboardKey.arrowDown): DirectionalFocusIntent(TraversalDirection.down),
          SingleActivator(LogicalKeyboardKey.arrowLeft): DirectionalFocusIntent(TraversalDirection.left),
          SingleActivator(LogicalKeyboardKey.arrowRight): DirectionalFocusIntent(TraversalDirection.right),
          SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
          SingleActivator(LogicalKeyboardKey.numpadEnter): ActivateIntent(),
          SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
          SingleActivator(LogicalKeyboardKey.gameButtonA): ActivateIntent(),
          SingleActivator(LogicalKeyboardKey.contextMenu): MenuIntent(),
        },
        child: Focus(autofocus: true, debugLabel: 'shell', child: _scaffold()),
      ),
    );
  }

  Widget _scaffold() {
    final compact = Gap.compact = isCompact(context);
    // With the keyboard up, a phone's whole screen goes to the page.
    final typing = compact && MediaQuery.viewInsetsOf(context).bottom > 0;
    final pages = FadeTransition(
      opacity: CurvedAnimation(parent: _fade, curve: Curves.easeOutCubic),
      child: IndexedStack(
        index: Destination.shown.indexOf(current),
        children: [
          // Pages you aren't looking at keep their state but stop animating.
          for (final d in Destination.shown)
            if (!_opened.contains(d))
              const SizedBox.shrink()
            else
            TickerMode(
              enabled: d == current,
              child: FocusScope(
                node: _scopes[d],
                child: ExcludeFocus(
                  excluding: d != current,
                  child: HeroControllerScope.none(
                    child: Navigator(
                      key: _navs[d],
                      onGenerateRoute: (_) => inkRoute(_root(d)),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: CanvasBackdrop(
          under: const _SpotlightBackdrop(),
          // Bars and cutouts are kept clear here, so pages don't leave room for them again.
          child: SafeArea(top: false, bottom: false, child: Column(children: [
            SafeArea(bottom: false, child: _TopBar(current: current, onSelect: go, compact: compact, onSearch: _search)),
            Expanded(child: MediaQuery.removePadding(context: context, removeLeft: true, removeTop: true, removeRight: true, removeBottom: true, child: pages)),
            // Music keeps playing in every tab, with its player along the bottom.
            if (!typing) NowPlayingBar(
              compact: compact,
              onOpenMusic: () => go(Destination.music),
              onOpenQueue: () {
                go(Destination.music);
                MusicScreen.openQueue.value++;
              },
              onOpenLyrics: () {
                go(Destination.music);
                MusicScreen.openLyrics.value++;
              },
            ),
            if (compact) ...[
              if (!typing) _BottomNav(current: current, onSelect: go),
            ] else
              SafeArea(top: false, child: touchUi && !Pad.instance.connected ? const SizedBox.shrink() : const _HintBar()),
          ])),
        ),
      ),
    );
  }
}

/// Logo, the places as tabs (bumpers switch between them), search, clock and window buttons.
/// Closes Ink the normal way (saving everything), installs the downloaded update
/// with the installer's progress window, and opens Ink again.
Future<void> restartToUpdate() async {
  if (onAndroid) {
    await App.appUpdater.installNow(() async {});
    return;
  }
  await App.appUpdater.installNow(() => hasWindowChrome ? windowManager.close() : Future.value());
}

/// "Restart to update", in the top bar once a new version has downloaded.
class _UpdateButton extends StatelessWidget {
  const _UpdateButton();
  @override
  Widget build(BuildContext context) {
    final u = App.appUpdater;
    return ListenableBuilder(
      listenable: u,
      builder: (context, _) {
        if (onAndroid) {
          final newer = u.state == UpdateState.idle && u.release != null;
          if (!newer && u.state != UpdateState.ready) return const SizedBox.shrink();
          return InkIconButton(
            icon: Icons.system_update_rounded,
            tooltip: 'Ink ${u.release?.version} is out',
            active: true,
            onPressed: () => openSettingsSection(context, 'Updates'),
          );
        }
        if (u.state != UpdateState.ready && u.state != UpdateState.installing) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.only(right: 12),
          child: Tooltip(
            message: 'Ink ${u.release?.version} has downloaded. Restart to install it, or it installs when you close Ink.',
            child: InkButton(
              label: 'Restart to update',
              icon: Icons.restart_alt_rounded,
              dense: true,
              busy: u.state == UpdateState.installing,
              onPressed: u.state == UpdateState.ready ? restartToUpdate : null,
            ),
          ),
        );
      },
    );
  }
}

class _TopBar extends StatelessWidget {
  const _TopBar({required this.current, required this.onSelect, required this.compact, required this.onSearch});
  final Destination current;
  final ValueChanged<Destination> onSelect;
  final bool compact;
  final VoidCallback onSearch;

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    final bar = SizedBox(
      height: compact ? 52 : 72,
      child: Row(children: [
        SizedBox(width: Gap.page),
        const IgnorePointer(child: Wordmark(size: 28)),
        const SizedBox(width: 32),
        if (!compact)
          Expanded(
            child: ListenableBuilder(
              listenable: Pad.instance,
              builder: (context, _) => LayoutBuilder(builder: (context, box) {
                final pad = Pad.instance.connected;
                final tabs = Destination.shown;
                // Full labels when they fit; else only the open tab keeps its label;
                // else icons only, scrolling if even those don't fit.
                final room = box.maxWidth - (pad ? 100 : 0) - 16;
                final style = InkType.label(Colors.white).copyWith(fontSize: 15, fontWeight: FontWeight.w700);
                double labelled(Destination d) => _Tab.iconWidth + 8 + _textWidth(d.label, style);
                final all = tabs.fold<double>(0, (w, d) => w + labelled(d));
                final one = tabs.fold<double>(0, (w, d) => w + (d == current ? labelled(d) : _Tab.iconWidth));
                final mode = all <= room ? _Labels.all : (one <= room ? _Labels.current : _Labels.none);
                final row = Row(mainAxisSize: MainAxisSize.min, children: [
                  for (final d in tabs)
                    _Tab(d: d, selected: d == current, label: mode == _Labels.all || (mode == _Labels.current && d == current), onTap: () => onSelect(d)),
                ]);
                return Row(children: [
                  if (pad) ...[const PadGlyph('LB'), const SizedBox(width: 10)],
                  Flexible(child: SingleChildScrollView(scrollDirection: Axis.horizontal, child: row)),
                  if (pad) ...[const SizedBox(width: 10), const PadGlyph('RB')],
                ]);
              }),
            ),
          )
        else
          const Spacer(),
        if (compact)
          InkIconButton(icon: Icons.search_rounded, tooltip: 'Search', size: 40, color: p.ink, onPressed: onSearch)
        else
          _SearchButton(onTap: onSearch, iconOnly: MediaQuery.sizeOf(context).width < 1280),
        const _UpdateButton(),
        const DownloadsButton(),
        const SizedBox(width: 18),
        ListenableBuilder(
          listenable: Pad.instance,
          builder: (context, _) => Pad.instance.connected
              ? Padding(padding: const EdgeInsets.only(right: 16), child: Icon(Icons.sports_esports_rounded, size: 20, color: p.ink.withValues(alpha: .8)))
              : const SizedBox.shrink(),
        ),
        // A phone has its own clock just above.
        if (!touchUi) const IgnorePointer(child: _Clock()),
        if (hasWindowChrome) ...[
          const SizedBox(width: 16),
          WinButton(icon: Icons.remove_rounded, onTap: () => windowManager.minimize()),
          WinButton(
            icon: Icons.crop_square_rounded,
            iconSize: 13,
            onTap: () async => await windowManager.isMaximized() ? windowManager.unmaximize() : windowManager.maximize(),
          ),
          WinButton(icon: Icons.close_rounded, onTap: () => windowManager.close(), danger: true),
        ] else
          SizedBox(width: Gap.page),
      ]),
    );
    final shade = BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [Colors.black.withValues(alpha: .45), Colors.black.withValues(alpha: 0)],
      ),
    );
    if (!hasWindowChrome) return DecoratedBox(decoration: shade, child: bar);
    // The window moves (and maximizes on double-click) from the bar's empty parts:
    // tabs and buttons sit on top and take their own clicks, so a quick second click
    // on a tab never resizes the window. The shade is painted by the drag area
    // itself: a decorated box on top would take every click across the bar.
    return Stack(children: [
      Positioned.fill(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onPanStart: (_) => windowManager.startDragging(),
          onDoubleTap: () async => await windowManager.isMaximized() ? windowManager.unmaximize() : windowManager.maximize(),
          child: DecoratedBox(decoration: shade),
        ),
      ),
      bar,
    ]);
  }
}

enum _Labels { all, current, none }

double _textWidth(String s, TextStyle style) {
  final tp = TextPainter(text: TextSpan(text: s, style: style), textDirection: TextDirection.ltr, maxLines: 1)..layout();
  return tp.width;
}

class _Tab extends StatelessWidget {
  const _Tab({required this.d, required this.selected, required this.onTap, this.label = true});
  final Destination d;
  final bool selected;
  final VoidCallback onTap;

  /// Shows the name next to the icon; without it the name is in the tooltip.
  final bool label;

  /// Margin, padding and icon: a tab without its label.
  static const iconWidth = 4.0 + 32 + 17;

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    return Tooltip(
      message: label ? 'Ctrl+${Destination.shown.indexOf(d) + 1}' : '${d.label} · Ctrl+${Destination.shown.indexOf(d) + 1}',
      waitDuration: const Duration(milliseconds: 900),
      child: Hover(
        onTap: onTap,
        ring: 99,
        cursor: SystemMouseCursors.click,
        builder: (context, h) {
          final fg = selected ? const Color(0xFF0E141B) : (h ? p.ink : p.ink.withValues(alpha: .62));
          return GestureDetector(
            onTap: onTap,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOutCubic,
              margin: const EdgeInsets.symmetric(horizontal: 2),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
              decoration: BoxDecoration(
                color: selected ? Colors.white : (h ? Colors.white.withValues(alpha: .1) : Colors.transparent),
                borderRadius: BorderRadius.circular(99),
                boxShadow: selected ? [BoxShadow(color: Colors.white.withValues(alpha: .18), blurRadius: 18)] : null,
              ),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(d.icon, size: 17, color: fg),
                if (label) ...[
                  const SizedBox(width: 8),
                  Text(d.label, maxLines: 1, softWrap: false, style: InkType.label(fg).copyWith(fontSize: 15, fontWeight: selected ? FontWeight.w700 : FontWeight.w600)),
                ],
              ]),
            ),
          );
        },
      ),
    );
  }
}

class _SearchButton extends StatelessWidget {
  const _SearchButton({required this.onTap, this.iconOnly = false});
  final VoidCallback onTap;
  final bool iconOnly;

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    return Hover(
      onTap: onTap,
      ring: 99,
      cursor: SystemMouseCursors.click,
      builder: (context, h) => GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          height: 38,
          width: iconOnly ? 38 : null,
          padding: iconOnly ? EdgeInsets.zero : const EdgeInsets.only(left: 14, right: 8),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: h ? .14 : .07),
            borderRadius: BorderRadius.circular(99),
          ),
          child: iconOnly
              ? Tooltip(message: 'Search', child: Icon(Icons.search_rounded, size: 18, color: p.ink.withValues(alpha: .8)))
              : Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(Icons.search_rounded, size: 18, color: p.ink.withValues(alpha: .8)),
                  const SizedBox(width: 8),
                  Text('Search', style: InkType.label(p.ink.withValues(alpha: .7)).copyWith(fontSize: 14)),
                  const SizedBox(width: 22),
                  ListenableBuilder(
                    listenable: Pad.instance,
                    builder: (context, _) => Pad.instance.connected ? const PadGlyph('Y') : const SizedBox(width: 4),
                  ),
                ]),
        ),
      ),
    );
  }
}

class _Clock extends StatefulWidget {
  const _Clock();
  @override
  State<_Clock> createState() => _ClockState();
}

class _ClockState extends State<_Clock> {
  Timer? _t;
  @override
  void initState() {
    super.initState();
    _t = Timer.periodic(const Duration(seconds: 15), (_) => setState(() {}));
  }

  @override
  void dispose() {
    _t?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final n = TimeOfDay.now();
    final use24 = MediaQuery.alwaysUse24HourFormatOf(context);
    final h = use24 ? n.hour : (n.hourOfPeriod == 0 ? 12 : n.hourOfPeriod);
    final s = '${use24 ? h.toString().padLeft(2, '0') : h}:${n.minute.toString().padLeft(2, '0')}';
    return Row(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
      Text(s, style: InkType.numeric(context.ink.ink, size: 17).copyWith(fontWeight: FontWeight.w700)),
      if (!use24) ...[
        const SizedBox(width: 4),
        Text(n.period == DayPeriod.am ? 'AM' : 'PM', style: InkType.label(context.ink.inkMuted).copyWith(fontSize: 11, fontWeight: FontWeight.w700)),
      ],
    ]);
  }
}

/// A controller button, drawn as a small rounded key with its name.
class PadGlyph extends StatelessWidget {
  const PadGlyph(this.name, {super.key});
  final String name;

  static const _colors = {
    'A': Color(0xFF3FBF5F),
    'B': Color(0xFFE0474C),
    'X': Color(0xFF3B8CFF),
    'Y': Color(0xFFF2B630),
  };

  @override
  Widget build(BuildContext context) {
    final round = name.length == 1;
    final c = _colors[name];
    return Container(
      height: 24,
      constraints: BoxConstraints(minWidth: round ? 24 : 32),
      padding: EdgeInsets.symmetric(horizontal: round ? 0 : 7),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: round ? Colors.white.withValues(alpha: .92) : Colors.white.withValues(alpha: .14),
        borderRadius: BorderRadius.circular(round ? 99 : 7),
      ),
      child: Text(name,
          style: InkType.label(round ? (c ?? const Color(0xFF0E141B)) : Colors.white)
              .copyWith(fontSize: round ? 12.5 : 11, fontWeight: FontWeight.w900, height: 1)),
    );
  }
}

/// The strip along the bottom: which button does what, and the game that's running.
class _HintBar extends StatelessWidget {
  const _HintBar();

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    return ListenableBuilder(
      listenable: Listenable.merge([Pad.instance, App.games]),
      builder: (context, _) {
        final pad = Pad.instance.connected;
        final playing = App.games.running;
        Widget hint(String key, String label) => Padding(
              padding: const EdgeInsets.only(left: 26),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                PadGlyph(key),
                const SizedBox(width: 9),
                Text(label, style: InkType.label(p.ink.withValues(alpha: .85)).copyWith(fontSize: 14, fontWeight: FontWeight.w600)),
              ]),
            );
        return Container(
          height: 52,
          padding: EdgeInsets.symmetric(horizontal: Gap.page),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Colors.black.withValues(alpha: 0), Colors.black.withValues(alpha: .5)],
            ),
          ),
          child: Row(children: [
            if (playing != null) ...[
              Container(width: 9, height: 9, decoration: const BoxDecoration(color: Color(0xFF3FBF5F), shape: BoxShape.circle)),
              const SizedBox(width: 10),
              Flexible(
                child: Text('Playing ${playing.name}',
                    overflow: TextOverflow.ellipsis, style: InkType.label(p.ink).copyWith(fontSize: 14, fontWeight: FontWeight.w600)),
              ),
            ],
            const Spacer(),
            if (pad) ...[
              hint('A', 'Select'),
              hint('B', 'Back'),
              hint('X', 'Options'),
              hint('Y', 'Search'),
            ] else ...[
              hint('Enter', 'Select'),
              hint('Esc', 'Back'),
              hint('PgUp', 'Tabs'),
              hint('F11', 'Full screen'),
            ],
          ]),
        );
      },
    );
  }
}

/// Phone navigation: the places along the bottom, the current one marked.
class _BottomNav extends StatelessWidget {
  const _BottomNav({required this.current, required this.onSelect});
  final Destination current;
  final ValueChanged<Destination> onSelect;

  /// Five fit across a phone: the ones used most, and the rest behind More.
  static (List<Destination>, List<Destination>) _split() {
    final all = Destination.shown;
    if (all.length <= 5) return (all, const []);
    const first = [Destination.home, Destination.library, Destination.browse, Destination.music, Destination.watch];
    final tabs = [for (final d in first) if (all.contains(d)) d].take(4).toList();
    return (tabs, [for (final d in all) if (!tabs.contains(d)) d]);
  }

  Future<void> _openMore(BuildContext context) async {
    final p = context.ink;
    final shell = AppShell.of(context);
    final to = await showModalBottomSheet<Place>(
      context: context,
      useRootNavigator: true,
      backgroundColor: p.surface,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: PlaceList(places: morePlaces(), current: current, onTap: (x) => Navigator.of(context).pop(x)),
        ),
      ),
    );
    if (to != null && shell.mounted) to.open(shell);
  }

  Widget _item(InkPalette p, IconData icon, String label, bool on, VoidCallback onTap) => Expanded(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              width: 52,
              height: 28,
              decoration: BoxDecoration(color: on ? p.stroke : Colors.transparent, borderRadius: BorderRadius.circular(99)),
              child: Icon(icon, size: 21, color: on ? p.onStroke : p.ink.withValues(alpha: .8)),
            ),
            const SizedBox(height: 4),
            Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: InkType.label(on ? p.ink : p.ink.withValues(alpha: .8)).copyWith(fontSize: 11.5)),
          ]),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    final (tabs, more) = _split();
    final inMore = more.contains(current);
    return Container(
      decoration: BoxDecoration(
        color: p.canvas.withValues(alpha: .95),
        border: Border(top: BorderSide(color: p.hairline)),
      ),
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 62,
          child: Row(children: [
            for (final d in tabs) _item(p, d.icon, d.label, d == current, () => onSelect(d)),
            if (more.isNotEmpty) _item(p, Icons.apps_rounded, 'More', inMore, () => _openMore(context)),
          ]),
        ),
      ),
    );
  }
}

/// Pages fade and rise into place.
Route<T> inkRoute<T>(Widget page) => PageRouteBuilder<T>(
      pageBuilder: (_, _, _) => page,
      transitionDuration: const Duration(milliseconds: 260),
      reverseTransitionDuration: const Duration(milliseconds: 180),
      opaque: false,
      transitionsBuilder: (context, a, sec, child) {
        final c = CurvedAnimation(parent: a, curve: Curves.easeOutCubic);
        final under = CurvedAnimation(parent: sec, curve: Curves.easeOut);
        if (!App.settings.motion) return FadeTransition(opacity: c, child: child);
        return FadeTransition(
          opacity: Tween<double>(begin: 1, end: 0).animate(under),
          child: FadeTransition(
            opacity: c,
            child: SlideTransition(position: Tween(begin: const Offset(0, .02), end: Offset.zero).animate(c), child: child),
          ),
        );
      },
    );

//// The picture you've settled on, behind everything, so the whole screen takes on
/// its colours. A game's wide hero art is shown crisp across the top (the Home
/// hero); covers are blown up into a soft wash.
class _SpotlightBackdrop extends StatelessWidget {
  const _SpotlightBackdrop();

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    return IgnorePointer(
      child: Stack(fit: StackFit.expand, children: [
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: RadialGradient(
              center: const Alignment(.7, -1.2),
              radius: 1.6,
              colors: [Color.lerp(p.canvas, const Color(0xFF26324A), .7)!, p.canvas],
            ),
          ),
        ),
        ListenableBuilder(
          listenable: Spotlight.source,
          builder: (context, _) {
            final art = Spotlight.source.value ??
                switch (App.library.history().firstOrNull?.entry.cover) {
                  final String c => SpotlightArt(c),
                  null => null,
                };
            return AnimatedSwitcher(
              duration: const Duration(milliseconds: 600),
              switchInCurve: Curves.easeOut,
              switchOutCurve: Curves.easeIn,
              layoutBuilder: (cur, prev) => Stack(fit: StackFit.expand, children: [...prev, ?cur]),
              child: art == null ? const SizedBox.expand() : _BackdropArt(key: ValueKey(art), art: art),
            );
          },
        ),
      ]),
    );
  }
}

class _BackdropArt extends StatelessWidget {
  const _BackdropArt({super.key, required this.art});
  final SpotlightArt art;

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    if (!art.wide) {
      return Stack(fit: StackFit.expand, children: [
        Opacity(
          opacity: .5,
          child: ImageFiltered(
            imageFilter: ui.ImageFilter.blur(sigmaX: 40, sigmaY: 40, tileMode: TileMode.decal),
            child: ArtImage(sources: [art.src], cacheWidth: 64, alignment: Alignment.topCenter, fallback: const SizedBox()),
          ),
        ),
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [p.canvas.withValues(alpha: .1), p.canvas.withValues(alpha: .6), p.canvas.withValues(alpha: .94)],
              stops: const [0, .45, 1],
            ),
          ),
        ),
      ]);
    }
    return LayoutBuilder(builder: (context, c) {
      final h = c.maxHeight * .74;
      return Stack(children: [
        Positioned(
          left: 0,
          right: 0,
          top: 0,
          height: h,
          child: ArtImage(sources: [art.src], alignment: Alignment.topCenter, fallback: const SizedBox()),
        ),
        // Darken toward the left, where the title sits, and melt into the page below.
        Positioned(
          left: 0,
          right: 0,
          top: 0,
          height: h,
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: [p.canvas.withValues(alpha: .88), p.canvas.withValues(alpha: .35), p.canvas.withValues(alpha: 0)],
                stops: const [0, .45, .75],
              ),
            ),
          ),
        ),
        Positioned(
          left: 0,
          right: 0,
          top: 0,
          height: h + 1,
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Colors.black.withValues(alpha: .35), Colors.transparent, p.canvas.withValues(alpha: .7), p.canvas],
                stops: const [0, .22, .78, 1],
              ),
            ),
          ),
        ),
      ]);
    });
  }
}

// "ink" in heavy type with an accent dot.
class Wordmark extends StatelessWidget {
  const Wordmark({super.key, this.size = 30});
  final double size;
  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    return Row(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.end, children: [
      Text('ink', style: InkType.display(p.ink, size: size).copyWith(height: 1, fontWeight: FontWeight.w900, letterSpacing: -1)),
      Padding(
        padding: EdgeInsets.only(left: size * .08, bottom: size * .12),
        child: Container(width: size * .22, height: size * .22, decoration: BoxDecoration(color: p.seal, shape: BoxShape.circle)),
      ),
    ]);
  }
}

class WinButton extends StatelessWidget {
  const WinButton({super.key, required this.icon, required this.onTap, this.danger = false, this.iconSize = 16});
  final IconData icon;
  final VoidCallback onTap;
  final bool danger;
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    return Hover(
      builder: (context, h) => GestureDetector(
        onTap: onTap,
        child: Container(
          width: 46,
          height: 68,
          color: h ? (danger ? const Color(0xFFE0474C) : p.ink.withValues(alpha: .08)) : Colors.transparent,
          child: Icon(icon, size: iconSize, color: h && danger ? Colors.white : p.inkMuted),
        ),
      ),
    );
  }
}
