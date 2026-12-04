import 'package:dsh_app/direct/direct_chat.dart';
import 'package:dsh_app/direct/direct_models.dart';
import 'package:dsh_app/direct/direct_storage.dart';
import 'package:dsh_app/direct/direct_voice.dart';
import 'package:dsh_app/direct/direct_voice_settings.dart';
import 'package:dsh_app/speech/call/voice_call.dart';
import 'package:dsh_app/speech/realtime/realtime_transport.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqlite3/sqlite3.dart';

class _FakeTransport implements DirectChatTransport {
  _FakeTransport(this._replies);
  final List<String> _replies;
  @override
  Stream<DirectChatEvent> streamChat({required DirectProvider provider, required String model, required List<DirectMessage> history}) async* {
    for (final r in _replies) {
      yield DirectChatText(r);
    }
  }

  @override
  void cancel() {}
}

DirectProvider _provider() => const DirectProvider(
      id: 'p1',
      displayName: 't',
      baseUrl: 'https://x/v1',
      apiKey: 'k',
      protocol: DirectProtocol.openaiCompatible,
      models: ['m'],
    );

/// 覆盖 NotifierProvider：返回固定配置，不走磁盘加载。
class _FixedSettings extends DirectRealtimeSettingsNotifier {
  _FixedSettings(this._cfg);
  final DirectRealtimeConfig _cfg;
  @override
  DirectRealtimeConfig build() => _cfg;
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
  });

  test('stub connect 抛 UnimplementedError，驱动回落路径', () {
    expect(
      () => StubRealtimeTransport().connect(endpoint: 'e', appId: 'a', token: 't', model: 'm'),
      throwsA(isA<UnimplementedError>()),
    );
  });

  test('未配置 realtime 时回落到直连聊天，replies 产出 done 文本', () async {
    final store = DirectChatStore(sqlite3.openInMemory());
    final container = ProviderContainer(overrides: [
      directActiveProviderProvider.overrideWithValue(_provider()),
      directChatTransportProvider.overrideWithValue(_FakeTransport(const ['hi '])),
      directChatStoreProvider.overrideWith((ref) async => store),
      directRealtimeSettingsProvider.overrideWith(() => _FixedSettings(const DirectRealtimeConfig())),
    ]);
    addTearDown(container.dispose);

    final conv = DirectRealtimeConversation(container);
    final replies = <CallReply>[];
    final sub = conv.replies.listen(replies.add);
    addTearDown(() async {
      await sub.cancel();
      conv.dispose();
    });

    final ok = await conv.send('hello');
    expect(ok, isTrue);
    expect(conv.fallbackReason, isNotNull);
    await Future.delayed(const Duration(milliseconds: 80));
    expect(replies.map((r) => r.text), contains('hi '));
    expect(replies.any((r) => r.done), isTrue);
  });

  test('已配置 realtime 但 stub 连接失败，仍回落且不崩溃', () async {
    final store = DirectChatStore(sqlite3.openInMemory());
    final container = ProviderContainer(overrides: [
      directActiveProviderProvider.overrideWithValue(_provider()),
      directChatTransportProvider.overrideWithValue(_FakeTransport(const ['ok'])),
      directChatStoreProvider.overrideWith((ref) async => store),
      directRealtimeSettingsProvider.overrideWith(() => _FixedSettings(const DirectRealtimeConfig(enabled: true, endpoint: 'wss://x', token: 't'))),
    ]);
    addTearDown(container.dispose);

    final conv = DirectRealtimeConversation(container);
    final replies = <CallReply>[];
    final sub = conv.replies.listen(replies.add);
    addTearDown(() async {
      await sub.cancel();
      conv.dispose();
    });

    final ok = await conv.send('hi');
    expect(ok, isTrue);
    expect(conv.fallbackReason, startsWith('realtime connect failed'));
    await Future.delayed(const Duration(milliseconds: 80));
    expect(replies.any((r) => r.done && r.text.contains('ok')), isTrue);
  });

  test('realtime 配置更新后可从持久化恢复（token 只进安全存储）', () async {
    final c1 = ProviderContainer();
    addTearDown(c1.dispose);
    await c1.read(directRealtimeSettingsProvider.notifier).update(
          const DirectRealtimeConfig(
            enabled: true,
            endpoint: 'wss://x',
            appId: 'aid',
            token: 'secret',
            model: 'm',
            voiceBase: 'https://voice.example/v3',
            ttsModel: 'seed-tts',
          ),
        );
    expect(c1.read(directRealtimeSettingsProvider).configured, isTrue);

    final c2 = ProviderContainer();
    addTearDown(c2.dispose);
    await c2.read(directRealtimeSettingsProvider.notifier).load();
    final s2 = c2.read(directRealtimeSettingsProvider);
    expect(s2.enabled, isTrue);
    expect(s2.endpoint, 'wss://x');
    expect(s2.appId, 'aid');
    expect(s2.token, 'secret');
    expect(s2.model, 'm');
    expect(s2.voiceBase, 'https://voice.example/v3');
    expect(s2.ttsModel, 'seed-tts');
  });

  test('语音服务地址为空时回落到豆包语音根，而不是聊天接口', () {
    const config = DirectRealtimeConfig();
    expect(config.voiceBaseUrl, directVoiceBaseDefault);
    expect(config.voiceBaseUrl, contains('/volc/api/v3'));
  });
}
