import 'package:dsh_app/direct/direct_markdown.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('```svg 围栏转成 data URI 图片', () {
    const svg = '<svg xmlns="http://www.w3.org/2000/svg"><circle r="4"/></svg>';
    final out = renderSvgAsImage('前文\n\n```svg\n$svg\n```\n\n后文');
    expect(out, contains('![svg](data:image/svg+xml;base64,'));
    expect(out, isNot(contains('```svg')));
    expect(out, contains('前文'));
    expect(out, contains('后文'));
  });

  test('围栏外的裸 <svg> 转成图片', () {
    const svg = '<svg width="10" height="10"><rect width="10" height="10"/></svg>';
    final out = renderSvgAsImage('看这个：$svg 好看吗');
    expect(out, contains('![svg](data:image/svg+xml;base64,'));
    expect(out, isNot(contains('<svg width')));
  });

  test('其他语言的代码围栏保持不变（含 svg 示例的 html / dart）', () {
    const text = '```html\n<svg width="1" height="1"></svg>\n```\n\n```dart\nvoid main() {}\n```';
    expect(renderSvgAsImage(text), text);
  });

  test('没有 SVG 时原样返回', () {
    const text = '## 标题\n\n**加粗** 和 `code`\n\n| a | b |\n| - | - |\n| 1 | 2 |';
    expect(renderSvgAsImage(text), text);
  });

  test('extractSvgSource 取出围栏 / 裸 SVG，普通文本返回 null', () {
    const fenced = '<svg xmlns="http://www.w3.org/2000/svg"><circle r="4"/></svg>';
    expect(extractSvgSource('前言\n```svg\n$fenced\n```\n后记'), fenced);
    const bare = '<svg width="10" height="10"><rect width="10" height="10"/></svg>';
    expect(extractSvgSource('看这个：$bare'), bare);
    expect(extractSvgSource('```html\n<svg></svg>\n```'), isNull);
    expect(extractSvgSource('纯文本'), isNull);
  });

  test('svgHasAnimation 识别 SMIL 动画标签', () {
    expect(svgHasAnimation('<svg><g><animateTransform attributeName="transform" type="rotate" from="0" to="360" dur="2s" repeatCount="indefinite"/></g></svg>'), isTrue);
    expect(svgHasAnimation('<svg><animate attributeName="opacity" values="0;1;0" dur="3s"/></svg>'), isTrue);
    expect(svgHasAnimation('<svg><circle r="4"/></svg>'), isFalse);
  });
}
