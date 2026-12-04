// 直连聊天正文的 Markdown 预处理：把模型输出里的 SVG（```svg 围栏或裸
// <svg> 元素）转成 data URI 图片，交给 MarkdownBody 用 flutter_svg 矢量渲染，
// 而不是当成代码块 / 纯文本显示。其余 Markdown 原样交给 MarkdownBody。

import 'dart:convert';

/// 把 [text] 中的 SVG 代码换成 `![svg](data:image/svg+xml;base64,…)`。
///
/// - 以 svg / xml 标注、且内容包含 svg 根元素的围栏；
/// - 围栏之外裸露的 svg 元素；
/// - 其他语言的围栏（含其中的 svg 示例）保持不变。
String renderSvgAsImage(String text) {
  final out = StringBuffer();
  var last = 0;
  for (final match in _fence.allMatches(text)) {
    out.write(_bareSvgToImage(text.substring(last, match.start)));
    final info = (match.group(1) ?? '').trim().split(RegExp(r'\s+')).first.toLowerCase();
    final body = (match.group(2) ?? '').trim();
    if ((info == 'svg' || info == 'xml') && body.toLowerCase().contains('<svg')) {
      out.write('\n\n${_svgImage(body)}\n\n');
    } else {
      out.write(match.group(0)!);
    }
    last = match.end;
  }
  out.write(_bareSvgToImage(text.substring(last)));
  return out.toString();
}

final _fence = RegExp(r'```([^\n`]*)\n([\s\S]*?)```');
final _bareSvg = RegExp(r'<svg\b[\s\S]*?</svg>', caseSensitive: false);
final _animationTag = RegExp(r'<animate', caseSensitive: false);

/// 取出 [text] 里第一段 SVG 源码（svg / xml 围栏或围栏外的裸 `<svg>`）；没有则 null。
/// 其他语言的围栏（如 html 示例）里的 svg 不算，和 [renderSvgAsImage] 一致。
String? extractSvgSource(String text) {
  var last = 0;
  for (final match in _fence.allMatches(text)) {
    final bare = _bareSvg.firstMatch(text.substring(last, match.start));
    if (bare != null) return bare.group(0);
    final info = (match.group(1) ?? '').trim().split(RegExp(r'\s+')).first.toLowerCase();
    final body = (match.group(2) ?? '').trim();
    if ((info == 'svg' || info == 'xml') && body.toLowerCase().contains('<svg')) return body;
    last = match.end;
  }
  return _bareSvg.firstMatch(text.substring(last))?.group(0);
}

/// [svg] 是否带 SMIL 动画（`<animate>` / `<animateTransform>` / `<animateMotion>`）。
bool svgHasAnimation(String svg) => _animationTag.hasMatch(svg);

String _bareSvgToImage(String chunk) => chunk.replaceAllMapped(_bareSvg, (match) => '\n\n${_svgImage(match.group(0)!)}\n\n');

String _svgImage(String svg) => '![svg](data:image/svg+xml;base64,${base64Encode(utf8.encode(svg))})';
