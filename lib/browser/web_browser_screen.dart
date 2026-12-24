import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/models.dart';
import '../core/services.dart';
import '../downloads/downloads_drawer.dart';
import '../downloads/local_download_engine.dart';
import '../platform/android_native.dart';
import '../platform/form_factor.dart';
import '../theme/ink_theme.dart';
import '../ui/primitives.dart';
import 'ad_block.dart';
import 'web_address.dart';
import 'web_engine.dart';

export 'web_engine.dart' show webBrowserSupported, ensureWebEnvironment;

/// Pages the Web tab is asked to open in a new tab (from News, say).
final webOpenRequests = ValueNotifier<String?>(null);

/// One browser tab: its own WebView and what it's showing.
class _Tab {
  _Tab(this.web);
  final WebPage web;

  /// Whether the ad-blocking page script is added.
  bool adScript = false;

  /// A page to load once you open this tab (Android loads tabs from last time one at a time).
  String? waiting;
  DateTime? gone;
  bool ready = false, loading = false, canBack = false, canForward = false;

  /// Hidden while another tab, or another part of Ink, is in front.
  bool hidden = false;
  String url = 'about:blank', title = '';
  String? error;

  bool get blank => url == 'about:blank' || url.isEmpty;
  String get label => title.isNotEmpty ? title : (blank ? 'New tab' : (Uri.tryParse(url)?.host ?? url));

  Future<void> dispose() => web.dispose();
}

/// A web browser inside Ink, with tabs and ad blocking. Magnet links and file
/// downloads you start in it go to Ink's Downloads instead of the browser's own.
class WebBrowserScreen extends StatefulWidget {
  const WebBrowserScreen({super.key});
  @override
  State<WebBrowserScreen> createState() => _WebBrowserScreenState();

  /// Android's Back inside the page. False when there's nothing to go back to.
  static bool back() => onAndroid && _WebBrowserScreenState.back();
}

class _WebBrowserScreenState extends State<WebBrowserScreen> {
  static const maxTabs = 20;

  /// Android's Back: leaves a full-screen video, then goes back a page. False when
  /// there's nothing to go back to here.
  static bool back() {
    if (AndroidNative.webFullscreen) {
      AndroidNative.call<void>('webExitFullscreen');
      return true;
    }
    final t = _open?.tab;
    if (t == null || !t.canBack) return false;
    t.web.back();
    return true;
  }

  static _WebBrowserScreenState? _open;
  final tabs = <_Tab>[];
  int current = 0;
  final _address = TextEditingController();
  final _addressFocus = FocusNode();
  String? error;

  _Tab? get tab => tabs.isEmpty ? null : tabs[current];

  bool _started = false;

  /// The Web tab is on screen (the shell turns tickers off for tabs you've left).
  bool _onScreen = true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final on = TickerMode.valuesOf(context).enabled;
    if (on != _onScreen) {
      _onScreen = on;
      _syncHidden();
      if (on && tab != null) _wake(tab!);
    }
  }

  /// Only the selected tab, while the Web tab is in front, renders; the rest stop
  /// sending frames to Ink and are throttled like background tabs.
  void _syncHidden() {
    for (final t in tabs) {
      final hide = !_onScreen || t != tab;
      if (!t.ready || t.hidden == hide) continue;
      t.hidden = hide;
      t.web.setHidden(hide).catchError((Object _) {});
    }
  }

  void _onOpenRequest() {
    final u = webOpenRequests.value;
    if (u == null || !_started) return;
    webOpenRequests.value = null;
    _newTab(url: u);
  }

  @override
  void initState() {
    super.initState();
    _open = this;
    _adsWere = AdBlocker.instance.enabled;
    App.settings.addListener(_onSettings);
    webOpenRequests.addListener(_onOpenRequest);
    _start();
  }

  Future<void> _start() async {
    try {
      await ensureWebEnvironment();
      // Bring back the tabs from last time.
      final saved = await App.store.readJson('browser-tabs');
      final urls = [for (final u in (saved is Map ? saved['urls'] as List? ?? const [] : const [])) if (u is String && u.startsWith('http')) u];
      final sel = saved is Map ? (saved['current'] as int? ?? 0) : 0;
      if (urls.isEmpty) {
        await _newTab();
      } else {
        for (final u in urls.take(maxTabs)) {
          await _newTab(url: u, select: false);
        }
        _select(sel.clamp(0, tabs.length - 1));
      }
      _started = true;
      _onOpenRequest();
    } on PlatformException catch (e) {
      if (mounted) setState(() => error = e.message ?? '$e');
    } catch (e) {
      if (mounted) setState(() => error = '$e');
    }
  }

  void _save() {
    App.store.writeLater('browser-tabs', () => {
          'urls': [for (final t in tabs) if (!t.blank) t.url],
          'current': tabs.isEmpty ? 0 : [for (final t in tabs) if (!t.blank) t].indexOf(tabs[current]).clamp(0, 1 << 20),
        });
  }

  Future<void> _newTab({String? url, bool select = true}) async {
    if (tabs.length >= maxTabs) {
      toast(context, 'You have $maxTabs tabs open. Close one first.');
      return;
    }
    final t = _Tab(WebPage());
    tabs.add(t);
    if (select) _select(tabs.length - 1);
    void up(void Function() f) {
      if (!mounted) return;
      setState(f);
    }

    try {
      t.web
        ..onUrl = (u) {
          up(() => t.url = u);
          if (t == tab && !_addressFocus.hasFocus) _address.text = t.blank ? '' : u;
          _save();
        }
        ..onTitle = ((v) => up(() => t.title = v))
        ..onLoading = ((on) => up(() => t.loading = on))
        ..onHistory = ((back, forward) => up(() {
              t.canBack = back;
              t.canForward = forward;
            }))
        ..onRequest = ((i) => _intercepted(t, i))
        ..onGone = () => _restart(t);
      await t.web.start();
      await _applyAdScript(t);
      up(() => t.ready = true);
      _syncHidden();
      if (url != null && onAndroid && !select) {
        // Phones have less memory: a tab from last time loads when you open it.
        t.url = t.waiting = url;
        if (t == tab) _wake(t);
      } else if (url != null) {
        await t.web.load(url);
      }
      if (select && url == null) _addressFocus.requestFocus();
    } on PlatformException catch (e) {
      up(() => t.error = e.message ?? '$e');
    } catch (e) {
      up(() => t.error = '$e');
    }
  }

  void _wake(_Tab t) {
    final u = t.waiting;
    if (u == null || !t.ready) return;
    t.waiting = null;
    t.web.load(u);
  }

  /// Android closed a page to free memory: make it anew, and load it when you look at it.
  Future<void> _restart(_Tab t) async {
    if (!mounted || !tabs.contains(t)) return;
    final now = DateTime.now();
    if (t.gone != null && now.difference(t.gone!) < const Duration(seconds: 20)) {
      return setState(() => t.error = 'This page keeps running out of memory.');
    }
    t.gone = now;
    setState(() {
      t.ready = t.loading = t.canBack = t.canForward = t.hidden = t.adScript = false;
      if (!t.blank) t.waiting = t.url;
    });
    await t.web.start();
    await _applyAdScript(t);
    if (!mounted) return;
    setState(() => t.ready = true);
    _syncHidden();
    if (t == tab && _onScreen) _wake(t);
  }

  /// Adds or removes the page script to follow the ad-blocking switch.
  Future<void> _applyAdScript(_Tab t) async {
    final on = AdBlocker.instance.enabled;
    if (on == t.adScript) return;
    t.adScript = on;
    await t.web.setPageScript(on ? adBlockPageScript : null);
  }

  bool _adsWere = true;
  void _onSettings() {
    if (AdBlocker.instance.enabled == _adsWere) return;
    _adsWere = AdBlocker.instance.enabled;
    for (final t in tabs) {
      if (t.ready) _applyAdScript(t);
    }
  }

  void _select(int i) {
    if (i < 0 || i >= tabs.length) return;
    setState(() => current = i);
    _syncHidden();
    final t = tabs[i];
    _wake(t);
    _address.text = t.blank ? '' : t.url;
    _save();
  }

  Future<void> _close(int i) async {
    if (i < 0 || i >= tabs.length) return;
    final t = tabs.removeAt(i);
    if (tabs.isEmpty) {
      current = 0;
      await _newTab();
    } else {
      _select(current > i || current >= tabs.length ? (current - 1).clamp(0, tabs.length - 1) : current);
    }
    _save();
    await t.dispose();
  }

  @override
  void dispose() {
    App.settings.removeListener(_onSettings);
    webOpenRequests.removeListener(_onOpenRequest);
    for (final t in tabs) {
      t.dispose();
    }
    if (_open == this) _open = null;
    _address.dispose();
    _addressFocus.dispose();
    super.dispose();
  }

  Future<void> go(String text) async {
    final t = tab;
    if (t == null || !t.ready) return;
    final target = addressToUrl(text);
    _addressFocus.unfocus();
    if (target.toLowerCase().startsWith('magnet:')) return _toDownloads(target);
    _address.text = target == 'about:blank' ? '' : target;
    t.waiting = null;
    await t.web.load(target);
  }

  /// The page clicked a magnet link, started a download or opened a window.
  Future<void> _intercepted(_Tab t, PageRequest i) async {
    switch (i.kind) {
      case 'magnet':
        return _toDownloads(i.url);
      case 'newWindow':
        final host = Uri.tryParse(i.url)?.host ?? '';
        if (AdBlocker.instance.blocks(host)) {
          AdBlocker.instance.countBlocked();
          return;
        }
        if (!AdBlocker.instance.enabled) return _newTab(url: i.url);
        if (i.clicked) {
          // A click opened it. Yours if it goes to the link you clicked; pop-unders
          // open their ad when you click anywhere on the page.
          Object? last;
          try {
            last = await t.web.run('[window.__inkLink || "", Date.now() - (window.__inkClickAt || 0)]');
          } catch (_) {}
          if (openedByYourClick(i.url, last)) return _newTab(url: i.url);
        }
        // Opened by the page on its own: almost always a pop-up ad.
        AdBlocker.instance.countBlocked();
        if (mounted) toast(context, 'Blocked a pop-up from ${Uri.tryParse(t.url)?.host ?? 'this page'}', action: 'Open it', onAction: () => _newTab(url: i.url));
      default:
        await _toDownloads(
          i.url,
          // The page the download came from, and the browser it came through.
          referer: t.url.startsWith('http') ? t.url : null,
          userAgent: i.userAgent.isEmpty ? null : i.userAgent,
          headers: [if (i.cookies.isNotEmpty) 'Cookie: ${i.cookies}'],
        );
    }
  }

  Future<void> _toDownloads(String link, {String? referer, String? userAgent, List<String> headers = const []}) async {
    if (!mounted) return;
    if (!App.downloads.running) {
      toast(context, App.downloads.state == DownloadEngineState.missing ? 'This copy of Ink has no download engine.' : 'The download engine isn’t running. See Settings → Downloads.');
      return;
    }
    try {
      await App.downloads.addDownload(link, App.downloadDir, referer: referer, userAgent: userAgent, headers: headers);
      if (mounted) toast(context, 'Added to Downloads', action: 'Show', onAction: () => showDownloadsDrawer(context));
    } catch (e) {
      if (mounted) toast(context, e is InkException ? [e.message, ?e.hint].join(' ') : '$e');
    }
  }

  bool get _bookmarked => tab != null && App.settings.bookmarks.any((b) => b.url == tab!.url);

  void _toggleBookmark() {
    final t = tab;
    if (t == null || !t.url.startsWith('http')) return;
    final i = App.settings.bookmarks.indexWhere((b) => b.url == t.url);
    if (i >= 0) {
      _removeBookmark(i);
    } else {
      App.settings.update((s) => s.bookmarks = [...s.bookmarks, (title: t.title.isEmpty ? t.url : t.title, url: t.url)]);
    }
  }

  void _removeBookmark(int i) {
    final b = App.settings.bookmarks[i];
    App.settings.update((s) => s.bookmarks = [...s.bookmarks]..removeAt(i));
    toast(context, 'Removed “${bookmarkLabel(b.title, b.url)}”', action: 'Undo', onAction: () => App.settings.update((s) => s.bookmarks = [...s.bookmarks]..insert(i.clamp(0, s.bookmarks.length), b)));
  }

  void _openInNewTab(String url) => _newTab(url: url);

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    final t = tab;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyL, control: true): () => _addressFocus.requestFocus(),
        const SingleActivator(LogicalKeyboardKey.keyT, control: true): () => _newTab(),
        const SingleActivator(LogicalKeyboardKey.keyW, control: true): () => _close(current),
        const SingleActivator(LogicalKeyboardKey.tab, control: true): () => _select((current + 1) % tabs.length),
        const SingleActivator(LogicalKeyboardKey.tab, control: true, shift: true): () => _select((current - 1 + tabs.length) % tabs.length),
        const SingleActivator(LogicalKeyboardKey.f5): () => t?.web.reload(),
        const SingleActivator(LogicalKeyboardKey.arrowLeft, alt: true): () => t?.web.back(),
        const SingleActivator(LogicalKeyboardKey.arrowRight, alt: true): () => t?.web.forward(),
      },
      child: ListenableBuilder(
        listenable: Listenable.merge([App.settings, AdBlocker.instance]),
        builder: (context, _) {
          final marks = App.settings.bookmarks;
          final ads = AdBlocker.instance;
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Container(
              padding: const EdgeInsets.fromLTRB(12, 8, 16, 8),
              color: p.surface,
              child: Column(children: [
                // Tabs
                SizedBox(
                  height: 34,
                  child: Row(children: [
                    Expanded(
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        itemCount: tabs.length,
                        separatorBuilder: (_, _) => const SizedBox(width: 4),
                        itemBuilder: (context, i) => _TabChip(
                          tab: tabs[i],
                          selected: i == current,
                          onTap: () => _select(i),
                          onClose: () => _close(i),
                        ),
                      ),
                    ),
                    InkIconButton(icon: Icons.add_rounded, tooltip: 'New tab (Ctrl+T)', size: 32, onPressed: () => _newTab()),
                  ]),
                ),
                const SizedBox(height: 8),
                Row(children: [
                  InkIconButton(icon: Icons.arrow_back_rounded, tooltip: 'Back (Alt+←)', onPressed: t?.canBack == true ? () => t!.web.back() : null),
                  // A phone keeps the room for the address until there is somewhere to go.
                  if (!isCompact(context) || t?.canForward == true)
                    InkIconButton(icon: Icons.arrow_forward_rounded, tooltip: 'Forward (Alt+→)', onPressed: t?.canForward == true ? () => t!.web.forward() : null),
                  InkIconButton(
                    icon: t?.loading == true ? Icons.close_rounded : Icons.refresh_rounded,
                    tooltip: t?.loading == true ? 'Stop' : 'Reload (F5)',
                    onPressed: t?.ready == true ? () => t!.loading ? t.web.stop() : t.web.reload() : null,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: SizedBox(
                      height: 38,
                      child: TextField(
                        controller: _address,
                        focusNode: _addressFocus,
                        enabled: t?.ready == true,
                        style: InkType.label(p.ink).copyWith(fontSize: 13.5),
                        textInputAction: TextInputAction.go,
                        onTap: () => _address.selection = TextSelection(baseOffset: 0, extentOffset: _address.text.length),
                        onSubmitted: go,
                        decoration: InputDecoration(
                          hintText: 'Search Google or type a web address',
                          isDense: true,
                          filled: true,
                          fillColor: p.ink.withValues(alpha: .06),
                          prefixIcon: Icon(t?.url.startsWith('https:') == true ? Icons.lock_rounded : Icons.search_rounded, size: 16, color: p.inkFaint),
                          contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(19), borderSide: BorderSide.none),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  InkIconButton(
                    icon: _bookmarked ? Icons.star_rounded : Icons.star_outline_rounded,
                    tooltip: _bookmarked ? 'Remove bookmark' : 'Bookmark this page',
                    active: _bookmarked,
                    onPressed: t?.url.startsWith('http') == true ? _toggleBookmark : null,
                  ),
                  _ShieldButton(blocked: ads.blocked, enabled: ads.enabled, onToggle: () {
                    App.settings.update((s) => s.adBlock = !s.adBlock);
                    toast(context, App.settings.adBlock ? 'Ad blocking is on. Reload to apply.' : 'Ad blocking is off. Reload to apply.', action: 'Reload', onAction: () => tab?.web.reload());
                  }),
                ]),
                if (marks.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  SizedBox(
                    height: 30,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: marks.length,
                      separatorBuilder: (_, _) => const SizedBox(width: 6),
                      itemBuilder: (context, i) => _BookmarkChip(
                        label: bookmarkLabel(marks[i].title, marks[i].url),
                        tooltip: onAndroid ? '' : '${marks[i].url}\nCtrl+click: new tab · Right-click: remove',
                        onTap: () => HardwareKeyboard.instance.isControlPressed ? _openInNewTab(marks[i].url) : go(marks[i].url),
                        onRemove: () => _removeBookmark(i),
                      ),
                    ),
                  ),
                ],
              ]),
            ),
            SizedBox(height: 2, child: t?.loading == true ? LinearProgressIndicator(minHeight: 2, color: p.seal, backgroundColor: Colors.transparent) : null),
            Expanded(
              child: error != null || t?.error != null
                  ? Padding(
                      padding: EdgeInsets.all(Gap.page),
                      child: Notice(
                        icon: Icons.public_off_rounded,
                        title: 'The browser couldn’t start',
                        body: onAndroid ? 'It uses Android System WebView. Check that it’s switched on and up to date in the Play Store.\n\n${error ?? t?.error}' : 'It needs Microsoft Edge WebView2, which comes with Windows 10 and 11. If it’s missing, install the WebView2 Runtime from Microsoft and restart Ink.\n\n${error ?? t?.error}',
                      ),
                    )
                  : t == null || !t.ready
                      ? const Center(child: SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2)))
                      : Stack(children: [
                          // Only the open tab is drawn; the others keep running behind it.
                          Positioned.fill(child: KeyedSubtree(key: ObjectKey(t), child: t.web.view())),
                          if (t.blank) Positioned.fill(child: _StartPage(onGo: go)),
                        ]),
            ),
          ]);
        },
      ),
    );
  }
}

class _TabChip extends StatelessWidget {
  const _TabChip({required this.tab, required this.selected, required this.onTap, required this.onClose});
  final _Tab tab;
  final bool selected;
  final VoidCallback onTap, onClose;

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    return Tooltip(
      message: tab.blank ? 'New tab' : '${tab.label}\n${tab.url}',
      waitDuration: const Duration(milliseconds: 700),
      child: Hover(
        onTap: onTap,
        onMenu: (_) => onClose(),
        ring: 10,
        cursor: SystemMouseCursors.click,
        builder: (context, h) => GestureDetector(
          onTap: onTap,
          onTertiaryTapUp: (_) => onClose(),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            width: 200,
            padding: const EdgeInsets.only(left: 12, right: 4),
            decoration: BoxDecoration(
              color: selected ? p.ink.withValues(alpha: .12) : p.ink.withValues(alpha: h ? .07 : .03),
              borderRadius: BorderRadius.circular(10),
              border: selected ? Border.all(color: p.ink.withValues(alpha: .12)) : null,
            ),
            child: Row(children: [
              if (tab.loading)
                const SizedBox(width: 12, height: 12, child: CircularProgressIndicator(strokeWidth: 1.5))
              else
                Icon(tab.blank ? Icons.add_circle_outline_rounded : Icons.public_rounded, size: 14, color: p.inkFaint),
              const SizedBox(width: 8),
              Expanded(
                child: Text(tab.label, maxLines: 1, overflow: TextOverflow.ellipsis, style: InkType.caption(selected ? p.ink : p.inkMuted).copyWith(fontWeight: FontWeight.w600)),
              ),
              InkIconButton(icon: Icons.close_rounded, tooltip: 'Close tab (Ctrl+W)', size: 24, onPressed: onClose),
            ]),
          ),
        ),
      ),
    );
  }
}

/// The ad blocker: on or off, and how much it has blocked.
class _ShieldButton extends StatelessWidget {
  const _ShieldButton({required this.blocked, required this.enabled, required this.onToggle});
  final int blocked;
  final bool enabled;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    return Stack(clipBehavior: Clip.none, children: [
      InkIconButton(
        icon: enabled ? Icons.shield_rounded : Icons.shield_outlined,
        tooltip: enabled ? 'Ad blocking is on · $blocked blocked since Ink started. Click to turn off.' : 'Ad blocking is off. Click to turn on.',
        active: enabled,
        onPressed: onToggle,
      ),
      if (enabled && blocked > 0)
        Positioned(
          right: 0,
          top: 0,
          child: IgnorePointer(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
              decoration: BoxDecoration(color: p.seal, borderRadius: BorderRadius.circular(8)),
              child: Text(blocked > 999 ? '999+' : '$blocked', style: const TextStyle(color: Colors.white, fontSize: 9, fontWeight: FontWeight.w800)),
            ),
          ),
        ),
    ]);
  }
}

class _BookmarkChip extends StatelessWidget {
  const _BookmarkChip({required this.label, required this.tooltip, required this.onTap, required this.onRemove});
  final String label, tooltip;
  final VoidCallback onTap, onRemove;

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    return Tooltip(
      message: tooltip,
      waitDuration: const Duration(milliseconds: 600),
      child: Hover(
        onTap: onTap,
        onMenu: (_) => onRemove(),
        ring: 15,
        cursor: SystemMouseCursors.click,
        builder: (context, h) => GestureDetector(
          onTap: onTap,
          onSecondaryTap: onRemove,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            alignment: Alignment.center,
            decoration: BoxDecoration(color: p.ink.withValues(alpha: h ? .12 : .06), borderRadius: BorderRadius.circular(15)),
            child: Text(label, style: InkType.caption(p.inkMuted).copyWith(fontWeight: FontWeight.w600)),
          ),
        ),
      ),
    );
  }
}

/// Shown on a blank page: where to start, and what the browser does with downloads.
class _StartPage extends StatelessWidget {
  const _StartPage({required this.onGo});
  final ValueChanged<String> onGo;

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    return ColoredBox(
      color: p.canvas,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Icon(Icons.public_rounded, size: 40, color: p.inkFaint),
              const SizedBox(height: 14),
              Text('Browse the web', style: InkType.heading(p.ink, size: 24).copyWith(fontWeight: FontWeight.w800)),
              const SizedBox(height: 10),
              Text(
                'Type a web address or search above. Files you download here, and magnet links you click, go straight to Ink’s Downloads, with the page’s sign-in kept so they work like they would in your browser.',
                textAlign: TextAlign.center,
                style: InkType.caption(p.inkMuted).copyWith(height: 1.5),
              ),
              const SizedBox(height: 18),
              Text('Bookmark a page with the star; bookmarks show under the address bar.', textAlign: TextAlign.center, style: InkType.caption(p.inkFaint)),
            ]),
          ),
        ),
      ),
    );
  }
}
