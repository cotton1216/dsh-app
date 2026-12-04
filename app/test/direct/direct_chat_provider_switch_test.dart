import 'dart:convert';

import 'package:dsh_app/direct/direct_chat.dart';
import 'package:dsh_app/direct/direct_models.dart';
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/ui/direct/direct_chat_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('对话页标题可切换供应商，并重置已选模型', (tester) async {
    SharedPreferences.setMockInitialValues({
      'direct.providers.v1': jsonEncode([
        {
          'id': 'a',
          'displayName': 'Alpha',
          'baseUrl': 'https://a.example/v1',
          'protocol': 'openaiCompatible',
          'models': ['model-a'],
          'imageModel': '',
        },
        {
          'id': 'b',
          'displayName': 'Beta',
          'baseUrl': 'https://b.example/v1',
          'protocol': 'openaiCompatible',
          'models': ['model-b'],
          'imageModel': '',
        },
      ]),
      'direct.activeProviderId.v1': 'a',
    });
    FlutterSecureStorage.setMockInitialValues({'direct.apikey.a': 'ka', 'direct.apikey.b': 'kb'});

    final container = ProviderContainer();
    addTearDown(container.dispose);
    await container.read(directProvidersProvider.notifier).load();
    container.read(directSelectedModelProvider.notifier).set('model-a');

    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: AppLocale.supported,
        locale: AppLocale.zhCN,
        home: const DirectChatPage(),
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.text('Alpha'), findsOneWidget);
    await tester.tap(find.text('Alpha'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Beta').last);
    await tester.pumpAndSettle();

    expect(container.read(directProvidersProvider).activeId, 'b');
    expect(container.read(directSelectedModelProvider), isNull);
    expect(find.text('Beta'), findsOneWidget);
  });
}
