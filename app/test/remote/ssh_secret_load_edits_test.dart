import 'dart:async';

import 'package:dsh_app/remote/secret_store.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/ui/common/discard_guard.dart';
import 'package:dsh_app/ui/remote/ssh_host_form.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../shell/golden_harness.dart';

const _host = SshHostConfig(id: 'slow-secrets', name: 'Original name', host: 'example.invalid', user: 'test');

class _SlowSecrets extends MemorySecretStore {
  _SlowSecrets()
    : super({
        SshSecrets.passwordKey(_host.id): 'stored-password',
        SshSecrets.privateKeyKey(_host.id): 'stored-private-key',
        SshSecrets.passphraseKey(_host.id): 'stored-passphrase',
      });

  final gate = Completer<void>();
  int reads = 0;
  final readKeys = <String>[];

  @override
  Future<String?> read(String key) async {
    reads++;
    readKeys.add(key);
    await gate.future;
    return super.read(key);
  }
}

class _Rig {
  final secrets = _SlowSecrets();
  final visible = ValueNotifier(true);

  Future<void> pump(WidgetTester tester, {bool privateKey = false}) async {
    usePhoneSurface(tester);
    SharedPreferences.setMockInitialValues({});
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.getData') return {'text': 'pasted-private-key'};
      return null;
    });
    addTearDown(() {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null);
      visible.dispose();
    });
    await tester.pumpWidget(
      goldenApp(
        brightness: Brightness.light,
        overrides: [secretStoreProvider.overrideWithValue(secrets)],
        home: ValueListenableBuilder<bool>(
          valueListenable: visible,
          builder: (context, show, _) => show
              ? SshHostFormPage(existing: privateKey ? _host.copyWith(auth: SshAuthMethod.privateKey) : _host)
              : const Scaffold(body: Text('next page')),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(secrets.reads, 1, reason: 'the real controller is waiting on secure storage');
  }

  Finder get password =>
      find.byWidgetPredicate((widget) => widget is TextField && widget.keyboardType == TextInputType.visiblePassword);
  Finder get key => find.byWidgetPredicate(
    (widget) => widget is TextField && widget.decoration?.hintText?.startsWith('-----BEGIN') == true,
  );
  Finder get passphrase => find.byWidgetPredicate((widget) => widget is TextField && widget.obscureText);

  String text(WidgetTester tester, Finder field) => tester.widget<TextField>(field).controller!.text;
  bool dirty(WidgetTester tester) => tester.widget<DiscardGuard>(find.byType(DiscardGuard)).isDirty();

  Future<void> loaded(WidgetTester tester) async {
    secrets.gate.complete();
    await tester.pumpAndSettle();
    // 二开 908f8b66 给 SshSecrets 增加了 backendToken，loadSecrets 因此读 4 个键
    // （上游原值 3）。断言仍锁「每个键只读一次」：reads 必须等于去重后的键数。
    expect(
      secrets.reads,
      4,
      reason: 'loadSecrets reads password / privateKey / passphrase / backendToken',
    );
    expect(
      secrets.readKeys.toSet(),
      hasLength(secrets.reads),
      reason: 'no secret key may be read twice during a single load',
    );
  }
}

void main() {
  testWidgets('loading credentials does not mark an edited host name as saved', (tester) async {
    final rig = _Rig();
    await rig.pump(tester);
    final name = find.byWidgetPredicate((widget) => widget is TextField && widget.controller?.text == _host.name);
    await tester.enterText(name, 'Edited name');
    expect(rig.dirty(tester), isTrue);
    await rig.loaded(tester);
    expect(find.widgetWithText(TextField, 'Edited name'), findsOneWidget);
    expect(rig.dirty(tester), isTrue, reason: 'only loaded secrets belong to the original clean baseline');
  });

  for (final kind in ['password', 'privateKey', 'passphrase']) {
    testWidgets('a $kind typed during storage loading is not overwritten', (tester) async {
      final rig = _Rig();
      await rig.pump(tester, privateKey: kind != 'password');
      final field = switch (kind) {
        'password' => rig.password,
        'privateKey' => rig.key,
        _ => rig.passphrase,
      };
      await tester.enterText(field, 'new-$kind');
      await rig.loaded(tester);
      expect(rig.text(tester, field), 'new-$kind');
      expect(rig.dirty(tester), isTrue);
      if (kind == 'privateKey') expect(rig.text(tester, rig.passphrase), 'stored-passphrase');
    });
  }

  testWidgets('typing then clearing a secret remains an explicit empty edit', (tester) async {
    final rig = _Rig();
    await rig.pump(tester);
    await tester.enterText(rig.password, 'temporary');
    await tester.enterText(rig.password, '');
    await rig.loaded(tester);
    expect(rig.text(tester, rig.password), '');
    expect(rig.dirty(tester), isTrue);
  });

  testWidgets('programmatic paste before storage completion is preserved', (tester) async {
    final rig = _Rig();
    await rig.pump(tester, privateKey: true);
    await tester.ensureVisible(find.text('粘贴'));
    await tester.tap(find.text('粘贴'));
    await tester.pumpAndSettle();
    expect(rig.text(tester, rig.key), 'pasted-private-key');
    await rig.loaded(tester);
    expect(rig.text(tester, rig.key), 'pasted-private-key');
    expect(rig.dirty(tester), isTrue);
  });

  testWidgets('untouched credentials load normally and leave the form clean', (tester) async {
    final rig = _Rig();
    await rig.pump(tester, privateKey: true);
    await rig.loaded(tester);
    expect(rig.text(tester, rig.key), 'stored-private-key');
    expect(rig.text(tester, rig.passphrase), 'stored-passphrase');
    expect(rig.dirty(tester), isFalse);
  });

  testWidgets('selection-only changes do not suppress loading a secret', (tester) async {
    final rig = _Rig();
    await rig.pump(tester, privateKey: true);
    tester.widget<TextField>(rig.key).controller!.selection = const TextSelection.collapsed(offset: 0);
    await rig.loaded(tester);
    expect(rig.text(tester, rig.key), 'stored-private-key');
    expect(rig.dirty(tester), isFalse);
  });

  testWidgets('an ordinary edit undone before loading still leaves a clean form', (tester) async {
    final rig = _Rig();
    await rig.pump(tester);
    final controller = tester
        .widget<TextField>(
          find.byWidgetPredicate((widget) => widget is TextField && widget.controller?.text == _host.name),
        )
        .controller!;
    controller.text = 'temporary name';
    controller.text = _host.name;
    await rig.loaded(tester);
    expect(rig.dirty(tester), isFalse);
  });

  testWidgets('closing the form before storage returns is harmless', (tester) async {
    final rig = _Rig();
    await rig.pump(tester);
    rig.visible.value = false;
    await tester.pumpAndSettle();
    await rig.loaded(tester);
    expect(tester.takeException(), isNull);
    expect(find.text('next page'), findsOneWidget);
  });
}
