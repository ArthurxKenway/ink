import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html;

/// A chapter reduced to the few things a reader needs: paragraphs with light
/// inline styling, headings, scene breaks, quotes and images. Site chrome,
/// scripts and inline CSS are dropped so the reader's typography wins.
sealed class Block {}

class Para extends Block {
  Para(this.runs, {this.quote = false, this.center = false});
  final List<Run> runs;
  final bool quote;
  final bool center;
  String get text => runs.map((r) => r.text).join();
}

class Heading extends Block {
  Heading(this.text);
  final String text;
}

class SceneBreak extends Block {}

class Picture extends Block {
  Picture(this.src);
  final String src;
}

class Run {
  Run(this.text, {this.italic = false, this.bold = false});
  final String text;
  final bool italic;
  final bool bold;
}

class ChapterDocument {
  ChapterDocument(this.blocks);
  final List<Block> blocks;

  int get wordCount => blocks.whereType<Para>().fold(0, (n, p) => n + p.text.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).length);

  static const _skip = {'script', 'style', 'noscript', 'iframe', 'ins', 'button', 'form', 'nav', 'svg', 'template', 'select', 'input', 'head', 'title', 'meta', 'link'};
  static const _blocks = {'p', 'div', 'section', 'article', 'main', 'li', 'ul', 'ol', 'table', 'tr', 'td', 'th', 'tbody', 'thead', 'center', 'pre', 'figure', 'figcaption', 'dl', 'dd', 'dt', 'header', 'footer', 'aside', 'body', 'html'};

  static ChapterDocument parse(String source, {String? baseUrl, String? title}) {
    final doc = html.parseFragment(source);
    final b = _Builder(baseUrl);
    b.walk(doc.nodes);
    b.flush();
    return ChapterDocument(_tidy(_stripChrome(b.out, title)));
  }

  static final _nav = RegExp(
      r'^(previous|prev|next)( chapter)?|^(table of contents|index|toc|chapter list|back to (novel|index))$',
      caseSensitive: false);
  static String _norm(String s) => s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '');

  /// Drops navigation links scraped with the chapter, and a heading that just
  /// repeats the chapter title (the reader already shows it).
  static List<Block> _stripChrome(List<Block> l, String? title) {
    final t = title == null ? null : _norm(title);
    bool isNav(Block b) {
      final text = b is Para ? b.text : (b is Heading ? b.text : null);
      if (text == null || text.length > 40) return false;
      return text.split(RegExp(r'\s*[|/·•]\s*')).every((part) => part.trim().isEmpty || _nav.hasMatch(part.trim()));
    }

    final out = List.of(l);
    // Navigation blocks only at the very start and end.
    while (out.isNotEmpty && isNav(out.first)) {
      out.removeAt(0);
    }
    while (out.isNotEmpty && isNav(out.last)) {
      out.removeLast();
    }
    if (t != null && t.isNotEmpty) {
      for (var i = 0; i < out.length && i < 3; i++) {
        final b = out[i];
        final text = b is Heading ? b.text : (b is Para ? b.text : null);
        if (text != null && text.length < 200 && _norm(text) == t) {
          out.removeAt(i);
          break;
        }
      }
    }
    return out;
  }

  /// Collapse runs of scene breaks and strip trailing/leading ones.
  static List<Block> _tidy(List<Block> l) {
    final out = <Block>[];
    for (final x in l) {
      if (x is SceneBreak && (out.isEmpty || out.last is SceneBreak)) continue;
      out.add(x);
    }
    while (out.isNotEmpty && out.last is SceneBreak) {
      out.removeLast();
    }
    return out;
  }
}

class _Builder {
  _Builder(this.baseUrl);
  final String? baseUrl;
  final List<Block> out = [];
  List<Run> _runs = [];
  bool _italic = false, _bold = false, _quote = false, _center = false;

  static final _ws = RegExp(r'\s+');
  static final _breakLine = RegExp(r'^\s*([*•~#=\-_.·◇◆○●✦❖]\s*){3,}\s*$');

  void _text(String t) {
    if (t.isEmpty) return;
    var s = t.replaceAll(_ws, ' ');
    final prev = _runs.isEmpty ? '' : _runs.last.text;
    if (prev.isEmpty || prev.endsWith(' ') || prev.endsWith('\n')) s = s.trimLeft();
    if (s.isEmpty) return;
    _runs.add(Run(s, italic: _italic, bold: _bold));
  }

  void flush() {
    if (_runs.isEmpty) return;
    // Trim edges.
    final runs = _runs;
    _runs = [];
    final text = runs.map((r) => r.text).join().trim();
    if (text.isEmpty) return;
    if (_breakLine.hasMatch(text)) {
      out.add(SceneBreak());
      return;
    }
    final first = runs.first, last = runs.last;
    runs[0] = Run(first.text.trimLeft(), italic: first.italic, bold: first.bold);
    runs[runs.length - 1] = Run(runs.last.text.trimRight(), italic: last.italic, bold: last.bold);
    out.add(Para(runs, quote: _quote, center: _center));
  }

  void walk(List<dom.Node> nodes) {
    for (final n in nodes) {
      if (n is dom.Text) {
        _text(n.text);
      } else if (n is dom.Element) {
        _element(n);
      }
    }
  }

  void _element(dom.Element e) {
    final tag = e.localName ?? '';
    if (ChapterDocument._skip.contains(tag)) return;
    final style = (e.attributes['style'] ?? '').toLowerCase();
    if (style.contains('display:none') || style.contains('display: none')) return;
    switch (tag) {
      case 'br':
        // Two <br>s in a row mean a paragraph break in most chapter markup.
        if (_runs.isNotEmpty && _runs.last.text.endsWith('\n')) {
          final l = _runs.removeLast();
          final t = l.text.substring(0, l.text.length - 1);
          if (t.isNotEmpty) _runs.add(Run(t, italic: l.italic, bold: l.bold));
          flush();
        } else if (_runs.isNotEmpty) {
          final l = _runs.removeLast();
          _runs.add(Run('${l.text.trimRight()}\n', italic: l.italic, bold: l.bold));
        }
        return;
      case 'hr':
        flush();
        out.add(SceneBreak());
        return;
      case 'img':
        final src = e.attributes['src'] ?? e.attributes['data-src'] ?? '';
        if (src.isEmpty || src.startsWith('data:')) return;
        flush();
        out.add(Picture(baseUrl != null ? Uri.parse(baseUrl!).resolve(src).toString() : src));
        return;
      case 'h1' || 'h2' || 'h3' || 'h4' || 'h5' || 'h6':
        flush();
        final t = e.text.replaceAll(_ws, ' ').trim();
        if (t.isNotEmpty) out.add(Heading(t));
        return;
      case 'em' || 'i' || 'cite':
        final was = _italic;
        _italic = true;
        walk(e.nodes);
        _italic = was;
        return;
      case 'strong' || 'b':
        final was = _bold;
        _bold = true;
        walk(e.nodes);
        _bold = was;
        return;
      case 'blockquote':
        flush();
        final was = _quote;
        _quote = true;
        walk(e.nodes);
        flush();
        _quote = was;
        return;
    }
    if (ChapterDocument._blocks.contains(tag)) {
      flush();
      final wasCenter = _center;
      if (tag == 'center' || style.contains('text-align:center') || style.contains('text-align: center') || e.attributes['align'] == 'center') {
        _center = true;
      }
      walk(e.nodes);
      flush();
      _center = wasCenter;
    } else {
      walk(e.nodes);
    }
  }
}
