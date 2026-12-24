import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';

import '../core/services.dart';
import '../platform/android_native.dart';
import '../theme/ink_theme.dart';
import '../ui/primitives.dart';
import 'downloads_drawer.dart';
import 'link_handler.dart';
import 'local_download_engine.dart';
import 'site_rules_editor.dart';

/// Settings → Downloads: the engine's status and where files go.
class DownloadSettings extends StatelessWidget {
  const DownloadSettings({super.key});

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    return ListenableBuilder(
      listenable: Listenable.merge([App.downloads, App.settings]),
      builder: (context, _) {
        final e = App.downloads;
        final (Color dot, String status) = switch (e.state) {
          DownloadEngineState.running => (const Color(0xFF3DDC84), 'Active${e.version != null ? ' · aria2 ${e.version}' : ''}'),
          DownloadEngineState.starting => (const Color(0xFFFFC145), 'Starting…'),
          DownloadEngineState.failed => (p.danger, e.error ?? 'Not running'),
          DownloadEngineState.missing => (p.inkFaint, 'Not included in this copy of Ink'),
        };
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(color: Colors.white.withValues(alpha: .04), borderRadius: BorderRadius.circular(12), border: Border.all(color: p.hairline)),
            child: Row(children: [
              Container(width: 9, height: 9, decoration: BoxDecoration(color: dot, shape: BoxShape.circle)),
              const SizedBox(width: 10),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('Download engine', style: InkType.label(p.ink).copyWith(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 2),
                  Text(status, maxLines: 2, overflow: TextOverflow.ellipsis, style: InkType.caption(e.state == DownloadEngineState.failed ? p.danger : p.inkMuted)),
                ]),
              ),
              if (e.state == DownloadEngineState.failed)
                InkButton(label: 'Retry', dense: true, style: InkButtonStyle.ghost, onPressed: () => e.start(dir: App.downloadDir)),
              if (e.running) InkButton(label: 'Open downloads', dense: true, onPressed: () => showDownloadsDrawer(context)),
            ]),
          ),
          const SizedBox(height: Gap.lg),
          Text('Download folder', style: InkType.label(p.ink)),
          const SizedBox(height: Gap.sm),
          Row(children: [
            Expanded(child: Text(App.downloadDir, maxLines: 2, overflow: TextOverflow.ellipsis, style: InkType.numeric(p.inkMuted, size: 12))),
            const SizedBox(width: Gap.sm),
            InkButton(label: 'Open', dense: true, style: InkButtonStyle.ghost, onPressed: () => openDownloadPath(App.downloadDir)),
            // Android only lets apps save to Download (and their own folders).
            if (!onAndroid) const SizedBox(width: 4),
            if (!onAndroid) InkButton(
              label: 'Change…',
              dense: true,
              onPressed: () async {
                final dir = await getDirectoryPath(initialDirectory: App.downloadDir, confirmButtonText: 'Use this folder');
                if (dir == null) return;
                App.settings.update((s) => s.downloadDir = dir);
                try {
                  await App.downloads.setFolder(dir);
                } catch (_) {}
              },
            ),
          ]),
          if (App.settings.downloadDir != null) ...[
            const SizedBox(height: 4),
            Align(
              alignment: Alignment.centerLeft,
              child: InkButton(
                label: 'Use the default folder',
                dense: true,
                style: InkButtonStyle.ghost,
                onPressed: () {
                  App.settings.update((s) => s.downloadDir = null);
                  App.downloads.setFolder(App.downloadDir).catchError((_) {});
                },
              ),
            ),
          ],
          const SizedBox(height: Gap.sm),
          Text(
            'New downloads go here; ones already started stay where they are. Downloads keep going in the background and resume next time you open Ink. Torrents stop sharing as soon as they finish.',
            style: InkType.caption(p.inkFaint).copyWith(height: 1.45),
          ),
          const SizedBox(height: Gap.lg),
          const SiteRulesEditor(),
          const SizedBox(height: Gap.lg),
          const LinkHandlerSettings(),
        ]);
      },
    );
  }
}
