import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import '../platform/form_factor.dart';
import '../platform/android_native.dart';
import '../core/services.dart';
import '../theme/ink_theme.dart';
import '../ui/brand.dart' show EnsoSpinner;
import '../ui/primitives.dart';
import 'local_scan.dart' as local;
import 'mini_player.dart';
import 'music_models.dart';
import 'music_service.dart';
import 'presence/discord_presence.dart';
import 'music_widgets.dart';
import 'ytmusic.dart' show YtmShelf;

part 'music_home.dart';
part 'music_search.dart';
part 'music_lists.dart';
part 'music_player_pages.dart';
part 'music_more.dart';

/// A page inside the Music tab.
sealed class MusicPage {
  const MusicPage();
}

class _HomePage extends MusicPage {
  const _HomePage();
}

class _SearchPage extends MusicPage {
  const _SearchPage();
}

/// Your playlists, albums and artists; on wide windows they're in the sidebar.
class _LibraryPage extends MusicPage {
  const _LibraryPage();
}

class _QueuePage extends MusicPage {
  const _QueuePage();
}

class _LyricsPage extends MusicPage {
  const _LyricsPage();
}

class _SettingsPage extends MusicPage {
  const _SettingsPage();
}

class _HistoryPage extends MusicPage {
  const _HistoryPage();
}

class _ExplorePage extends MusicPage {
  const _ExplorePage();
}

class _ReplayPage extends MusicPage {
  const _ReplayPage();
}

class _LocalPage extends MusicPage {
  const _LocalPage();
}

class _DownloadsPage extends MusicPage {
  const _DownloadsPage();
}

/// Liked Songs, Downloaded, Your top songs: lists made from your library.
class _SpecialPage extends MusicPage {
  const _SpecialPage(this.which);
  final String which;
}

class _ListPage extends MusicPage {
  const _ListPage(this.list);
  final TrackList list;
}

class _ArtistPage extends MusicPage {
  const _ArtistPage(this.name);
  final String name;
}

/// Music: songs from YouTube Music through yt-dlp, laid out like a desktop music
/// player — your library on the left, pages in the middle, what's playing on the
/// right, and the player along the bottom.
class MusicScreen extends StatefulWidget {
  const MusicScreen({super.key});

  /// Set by the player bar's buttons.
  static final openQueue = ValueNotifier<int>(0);
  static final openLyrics = ValueNotifier<int>(0);

  /// The Now Playing panel on the right.
  static final nowPlaying = ValueNotifier<bool>(true);

  /// Android's Back: the page before, inside Music. False on its first page.
  static bool back() => _MusicScreenState._open?._backIfDeep() ?? false;

  @override
  State<MusicScreen> createState() => _MusicScreenState();
}

class _MusicScreenState extends State<MusicScreen> {
  static _MusicScreenState? _open;

  bool _backIfDeep() {
    if (_stack.length > 1) {
      _back();
    } else if (_page is! _HomePage) {
      _go(const _HomePage(), root: true);
    } else {
      return false;
    }
    return true;
  }

  final List<MusicPage> _stack = [const _HomePage()];
  final List<MusicPage> _forward = [];
  final _query = TextEditingController();
  final _queryFocus = FocusNode();
  final _keys = FocusNode(debugLabel: 'music');
  MusicService get m => App.music;

  MusicPage get _page => _stack.last;

  /// Panel widths while you drag their edges.
  double? _leftDrag, _rightDrag;

  @override
  void initState() {
    super.initState();
    _open = this;
    m.open();
    MusicScreen.openQueue.addListener(_showQueue);
    MusicScreen.openLyrics.addListener(_showLyrics);
    MusicNav.artist = (n) => _go(_ArtistPage(n));
    MusicNav.list = _openList;
    MusicNav.search = (q) => _search(q);
    MusicNav.queue = _showQueue;
    MusicNav.lyrics = _showLyrics;
    MusicNav.settings = () => _go(const _SettingsPage());
  }

  @override
  void dispose() {
    if (_open == this) _open = null;
    MusicScreen.openQueue.removeListener(_showQueue);
    MusicScreen.openLyrics.removeListener(_showLyrics);
    _query.dispose();
    _queryFocus.dispose();
    _keys.dispose();
    super.dispose();
  }

  void _showQueue() => _page is _QueuePage ? _back() : _go(const _QueuePage());
  void _showLyrics() => _page is _LyricsPage ? _back() : _go(const _LyricsPage());

  bool _same(MusicPage a, MusicPage b) => switch ((a, b)) {
        (_ListPage(list: final x), _ListPage(list: final y)) => x.id == y.id,
        (_ArtistPage(name: final x), _ArtistPage(name: final y)) => x.toLowerCase() == y.toLowerCase(),
        (_SpecialPage(which: final x), _SpecialPage(which: final y)) => x == y,
        _ => a.runtimeType == b.runtimeType,
      };

  void _go(MusicPage page, {bool root = false}) {
    setState(() {
      if (root) _stack.clear();
      _forward.clear();
      if (_stack.isEmpty || !_same(_stack.last, page)) _stack.add(page);
    });
  }

  void _back() {
    if (_stack.length > 1) setState(() => _forward.add(_stack.removeLast()));
  }

  void _ahead() {
    if (_forward.isNotEmpty) setState(() => _stack.add(_forward.removeLast()));
  }

  void _search(String q, {MusicFilter? only}) {
    if (q.trim().isEmpty) return;
    _query.text = q;
    _queryFocus.unfocus();
    _go(const _SearchPage());
    m.search(q, only: only ?? MusicFilter.all);
  }

  Future<void> _importFile() async {
    final pl = await importPlaylistFile(context);
    if (pl != null && mounted) _openList(pl);
  }

  Future<void> _importSongs() async {
    final pl = await importSongListDialog(context);
    if (pl != null && mounted) _openList(pl);
  }

  Future<void> _openList(TrackList l) async {
    _go(_ListPage(l));
    if (!l.loaded && l.kind != TrackListKind.playlist) {
      try {
        final full = await m.album(l);
        if (!mounted) return;
        setState(() {
          final i = _stack.lastIndexWhere((p) => p is _ListPage && p.list.id == l.id);
          if (i >= 0) _stack[i] = _ListPage(full);
        });
      } catch (e) {
        if (mounted) toast(context, '$e');
      }
    }
  }

  Future<void> _newPlaylist() async {
    final name = await askName(context, title: 'New playlist', initial: 'My playlist ${m.playlists.length + 1}', action: 'Create');
    if (name == null || !mounted) return;
    _openList(m.createPlaylist(name));
  }

  Future<void> _importPlaylist() async {
    final link = await askName(context, title: 'Import a playlist', action: 'Import', hint: 'Paste a YouTube or YouTube Music playlist link');
    if (link == null || link.trim().isEmpty || !mounted) return;
    toast(context, 'Importing playlist…');
    try {
      final pl = await m.importPlaylist(link);
      if (!mounted) return;
      toast(context, 'Imported ${pl.title} (${songCount(pl.tracks.length)})');
      _openList(pl);
    } catch (e) {
      if (mounted) toast(context, '$e');
    }
  }

  /// Keyboard shortcuts while Music is open. Keys typed into a text field are left alone.
  KeyEventResult _onKey(FocusNode _, KeyEvent e) {
    if (e is! KeyDownEvent && e is! KeyRepeatEvent) return KeyEventResult.ignored;
    final typing = isTyping();
    final k = HardwareKeyboard.instance;
    final ctrl = k.isControlPressed || k.isMetaPressed;
    final key = e.logicalKey;
    bool did(void Function() f) {
      f();
      return true;
    }

    final plain = !typing && !ctrl && !k.isAltPressed && !k.isShiftPressed;
    void focusSearch() {
      _go(const _SearchPage());
      _queryFocus.requestFocus();
    }

    final handled = switch (key) {
      LogicalKeyboardKey.space when !typing && !ctrl => did(m.toggle),
      LogicalKeyboardKey.keyM when plain => did(m.toggleMute),
      LogicalKeyboardKey.keyS when plain => did(m.cycleShuffle),
      LogicalKeyboardKey.keyR when plain => did(m.cycleRepeat),
      LogicalKeyboardKey.keyQ when plain => did(_showQueue),
      LogicalKeyboardKey.keyL when plain => did(_showLyrics),
      LogicalKeyboardKey.keyN when plain => did(() => FullScreenPlayer.open(context)),
      LogicalKeyboardKey.keyP when plain => did(MiniPlayer.enter),
      LogicalKeyboardKey.slash when plain => did(focusSearch),
      LogicalKeyboardKey.keyF when ctrl => did(focusSearch),
      LogicalKeyboardKey.arrowRight when ctrl => did(m.next),
      LogicalKeyboardKey.arrowLeft when ctrl => did(m.previous),
      LogicalKeyboardKey.arrowRight when k.isShiftPressed && !typing => did(() => m.skipBy(const Duration(seconds: 5))),
      LogicalKeyboardKey.arrowLeft when k.isShiftPressed && !typing => did(() => m.skipBy(const Duration(seconds: -5))),
      LogicalKeyboardKey.arrowUp when ctrl => did(() => m.setVolume(m.volume + 10)),
      LogicalKeyboardKey.arrowDown when ctrl => did(() => m.setVolume(m.volume - 10)),
      LogicalKeyboardKey.keyS when ctrl && !typing => did(m.cycleShuffle),
      LogicalKeyboardKey.keyR when ctrl && !typing => did(m.cycleRepeat),
      LogicalKeyboardKey.keyL when ctrl => did(focusSearch),
      LogicalKeyboardKey.keyB when k.isAltPressed && k.isShiftPressed => did(() {
          final c = m.current;
          if (c != null) m.toggleLike(c);
        }),
      LogicalKeyboardKey.keyN when k.isAltPressed && k.isShiftPressed => did(_newPlaylist),
      LogicalKeyboardKey.keyQ when k.isAltPressed && k.isShiftPressed => did(_showQueue),
      LogicalKeyboardKey.keyL when k.isAltPressed && k.isShiftPressed => did(_showLyrics),
      LogicalKeyboardKey.keyR when k.isAltPressed && k.isShiftPressed => did(() => MusicScreen.nowPlaying.value = !MusicScreen.nowPlaying.value),
      LogicalKeyboardKey.arrowLeft when k.isAltPressed => did(_back),
      LogicalKeyboardKey.arrowRight when k.isAltPressed => did(_ahead),
      LogicalKeyboardKey.slash when ctrl => did(() => _shortcutsHelp(context)),
      _ => false,
    };
    return handled ? KeyEventResult.handled : KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([m, MusicScreen.nowPlaying]),
      builder: (context, _) {
        if (m.setup != MusicSetup.ready) return _Setup(m: m);
        final width = MediaQuery.sizeOf(context).width;
        final wide = width >= 820;
        final main = _Panel(
          child: Column(children: [
            _NavBar(
              canBack: _stack.length > 1,
              canForward: _forward.isNotEmpty,
              onBack: _back,
              onForward: _ahead,
              page: _page,
              query: _query,
              queryFocus: _queryFocus,
              onSearch: _search,
              onSearchTap: () => _go(const _SearchPage()),
            ),
            Expanded(child: KeyedSubtree(key: ValueKey(_page), child: _body())),
          ]),
        );
        Widget body;
        if (!wide) {
          body = Column(children: [
            _CompactTabs(page: _page, onSelect: (p) => _go(p, root: true)),
            Expanded(child: main),
          ]);
        } else {
          final showRight = MusicScreen.nowPlaying.value && width >= 1240 && m.current != null;
          final left = (_leftDrag ?? m.layout['sidebar'] ?? (width >= 1400 ? 320 : 280)).clamp(220.0, 440.0);
          final right = (_rightDrag ?? m.layout['panel'] ?? 340).clamp(280.0, 480.0);
          body = Padding(
            padding: const EdgeInsets.all(Gap.sm),
            child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              SizedBox(
                width: left,
                child: _sidebar(),
              ),
              _Resizer(
                onDrag: (dx) => setState(() => _leftDrag = (left + dx).clamp(220.0, 440.0)),
                onEnd: () {
                  if (_leftDrag != null) m.setLayout('sidebar', _leftDrag!);
                  _leftDrag = null;
                },
              ),
              Expanded(child: main),
              if (showRight) ...[
                _Resizer(
                  onDrag: (dx) => setState(() => _rightDrag = (right - dx).clamp(280.0, 480.0)),
                  onEnd: () {
                    if (_rightDrag != null) m.setLayout('panel', _rightDrag!);
                    _rightDrag = null;
                  },
                ),
                SizedBox(width: right, child: const _NowPlayingPanel()),
              ],
            ]),
          );
        }
        return Focus(focusNode: _keys, autofocus: true, onKeyEvent: _onKey, child: body);
      },
    );
  }

  Widget _sidebar() => _Sidebar(
      page: _page,
      onHome: () => _go(const _HomePage(), root: true),
      onSearch: () {
        _go(const _SearchPage(), root: true);
        _queryFocus.requestFocus();
      },
      onSpecial: (w) => _go(_SpecialPage(w)),
      onList: _openList,
      onArtist: (a) => _go(_ArtistPage(a.name)),
      onNewPlaylist: _newPlaylist,
      onImport: _importPlaylist,
      onImportFile: _importFile,
      onImportSongs: _importSongs,
      onPage: (pg) => _go(pg, root: true));

  Widget _body() {
    return switch (_page) {
      _LibraryPage() => _sidebar(),
      _HomePage() => _Home(onSearch: _search, onSpecial: (w) => _go(w == 'downloads' ? const _DownloadsPage() : _SpecialPage(w)), onHistory: () => _go(const _HistoryPage()), onPage: _go),
      _ExplorePage() => _Explore(onPlaylists: (q) => _search(q, only: MusicFilter.playlists), onSearch: _search),
      _ReplayPage() => const _Replay(),
      _LocalPage() => const _LocalMusic(),
      _DownloadsPage() => const _Downloads(),
      _SearchPage() => _Search(query: _query, onSearch: _search),
      _QueuePage() => const _Queue(),
      _LyricsPage() => const _Lyrics(),
      _SettingsPage() => const _Settings(),
      _HistoryPage() => const _History(),
      _SpecialPage(:final which) => _ListView(list: _special(which), special: which),
      _ListPage(:final list) => _ListView(list: list, onDeleted: _back),
      _ArtistPage(:final name) => _ArtistView(name: name),
    };
  }

  TrackList _special(String which) => switch (which) {
        'downloads' => TrackList(id: 'downloads', title: 'Downloaded', kind: TrackListKind.playlist, tracks: m.downloadedTracks),
        'top' => TrackList(id: 'top', title: 'Your top songs', subtitle: 'The songs you play most', kind: TrackListKind.mix, tracks: m.topTracks),
        _ => TrackList(id: 'liked', title: 'Liked Songs', kind: TrackListKind.playlist, tracks: m.liked, added: m.likedAt),
      };
}

void _shortcutsHelp(BuildContext context) => showDialog<void>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: .6),
      builder: (context) {
        final p = context.ink;
        const keys = [
          ('Play / pause', 'Space'),
          ('Next / previous song', 'Ctrl + → / ←'),
          ('Forward / back 5 seconds', 'Shift + → / ←'),
          ('Volume up / down', 'Ctrl + ↑ / ↓'),
          ('Mute', 'M'),
          ('Shuffle (twice for Smart Shuffle)', 'S'),
          ('Repeat', 'R'),
          ('Queue', 'Q'),
          ('Lyrics', 'L'),
          ('Full screen player', 'N'),
          ('Mini player', 'P'),
          ('Search', '/ or Ctrl + F'),
          ('Like the song playing', 'Alt + Shift + B'),
          ('New playlist', 'Alt + Shift + N'),
          ('Now Playing panel', 'Alt + Shift + R'),
          ('Back / forward', 'Alt + ← / →'),
          ('These shortcuts', 'Ctrl + /'),
        ];
        return Dialog(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(26, 24, 26, 18),
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Keyboard shortcuts', style: InkType.heading(p.ink, size: 22).copyWith(fontWeight: FontWeight.w700)),
                const SizedBox(height: Gap.lg),
                for (final (what, key) in keys)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 5),
                    child: Row(children: [
                      Expanded(child: Text(what, style: InkType.label(p.inkMuted))),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(color: p.raised, borderRadius: BorderRadius.circular(4)),
                        child: Text(key, style: InkType.code(p.ink)),
                      ),
                    ]),
                  ),
                const SizedBox(height: Gap.md),
                Align(alignment: Alignment.centerRight, child: InkButton(label: 'Close', style: InkButtonStyle.ghost, onPressed: () => Navigator.of(context).pop())),
              ]),
            ),
          ),
        );
      },
    );

// ---------------------------------------------------------------------------- frame

/// The rounded panel pages sit in.
class _Panel extends StatelessWidget {
  const _Panel({required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: p.surface.withValues(alpha: .82),
        borderRadius: BorderRadius.circular(Gap.compact ? 0 : 10),
      ),
      child: child,
    );
  }
}

/// Back, forward and (off the search page) a search box across the top of the main panel.
class _NavBar extends StatelessWidget {
  const _NavBar({
    required this.canBack,
    required this.canForward,
    required this.onBack,
    required this.onForward,
    required this.page,
    required this.query,
    required this.queryFocus,
    required this.onSearch,
    required this.onSearchTap,
  });
  final bool canBack, canForward;
  final VoidCallback onBack, onForward, onSearchTap;
  final MusicPage page;
  final TextEditingController query;
  final FocusNode queryFocus;
  final ValueChanged<String> onSearch;
  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(Gap.lg, Gap.md, Gap.lg, Gap.xs),
      child: Row(children: [
        if (canBack || !isCompact(context)) ...[
          InkIconButton(icon: Icons.chevron_left_rounded, tooltip: 'Go back', size: isCompact(context) ? 40 : 32, onPressed: canBack ? onBack : null),
          const SizedBox(width: Gap.xs),
        ],
        if (!isCompact(context)) InkIconButton(icon: Icons.chevron_right_rounded, tooltip: 'Go forward', size: 32, onPressed: canForward ? onForward : null),
        if (!isCompact(context)) const SizedBox(width: Gap.md),
        Flexible(
          child: RawAutocomplete<String>(
            textEditingController: query,
            focusNode: queryFocus,
            optionsBuilder: (v) => App.music.suggest(v.text),
            onSelected: onSearch,
            fieldViewBuilder: (context, c, f, submit) => InkSearchField(
              hint: 'What do you want to play?',
              controller: c,
              focusNode: f,
              width: 440,
              autofocus: page is _SearchPage && App.music.results == null,
              onSubmitted: onSearch,
            ),
            optionsViewBuilder: (context, select, options) => _Suggestions(options: options.toList(), onSelect: select, query: query.text),
          ),
        ),
        if (!touchUi) const Spacer(),
        if (!touchUi) InkIconButton(icon: Icons.picture_in_picture_alt_rounded, tooltip: 'Mini player · P', size: 32, onPressed: MiniPlayer.enter),
        if (!touchUi) InkIconButton(icon: Icons.keyboard_rounded, tooltip: 'Keyboard shortcuts · Ctrl+/', size: 32, onPressed: () => _shortcutsHelp(context)),
        InkIconButton(icon: Icons.tune_rounded, tooltip: 'Music settings', size: 32, active: page is _SettingsPage, onPressed: () => MusicNav.settings?.call()),
      ]),
    );
  }
}

// ---------------------------------------------------------------------------- the library on the left

enum _LibFilter { playlists, albums, artists, downloaded }

enum _LibSort {
  recents('Recents'),
  added('Recently added'),
  alpha('Alphabetical'),
  creator('Creator');

  const _LibSort(this.label);
  final String label;
}

/// Something in Your Library: a playlist, album or artist.
class _LibItem {
  _LibItem({required this.title, required this.subtitle, required this.art, required this.onTap, this.pinned = false, this.saved, this.played, this.creator = '', this.active = false, this.playing = false, this.list});
  final String title, subtitle, creator;
  final Widget art;
  final VoidCallback onTap;
  final bool pinned, active, playing;
  final DateTime? saved, played;
  final TrackList? list;
}

class _Sidebar extends StatefulWidget {
  const _Sidebar({
    required this.page,
    required this.onHome,
    required this.onSearch,
    required this.onSpecial,
    required this.onList,
    required this.onArtist,
    required this.onNewPlaylist,
    required this.onImport,
    required this.onImportFile,
    required this.onImportSongs,
    required this.onPage,
  });
  final MusicPage page;
  final VoidCallback onHome, onSearch, onNewPlaylist, onImport, onImportFile, onImportSongs;
  final ValueChanged<MusicPage> onPage;
  final ValueChanged<String> onSpecial;
  final ValueChanged<TrackList> onList;
  final ValueChanged<Artist> onArtist;

  @override
  State<_Sidebar> createState() => _SidebarState();
}

class _SidebarState extends State<_Sidebar> {
  _LibFilter? _filter;
  _LibSort _sort = _LibSort.recents;
  bool _compact = false;
  bool _finding = false;
  final _find = TextEditingController();

  @override
  void dispose() {
    _find.dispose();
    super.dispose();
  }

  List<_LibItem> _items() {
    final m = App.music;
    final page = widget.page;
    final playingId = m.playingListId;
    bool isList(String id) => page is _ListPage && page.list.id == id;
    final items = <_LibItem>[];
    final showLists = _filter == null || _filter == _LibFilter.playlists || _filter == _LibFilter.downloaded;
    if (showLists && (_filter != _LibFilter.downloaded || m.liked.any(m.isDownloaded))) {
      items.add(_LibItem(
        title: 'Liked Songs',
        subtitle: 'Playlist · ${songCount(m.liked.length)}',
        art: const LikedArt(radius: 4),
        onTap: () => widget.onSpecial('liked'),
        pinned: true,
        active: page is _SpecialPage && page.which == 'liked',
        playing: m.playingFrom == 'Liked Songs',
      ));
    }
    if ((_filter == null || _filter == _LibFilter.downloaded) && (m.downloads.isNotEmpty || m.downloading.isNotEmpty)) {
      items.add(_LibItem(
        title: 'Downloads',
        subtitle: m.downloading.isNotEmpty ? 'Downloading ${m.downloading.length}…' : 'Playlist · ${songCount(m.downloads.length)}',
        art: const DownloadsArt(radius: 4),
        onTap: () => widget.onPage(const _DownloadsPage()),
        pinned: true,
        active: page is _DownloadsPage,
      ));
    }
    if ((_filter == null || _filter == _LibFilter.downloaded) && m.localFolders.isNotEmpty) {
      items.add(_LibItem(
        title: 'Local Music',
        subtitle: 'Your files · ${songCount(m.localSongs.length)}',
        art: Container(
          decoration: BoxDecoration(color: context.ink.raised, borderRadius: BorderRadius.circular(4)),
          child: Icon(Icons.folder_special_rounded, color: context.ink.seal),
        ),
        onTap: () => widget.onPage(const _LocalPage()),
        pinned: true,
        active: page is _LocalPage,
        playing: m.playingFrom == 'Local Music',
      ));
    }
    if (showLists) {
      for (final l in m.playlists) {
        if (_filter == _LibFilter.downloaded && !m.isListDownloaded(l)) continue;
        items.add(_LibItem(
          title: l.title,
          subtitle: 'Playlist · You',
          creator: 'You',
          art: ListArt(list: l, radius: 4),
          onTap: () => widget.onList(l),
          pinned: l.pinned,
          saved: l.saved,
          played: l.played,
          active: isList(l.id),
          playing: playingId == l.id,
          list: l,
        ));
      }
    }
    for (final l in m.savedAlbums) {
      final album = l.kind == TrackListKind.album;
      final want = switch (_filter) {
        null => true,
        _LibFilter.playlists => !album,
        _LibFilter.albums => album,
        _LibFilter.downloaded => m.isListDownloaded(l),
        _LibFilter.artists => false,
      };
      if (!want) continue;
      items.add(_LibItem(
        title: l.title,
        subtitle: '${album ? 'Album' : 'Playlist'} · ${l.subtitle}',
        creator: l.subtitle,
        art: ListArt(list: l, radius: 4),
        onTap: () => widget.onList(l),
        pinned: l.pinned,
        saved: l.saved,
        played: l.played,
        active: isList(l.id),
        playing: playingId == l.id,
        list: l,
      ));
    }
    if (_filter == null || _filter == _LibFilter.artists) {
      for (final a in m.followed) {
        items.add(_LibItem(
          title: a.name,
          subtitle: 'Artist',
          creator: a.name,
          art: MusicArt(url: a.art, round: true, icon: Icons.person_rounded),
          onTap: () => widget.onArtist(a),
          active: page is _ArtistPage && page.name.toLowerCase() == a.name.toLowerCase(),
        ));
      }
    }
    final q = _find.text.trim().toLowerCase();
    if (q.isNotEmpty) items.retainWhere((i) => i.title.toLowerCase().contains(q) || i.creator.toLowerCase().contains(q));
    int byDate(DateTime? a, DateTime? b) => (b ?? DateTime(2000)).compareTo(a ?? DateTime(2000));
    items.sort((a, b) {
      if (a.pinned != b.pinned) return a.pinned ? -1 : 1;
      return switch (_sort) {
        _LibSort.recents => byDate(a.played ?? a.saved, b.played ?? b.saved),
        _LibSort.added => byDate(a.saved, b.saved),
        _LibSort.alpha => a.title.toLowerCase().compareTo(b.title.toLowerCase()),
        _LibSort.creator => a.creator.toLowerCase().compareTo(b.creator.toLowerCase()),
      };
    });
    return items;
  }

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    final page = widget.page;
    final items = _items();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      // Phones have these in the tabs along the top.
      if (!isCompact(context)) _Panel(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: Gap.sm),
          child: Column(children: [
            _NavRow(icon: Icons.home_rounded, label: 'Home', active: page is _HomePage, onTap: widget.onHome),
            _NavRow(icon: Icons.search_rounded, label: 'Search', active: page is _SearchPage, onTap: widget.onSearch),
            _NavRow(icon: Icons.explore_rounded, label: 'Explore', active: page is _ExplorePage, onTap: () => widget.onPage(const _ExplorePage())),
            _NavRow(icon: Icons.insights_rounded, label: 'Replay', active: page is _ReplayPage, onTap: () => widget.onPage(const _ReplayPage())),
            if (App.music.localSupported && App.music.localFolders.isEmpty)
              _NavRow(icon: Icons.folder_special_rounded, label: 'Local Music', active: page is _LocalPage, onTap: () => widget.onPage(const _LocalPage())),
          ]),
        ),
      ),
      const SizedBox(height: Gap.sm),
      Expanded(
        child: _Panel(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(Gap.lg, Gap.md, Gap.sm, Gap.xs),
              child: Row(children: [
                Icon(Icons.library_music_rounded, color: p.inkMuted, size: 22),
                const SizedBox(width: Gap.md),
                Expanded(child: Text('Your Library', style: InkType.label(p.inkMuted).copyWith(fontWeight: FontWeight.w700))),
                Builder(
                  builder: (context) => InkIconButton(
                    icon: Icons.add_rounded,
                    tooltip: 'Create a playlist',
                    size: 32,
                    onPressed: () async {
                      final box = context.findRenderObject() as RenderBox;
                      final at = box.localToGlobal(box.size.bottomLeft(Offset.zero));
                      final r = await showMenu<String>(
                        context: context,
                        position: RelativeRect.fromLTRB(at.dx, at.dy, at.dx, at.dy),
                        items: [
                          const PopupMenuItem(value: 'new', child: Row(children: [Icon(Icons.queue_music_rounded, size: 18), SizedBox(width: 12), Text('Create a new playlist')])),
                          const PopupMenuItem(value: 'import', child: Row(children: [Icon(Icons.link_rounded, size: 18), SizedBox(width: 12), Text('Import a playlist from a link')])),
                          if (local.localMusicSupported)
                            const PopupMenuItem(value: 'file', child: Row(children: [Icon(Icons.file_open_outlined, size: 18), SizedBox(width: 12), Text('Import a playlist file (.m3u8, .json)')])),
                          const PopupMenuItem(value: 'songs', child: Row(children: [Icon(Icons.playlist_add_check_rounded, size: 18), SizedBox(width: 12), Text('Import a list of songs')])),
                          if (App.music.localSupported) ...[
                            const PopupMenuDivider(),
                            const PopupMenuItem(value: 'folder', child: Row(children: [Icon(Icons.create_new_folder_outlined, size: 18), SizedBox(width: 12), Text('Add a music folder')])),
                          ],
                        ],
                      );
                      if (r == 'new') widget.onNewPlaylist();
                      if (r == 'import') widget.onImport();
                      if (r == 'file') widget.onImportFile();
                      if (r == 'songs') widget.onImportSongs();
                      if (r == 'folder') {
                        final dir = await local.pickMusicFolder();
                        if (dir != null) {
                          widget.onPage(const _LocalPage());
                          await App.music.addLocalFolder(dir);
                        }
                      }
                    },
                  ),
                ),
              ]),
            ),
            SizedBox(
              height: 40,
              child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: Gap.lg, vertical: 4), children: [
                if (_filter != null) ...[
                  MusicChip(label: '', icon: Icons.close_rounded, on: false, onTap: () => setState(() => _filter = null)),
                  const SizedBox(width: Gap.sm),
                ],
                for (final (f, label) in [
                  (_LibFilter.playlists, 'Playlists'),
                  (_LibFilter.albums, 'Albums'),
                  (_LibFilter.artists, 'Artists'),
                  (_LibFilter.downloaded, 'Downloaded'),
                ])
                  if (_filter == null || _filter == f)
                    Padding(
                      padding: const EdgeInsets.only(right: Gap.sm),
                      child: MusicChip(label: label, on: _filter == f, onTap: () => setState(() => _filter = _filter == f ? null : f)),
                    ),
              ]),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(Gap.sm, Gap.xs, Gap.sm, 0),
              child: Row(children: [
                if (_finding)
                  Expanded(
                    child: SizedBox(
                      height: 34,
                      child: TextField(
                        controller: _find,
                        autofocus: true,
                        style: InkType.label(p.ink),
                        onChanged: (_) => setState(() {}),
                        decoration: InputDecoration(
                          isDense: true,
                          hintText: 'Search in Your Library',
                          hintStyle: InkType.label(p.inkFaint),
                          prefixIcon: Icon(Icons.search_rounded, size: 18, color: p.inkMuted),
                          filled: true,
                          fillColor: p.raised,
                          contentPadding: EdgeInsets.zero,
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: BorderSide.none),
                        ),
                      ),
                    ),
                  )
                else ...[
                  InkIconButton(icon: Icons.search_rounded, tooltip: 'Search in Your Library', size: 32, onPressed: () => setState(() => _finding = true)),
                  const Spacer(),
                ],
                if (_finding)
                  InkIconButton(
                    icon: Icons.close_rounded,
                    tooltip: 'Close search',
                    size: 30,
                    onPressed: () => setState(() {
                      _finding = false;
                      _find.clear();
                    }),
                  ),
                Builder(
                  builder: (context) => Hover(
                    ring: 6,
                    cursor: SystemMouseCursors.click,
                    onTap: () => _sortMenu(context),
                    builder: (context, h) => GestureDetector(
                      onTap: () => _sortMenu(context),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                        child: Row(mainAxisSize: MainAxisSize.min, children: [
                          if (!_finding) Text(_sort.label, style: InkType.caption(h ? p.ink : p.inkMuted)),
                          const SizedBox(width: 4),
                          Icon(_compact ? Icons.format_list_bulleted_rounded : Icons.view_list_rounded, size: 18, color: h ? p.ink : p.inkMuted),
                        ]),
                      ),
                    ),
                  ),
                ),
              ]),
            ),
            Expanded(
              child: items.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.all(Gap.lg),
                      child: Text(
                        _find.text.isNotEmpty
                            ? 'Nothing in Your Library matches “${_find.text}”.'
                            : (_filter == _LibFilter.artists ? 'Artists you follow show here.' : 'Playlists you make and albums you save show here.'),
                        style: InkType.caption(p.inkFaint),
                      ),
                    )
                  : ListView(padding: const EdgeInsets.fromLTRB(Gap.sm, Gap.xs, Gap.sm, Gap.sm), children: [
                      for (final i in items) _LibraryRow(item: i, compact: _compact),
                    ]),
            ),
          ]),
        ),
      ),
    ]);
  }

  Future<void> _sortMenu(BuildContext context) async {
    final box = context.findRenderObject() as RenderBox;
    final at = box.localToGlobal(box.size.bottomLeft(Offset.zero));
    final r = await showMenu<Object>(
      context: context,
      position: RelativeRect.fromLTRB(at.dx, at.dy, at.dx, at.dy),
      items: [
        const PopupMenuItem(enabled: false, height: 30, child: Text('Sort by')),
        for (final s in _LibSort.values)
          PopupMenuItem(value: s, height: 38, child: Row(children: [Expanded(child: Text(s.label)), if (s == _sort) const Icon(Icons.check_rounded, size: 18)])),
        const PopupMenuDivider(),
        const PopupMenuItem(enabled: false, height: 30, child: Text('View as')),
        PopupMenuItem(value: false, height: 38, child: Row(children: [const Expanded(child: Text('List')), if (!_compact) const Icon(Icons.check_rounded, size: 18)])),
        PopupMenuItem(value: true, height: 38, child: Row(children: [const Expanded(child: Text('Compact')), if (_compact) const Icon(Icons.check_rounded, size: 18)])),
      ],
    );
    if (r is _LibSort) setState(() => _sort = r);
    if (r is bool) setState(() => _compact = r);
  }
}

class _NavRow extends StatelessWidget {
  const _NavRow({required this.icon, required this.label, required this.active, required this.onTap});
  final IconData icon;
  final String label;
  final bool active;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    return Hover(
      onTap: onTap,
      ring: 8,
      cursor: SystemMouseCursors.click,
      builder: (context, h) => GestureDetector(
        onTap: onTap,
        child: Container(
          height: 42,
          padding: const EdgeInsets.symmetric(horizontal: Gap.lg),
          color: Colors.transparent,
          child: Row(children: [
            Icon(icon, color: active || h ? p.ink : p.inkMuted, size: 24),
            const SizedBox(width: Gap.lg),
            Text(label, style: InkType.label(active || h ? p.ink : p.inkMuted).copyWith(fontWeight: FontWeight.w700, fontSize: 15)),
          ]),
        ),
      ),
    );
  }
}

class _LibraryRow extends StatelessWidget {
  const _LibraryRow({required this.item, required this.compact});
  final _LibItem item;
  final bool compact;
  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    final i = item;
    return Hover(
      onTap: i.onTap,
      onMenu: i.list == null ? null : (at) => showListMenu(context, at, i.list!),
      ring: 6,
      cursor: SystemMouseCursors.click,
      builder: (context, h) => GestureDetector(
        onTap: i.onTap,
        onSecondaryTapUp: i.list == null ? null : (d) => showListMenu(context, d.globalPosition, i.list!),
        child: Container(
          padding: EdgeInsets.symmetric(horizontal: 6, vertical: compact ? 4 : 6),
          decoration: BoxDecoration(color: i.active ? p.raised : (h ? p.raised.withValues(alpha: .6) : null), borderRadius: BorderRadius.circular(6)),
          child: Row(children: [
            if (!compact) ...[SizedBox.square(dimension: 46, child: i.art), const SizedBox(width: Gap.md)],
            Expanded(
              child: compact
                  ? Text.rich(
                      TextSpan(children: [
                        TextSpan(text: i.title, style: InkType.label(i.playing ? p.seal : p.ink)),
                        TextSpan(text: ' · ${i.subtitle.split(' · ').first}', style: InkType.caption(p.inkMuted)),
                      ]),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    )
                  : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(i.title, style: InkType.label(i.playing ? p.seal : p.ink), maxLines: 1, overflow: TextOverflow.ellipsis),
                      const SizedBox(height: 2),
                      Row(children: [
                        if (i.pinned) ...[Icon(Icons.push_pin_rounded, size: 12, color: p.seal), const SizedBox(width: 4)],
                        Flexible(child: Text(i.subtitle, style: InkType.caption(p.inkMuted), maxLines: 1, overflow: TextOverflow.ellipsis)),
                      ]),
                    ]),
            ),
            if (i.playing) Icon(Icons.volume_up_rounded, size: 16, color: p.seal),
          ]),
        ),
      ),
    );
  }
}

/// On a narrow window: a row of pills across the top instead of the sidebar.
/// Music's pages on a phone: the main four, and the rest named under More, all in
/// view at once.
class _CompactTabs extends StatelessWidget {
  const _CompactTabs({required this.page, required this.onSelect});
  final MusicPage page;
  final ValueChanged<MusicPage> onSelect;

  static List<(IconData, String, String, MusicPage)> get _more => [
        (Icons.favorite_rounded, 'Liked Songs', songCount(App.music.liked.length), const _SpecialPage('liked')),
        (Icons.download_done_rounded, 'Downloads', 'Songs that play without a connection', const _DownloadsPage()),
        if (App.music.localSupported) (Icons.folder_special_rounded, 'Local Music', 'Music files on this device', const _LocalPage()),
        (Icons.queue_music_rounded, 'Queue', 'What plays next', const _QueuePage()),
        (Icons.lyrics_rounded, 'Lyrics', 'Words for the song that’s playing', const _LyricsPage()),
        (Icons.history_rounded, 'Recently played', 'Every song you’ve listened to', const _HistoryPage()),
        (Icons.insights_rounded, 'Replay', 'Your listening, week by week', const _ReplayPage()),
        (Icons.tune_rounded, 'Music settings', 'Quality, equalizer, crossfade, lyrics', const _SettingsPage()),
      ];

  bool _isMore() => switch (page) {
        _SpecialPage() || _DownloadsPage() || _LocalPage() || _QueuePage() || _LyricsPage() || _HistoryPage() || _ReplayPage() || _SettingsPage() => true,
        _ => false,
      };

  Future<void> _open(BuildContext context) async {
    final p = context.ink;
    final to = await showModalBottomSheet<MusicPage>(
      context: context,
      useRootNavigator: true,
      backgroundColor: p.surface,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            for (final (icon, label, about, to) in _more)
              ListTile(
                leading: Icon(icon, color: p.seal),
                title: Text(label, style: InkType.label(p.ink).copyWith(fontSize: 15.5, fontWeight: FontWeight.w700)),
                subtitle: Text(about, maxLines: 1, overflow: TextOverflow.ellipsis, style: InkType.caption(p.inkMuted)),
                onTap: () => Navigator.of(context).pop(to),
              ),
            const SizedBox(height: 8),
          ]),
        ),
      ),
    );
    if (to != null) onSelect(to);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    Widget tab(String label, bool on, VoidCallback onTap, {bool menu = false}) => Expanded(
          child: Hover(
            onTap: onTap,
            ring: 16,
            cursor: SystemMouseCursors.click,
            builder: (context, h) => GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onTap,
              child: Container(
                height: 34,
                margin: const EdgeInsets.symmetric(horizontal: 3),
                alignment: Alignment.center,
                decoration: BoxDecoration(color: on ? p.ink : p.raised, borderRadius: BorderRadius.circular(17)),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Text(label, style: InkType.label(on ? p.canvas : p.ink).copyWith(fontSize: 13)),
                    if (menu) Icon(Icons.expand_more_rounded, size: 17, color: on ? p.canvas : p.ink),
                  ]),
                ),
              ),
            ),
          ),
        );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
      child: Row(children: [
        tab('Home', page is _HomePage, () => onSelect(const _HomePage())),
        tab('Search', page is _SearchPage, () => onSelect(const _SearchPage())),
        tab('Explore', page is _ExplorePage, () => onSelect(const _ExplorePage())),
        tab('Library', page is _LibraryPage, () => onSelect(const _LibraryPage())),
        tab('More', _isMore(), () => _open(context), menu: true),
      ]),
    );
  }
}

// ---------------------------------------------------------------------------- setup

class _Setup extends StatelessWidget {
  const _Setup({required this.m});
  final MusicService m;
  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    final body = switch (m.setup) {
      MusicSetup.checking => const Center(child: EnsoSpinner()),
      MusicSetup.unsupported => Text('Music needs the Ink app.', style: InkType.body(p.inkMuted)),
      _ => Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          const LikedArt(size: 72, radius: 10),
          const SizedBox(height: Gap.xl),
          Text('Music', style: InkType.hero(p.ink, size: 36)),
          const SizedBox(height: Gap.md),
          Text(
            'Search and play songs, albums, playlists and radio from YouTube Music. Ink uses yt-dlp, a free, open-source '
            'tool, to find them. It downloads yt-dlp (about ${onAndroid ? 3 : 25} MB) from yt-dlp’s own GitHub releases, checks it '
            'against the published checksum, and keeps it up to date.',
            style: InkType.body(p.inkMuted),
          ),
          const SizedBox(height: Gap.xl),
          if (m.setup == MusicSetup.installing) ...[
            ClipRRect(
              borderRadius: BorderRadius.circular(3),
              child: LinearProgressIndicator(value: m.setupProgress == 0 ? null : m.setupProgress, minHeight: 5, color: p.seal, backgroundColor: p.raised),
            ),
            const SizedBox(height: Gap.sm),
            Text('Downloading yt-dlp… ${(m.setupProgress * 100).round()}%', style: InkType.caption(p.inkMuted)),
          ] else ...[
            if (m.setupError != null) ...[
              Text(m.setupError!, style: InkType.caption(p.danger)),
              const SizedBox(height: Gap.md),
            ],
            InkButton(
              label: m.setup == MusicSetup.failed ? 'Try again' : 'Download yt-dlp',
              icon: Icons.download_rounded,
              style: InkButtonStyle.primary,
              large: true,
              onPressed: m.install,
            ),
          ],
        ]),
    };
    return Center(
      child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 520), child: Padding(padding: const EdgeInsets.all(Gap.xxl), child: body)),
    );
  }
}

/// The edge between two panels: drag it to make them wider or narrower.
class _Resizer extends StatefulWidget {
  const _Resizer({required this.onDrag, required this.onEnd});
  final ValueChanged<double> onDrag;
  final VoidCallback onEnd;
  @override
  State<_Resizer> createState() => _ResizerState();
}

class _ResizerState extends State<_Resizer> {
  bool _hover = false, _dragging = false;
  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    return MouseRegion(
      cursor: SystemMouseCursors.resizeColumn,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onHorizontalDragStart: (_) => setState(() => _dragging = true),
        onHorizontalDragUpdate: (d) => widget.onDrag(d.delta.dx),
        onHorizontalDragEnd: (_) {
          setState(() => _dragging = false);
          widget.onEnd();
        },
        child: SizedBox(
          width: Gap.sm,
          child: Center(
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 120),
              width: 2,
              margin: const EdgeInsets.symmetric(vertical: 40),
              color: _hover || _dragging ? p.inkFaint : Colors.transparent,
            ),
          ),
        ),
      ),
    );
  }
}

/// Searches suggested under the search box as you type.
class _Suggestions extends StatelessWidget {
  const _Suggestions({required this.options, required this.onSelect, required this.query});
  final List<String> options;
  final ValueChanged<String> onSelect;
  final String query;
  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    final recent = App.music.recentSearches.toSet();
    final active = AutocompleteHighlightedOption.of(context);
    return Align(
      alignment: Alignment.topLeft,
      child: Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Material(
          color: p.raised,
          elevation: 12,
          borderRadius: BorderRadius.circular(10),
          clipBehavior: Clip.antiAlias,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440, maxHeight: 360),
            child: ListView(padding: const EdgeInsets.symmetric(vertical: 6), shrinkWrap: true, children: [
              if (query.trim().isEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 6, 16, 4),
                  child: Text('Recent searches', style: InkType.caption(p.inkMuted).copyWith(fontWeight: FontWeight.w700)),
                ),
              for (final (i, o) in options.indexed)
                Hover(
                  onTap: () => onSelect(o),
                  cursor: SystemMouseCursors.click,
                  builder: (context, h) => GestureDetector(
                    onTap: () => onSelect(o),
                    child: Container(
                      color: h || i == active ? p.ink.withValues(alpha: .08) : Colors.transparent,
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
                      child: Row(children: [
                        Icon(recent.contains(o) ? Icons.history_rounded : Icons.search_rounded, size: 18, color: p.inkMuted),
                        const SizedBox(width: 12),
                        Expanded(child: Text(o, style: InkType.label(p.ink), maxLines: 1, overflow: TextOverflow.ellipsis)),
                      ]),
                    ),
                  ),
                ),
            ]),
          ),
        ),
      ),
    );
  }
}
