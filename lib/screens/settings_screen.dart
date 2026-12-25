import 'dart:convert';

import 'package:file_selector/file_selector.dart' show openFile;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../platform/android_native.dart';
import '../addons/addon_manager.dart';
import '../browser/ad_block_settings.dart';
import '../browser/web_browser_screen.dart' show webBrowserSupported;
import '../downloads/download_settings.dart';
import '../feeds/feed_settings.dart';

import '../core/app_updater.dart';
import '../core/backup.dart';
import '../core/extensions.dart';
import '../core/mal.dart';
import '../core/models.dart';
import '../core/services.dart';
import '../core/store.dart';
import '../ln/shosetsu.dart';
import '../music/music_widgets.dart' show MusicNav;
import '../platform/platform.dart';
import 'onboarding_screen.dart' show cleanName;
import '../theme/ink_theme.dart';
import '../ui/primitives.dart';
import '../ui/shell.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([App.settings, App.extensions]),
      builder: (context, _) {
        final sections = _sections();
        // On a phone it would all be one very long page: list the parts instead, each on its own page.
        if (MediaQuery.sizeOf(context).width < 720) return _Index(sections: sections);
        return ListView(
          padding: EdgeInsets.only(bottom: Gap.page * 2),
          children: [const PageHeader(title: 'Settings'), SizedBox(height: Gap.lg), ...sections],
        );
      },
    );
  }

  static List<_Section> _sections() => [
        // Not const: the sections read App.settings directly, so they must rebuild
        // when it notifies. A const list would be reused as-is and never redraw.
        // ignore: prefer_const_literals_to_create_immutables
          const _Section(title: 'You', child: _You()),
          if (!kIsWeb)
            const _Section(
              title: 'Your data',
              description: 'Your list (statuses, scores, dates, progress) and repositories live on this device. Backups let you move them or start over safely; MyAnimeList files go both ways.',
              child: _Data(),
            ),
          _Section(title: 'Appearance', child: _Appearance()),
          _Section(
            title: 'Novel extensions',
            description: 'LNReader plugins. Ink runs them unmodified in an embedded JavaScript engine, so any LNReader repository works. IReader extensions work too: they are Android packages, so they run in ink-bridge like the anime and manga ones. So do Shosetsu extensions, Lua scripts that ink-bridge runs.',
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              _Repos(kind: MediaKind.novel),
              if (!kIsWeb) ...[SizedBox(height: Gap.xl), _Repos(kind: MediaKind.novel, ireader: true)],
              if (!kIsWeb) ...[SizedBox(height: Gap.xl), _Repos(kind: MediaKind.novel, shosetsu: true)],
            ]),
          ),
          _Section(
            title: 'Anime extensions',
            description: onAndroid ? 'Aniyomi extensions run right inside Ink, in the part called ink-bridge.' : 'Aniyomi extensions are Android packages. Ink runs them in ink-bridge, a small Java process it starts and stops for you.',
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              _Bridge(),
              SizedBox(height: Gap.xl),
              _Repos(kind: MediaKind.anime),
              SizedBox(height: Gap.xl),
              _Repos(kind: MediaKind.anime, cloudstream: true),
            ]),
          ),
          _Section(
            title: 'Manga extensions',
            description: 'Mihon (Tachiyomi) extensions, and those of forks that keep the same format. They run in ink-bridge too, next to the anime ones.',
            child: _Repos(kind: MediaKind.manga),
          ),
          const _Section(
            title: 'Stremio addons',
            description: 'Addons that follow the open Stremio addon protocol power Movies & TV: catalogs, details and streams. Paste an addon’s manifest.json address to add it. Ink plays direct links; torrent results are listed but not played.',
            child: AddonManager(),
          ),
          if (!kIsWeb)
            const _Section(
              title: 'Downloads',
              description: 'Download files from web addresses, magnet links or .torrent files with the built-in download engine (aria2). Open the list from the download button at the top.',
              child: DownloadSettings(),
            ),
          if (webBrowserSupported)
            const _Section(
              title: 'Web',
              description: 'The Web tab’s ad blocking. Requests to ad and tracker sites are refused before they load.',
              child: AdBlockSettings(),
            ),
          const _Section(
            title: 'News sources',
            description: 'The sites News shows stories from. Paste a site’s address or its RSS feed; you can also add, rename and remove sources from the News tab.',
            child: FeedManager(),
          ),
          _Section(title: 'Content', child: _Content()),
          _Section(
            title: 'Network',
            description: 'Private DNS looks up site addresses over HTTPS instead of through your internet provider, which gets around DNS-based site blocking. If a site is blocked by name, also turn on Split connection start.',
            child: _Network(),
          ),
          _Section(title: 'Updates', child: const _Updates()),
          _Section(title: 'About', child: _About()),
        ];
}

/// Opens Settings at one of its parts.
void openSettingsSection(BuildContext context, String title) {
  final shell = AppShell.of(context)..go(Destination.settings);
  if (MediaQuery.sizeOf(context).width >= 720) return;
  WidgetsBinding.instance.addPostFrameCallback((_) => shell.push(SettingsSectionPage(title: title)));
}

const _about = <String, (IconData, String)>{
  'You': (Icons.person_rounded, 'Your name and the welcome screens'),
  'Your data': (Icons.save_rounded, 'Backups, restore, MyAnimeList'),
  'Appearance': (Icons.palette_rounded, 'How Ink looks and moves'),
  'Novel extensions': (Icons.menu_book_rounded, 'LNReader, IReader and Shosetsu'),
  'Anime extensions': (Icons.live_tv_rounded, 'Aniyomi and Cloudstream'),
  'Manga extensions': (Icons.auto_stories_rounded, 'Mihon and its forks'),
  'Stremio addons': (Icons.extension_rounded, 'For Movies & TV, and debrid'),
  'Downloads': (Icons.download_rounded, 'Folder, links and site rules'),
  'Web': (Icons.shield_rounded, 'Ad blocking'),
  'News sources': (Icons.newspaper_rounded, 'The sites News follows'),
  'Content': (Icons.translate_rounded, 'Languages and 18+ extensions'),
  'Network': (Icons.vpn_lock_rounded, 'Private DNS and blocked sites'),
  'Updates': (Icons.system_update_rounded, 'New versions of Ink'),
  'About': (Icons.info_rounded, 'Version and data folder'),
};

/// The parts of Settings, by name.
class _Index extends StatelessWidget {
  const _Index({required this.sections});
  final List<_Section> sections;

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    Widget row(IconData icon, String title, String about, VoidCallback onTap) => Hover(
          onTap: onTap,
          ring: 12,
          cursor: SystemMouseCursors.click,
          builder: (context, h) => GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onTap,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              decoration: BoxDecoration(color: h ? p.raised : null, borderRadius: BorderRadius.circular(12)),
              child: Row(children: [
                Icon(icon, size: 22, color: p.seal),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(title, style: InkType.label(p.ink).copyWith(fontSize: 15.5, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 2),
                    Text(about, maxLines: 1, overflow: TextOverflow.ellipsis, style: InkType.caption(p.inkMuted)),
                  ]),
                ),
                Icon(Icons.chevron_right_rounded, size: 20, color: p.inkMuted),
              ]),
            ),
          ),
        );
    return ListView(padding: EdgeInsets.only(bottom: Gap.page), children: [
      const PageHeader(title: 'Settings'),
      const SizedBox(height: Gap.md),
      Padding(
        padding: EdgeInsets.symmetric(horizontal: Gap.page - 12 < 0 ? 0 : Gap.page - 12),
        child: Column(children: [
          for (final s in sections)
            row(_about[s.title]?.$1 ?? Icons.settings_rounded, s.title, _about[s.title]?.$2 ?? '', () => AppShell.of(context).push(SettingsSectionPage(title: s.title))),
          if (Destination.shown.contains(Destination.music))
            row(Icons.library_music_rounded, 'Music', 'Quality, equalizer, crossfade, lyrics', () {
              AppShell.of(context).go(Destination.music);
              WidgetsBinding.instance.addPostFrameCallback((_) => MusicNav.settings?.call());
            }),
        ]),
      ),
    ]);
  }
}

/// One part of Settings on a page of its own (phones).
class SettingsSectionPage extends StatelessWidget {
  const SettingsSectionPage({super.key, required this.title});
  final String title;

  static List<String> get titles => [for (final s in SettingsScreen._sections()) s.title];

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([App.settings, App.extensions]),
        builder: (context, _) {
          final s = SettingsScreen._sections().where((s) => s.title == title).firstOrNull;
          return ListView(padding: EdgeInsets.only(bottom: Gap.page * 2), children: [
            PageHeader(title: title, onBack: () => Navigator.of(context).maybePop()),
            if (s?.description != null)
              Padding(
                padding: EdgeInsets.fromLTRB(Gap.page, Gap.sm, Gap.page, 0),
                child: Text(s!.description!, style: InkType.caption(context.ink.inkMuted).copyWith(height: 1.5)),
              ),
            Padding(padding: EdgeInsets.fromLTRB(Gap.page, Gap.lg, Gap.page, 0), child: s?.child),
          ]);
        },
      );
}

class _Section extends StatelessWidget {
  const _Section({required this.title, required this.child, this.description});
  final String title;
  final String? description;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    final narrow = MediaQuery.sizeOf(context).width < 900;
    final head = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(title, style: InkType.heading(p.ink, size: 22).copyWith(fontWeight: FontWeight.w700)),
      if (description != null) ...[
        const SizedBox(height: Gap.sm),
        Padding(padding: const EdgeInsets.only(right: Gap.xl), child: Text(description!, style: InkType.caption(p.inkMuted).copyWith(height: 1.5))),
      ],
    ]);
    if (narrow) {
      return Padding(
        padding: EdgeInsets.fromLTRB(Gap.page, Gap.xl, Gap.page, Gap.lg),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [head, const SizedBox(height: Gap.md), child]),
      );
    }
    return Padding(
      padding: EdgeInsets.fromLTRB(Gap.page, Gap.xl, Gap.page, Gap.lg),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 260,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: InkType.heading(p.ink, size: 22).copyWith(fontWeight: FontWeight.w700)),
              if (description != null) ...[
                const SizedBox(height: Gap.sm),
                Padding(padding: const EdgeInsets.only(right: Gap.xl), child: Text(description!, style: InkType.caption(p.inkMuted).copyWith(height: 1.5))),
              ],
            ]),
          ),
          Expanded(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 640), child: child)),
        ],
      ),
    );
  }
}

class _Field extends StatelessWidget {
  const _Field({required this.label, required this.child, this.help});
  final String label;
  final String? help;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    final c = child;
    // On a phone, anything wider than a switch or a word goes under its label.
    final stacked = MediaQuery.sizeOf(context).width < 600 && !(c is InkSwitch || c is Text || (c is InkButton && c.icon == null));
    final text = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(label, style: InkType.label(p.ink)),
      if (help != null) ...[const SizedBox(height: 2), Text(help!, style: InkType.caption(p.inkFaint))],
    ]);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 12),
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: p.hairline))),
      child: stacked
          ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [text, const SizedBox(height: 10), child])
          : Row(children: [Expanded(child: text), const SizedBox(width: Gap.lg), child]),
    );
  }
}

class _You extends StatefulWidget {
  const _You();
  @override
  State<_You> createState() => _YouState();
}

class _YouState extends State<_You> {
  late final name = TextEditingController(text: App.settings.userName ?? '');

  @override
  void dispose() {
    name.dispose();
    super.dispose();
  }

  void _save() {
    final v = cleanName(name.text);
    if (v != App.settings.userName) App.settings.update((s) => s.userName = v);
  }

  @override
  Widget build(BuildContext context) {
    return Column(children: [
      _Field(
        label: 'Your name',
        help: 'Ink greets you with it on Home.',
        child: SizedBox(
          width: 240,
          child: Focus(
            onFocusChange: (f) {
              if (!f) _save();
            },
            child: InkTextField(controller: name, hint: 'Your name', onSubmitted: (_) => _save()),
          ),
        ),
      ),
      _Field(
        label: 'Welcome screens',
        help: 'See the screens Ink shows the first time it opens. Nothing you have changes.',
        child: InkButton(label: 'Show again', style: InkButtonStyle.ghost, onPressed: () {
          _save();
          App.settings.update((s) => s.onboarded = false);
        }),
      ),
    ]);
  }
}

class _Appearance extends StatelessWidget {
  const _Appearance();
  @override
  Widget build(BuildContext context) {
    final s = App.settings;
    return Column(children: [
      _Field(
        label: 'Animations',
        help: 'Pages slide and fade as you move between them.',
        child: InkSwitch(value: s.motion, onChanged: (v) => s.update((s) => s.motion = v)),
      ),
    ]);
  }
}

class _Network extends StatelessWidget {
  const _Network();
  @override
  Widget build(BuildContext context) {
    final s = App.settings;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _Field(
        label: 'Private DNS',
        help: 'Cloudflare 1.1.1.1 or Google 8.8.8.8, over HTTPS. It can’t help when a site is blocked by its IP address.',
        child: Segmented<String>(
          items: const {'system': 'Off', 'cloudflare': 'Cloudflare', 'google': 'Google'},
          value: s.dns,
          onChanged: (v) {
            s.update((s) => s.dns = v);
            // The bridge reads the setting when it starts.
            final x = App.extensions;
            if (x.bridgeState == BridgeState.running) x.startBridge(quiet: true);
          },
        ),
      ),
      _Field(
        label: 'Split connection start',
        help: 'For sites your provider blocks by name even with Private DNS on. Sends the first bytes of each connection in small pieces so the filter can’t read the site name. Works for extensions, covers, videos, music, the Web tab and downloads.',
        child: InkSwitch(
          value: s.splitTls,
          onChanged: (v) {
            s.update((s) => s.splitTls = v);
            final x = App.extensions;
            if (x.bridgeState == BridgeState.running) x.startBridge(quiet: true);
          },
        ),
      ),
    ]);
  }
}

class _Data extends StatefulWidget {
  const _Data();
  @override
  State<_Data> createState() => _DataState();
}

class _DataState extends State<_Data> {
  bool _busy = false;

  String? _malBusy;

  Future<void> _export() async {
    final name = 'ink-backup-${Backups.stamp(DateTime.now())}.json';
    try {
      final path = await saveTextFile(name, App.backups.encode());
      if (path != null && mounted) toast(context, 'Backup saved', action: canRevealFiles ? 'Show' : null, onAction: () => revealFile(path));
    } catch (e) {
      if (mounted) toast(context, 'Couldn’t save the backup: $e');
    }
  }

  void _restored(int n, int repos) {
    if (!mounted) return;
    toast(context, 'Restored $n title${n == 1 ? '' : 's'}${repos > 0 ? ' and $repos repositor${repos == 1 ? 'y' : 'ies'}' : ''}.');
  }

  Future<void> _import() async {
    setState(() => _busy = true);
    try {
      final text = await openTextFile();
      if (text == null) return;
      final (n, r) = App.backups.restore(Map<String, dynamic>.from(jsonDecode(text) as Map));
      _restored(n, r);
    } on FormatException catch (e) {
      if (mounted) toast(context, e.message);
    } catch (e) {
      if (mounted) toast(context, 'That file couldn’t be read: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _restoreAuto() async {
    final names = await App.backups.list();
    if (!mounted) return;
    if (names.isEmpty) {
      toast(context, 'No automatic backups yet.');
      return;
    }
    final pick = await showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Restore an automatic backup'),
        children: [
          for (final n in names)
            SimpleDialogOption(onPressed: () => Navigator.pop(context, n), child: Text(n.split('/').last.replaceFirst('ink-', '').replaceFirst('_', '  '))),
        ],
      ),
    );
    if (pick == null) return;
    final j = await App.backups.read(pick);
    if (j == null) {
      if (mounted) toast(context, 'That backup couldn’t be read.');
      return;
    }
    final (n, r) = App.backups.restore(j);
    _restored(n, r);
  }

  bool _defaultsBusy = false;

  Future<void> _restoreDefaults() async {
    setState(() => _defaultsBusy = true);
    try {
      final r = await App.firstRun.restoreSources();
      if (!mounted) return;
      if (r == null) {
        toast(context, 'This copy of Ink has no initial setup.');
      } else {
        toast(context, r.repositories > 0
            ? 'Setting up again: ${r.repositories} repositor${r.repositories == 1 ? 'y' : 'ies'} added.'
            : 'Setting up your extensions & catalogs again.');
      }
    } finally {
      if (mounted) setState(() => _defaultsBusy = false);
    }
  }

  Future<void> _malImport() async {
    setState(() => _malBusy = 'import');
    try {
      final xml = await openTextFile(extensions: const ['xml', 'gz'], label: 'MyAnimeList export');
      if (xml == null) return;
      final r = Mal.import(App.library, xml);
      if (mounted) {
        toast(context,
            'Added ${r.added}, updated ${r.updated}${r.skippedManga > 0 ? '. ${r.skippedManga} manga skipped: Ink has no manga reader yet' : ''}.');
      }
    } on FormatException catch (e) {
      if (mounted) toast(context, e.message);
    } catch (e) {
      if (mounted) toast(context, 'That file couldn’t be read: $e');
    } finally {
      if (mounted) setState(() => _malBusy = null);
    }
  }

  Future<void> _malExport() async {
    final items = App.library.all();
    if (items.isEmpty) {
      toast(context, 'Your list is empty.');
      return;
    }
    setState(() => _malBusy = 'ids');
    try {
      await Mal.findIds(App.library, App.http, items, onProgress: (d, t) {
        if (mounted) setState(() => _malBusy = 'Finding MyAnimeList ids… $d / $t');
      });
      if (!mounted) return;
      setState(() => _malBusy = 'export');
      final stamp = Backups.stamp(DateTime.now());
      String? last;
      for (final kind in MediaKind.values) {
        if (!items.any((i) => i.entry.kind == kind)) continue;
        final path = await saveTextFile('ink-${switch (kind) { MediaKind.anime => 'animelist', MediaKind.novel => 'novellist', MediaKind.manga => 'mangalist' }}-$stamp.xml',
            Mal.export(items, kind), extensions: const ['xml'], label: 'MyAnimeList list');
        last = path ?? last;
      }
      final missing = items.where((i) => i.tracking.malId == null).length;
      if (last != null && mounted) {
        toast(context, missing == 0 ? 'List exported' : 'List exported. $missing title${missing == 1 ? '' : 's'} had no MyAnimeList match and will be skipped by MAL.',
            action: canRevealFiles ? 'Show' : null, onAction: () => revealFile(last!));
      }
    } catch (e) {
      if (mounted) toast(context, 'Couldn’t export: $e');
    } finally {
      if (mounted) setState(() => _malBusy = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final lib = App.library;
    final hasHistory = lib.history().isNotEmpty;
    final st = App.settings;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _Field(
        label: 'Automatic backups',
        help: 'Once a day Ink saves a copy of your list, progress, scores and repositories. The last ${st.backupKeep} are kept.',
        child: InkSwitch(value: st.autoBackup, onChanged: (v) => st.update((s) => s.autoBackup = v)),
      ),
      _Field(
        label: 'Automatic backup files',
        help: App.backups.folder ?? 'Kept with the app’s data.',
        child: Wrap(spacing: 8, runSpacing: 8, children: [
          InkButton(label: 'Back up now', style: InkButtonStyle.ghost, onPressed: () async {
            await App.backups.saveAuto();
            if (context.mounted) toast(context, 'Backup saved');
          }),
          InkButton(label: 'Restore…', style: InkButtonStyle.ghost, onPressed: _restoreAuto),
          if (App.backups.folder != null && canRevealFiles)
            InkButton(label: 'Show folder', style: InkButtonStyle.ghost, onPressed: () async {
              final l = await App.backups.list();
              final f = App.backups.folder!;
              revealFile(l.isEmpty ? f : '$f${f.contains('\\') ? '\\' : '/'}${l.first.split('/').last}.json');
            }),
        ]),
      ),
      if (isDesktop || onAndroid) _Field(
        label: 'Back up',
        help: 'Saves your list, progress, scores and repository list as a .json file you can keep anywhere.',
        child: InkButton(label: 'Save backup…', icon: Icons.download_rounded, onPressed: _export),
      ),
      _Field(
        label: 'Restore',
        help: 'Adds titles from a backup. Titles already here are replaced by the backup’s copy.',
        child: InkButton(label: 'Open backup…', icon: Icons.upload_rounded, busy: _busy, onPressed: _import),
      ),
      _Field(
        label: 'Re-run initial setup',
        help: 'Adds back the extension repositories, addons and news sources Ink starts with, and checks them again. Your library, progress and settings stay as they are.',
        child: InkButton(label: 'Re-run setup', icon: Icons.restore_rounded, style: InkButtonStyle.ghost, busy: _defaultsBusy, onPressed: _defaultsBusy ? null : _restoreDefaults),
      ),
      _Field(
        label: 'Import from MyAnimeList',
        help: 'Open the file from myanimelist.net → Profile → Export (.xml or .xml.gz). Statuses, scores, episode counts and dates come in; titles not in Ink yet are added to your list.',
        child: InkButton(label: _malBusy == 'import' ? 'Importing…' : 'Open MAL export…', icon: Icons.upload_rounded, busy: _malBusy == 'import', onPressed: _malBusy != null ? null : _malImport),
      ),
      if (isDesktop || onAndroid) _Field(
        label: 'Export for MyAnimeList',
        help: 'Saves your list in MAL’s format, to import at myanimelist.net/import.php. Ink looks up MAL ids by title first (using the public Jikan API).',
        child: InkButton(
          label: _malBusy != null && _malBusy!.startsWith('Finding') ? _malBusy! : 'Export MAL file…',
          icon: Icons.download_rounded,
          busy: _malBusy == 'ids' || _malBusy == 'export' || (_malBusy?.startsWith('Finding') ?? false),
          onPressed: _malBusy != null ? null : _malExport,
        ),
      ),
      _Field(
        label: 'Clear history',
        help: 'Empties the History page. Your library and progress stay.',
        child: InkButton(
          label: 'Clear',
          style: InkButtonStyle.ghost,
          onPressed: !hasHistory
              ? null
              : () {
                  final snap = lib.clearHistory();
                  toast(context, 'History cleared', action: 'Undo', onAction: () => lib.restore(snap));
                },
        ),
      ),
      _Field(
        label: 'Reset all progress',
        help: 'Marks every chapter and episode unread and forgets where you stopped.',
        child: InkButton(
          label: 'Reset',
          style: InkButtonStyle.danger,
          onPressed: () async {
            final ok = await confirm(
              context,
              title: 'Reset all progress?',
              body: 'Every read mark and saved position goes. Titles stay in your library. Undo is available for a few seconds afterwards.',
              action: 'Reset everything',
            );
            if (!ok || !context.mounted) return;
            final snap = lib.resetAllProgress();
            toast(context, 'All progress reset', action: 'Undo', onAction: () => lib.restore(snap));
          },
        ),
      ),
    ]);
  }
}

class _Content extends StatelessWidget {
  const _Content();
  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    final s = App.settings;
    final langs = <String>{
      ...?App.extensions.available(MediaKind.novel)?.map((l) => l.lang),
      ...?App.extensions.available(MediaKind.anime)?.map((l) => l.lang),
      ...?App.extensions.available(MediaKind.manga)?.map((l) => l.lang),
      ...s.languages,
    }.where((l) => l.isNotEmpty).toList()
      ..sort();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _Field(
        label: 'Show 18+ extensions',
        child: InkSwitch(value: s.showNsfw, onChanged: (v) => s.update((s) => s.showNsfw = v)),
      ),
      const SizedBox(height: Gap.lg),
      Text('Extension languages', style: InkType.label(p.ink)),
      const SizedBox(height: 2),
      Text('Only these appear in Browse → Extensions. Open that tab once to load the full list.', style: InkType.caption(p.inkFaint)),
      const SizedBox(height: Gap.md),
      Wrap(spacing: 6, runSpacing: 6, children: [
        for (final l in langs)
          ChoicePill(
            label: l,
            selected: s.languages.contains(l),
            onTap: () => s.update((s) => s.languages.contains(l) ? s.languages.remove(l) : s.languages.add(l)),
          ),
      ]),
    ]);
  }
}

class _Repos extends StatefulWidget {
  const _Repos({required this.kind, this.ireader = false, this.cloudstream = false, this.shosetsu = false});
  final MediaKind kind;

  /// The Cloudstream plugin repositories (repo.json / plugins.json) instead of the Aniyomi ones.
  final bool cloudstream;

  /// The IReader repositories (index.min.json) instead of the LNReader ones.
  final bool ireader;

  /// The Shosetsu repositories (index.json) instead of the LNReader ones.
  final bool shosetsu;
  @override
  State<_Repos> createState() => _ReposState();
}

class _ReposState extends State<_Repos> {
  final _c = TextEditingController();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  List<String> get repos => widget.shosetsu
      ? App.settings.shosetsuRepos
      : widget.ireader
      ? App.settings.ireaderRepos
      : widget.cloudstream
          ? App.settings.cloudstreamRepos
          : App.settings.reposFor(widget.kind);
  bool get _lnReader => widget.kind == MediaKind.novel && !widget.ireader && !widget.shosetsu;

  /// Aniyomi and Mihon repositories, which may also be Mihon's newer index.pb.
  bool get _apkRepo => widget.kind != MediaKind.novel && !widget.cloudstream;

  void _add() {
    var url = _c.text.trim();
    if (url.isEmpty) return;
    // A Shosetsu repository may be given by its folder; its index is index.json there.
    if (widget.shosetsu && Uri.tryParse(url)?.hasScheme == true) url = shosetsuIndexUrl(url);
    final ok = Uri.tryParse(url)?.hasScheme == true && (url.endsWith('.json') || (_apkRepo && url.endsWith('.pb')));
    if (!ok) {
      toast(
          context,
          _lnReader
              ? 'Paste the full URL to a plugins.min.json file.'
              : widget.cloudstream
                  ? 'Paste the full URL to a Cloudstream repo.json (or plugins.json) file.'
                  : widget.shosetsu
                  ? 'Paste the URL of a Shosetsu repository or its index.json file.'
                  : _apkRepo
                      ? 'Paste the full URL to an index.min.json or index.pb file.'
                      : 'Paste the full URL to an index.min.json file.');
      return;
    }
    if (repos.contains(url)) return;
    App.settings.update((s) => repos.add(url));
    _c.clear();
    App.extensions.refreshAvailable(widget.kind);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(widget.shosetsu ? 'Shosetsu repositories' : widget.ireader ? 'IReader repositories' : widget.cloudstream ? 'Cloudstream repositories' : 'Repositories', style: InkType.label(p.ink)),
      const SizedBox(height: Gap.sm),
      if (widget.cloudstream)
        Padding(
          padding: const EdgeInsets.only(bottom: Gap.sm),
          child: Text(
            App.extensions.bridgeAddons != null && !App.extensions.bridgeAddons!.contains('cloudstream')
                ? onAndroid ? 'Cloudstream plugins need the separate ink-cloudstream add-on (GPL-3.0). Download ink-cloudstream-android.jar from Ink’s releases page, then add it here.' : 'Cloudstream plugins need the separate ink-cloudstream add-on (GPL-3.0). Put ink-cloudstream.jar in the addons folder next to ink-bridge.jar, then restart the bridge.'
                : 'Movies, series and anime from Cloudstream plugins, run by the ink-cloudstream add-on (GPL-3.0) of ink-bridge. Plugin settings screens and torrent links aren’t supported.',
            style: InkType.caption(p.inkFaint),
          ),
        ),
      if (widget.cloudstream && onAndroid) const _CloudstreamAddon(),
      if (repos.isEmpty)
        Padding(
          padding: const EdgeInsets.only(bottom: Gap.sm),
          child: Text(
            !_lnReader ? 'None yet. Ink doesn’t bundle one; add a repository you trust.' : 'None.',
            style: InkType.caption(p.inkFaint),
          ),
        ),
      for (final r in repos)
        Container(
          padding: const EdgeInsets.symmetric(vertical: 6),
          decoration: BoxDecoration(border: Border(bottom: BorderSide(color: p.hairline))),
          child: Row(children: [
            Expanded(child: Text(r, maxLines: 1, overflow: TextOverflow.ellipsis, style: InkType.numeric(p.inkMuted, size: 11.5))),
            InkIconButton(
              icon: Icons.close_rounded,
              tooltip: 'Remove',
              size: 26,
              onPressed: () {
                App.settings.update((s) => repos.remove(r));
                App.extensions.refreshAvailable(widget.kind);
              },
            ),
          ]),
        ),
      const SizedBox(height: Gap.md),
      Row(children: [
        Expanded(
          child: InkTextField(
            controller: _c,
            mono: true,
            hint: _lnReader
                ? 'https://…/plugins.min.json'
                : widget.cloudstream
                    ? 'https://…/repo.json'
                    : widget.shosetsu
                        ? 'https://…/index.json'
                        : widget.kind == MediaKind.manga
                            ? 'https://…/index.min.json or index.pb'
                            : 'https://…/index.min.json',
            onSubmitted: (_) => _add(),
          ),
        ),
        const SizedBox(width: Gap.sm),
        InkButton(label: 'Add', onPressed: _add),
      ]),
      if (_lnReader && !repos.contains(kDefaultLnRepo)) ...[
        const SizedBox(height: Gap.sm),
        Align(
          alignment: Alignment.centerLeft,
          child: InkButton(
            label: 'Restore the official LNReader repository',
            dense: true,
            style: InkButtonStyle.ghost,
            onPressed: () => App.settings.update((s) => s.lnRepos.add(kDefaultLnRepo)),
          ),
        ),
      ],
    ]);
  }
}

class _Bridge extends StatefulWidget {
  const _Bridge();
  @override
  State<_Bridge> createState() => _BridgeState();
}

class _BridgeState extends State<_Bridge> {
  late final _java = TextEditingController(text: App.settings.javaPath ?? '');
  late final _jar = TextEditingController(text: App.settings.bridgeJarPath ?? '');
  String? _detectedJava, _detectedJar;
  bool _showLog = false;

  @override
  void initState() {
    super.initState();
    App.extensions.bridgePaths().then((r) {
      if (mounted) {
        setState(() {
          _detectedJava = r.java;
          _detectedJar = r.jar;
        });
      }
    });
  }

  @override
  void dispose() {
    _java.dispose();
    _jar.dispose();
    super.dispose();
  }

  void _savePaths() {
    App.settings.update((s) {
      s.javaPath = _java.text.trim().isEmpty ? null : _java.text.trim();
      s.bridgeJarPath = _jar.text.trim().isEmpty ? null : _jar.text.trim();
    });
  }

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    final ext = App.extensions;
    final st = ext.bridgeState;
    final (Color dot, String label) = switch (st) {
      BridgeState.running => (const Color(0xFF3FB27F), 'Running'),
      BridgeState.starting => (const Color(0xFFE0A93B), 'Starting'),
      BridgeState.failed => (p.danger, 'Failed'),
      BridgeState.unsupported => (p.inkFaint, 'Not available in this build'),
      BridgeState.notConfigured => (p.inkFaint, 'Not set up'),
      BridgeState.stopped => (p.inkFaint, 'Stopped'),
    };
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Container(
        padding: const EdgeInsets.all(Gap.lg),
        decoration: BoxDecoration(
          color: p.surface.withValues(alpha: .8),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: p.hairline),
        ),
        child: Row(children: [
          Container(width: 8, height: 8, decoration: BoxDecoration(color: dot, shape: BoxShape.circle)),
          const SizedBox(width: Gap.md),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('ink-bridge · $label', style: InkType.title(p.ink)),
              if (ext.bridgeMessage != null) ...[
                const SizedBox(height: 2),
                Text(ext.bridgeMessage!, style: InkType.caption(st == BridgeState.failed ? p.danger : p.inkMuted)),
              ],
            ]),
          ),
          if (st == BridgeState.running)
            InkButton(label: 'Stop', dense: true, onPressed: ext.stopBridge)
          else if (st != BridgeState.unsupported)
            InkButton(
              label: 'Start',
              dense: true,
              style: InkButtonStyle.primary,
              busy: st == BridgeState.starting,
              onPressed: () {
                _savePaths();
                ext.startBridge();
              },
            ),
        ]),
      ),
      if (st != BridgeState.unsupported) ...[
        if (!onAndroid) ...[
        const SizedBox(height: Gap.lg),
        Text('Java executable', style: InkType.label(p.ink)),
        const SizedBox(height: 6),
        InkTextField(controller: _java, mono: true, hint: _detectedJava ?? 'C:\\Program Files\\…\\bin\\java.exe (Java 17+)', onSubmitted: (_) => _savePaths()),
        const SizedBox(height: Gap.md),
        Text('ink-bridge.jar', style: InkType.label(p.ink)),
        const SizedBox(height: 6),
        InkTextField(controller: _jar, mono: true, hint: _detectedJar ?? 'Path to ink-bridge.jar', onSubmitted: (_) => _savePaths()),
        ],
        _Field(
          label: 'Start with Ink',
          help: onAndroid ? 'Off: it starts when an anime or manga source needs it.' : 'Off: it starts when an anime source needs it, and stops after 10 minutes unused.',
          child: InkSwitch(value: App.settings.autoStartBridge, onChanged: (v) => App.settings.update((s) => s.autoStartBridge = v)),
        ),
        if (ext.bridgeLog.isNotEmpty) ...[
          const SizedBox(height: Gap.sm),
          Align(
            alignment: Alignment.centerLeft,
            child: InkButton(label: _showLog ? 'Hide log' : 'Show log', dense: true, style: InkButtonStyle.ghost, onPressed: () => setState(() => _showLog = !_showLog)),
          ),
          if (_showLog)
            Container(
              height: 200,
              margin: const EdgeInsets.only(top: Gap.sm),
              padding: const EdgeInsets.all(Gap.md),
              decoration: BoxDecoration(color: Colors.black.withValues(alpha: .3), borderRadius: BorderRadius.circular(10), border: Border.all(color: p.hairline)),
              child: SingleChildScrollView(
                reverse: true,
                child: SelectableText(ext.bridgeLog.join('\n'), style: InkType.numeric(p.inkMuted, size: 11)),
              ),
            ),
        ],
      ],
    ]);
  }
}

/// Android: adds the separate Cloudstream add-on from a file you downloaded.
class _CloudstreamAddon extends StatefulWidget {
  const _CloudstreamAddon();
  @override
  State<_CloudstreamAddon> createState() => _CloudstreamAddonState();
}

class _CloudstreamAddonState extends State<_CloudstreamAddon> {
  bool _busy = false;

  Future<void> _add() async {
    final f = await openFile();
    if (f == null || !mounted) return;
    setState(() => _busy = true);
    try {
      await App.extensions.installBridgeAddon(await f.readAsBytes());
      if (!mounted) return;
      final ok = App.extensions.bridgeAddons?.contains('cloudstream') ?? false;
      toast(context, ok ? 'Cloudstream add-on added' : 'That file isn’t the ink-cloudstream add-on for Android.');
    } catch (e) {
      if (mounted) toast(context, '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final have = App.extensions.bridgeAddons?.contains('cloudstream') ?? false;
    return Padding(
      padding: const EdgeInsets.only(bottom: Gap.md),
      child: Align(
        alignment: Alignment.centerLeft,
        child: InkButton(label: have ? 'Replace the add-on…' : 'Add from file…', dense: true, busy: _busy, onPressed: _add),
      ),
    );
  }
}

class _Updates extends StatelessWidget {
  const _Updates();

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    final u = App.appUpdater;
    return ListenableBuilder(
      listenable: u,
      builder: (context, _) {
        if (u.state == UpdateState.off) {
          return _Field(
            label: 'Updates',
            help: kIsWeb
                ? 'The preview build doesn’t update itself.'
                : updateRepo.isEmpty
                    ? 'This copy was built by hand, so it doesn’t look for updates. Copies from a release do.'
                    : defaultTargetPlatform == TargetPlatform.linux
                        ? 'Copies installed with install.sh update themselves. If your package manager installed Ink, it updates Ink too.'
                        : 'Only copies installed with the Ink installer update themselves.',
            child: Text(u.currentVersion, style: InkType.numeric(p.inkMuted)),
          );
        }
        final r = u.release;
        final String status;
        Widget action = InkButton(label: 'Check now', style: InkButtonStyle.ghost, onPressed: u.check);
        switch (u.state) {
          case UpdateState.checking:
            status = 'Checking…';
            action = const InkButton(label: 'Check now', style: InkButtonStyle.ghost, busy: true);
          case UpdateState.downloading:
            status = 'Downloading Ink ${r?.version} · ${(u.progress * 100).round()}%';
            action = const SizedBox.shrink();
          case UpdateState.ready:
            status = onAndroid ? (u.error ?? 'Ink ${r?.version} is ready. Ink closes to install it; open it again afterwards.') : 'Ink ${r?.version} is ready. It installs when you restart or close Ink.';
            action = InkButton(label: onAndroid ? 'Install update' : 'Restart to update', style: InkButtonStyle.primary, onPressed: restartToUpdate);
          case UpdateState.installing:
            status = 'Installing…';
            action = const SizedBox.shrink();
          case UpdateState.failed:
            status = u.error ?? 'Couldn’t check for updates.';
          case UpdateState.upToDate:
            status = 'You have the latest version, ${u.currentVersion}.';
          case UpdateState.idle:
          case UpdateState.off:
            status = r != null && compareVersions(r.version, u.currentVersion) > 0 ? 'Ink ${r.version} is out.' : 'Ink checks GitHub for new versions every few hours.';
            if (r != null && compareVersions(r.version, u.currentVersion) > 0) {
              action = InkButton(label: 'Download', style: InkButtonStyle.primary, onPressed: u.download);
            }
        }
        return Column(children: [
          _Field(label: 'Ink ${u.currentVersion}', help: status, child: action),
          _Field(
            label: 'Update automatically',
            help: onAndroid
                ? 'Download new versions on Wi-Fi and install them while you’re not using Ink. Android asks you the first time, and before Android 12 it asks every time.'
                : 'Download new versions in the background and install them when Ink closes.',
            child: InkSwitch(value: App.settings.autoUpdate, onChanged: (v) => App.settings.update((s) => s.autoUpdate = v)),
          ),
        ]);
      },
    );
  }
}

class _About extends StatelessWidget {
  const _About();
  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _Field(label: 'Version', child: Text(App.appUpdater.currentVersion, style: InkType.numeric(p.inkMuted))),
      _Field(label: 'Plugin engine', child: Text(App.lnRuntime.engineName, style: InkType.caption(p.inkMuted))),
      _Field(
        label: 'Data folder',
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 360),
          child: SelectableText(App.store.kv.location ?? 'In memory (preview build)', style: InkType.code(p.inkMuted, size: 11.5)),
        ),
      ),
      const SizedBox(height: Gap.md),
      Text(
        'Ink is an independent app. It isn’t affiliated with LNReader or Aniyomi; it reads their extension formats. Content comes from the sites those extensions talk to.',
        style: InkType.caption(p.inkFaint).copyWith(height: 1.5),
      ),
    ]);
  }
}
