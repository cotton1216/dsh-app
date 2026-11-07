// Interaction: switching hosts from the sheet (with the first-use host-key
// check), relay trust, saving an SSH host, and going back to 本机.

import 'dart:convert';
import 'dart:ui' show Tristate;

import 'package:dsh_app/remote/secret_store.dart';
import 'package:dsh_app/runtime/runtime_state.dart';
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/ui/remote/host_switcher.dart';
import 'package:dsh_app/ui/remote/remote_screen.dart';
import 'package:dsh_app/ui/remote/ssh_host_form.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../shell/golden_harness.dart';
import 'support/fake_relay.dart';
import 'support/fake_ssh.dart';

const _unpinned = SshHostConfig(id: 'ssh-lab', name: '实验室服务器', host: 'lab.example.com', user: 'root');

void main() {
  late MemorySecretStore secrets;
  late FakeSshServer server;
  late FakeRelayBackend relay;
  HostLinkStatus linkStatus = HostLinkStatus.idle;

  setUp(() {
    linkStatus = HostLinkStatus.idle;
    secrets = MemorySecretStore();
    server = FakeSshServer();
    relay = FakeRelayBackend(
      user: sampleRelayUser,
      hosts: const [
        RelayHost(
          id: 'mac',
          name: '家里的 Mac',
          online: true,
          platform: 'darwin',
          fingerprint: '3F2A 9C41 07BE',
          trust: RelayTrust.unpinned,
        ),
      ],
    );
    SharedPreferences.setMockInitialValues({
      HostsController.prefsKey: jsonEncode([sampleSsh.toJson(), _unpinned.toJson()]),
    });
  });

  List<Override> overrides() => [
    secretStoreProvider.overrideWithValue(secrets),
    networkKicksProvider.overrideWithValue(const Stream.empty()),
    relayBackendProvider.overrideWithValue(relay),
    sshTransportFactoryProvider.overrideWithValue(server.connect),
    // Keep links idle: these tests are about the UI, not connecting.
    hostLinkStatusProvider.overrideWith((ref, host) => Stream.value(linkStatus)),
    urlOpenerProvider.overrideWithValue((_) async => true),
    localRuntimeProvider.overrideWith(() => FakeRuntime(const LocalRuntimeState(loaded: true, status: runningStatus))),
  ];

  Future<ProviderContainer> pump(WidgetTester tester, Widget home) async {
    usePhoneSurface(tester);
    await tester.pumpWidget(goldenApp(home: home, brightness: Brightness.light, overrides: overrides()));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    return ProviderScope.containerOf(tester.element(find.byType(MaterialApp)));
  }

  Future<void> openSheet(WidgetTester tester) async {
    await tester.tap(find.text('open'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
  }

  Future<void> frames(WidgetTester tester, [int n = 8]) async {
    for (var i = 0; i < n; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  testWidgets('expired relay login offers 重新登录 even after account sign-out', (tester) async {
    relay.user = null;
    linkStatus = const HostLinkStatus(
      HostLinkPhase.failed,
      error: HostLinkError(HostLinkErrorKind.notLoggedIn, '登录已失效'),
    );
    SharedPreferences.setMockInitialValues({ActiveHostController.prefsKey: const HostRef.relay('mac').encode()});
    await pump(tester, const RemoteScreen());
    await frames(tester, 3);
    expect(find.text('重新登录'), findsOneWidget);
    // 标题已改为「连接如意 AI」：对外不再出现 DSH Remote 这个牌子。
    expect(find.text('连接如意 AI'), findsOneWidget);
  });

  testWidgets('未登录时只给三条入口：IAM 主按钮、扫码、授权码', (tester) async {
    relay.user = null;
    await pump(tester, const RemoteScreen());
    await frames(tester, 3);
    // 主路径：IAM 单点登录，独占一行填充按钮。
    expect(find.widgetWithText(FilledButton, 'IAM 账号登录'), findsOneWidget);
    // 两条备用入口并排在它下面。
    expect(find.widgetWithText(OutlinedButton, '扫码登录'), findsOneWidget);
    expect(find.widgetWithText(OutlinedButton, '授权码登录'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('IAM 账号登录')).dy,
      lessThan(tester.getTopLeft(find.text('扫码登录')).dy),
    );
    // 浏览器登录（托管服务商那条）已不再出现在这张卡上。
    expect(find.text('在浏览器中登录'), findsNothing);
  });

  testWidgets('host-list failure shows retry rather than the empty account copy', (tester) async {
    // 显式登录：这个用例依赖「已登录但列表失败」，不该继承上一条用例的状态。
    relay.user = sampleRelayUser;
    relay.listError = StateError('raw server error');
    await pump(tester, const RemoteScreen());
    // 首次列主机失败会先退避重试两次（0.5s + 1s），走完才会显示重试卡片。
    await tester.pump(const Duration(seconds: 2));
    await frames(tester, 3);
    expect(find.text('没能获取主机列表 · 轻点重试'), findsOneWidget);
    expect(find.text('还没有主机'), findsNothing);
    expect(find.textContaining('raw server'), findsNothing);
  });

  testWidgets('remote rows announce selection and align their status right edges', (tester) async {
    final semantics = tester.ensureSemantics();
    relay.hosts = [sampleRelayHosts.first, const RelayHost(id: 'second', name: '另一台主机', online: true)];
    SharedPreferences.setMockInitialValues({ActiveHostController.prefsKey: const HostRef.relay('mac').encode()});
    await pump(tester, const RemoteScreen());
    await frames(tester, 3);
    expect(
      tester.getSemantics(find.byKey(const ValueKey('remote-row-mac'))).flagsCollection.isSelected,
      Tristate.isTrue,
    );
    expect(
      tester.getSemantics(find.byKey(const ValueKey('remote-row-second'))).flagsCollection.isSelected,
      isNot(Tristate.isTrue),
    );
    final first = tester.getRect(find.byKey(const ValueKey('remote-status-mac')));
    final second = tester.getRect(find.byKey(const ValueKey('remote-status-second')));
    expect(first.right, closeTo(second.right, 0.1));
    semantics.dispose();
  });

  testWidgets('host switcher exposes the active row as selected', (tester) async {
    final semantics = tester.ensureSemantics();
    await pump(tester, const _Launcher());
    await openSheet(tester);
    expect(
      tester.getSemantics(find.byKey(const ValueKey('host-row-local-local'))).flagsCollection.isSelected,
      Tristate.isTrue,
    );
    semantics.dispose();
  });

  testWidgets('picking a host with a pinned key switches right away', (tester) async {
    final c = await pump(tester, const _Launcher());
    await openSheet(tester);
    await tester.tap(find.text('电脑'));
    await frames(tester);
    expect(c.read(activeHostProvider), HostRef.ssh(sampleSsh.id));
    expect(find.text('切换主机'), findsNothing, reason: 'sheet closed');
  });

  testWidgets('first use of an SSH host asks to trust its key, then pins it', (tester) async {
    final c = await pump(tester, const _Launcher());
    await openSheet(tester);
    await tester.tap(find.text('实验室服务器'));
    await frames(tester);
    expect(find.text('信任这台主机？'), findsOneWidget);
    expect(find.text(server.hostKey.fingerprint), findsOneWidget);
    await tester.tap(find.text('信任并连接'));
    await frames(tester);
    expect(c.read(hostsProvider).sshById('ssh-lab')!.hostKeyFingerprint, server.hostKey.fingerprint);
    expect(c.read(activeHostProvider), const HostRef.ssh('ssh-lab'));
  });

  testWidgets('declining the key keeps the current host', (tester) async {
    final c = await pump(tester, const _Launcher());
    await openSheet(tester);
    await tester.tap(find.text('实验室服务器'));
    await frames(tester);
    await tester.tap(find.text('取消'));
    await frames(tester);
    expect(c.read(activeHostProvider), HostRef.local);
    expect(c.read(hostsProvider).sshById('ssh-lab')!.hostKeyFingerprint, isNull);
  });

  testWidgets('a relay host seen for the first time is confirmed by fingerprint', (tester) async {
    final c = await pump(tester, const _Launcher());
    await c.read(relayAccountProvider.future);
    await openSheet(tester);
    await tester.tap(find.text('家里的 Mac'));
    await frames(tester);
    expect(find.text('信任这台主机？'), findsOneWidget);
    expect(find.text('3F2A 9C41 07BE'), findsOneWidget);
    await tester.tap(find.text('信任并连接'));
    await frames(tester);
    expect(relay.approved, {'mac'});
    expect(c.read(activeHostProvider), const HostRef.relay('mac'));
  });

  testWidgets('self-hosted server: email + password sign-in switches the server', (tester) async {
    relay.user = null;
    final c = await pump(tester, const RemoteScreen());
    await frames(tester, 3);
    await tester.tap(find.text('授权码登录'));
    await frames(tester);
    // 该入口默认落在授权码页签上，这里要测邮箱密码，先切过去。
    await tester.tap(find.text('邮箱密码'));
    await frames(tester);
    await tester.enterText(find.byType(TextField).at(0), 'remote.example.com');
    await tester.enterText(find.byType(TextField).at(1), 'me@example.com');
    await tester.enterText(find.byType(TextField).at(2), 'pw');
    await tester.tap(find.widgetWithText(FilledButton, '登录'));
    await frames(tester);
    expect(relay.passwordLogins, [('me@example.com', 'pw')]);
    expect(c.read(relayServerProvider), 'https://remote.example.com');
    expect(find.text('自建服务器'), findsNothing, reason: 'sheet closed');
  });

  testWidgets('self-hosted server: a bad address is explained, nothing is sent', (tester) async {
    relay.user = null;
    await pump(tester, const RemoteScreen());
    await frames(tester, 3);
    await tester.tap(find.text('授权码登录'));
    await frames(tester);
    await tester.tap(find.text('邮箱密码'));
    await frames(tester);
    await tester.enterText(find.byType(TextField).at(0), 'http://public.example.com');
    await tester.enterText(find.byType(TextField).at(1), 'me@example.com');
    await tester.enterText(find.byType(TextField).at(2), 'pw');
    await tester.tap(find.widgetWithText(FilledButton, '登录'));
    await frames(tester);
    expect(find.textContaining('服务器地址无效'), findsOneWidget);
    expect(relay.passwordLogins, isEmpty);
  });

  testWidgets('saving a new SSH host keeps the password out of preferences', (tester) async {
    final c = await pump(tester, const SshHostFormPage());
    await tester.enterText(find.byType(TextField).at(0), '书房电脑');
    await tester.enterText(find.byType(TextField).at(1), '10.0.0.8');
    await tester.enterText(find.byType(TextField).at(2), 'me');
    await tester.enterText(find.byType(TextField).at(4), 's3cret');
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -2000));
    await frames(tester);
    await tester.tap(find.text('保存'));
    await frames(tester);
    final saved = c.read(hostsProvider).ssh.firstWhere((h) => h.name == '书房电脑');
    expect(saved.host, '10.0.0.8');
    expect(saved.user, 'me');
    expect(saved.launchCommand, 'dsh web');
    expect(secrets.values[SshSecrets.passwordKey(saved.id)], 's3cret');
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(HostsController.prefsKey), isNot(contains('s3cret')));
  });

  testWidgets('moving a host to another address drops its pinned key', (tester) async {
    secrets.values[SshSecrets.passwordKey(sampleSsh.id)] = 'pw';
    final c = await pump(tester, const SshHostFormPage(existing: sampleSsh));
    await frames(tester, 3);
    await tester.enterText(find.byType(TextField).at(1), '10.0.0.99');
    await tester.pump();
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -2000));
    await frames(tester);
    expect(find.text(sampleSsh.hostKeyFingerprint!), findsNothing);
    expect(find.textContaining('还没有确认'), findsOneWidget);
    await tester.tap(find.text('保存'));
    await frames(tester);
    final saved = c.read(hostsProvider).sshById(sampleSsh.id)!;
    expect(saved.host, '10.0.0.99');
    expect(saved.hostKeyFingerprint, isNull);
    expect(secrets.values[SshSecrets.passwordKey(sampleSsh.id)], 'pw', reason: 'stored secret loaded and kept');
  });

  testWidgets('the form keys sit on a solid bar: nothing scrolls through', (tester) async {
    usePhoneSurface(tester);
    await tester.pumpWidget(
      goldenApp(home: const SshHostFormPage(), brightness: Brightness.dark, overrides: overrides()),
    );
    await frames(tester);
    for (final label in ['测试连接', '保存']) {
      final key = tester.getRect(
        find.ancestor(of: find.text(label), matching: find.byWidgetPredicate((w) => w is ButtonStyleButton)),
      );
      final solid = find.ancestor(
        of: find.text(label),
        matching: find.byWidgetPredicate((w) => w is ColoredBox && w.color.a == 1),
      );
      expect(
        solid
            .evaluate()
            .map((e) => tester.getRect(find.byWidget(e.widget)))
            .where((r) => r.contains(key.topLeft) && r.contains(key.bottomRight)),
        isNotEmpty,
        reason: label,
      );
    }
  });

  testWidgets('the form explains what is missing', (tester) async {
    await pump(tester, const SshHostFormPage());
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -2000));
    await frames(tester);
    await tester.tap(find.text('保存'));
    await frames(tester);
    expect(find.text('填写主机地址（IP 或域名）'), findsOneWidget, reason: 'shown under the field it is about');
  });

  testWidgets('切回本机 from the remote page', (tester) async {
    SharedPreferences.setMockInitialValues({
      HostsController.prefsKey: jsonEncode([sampleSsh.toJson()]),
      ActiveHostController.prefsKey: HostRef.ssh(sampleSsh.id).encode(),
    });
    final c = await pump(tester, const RemoteScreen());
    await frames(tester, 3);
    expect(c.read(activeHostProvider), HostRef.ssh(sampleSsh.id));
    await tester.tap(find.text('切回本机'));
    await tester.pump();
    expect(c.read(activeHostProvider), HostRef.local);
  });
}

class _Launcher extends StatelessWidget {
  const _Launcher();

  @override
  Widget build(BuildContext context) {
    return AppBackdrop(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: Center(
          child: Builder(
            builder: (context) => TextButton(
              onPressed: () => showHostSheet(context, onManage: () {}),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
  }
}
