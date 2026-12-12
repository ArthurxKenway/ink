import 'package:flutter/material.dart';

import '../core/models.dart';
import '../core/services.dart';
import '../theme/ink_theme.dart';
import '../ui/primitives.dart';
import 'feed_screen.dart';
import 'feed_source_service.dart';

/// Settings → Feeds: paste a feed address, check it, follow it; open or remove followed ones.
class FeedManager extends StatefulWidget {
  const FeedManager({super.key});
  @override
  State<FeedManager> createState() => _FeedManagerState();
}

class _FeedManagerState extends State<FeedManager> {
  final _c = TextEditingController();
  bool _checking = false;
  String? _error;

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  Future<void> _add() async {
    final url = _c.text.trim();
    if (url.isEmpty) return;
    setState(() {
      _checking = true;
      _error = null;
    });
    try {
      final d = await App.feeds.fetch(url);
      App.feeds.subscribe(d);
      _c.clear();
      if (mounted) toast(context, 'Following “${d.title}” · ${d.entries.length} entries');
    } catch (e) {
      if (mounted) setState(() => _error = e is InkException ? [e.message, ?e.hint].join(' ') : '$e');
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    return ListenableBuilder(
      listenable: App.feeds,
      builder: (context, _) {
        final feeds = App.feeds.feeds;
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('Following', style: InkType.label(p.ink)),
          const SizedBox(height: Gap.sm),
          if (feeds.isEmpty) Padding(padding: const EdgeInsets.only(bottom: Gap.sm), child: Text('None yet.', style: InkType.caption(p.inkFaint))),
          for (final (i, f) in feeds.indexed)
            Container(
              padding: const EdgeInsets.symmetric(vertical: 6),
              decoration: BoxDecoration(border: Border(bottom: BorderSide(color: p.hairline))),
              child: Row(children: [
                Icon(f.kind == FeedKind.opds ? Icons.menu_book_rounded : Icons.rss_feed_rounded, size: 18, color: p.inkMuted),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(f.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: InkType.label(p.ink).copyWith(fontWeight: FontWeight.w600)),
                    Text(f.url, maxLines: 1, overflow: TextOverflow.ellipsis, style: InkType.numeric(p.inkFaint, size: 11)),
                  ]),
                ),
                InkButton(label: 'Open', dense: true, style: InkButtonStyle.ghost, onPressed: () => openFeed(context, f.url, f.title)),
                InkIconButton(
                  icon: Icons.close_rounded,
                  tooltip: 'Stop following',
                  size: 28,
                  onPressed: () {
                    App.feeds.unsubscribe(f);
                    toast(context, 'Stopped following “${f.title}”', action: 'Undo', onAction: () => App.feeds.restore(f, i));
                  },
                ),
              ]),
            ),
          const SizedBox(height: Gap.md),
          Row(children: [
            Expanded(child: InkTextField(controller: _c, mono: true, hint: 'https://…/feed.xml  or  …/opds', onSubmitted: (_) => _add())),
            const SizedBox(width: Gap.sm),
            InkButton(label: 'Follow', busy: _checking, onPressed: _add),
          ]),
          if (_error != null) ...[
            const SizedBox(height: Gap.sm),
            Text(_error!, style: InkType.caption(p.danger)),
          ],
        ]);
      },
    );
  }
}
