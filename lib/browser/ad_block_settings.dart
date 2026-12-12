import 'package:flutter/material.dart';

import '../core/models.dart';
import '../core/services.dart';
import '../downloads/site_rules.dart';
import '../theme/ink_theme.dart';
import '../ui/primitives.dart';
import 'ad_block.dart';

/// Settings → Web: ad blocking, your block lists and blocked sites.
class AdBlockSettings extends StatefulWidget {
  const AdBlockSettings({super.key});
  @override
  State<AdBlockSettings> createState() => _AdBlockSettingsState();
}

class _AdBlockSettingsState extends State<AdBlockSettings> {
  final _list = TextEditingController(), _site = TextEditingController();
  bool updating = false;

  @override
  void dispose() {
    _list.dispose();
    _site.dispose();
    super.dispose();
  }

  Future<void> _update() async {
    if (AdBlocker.instance.updating) return;
    setState(() => updating = true);
    try {
      final n = await AdBlocker.instance.update();
      if (mounted) toast(context, 'Block lists updated · $n sites');
    } catch (e) {
      if (mounted) toast(context, e is InkException ? e.message : '$e');
    } finally {
      if (mounted) setState(() => updating = false);
    }
  }

  void _addList() {
    final u = _list.text.trim();
    if (!RegExp(r'^https?://\S+$').hasMatch(u)) return toast(context, 'Paste the list’s full address, starting with https://');
    // Ink fetches the lists again when they change.
    if (!App.settings.adBlockLists.contains(u)) App.settings.update((s) => s.adBlockLists = [...s.adBlockLists, u]);
    _list.clear();
  }

  void _addSite() {
    final h = SiteRule.hostOf(_site.text);
    if (h == null) return toast(context, 'Type a site, like ads.example.com');
    App.settings.update((s) => s.adBlockDomains = {...s.adBlockDomains, h});
    _site.clear();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    return ListenableBuilder(
      listenable: Listenable.merge([App.settings, AdBlocker.instance]),
      builder: (context, _) {
        final s = App.settings, a = AdBlocker.instance;
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Block ads and trackers', style: InkType.label(p.ink)),
                const SizedBox(height: 2),
                Text(
                  '${AdBlocker.builtIn.length} known ad networks built in${a.listDomains > 0 ? ', plus ${_count(a.listDomains)} sites from block lists' : ''}. '
                  '${a.blocked} requests blocked since Ink started. Pop-ups a page opens when you click somewhere other than a link are blocked too.',
                  style: InkType.caption(p.inkFaint).copyWith(height: 1.4),
                ),
              ]),
            ),
            InkSwitch(value: s.adBlock, onChanged: (v) => s.update((s) => s.adBlock = v)),
          ]),
          const SizedBox(height: Gap.md),
          _Toggle(
            title: 'Use recommended block lists',
            body: 'AdGuard’s DNS filter and StevenBlack’s hosts list: about 150,000 ad, pop-up and tracker sites. Updated weekly.',
            value: s.adBlockRecommended,
            onChanged: (v) => s.update((s) => s.adBlockRecommended = v),
          ),
          _Toggle(
            title: 'Also block adult sites',
            body: 'StevenBlack’s adult-sites list. Stops pop-ups and ads that lead to them, and the sites themselves.',
            value: s.adBlockAdult,
            onChanged: (v) => s.update((s) => s.adBlockAdult = v),
          ),
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Row(children: [
              Expanded(
                child: Text(
                  a.updating || updating
                      ? 'Downloading block lists…'
                      : a.updatedAt == null
                          ? (AdBlocker.activeLists.isEmpty ? 'No block lists in use.' : 'Block lists not downloaded yet.')
                          : 'Block lists updated ${_ago(a.updatedAt!)}.',
                  style: InkType.caption(p.inkFaint),
                ),
              ),
              if (AdBlocker.activeLists.isNotEmpty)
                InkButton(label: 'Update now', dense: true, style: InkButtonStyle.ghost, busy: a.updating || updating, onPressed: _update),
            ]),
          ),
          const SizedBox(height: Gap.lg),
          Text('Your block lists', style: InkType.label(p.ink)),
          const SizedBox(height: 2),
          Text('More lists of your own: hosts files or lists of sites, one per line (also ||site^ rules).',
              style: InkType.caption(p.inkFaint).copyWith(height: 1.4)),
          const SizedBox(height: Gap.sm),
          for (final (i, u) in s.adBlockLists.indexed)
            Container(
              padding: const EdgeInsets.symmetric(vertical: 4),
              decoration: BoxDecoration(border: Border(bottom: BorderSide(color: p.hairline))),
              child: Row(children: [
                Expanded(child: Text(u, maxLines: 1, overflow: TextOverflow.ellipsis, style: InkType.numeric(p.inkMuted, size: 12))),
                InkIconButton(
                  icon: Icons.close_rounded,
                  tooltip: 'Remove',
                  size: 28,
                  onPressed: () => s.update((s) => s.adBlockLists = [...s.adBlockLists]..removeAt(i)),
                ),
              ]),
            ),
          const SizedBox(height: Gap.sm),
          Row(children: [
            Expanded(child: InkTextField(controller: _list, mono: true, hint: 'https://…/hosts.txt', onSubmitted: (_) => _addList())),
            const SizedBox(width: Gap.sm),
            InkButton(label: 'Add', dense: true, onPressed: _addList),
          ]),
          const SizedBox(height: Gap.lg),
          Text('Sites you block', style: InkType.label(p.ink)),
          const SizedBox(height: Gap.sm),
          if (s.adBlockDomains.isNotEmpty)
            Wrap(spacing: 6, runSpacing: 6, children: [
              for (final d in s.adBlockDomains)
                InputChip(
                  label: Text(d),
                  onDeleted: () => s.update((s) => s.adBlockDomains = {...s.adBlockDomains}..remove(d)),
                ),
            ]),
          const SizedBox(height: Gap.sm),
          Row(children: [
            Expanded(child: InkTextField(controller: _site, mono: true, hint: 'ads.example.com', onSubmitted: (_) => _addSite())),
            const SizedBox(width: Gap.sm),
            InkButton(label: 'Block', dense: true, onPressed: _addSite),
          ]),
          const SizedBox(height: Gap.sm),
          Text('Blocking works on whole sites, and common ad boxes are hidden from pages. Ads served from the page’s own site (YouTube’s, for one) can still show. Blocked pop-ups can still be opened from the message.',
              style: InkType.caption(p.inkFaint).copyWith(height: 1.4)),
        ]);
      },
    );
  }
}

String _count(int n) => n >= 1000 ? '${(n / 1000).toStringAsFixed(n >= 100000 ? 0 : 1)}k' : '$n';

String _ago(DateTime t) {
  final d = DateTime.now().difference(t);
  if (d.inMinutes < 1) return 'just now';
  if (d.inHours < 1) return '${d.inMinutes} min ago';
  if (d.inDays < 1) return '${d.inHours} h ago';
  return d.inDays == 1 ? 'yesterday' : '${d.inDays} days ago';
}

class _Toggle extends StatelessWidget {
  const _Toggle({required this.title, required this.body, required this.value, required this.onChanged});
  final String title, body;
  final bool value;
  final ValueChanged<bool> onChanged;
  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: InkType.label(p.ink)),
            const SizedBox(height: 2),
            Text(body, style: InkType.caption(p.inkFaint).copyWith(height: 1.4)),
          ]),
        ),
        const SizedBox(width: Gap.md),
        InkSwitch(value: value, onChanged: onChanged),
      ]),
    );
  }
}
