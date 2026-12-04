// 直连聊天的动画 SVG 弹窗预览：交给 WebView 原生执行 SMIL / CSS 动画
// （聊天气泡里的 flutter_svg 只能画静态首帧）。
//
// 模型输出按不可信内容处理：关掉 JavaScript，CSP 只允许内联样式与 data: 图片，
// 页面内导航一律拦掉；渲染进程丢失时按全局约定显示「已关闭 · 重新打开」。

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../l10n/l10n.dart';
import '../web/web_view_guard.dart';
import '../web/web_view_page.dart' show RendererGone;

/// 预览内容：SVG 原样内联，浏览器自己跑动画。
@visibleForTesting
String directSvgPreviewHtml(String svg, {required Color background}) {
  String css(Color c) => 'rgb(${(c.r * 255).round()},${(c.g * 255).round()},${(c.b * 255).round()})';
  return '''
<!doctype html>
<html><head><meta charset="utf-8">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; img-src data:; font-src data:">
<meta name="viewport" content="width=device-width, initial-scale=1, maximum-scale=6, user-scalable=yes">
<style>
html,body{margin:0;height:100%;background:${css(background)};}
body{display:flex;align-items:center;justify-content:center;overflow:hidden;}
svg{max-width:100%;max-height:100%;width:100%;height:auto;display:block;}
</style></head>
<body>$svg</body></html>''';
}

/// 在对话框里播放 [svg] 的动画；点关闭或点遮罩返回。
Future<void> showDirectSvgPreview(BuildContext context, String svg) {
  return showDialog<void>(
    context: context,
    barrierColor: Colors.black54,
    builder: (_) => DirectSvgPreviewDialog(svg: svg),
  );
}

class DirectSvgPreviewDialog extends StatefulWidget {
  const DirectSvgPreviewDialog({super.key, required this.svg});

  final String svg;

  @override
  State<DirectSvgPreviewDialog> createState() => _DirectSvgPreviewDialogState();
}

class _DirectSvgPreviewDialogState extends State<DirectSvgPreviewDialog> {
  WebViewController? _controller;
  late final WebViewGuard _guard = WebViewGuard(onGone: _onRendererGone);
  bool _gone = false;
  int _generation = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_controller == null) _open();
  }

  @override
  void dispose() {
    _guard.dispose();
    if (!_gone) WebViewGuard.release(_controller);
    super.dispose();
  }

  void _open() {
    final theme = Theme.of(context);
    final controller = _controller = WebViewController();
    final textZoom = MediaQuery.textScalerOf(context).scale(100).round().clamp(50, 300);
    unawaited(() async {
      await Future.wait(
        [
          // 动画是 SMIL，不需要脚本；关掉 JS 也挡掉模型输出里的 <script>。
          controller.setJavaScriptMode(JavaScriptMode.disabled),
          controller.setBackgroundColor(theme.colorScheme.surface),
          controller.setNavigationDelegate(
            NavigationDelegate(
              onNavigationRequest: (request) => request.url == 'about:blank' || request.url.startsWith('data:')
                  ? NavigationDecision.navigate
                  : NavigationDecision.prevent,
            ),
          ),
        ].map((f) => f.catchError((_) {})),
      );
      if (!mounted || controller != _controller) return;
      await _guard.attach(controller, dark: theme.brightness == Brightness.dark, textZoom: textZoom);
      if (!mounted || controller != _controller) return;
      await controller.loadHtmlString(directSvgPreviewHtml(widget.svg, background: theme.colorScheme.surface)).catchError((_) {});
    }());
  }

  void _onRendererGone(bool crashed) {
    if (_gone || !mounted) return;
    setState(() => _gone = true);
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_guard.destroy()));
  }

  void _reopen() {
    setState(() {
      _gone = false;
      _generation++;
      _open();
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final screen = MediaQuery.sizeOf(context);
    final width = (screen.width - 40).clamp(280.0, 720.0).toDouble();
    final height = (screen.height * 0.55).clamp(240.0, 560.0).toDouble();
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 40),
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        width: width,
        height: height,
        child: Column(
          children: [
            SizedBox(
              height: 52,
              child: Row(
                children: [
                  const SizedBox(width: 16),
                  Expanded(child: Text(l10n.directSvgPreview, style: theme.textTheme.titleMedium)),
                  IconButton(
                    icon: const Icon(Icons.copy_outlined),
                    tooltip: l10n.chatCopyCode,
                    onPressed: () => Clipboard.setData(ClipboardData(text: widget.svg)),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close),
                    tooltip: l10n.commonClose,
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: Stack(
                children: [
                  if (!_gone && _controller != null)
                    Positioned.fill(child: WebViewWidget(key: ValueKey(_generation), controller: _controller!)),
                  if (_gone)
                    Positioned.fill(
                      child: ColoredBox(
                        color: theme.colorScheme.surface,
                        child: RendererGone(label: l10n.directSvgClosed, onReopen: _reopen),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
