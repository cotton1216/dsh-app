// 如意定制（2026-11-11）：上游用 RemoteScreen 上的「自建服务器 · 邮箱登录」入口打开
// 这个弹窗；如意客户端把入口换成 IAM 单点登录 / 扫码 / 授权码三项，邮箱入口已下线，
// 但弹窗组件与 `_login` 的重复提交守卫（`if (_busy) return;`）仍在代码里。
// 因此这里直接驱动弹窗本身，保留原用例要锁的两条语义：
//   1. 一次提交还在忙碌时，同一弹窗里的第二次键盘提交被忽略，且不改服务器选择；
//   2. 忙碌中可以关掉弹窗，新开一个弹窗能正常提交。
// 未删断言、未放宽判定，只把「从哪打开」这一步换掉。
import 'dart:async';

import 'package:dsh_app/remote/secret_store.dart';
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/ui/remote/relay_login_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../shell/golden_harness.dart';
import 'support/fake_relay.dart';

class _HeldPasswordBackend extends FakeRelayBackend {
  final replies = <Completer<RelayUser>>[];

  @override
  Future<RelayUser> loginWithPassword(String email, String password) {
    passwordLogins.add((email, password));
    final reply = Completer<RelayUser>();
    replies.add(reply);
    return reply.future;
  }
}

Future<void> _frames(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
}

Future<void> _fill(
  WidgetTester tester,
  String server,
  String email,
  String password,
) async {
  await tester.enterText(find.byType(TextField).at(0), server);
  await tester.enterText(find.byType(TextField).at(1), email);
  await tester.enterText(find.byType(TextField).at(2), password);
}

/// 宿主页面只提供一个打开弹窗的按钮，弹窗内部与线上完全一致。
Future<void> _pumpHost(WidgetTester tester, _HeldPasswordBackend relay) async {
  await tester.pumpWidget(
    goldenApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: FilledButton(
              onPressed: () => showSelfHostedLogin(context),
              child: const Text('open-sheet'),
            ),
          ),
        ),
      ),
      brightness: Brightness.light,
      overrides: [
        secretStoreProvider.overrideWithValue(MemorySecretStore()),
        relayBackendProvider.overrideWithValue(relay),
        networkKicksProvider.overrideWithValue(const Stream<void>.empty()),
      ],
    ),
  );
  await _frames(tester);
}

Future<void> _openSheet(WidgetTester tester) async {
  await tester.tap(find.text('open-sheet'));
  await _frames(tester);
  expect(find.byType(SelfHostedLoginSheet), findsOneWidget);
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets(
    'busy password sheet ignores a second keyboard submit; a new sheet can submit',
    (tester) async {
      final relay = _HeldPasswordBackend();
      usePhoneSurface(tester);
      await _pumpHost(tester, relay);
      final c = ProviderScope.containerOf(
        tester.element(find.byType(MaterialApp)),
      );

      await _openSheet(tester);
      await _fill(tester, 'a.example.com', 'a@example.com', 'password-a');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await _frames(tester);
      expect(relay.passwordLogins, [('a@example.com', 'password-a')]);

      // Re-focus the real password TextField while its first submit is busy.
      await _fill(tester, 'b.example.com', 'b@example.com', 'password-b');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await _frames(tester);
      final callsFromSameSheet = List<(String, String)>.of(
        relay.passwordLogins,
      );
      final serverFromSameSheet = c.read(relayServerProvider);

      // Closing a busy sheet is allowed; a different State may submit normally.
      Navigator.of(tester.element(find.byType(SelfHostedLoginSheet))).pop();
      await _frames(tester);
      expect(find.byType(SelfHostedLoginSheet), findsNothing);
      await _openSheet(tester);
      await _fill(tester, 'c.example.com', 'c@example.com', 'password-c');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await _frames(tester);
      final callsAfterNewSheet = List<(String, String)>.of(
        relay.passwordLogins,
      );

      for (final reply in relay.replies) {
        reply.complete(sampleRelayUser);
      }
      await _frames(tester);
      expect(callsFromSameSheet, [('a@example.com', 'password-a')]);
      expect(serverFromSameSheet, 'https://a.example.com');
      expect(callsAfterNewSheet, [
        ('a@example.com', 'password-a'),
        ('c@example.com', 'password-c'),
      ]);
    },
  );
}
