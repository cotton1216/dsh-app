import 'package:dsh_app/direct/direct_models.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
  });

  DirectProvider sample({String id = 'p1', String key = 'sk-secret', String imageModel = ''}) => DirectProvider(
        id: id,
        displayName: 'DeepSeek',
        baseUrl: 'https://api.deepseek.com',
        apiKey: key,
        protocol: DirectProtocol.openaiCompatible,
        models: const ['deepseek-chat', 'deepseek-reasoner'],
        imageModel: imageModel,
      );

  test('upsert 写入并自动激活，重启后从持久化恢复（含安全存储的 apiKey）', () async {
    final c1 = ProviderContainer();
    addTearDown(c1.dispose);

    await c1.read(directProvidersProvider.notifier).upsert(sample());
    final s1 = c1.read(directProvidersProvider);
    expect(s1.providers, hasLength(1));
    expect(s1.activeId, 'p1');
    expect(c1.read(directActiveProviderProvider)?.apiKey, 'sk-secret');
    expect(c1.read(directActiveProviderProvider)?.models, ['deepseek-chat', 'deepseek-reasoner']);

    // 新容器模拟 App 重启：数据应从 SharedPreferences + 安全存储恢复。
    final c2 = ProviderContainer();
    addTearDown(c2.dispose);
    await c2.read(directProvidersProvider.notifier).load();
    final s2 = c2.read(directProvidersProvider);
    expect(s2.providers, hasLength(1));
    expect(s2.providers.first.displayName, 'DeepSeek');
    expect(s2.providers.first.baseUrl, 'https://api.deepseek.com');
    expect(s2.providers.first.apiKey, 'sk-secret');
    expect(s2.activeId, 'p1');
  });

  test('apiKey 不落入 SharedPreferences 明文，只进安全存储', () async {
    final prefs = await SharedPreferences.getInstance();
    final c = ProviderContainer();
    addTearDown(c.dispose);

    await c.read(directProvidersProvider.notifier).upsert(sample(key: 'sk-abc-123'));

    final raw = prefs.getString('direct.providers.v1');
    expect(raw, isNotNull);
    expect(raw, isNot(contains('sk-abc-123')));

    final stored = await const FlutterSecureStorage().read(key: 'direct.apikey.p1');
    expect(stored, 'sk-abc-123');
  });

  test('update 按 id 覆盖，不改变激活；remove 清理并回退激活', () async {
    final c = ProviderContainer();
    addTearDown(c.dispose);
    await c.read(directProvidersProvider.notifier).upsert(sample(id: 'a'));
    await c.read(directProvidersProvider.notifier).upsert(sample(id: 'b'));
    // 首个添加的 a 仍是激活。
    expect(c.read(directProvidersProvider).activeId, 'a');

    // 覆盖 a 的名称与 key。
    await c.read(directProvidersProvider.notifier).upsert(sample(id: 'a').copyWith(displayName: 'Renamed', apiKey: 'sk-new'));
    final s = c.read(directProvidersProvider);
    expect(s.providers, hasLength(2));
    expect(s.providers.firstWhere((p) => p.id == 'a').displayName, 'Renamed');
    expect(s.activeId, 'a');

    // 删除激活的 a → 回退到 b。
    await c.read(directProvidersProvider.notifier).remove('a');
    final s2 = c.read(directProvidersProvider);
    expect(s2.providers, hasLength(1));
    expect(s2.activeId, 'b');
  });

  test('setActive 仅接受存在的 id', () async {
    final c = ProviderContainer();
    addTearDown(c.dispose);
    await c.read(directProvidersProvider.notifier).upsert(sample(id: 'a'));
    await c.read(directProvidersProvider.notifier).upsert(sample(id: 'b'));
    await c.read(directProvidersProvider.notifier).setActive('b');
    expect(c.read(directProvidersProvider).activeId, 'b');
    await c.read(directProvidersProvider.notifier).setActive('nonexistent');
    expect(c.read(directProvidersProvider).activeId, 'b'); // 不变
  });

  test('持久化损坏降级为空列表不崩溃', () async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('direct.providers.v1', 'not-json{');
    final c = ProviderContainer();
    addTearDown(c.dispose);
    await c.read(directProvidersProvider.notifier).load();
    expect(c.read(directProvidersProvider).providers, isEmpty);
  });

  test('图像模型随供应商持久化并可恢复', () async {
    final c1 = ProviderContainer();
    addTearDown(c1.dispose);
    await c1.read(directProvidersProvider.notifier).upsert(sample(imageModel: 'gpt-image-1'));

    final c2 = ProviderContainer();
    addTearDown(c2.dispose);
    await c2.read(directProvidersProvider.notifier).load();
    expect(c2.read(directActiveProviderProvider)?.imageModel, 'gpt-image-1');
  });
}
