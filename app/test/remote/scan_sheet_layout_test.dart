// 扫码面板版式：取景框在说明文字之上，并占住面板上方区域。
//
// 手机举起来对着电脑屏幕时，视线落点在面板上半部分；取景框放到底部会被手掌
// 和底部安全区挤住。iOS 与安卓共用这份布局，所以用几何断言守住，而不是靠
// 每次截图肉眼比对。摄像头由 [ScanConnectSheet.scannerBuilder] 换成占位块，
// 因此不需要真机、也不依赖相机权限。
//
// 画布按 iPhone 18 Pro 的逻辑尺寸（402×874）摆，并给面板 78% 高度 —— 与
// `showScanConnect` 的真实高度因子一致，否则测出来的是被压扁的面板。

import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/ui/remote/scan_connect_sheet.dart';
import 'package:dsh_app/ui/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

const _scannerKey = Key('fake-scanner');
const _screen = Size(402, 874);
const _panelFactor = 0.78;

void main() {
  Future<void> pumpSheet(WidgetTester tester) async {
    tester.view
      ..physicalSize = _screen * 3
      ..devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          // 页面用 DshColors 语义色，必须给真实主题，否则扩展色取不到。
          theme: buildLightTheme(),
          locale: const Locale('zh', 'CN'),
          supportedLocales: const [Locale('zh', 'CN'), Locale('en')],
          localizationsDelegates: L10n.localizationsDelegates,
          home: Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              // 与 showAppSheet(heightFactor: 0.78) 相同的面板高度。
              child: SizedBox(
                height: _screen.height * _panelFactor,
                child: const ScanConnectSheet(scannerBuilder: _fakeScanner),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('取景框整体位于说明文字上方', (tester) async {
    await pumpSheet(tester);

    final scanner = tester.getRect(find.byKey(_scannerKey));
    final hint = tester.getRect(find.text(appL10n.remoteScanHint));

    expect(
      scanner.bottom <= hint.top,
      isTrue,
      reason: '取景框底边 ${scanner.bottom} 应不高于说明文字顶边 ${hint.top}',
    );
  });

  testWidgets('取景框占住面板上方区域，底部留出余量', (tester) async {
    await pumpSheet(tester);

    final panel = tester.getRect(find.byType(ScanConnectSheet));
    final scanner = tester.getRect(find.byKey(_scannerKey));
    final hint = tester.getRect(find.text(appL10n.remoteScanHint));

    // 面板顶部到说明文字之间就是“上半部分”，取景框要占住其中六成以上。
    final upperRegion = hint.top - panel.top;
    expect(scanner.height, greaterThanOrEqualTo(upperRegion * 0.6));

    // 取景框下方还要容得下说明文字与安全区，不能贴到面板底边。
    expect(panel.bottom - scanner.bottom, greaterThan(panel.height * 0.15));
  });
}

Widget _fakeScanner(BuildContext _) => const _FakeScanner();

/// 假取景框：尺寸由外层 SizedBox 决定，这里只负责占满并留下可定位的 key。
class _FakeScanner extends StatelessWidget {
  const _FakeScanner();

  @override
  Widget build(BuildContext context) => const ColoredBox(key: _scannerKey, color: Colors.black);
}
