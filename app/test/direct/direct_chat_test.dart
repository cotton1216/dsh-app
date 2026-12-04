import 'dart:typed_data';

import 'package:dsh_app/direct/direct_chat.dart';
import 'package:dsh_app/direct/direct_image_gen.dart';
import 'package:dsh_app/direct/direct_models.dart';
import 'package:dsh_app/direct/direct_storage.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

DirectProvider _provider({String imageModel = ''}) => DirectProvider(
      id: 'p1',
      displayName: 'Test',
      baseUrl: 'https://api.example.com/v1',
      apiKey: 'sk-test',
      protocol: DirectProtocol.openaiCompatible,
      models: const ['m1', 'm2'],
      imageModel: imageModel,
    );

class _FakeTransport implements DirectChatTransport {
  _FakeTransport(this._events, {this.throwError});
  final List<DirectChatEvent> _events;
  final Object? throwError;
  String? lastModel;
  int historyLen = -1;
  List<DirectMessage>? lastHistory;
  bool cancelled = false;

  @override
  Stream<DirectChatEvent> streamChat({required DirectProvider provider, required String model, required List<DirectMessage> history}) {
    lastModel = model;
    historyLen = history.length;
    lastHistory = history;
    if (throwError != null) {
      return Stream<Object>.error(throwError!).cast<DirectChatEvent>();
    }
    return Stream.fromIterable(_events);
  }

  @override
  void cancel() => cancelled = true;
}

class _FakeImageGenerator extends DirectImageGenerator {
  _FakeImageGenerator({this.throwError});
  final Object? throwError;
  String? lastPrompt;
  String? lastModel;

  @override
  Future<List<Uint8List>> generate({
    required DirectProvider provider,
    required String model,
    required String prompt,
    String? size,
    String? quality,
    int n = 1,
  }) async {
    lastPrompt = prompt;
    lastModel = model;
    if (throwError != null) throw throwError!;
    return [Uint8List.fromList(const [1, 2, 3])];
  }
}

List<DirectChatEvent> _texts(List<String> tokens) => [for (final t in tokens) DirectChatText(t)];

void main() {
  test('send 把 user 消息与流式 assistant 回复写入 state，完成后 pending=false', () async {
    final transport = _FakeTransport(_texts(const ['Hello', ' ', 'world']));
    final container = ProviderContainer(overrides: [
      directActiveProviderProvider.overrideWithValue(_provider()),
      directChatTransportProvider.overrideWithValue(transport),
    ]);
    addTearDown(container.dispose);

    await container.read(directChatProvider.notifier).send('hi');
    final msgs = container.read(directChatProvider);
    expect(msgs, hasLength(2));
    expect(msgs[0].role, DirectRole.user);
    expect(msgs[0].text, 'hi');
    expect(msgs[1].role, DirectRole.assistant);
    expect(msgs[1].text, 'Hello world');
    expect(msgs[1].pending, isFalse);
    expect(msgs[1].error, isNull);
  });

  test('发送时把当前这条用户消息也放进请求历史', () async {
    final transport = _FakeTransport(_texts(const ['ok']));
    final container = ProviderContainer(overrides: [
      directActiveProviderProvider.overrideWithValue(_provider()),
      directChatTransportProvider.overrideWithValue(transport),
    ]);
    addTearDown(container.dispose);
    await container.read(directChatProvider.notifier).send('latest question');
    expect(transport.historyLen, 1);
    expect(transport.lastHistory!.single.text, 'latest question');
    expect(transport.lastHistory!.single.role, DirectRole.user);
  });

  test('发送时把已有历史带给模型（多轮上下文），并使用当前选中的模型', () async {
    final transport = _FakeTransport(_texts(const ['again']));
    final container = ProviderContainer(overrides: [
      directActiveProviderProvider.overrideWithValue(_provider()),
      directChatTransportProvider.overrideWithValue(transport),
    ]);
    addTearDown(container.dispose);
    container.read(directSelectedModelProvider.notifier).set('m2');

    final notifier = container.read(directChatProvider.notifier);
    await notifier.send('first');
    await notifier.send('second');

    // 第二次发送时历史应含第一轮（user+assistant）+ 当前这条 user，model 应为选中的 m2。
    expect(transport.lastModel, 'm2');
    expect(transport.historyLen, 3); // first 的 user + assistant + second 的 user
    final msgs = container.read(directChatProvider);
    expect(msgs.length, 4);
  });

  test('未选模型时回退到供应商首个模型', () async {
    final transport = _FakeTransport(_texts(const ['x']));
    final container = ProviderContainer(overrides: [
      directActiveProviderProvider.overrideWithValue(_provider()),
      directChatTransportProvider.overrideWithValue(transport),
    ]);
    addTearDown(container.dispose);
    await container.read(directChatProvider.notifier).send('hi');
    expect(transport.lastModel, 'm1');
  });

  test('传输抛 HTTP 错误时 assistant 消息带 error 且不崩溃', () async {
    final transport = _FakeTransport(const [], throwError: DirectChatHttpException(401, 'unauthorized'));
    final container = ProviderContainer(overrides: [
      directActiveProviderProvider.overrideWithValue(_provider()),
      directChatTransportProvider.overrideWithValue(transport),
    ]);
    addTearDown(container.dispose);

    await container.read(directChatProvider.notifier).send('hi');
    final msgs = container.read(directChatProvider);
    expect(msgs, hasLength(2));
    expect(msgs[1].pending, isFalse);
    expect(msgs[1].error, isNotNull);
    expect(msgs[1].error, contains('401'));
  });

  test('无激活供应商时给出提示，不发起请求', () async {
    final transport = _FakeTransport(_texts(const ['x']));
    final container = ProviderContainer(overrides: [
      directActiveProviderProvider.overrideWithValue(null),
      directChatTransportProvider.overrideWithValue(transport),
    ]);
    addTearDown(container.dispose);

    await container.read(directChatProvider.notifier).send('hi');
    final msgs = container.read(directChatProvider);
    expect(msgs, hasLength(1));
    expect(msgs[0].role, DirectRole.assistant);
    expect(msgs[0].error, isNotNull);
    expect(transport.lastModel, isNull); // 未发起请求
  });

  test('cancel 把 pending 置 false 并调用 transport.cancel', () async {
    final transport = _FakeTransport(const []);
    final container = ProviderContainer(overrides: [
      directActiveProviderProvider.overrideWithValue(_provider()),
      directChatTransportProvider.overrideWithValue(transport),
    ]);
    addTearDown(container.dispose);

    final notifier = container.read(directChatProvider.notifier);
    final future = notifier.send('hi');
    notifier.cancel();
    await future;
    expect(transport.cancelled, isTrue);
    final msgs = container.read(directChatProvider);
    expect(msgs.last.pending, isFalse);
  });

  test('设置活跃会话后从 sqlite 恢复历史', () async {
    final store = DirectChatStore(sqlite3.openInMemory());
    final conv = store.createConversation();
    store.insertMessage(conv.id, DirectRole.user, 'old question');
    store.insertMessage(conv.id, DirectRole.assistant, 'old answer', images: const ['data:image/png;base64,AAA']);
    final container = ProviderContainer(overrides: [
      directActiveProviderProvider.overrideWithValue(_provider()),
      directChatTransportProvider.overrideWithValue(_FakeTransport(_texts(const ['x']))),
      directChatStoreProvider.overrideWith((ref) async => store),
    ]);
    addTearDown(container.dispose);

    container.read(directActiveConversationIdProvider.notifier).set(conv.id);
    container.read(directChatProvider); // 触发 build 与异步加载
    await Future.delayed(const Duration(milliseconds: 100));

    final msgs = container.read(directChatProvider);
    expect(msgs, hasLength(2));
    expect(msgs[0].text, 'old question');
    expect(msgs[1].text, 'old answer');
    expect(msgs[1].images, ['data:image/png;base64,AAA']);
  });

  test('send 把消息持久化到 sqlite，首条 user 消息成为会话标题', () async {
    final store = DirectChatStore(sqlite3.openInMemory());
    final transport = _FakeTransport(_texts(const ['Hello']));
    final container = ProviderContainer(overrides: [
      directActiveProviderProvider.overrideWithValue(_provider()),
      directChatTransportProvider.overrideWithValue(transport),
      directChatStoreProvider.overrideWith((ref) async => store),
    ]);
    addTearDown(container.dispose);

    final conv = await container.read(directConversationsProvider.notifier).create();
    container.read(directActiveConversationIdProvider.notifier).set(conv.id);
    container.read(directChatProvider);
    await Future.delayed(const Duration(milliseconds: 50));

    await container.read(directChatProvider.notifier).send('a long question text');
    final rows = store.listMessages(conv.id);
    expect(rows, hasLength(2));
    expect(rows[0].role, DirectRole.user);
    expect(rows[1].text, 'Hello');
    expect(store.listConversations().first.title, 'a long question text');
  });

  test('聊天模型直接返回图片时写入消息并持久化', () async {
    final store = DirectChatStore(sqlite3.openInMemory());
    final conv = store.createConversation();
    const image = 'data:image/png;base64,QUJD';
    final transport = _FakeTransport(const [DirectChatText('画好了'), DirectChatImage(image)]);
    final container = ProviderContainer(overrides: [
      directActiveProviderProvider.overrideWithValue(_provider()),
      directChatTransportProvider.overrideWithValue(transport),
      directChatStoreProvider.overrideWith((ref) async => store),
    ]);
    addTearDown(container.dispose);

    container.read(directActiveConversationIdProvider.notifier).set(conv.id);
    container.read(directChatProvider);
    await Future.delayed(const Duration(milliseconds: 50));

    await container.read(directChatProvider.notifier).send('draw a cat');
    final msgs = container.read(directChatProvider);
    expect(msgs.last.text, '画好了');
    expect(msgs.last.images, [image]);
    expect(msgs.last.pending, isFalse);

    final rows = store.listMessages(conv.id);
    expect(rows.last.images, [image]);
  });

  test('聊天模型输出 <image> 指令时由图像模型出图并剥掉标记', () async {
    final generator = _FakeImageGenerator();
    final transport = _FakeTransport(const [DirectChatText('给你画了<image prompt="a red cat" />')]);
    final container = ProviderContainer(overrides: [
      directActiveProviderProvider.overrideWithValue(_provider(imageModel: 'img-1')),
      directChatTransportProvider.overrideWithValue(transport),
      directImageGeneratorProvider.overrideWithValue(generator),
    ]);
    addTearDown(container.dispose);

    await container.read(directChatProvider.notifier).send('画只猫');
    final msg = container.read(directChatProvider).last;
    expect(generator.lastPrompt, 'a red cat');
    expect(generator.lastModel, 'img-1');
    expect(msg.text, '给你画了');
    expect(msg.images, hasLength(1));
    expect(msg.images.first, startsWith('data:image/png;base64,'));
    expect(msg.error, isNull);
    expect(msg.pending, isFalse);
  });

  test('当前模型就是图像模型时直接出图，不走聊天接口', () async {
    final generator = _FakeImageGenerator();
    final transport = _FakeTransport(_texts(const ['should not be used']));
    final container = ProviderContainer(overrides: [
      directActiveProviderProvider.overrideWithValue(_provider(imageModel: 'img-1')),
      directChatTransportProvider.overrideWithValue(transport),
      directImageGeneratorProvider.overrideWithValue(generator),
    ]);
    addTearDown(container.dispose);

    container.read(directSelectedModelProvider.notifier).set('img-1');
    await container.read(directChatProvider.notifier).send('a blue sky');
    final msg = container.read(directChatProvider).last;
    expect(transport.lastModel, isNull);
    expect(generator.lastPrompt, 'a blue sky');
    expect(msg.images, hasLength(1));
    expect(msg.pending, isFalse);
  });

  test('图像生成失败时消息带错误，不崩溃', () async {
    final generator = _FakeImageGenerator(throwError: DirectImageException(500, 'boom'));
    final container = ProviderContainer(overrides: [
      directActiveProviderProvider.overrideWithValue(_provider(imageModel: 'img-1')),
      directChatTransportProvider.overrideWithValue(_FakeTransport(const [])),
      directImageGeneratorProvider.overrideWithValue(generator),
    ]);
    addTearDown(container.dispose);

    container.read(directSelectedModelProvider.notifier).set('img-1');
    await container.read(directChatProvider.notifier).send('a cat');
    final msg = container.read(directChatProvider).last;
    expect(msg.error, contains('图像生成失败'));
    expect(msg.pending, isFalse);
  });
}
