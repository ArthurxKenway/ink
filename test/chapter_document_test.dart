import 'package:flutter_test/flutter_test.dart';
import 'package:ink/reader/chapter_document.dart';

void main() {
  test('strips nav links and repeated title, keeps body', () {
    final doc = ChapterDocument.parse(
      '<a>Previous Chapter</a><h4>Chapter 1 – Morning</h4><p>The town of <em>Wushan</em>.</p>'
      '<p>Second.<br><br>Third.</p><hr><p>* * *</p><p>Next Chapter</p>',
      title: 'Chapter 1 – Morning',
    );
    final texts = doc.blocks.map((b) => b is Para ? b.text : b.runtimeType.toString()).toList();
    expect(texts, ['The town of Wushan.', 'Second.', 'Third.']);
    final first = doc.blocks.first as Para;
    expect(first.runs.any((r) => r.italic && r.text == 'Wushan'), isTrue);
  });

  test('single br keeps a line break inside the paragraph', () {
    final doc = ChapterDocument.parse('<p>Line one<br>line two</p>');
    expect((doc.blocks.single as Para).text, 'Line one\nline two');
  });

  test('scripts and hidden elements are ignored', () {
    final doc = ChapterDocument.parse('<p>Real</p><script>alert(1)</script><div style="display:none">ad</div>');
    expect(doc.blocks.length, 1);
  });
}
