import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/speech/speech_audio.dart';
import 'package:dsh_app/ui/direct/direct_call_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../speech/speech_fakes.dart';

void main() {
  testWidgets('未配置实时语音时，通话页提示并给出语音设置', (tester) async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    final container = ProviderContainer(overrides: [speechAudioProvider.overrideWithValue(FakeAudio())]);
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: AppLocale.supported,
          locale: AppLocale.zhCN,
          home: const DirectCallPage(),
        ),
      ),
    );
    // 等配置读完、通话进入「未配置」的结束态。
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    expect(find.text('实时语音未配置——通话将使用流式话轮回落'), findsOneWidget);
    expect(find.text('语音设置'), findsOneWidget);

    // 让页面按正常路径销毁（停表、收尾）。
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
