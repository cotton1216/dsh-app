// 直连聊天：App 直接调用用户配置的 OpenAI 兼容 /chat/completions（SSE 流式），
// 不经过任何 dsh 引擎。传输层抽象为 [DirectChatTransport]，便于单测注入 fake。
//
// 对话内生图：
//  1. 聊天模型直接返回图片（Gemini 等 content parts / OpenRouter images 字段）→ 原样展示；
//  2. 配置了图像模型时，聊天模型输出 <image prompt="…"/> 指令 → App 调 /images/generations 出图；
//  3. 直接把图像模型选为当前对话模型 → 每条用户消息作为绘图提示词，直接出图。
//
// 持久化：当 [directActiveConversationIdProvider] 非空时，消息会写入 [DirectChatStore]
// （独立 sqlite 库），切换会话时自动从库中恢复历史。活跃会话为空时退化为纯内存态，
// 单测与未建会话的临时场景都能正常工作。

import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import 'direct_image_gen.dart';
import 'direct_message.dart';
import 'direct_models.dart';
import 'direct_storage.dart';

export 'direct_message.dart' show DirectRole, DirectMessage, DirectConversation, DirectStoredMessage;
export 'direct_image_gen.dart' show DirectImageException;

/// 聊天流的事件：文本增量或一张已生成的图片（data URL / http(s) URL）。
sealed class DirectChatEvent {
  const DirectChatEvent();
}

final class DirectChatText extends DirectChatEvent {
  const DirectChatText(this.text);
  final String text;
}

final class DirectChatImage extends DirectChatEvent {
  const DirectChatImage(this.source);
  final String source;
}

/// 聊天传输抽象：把历史消息发给模型，产出文本 / 图片事件流。
abstract class DirectChatTransport {
  Stream<DirectChatEvent> streamChat({required DirectProvider provider, required String model, required List<DirectMessage> history});
  void cancel();
}

/// 让聊天模型在需要绘图时请求 App 调用图像模型，而不是编造图片链接。
const _directImageSystemPrompt =
    '你是支持在对话中绘图的助手。当用户要求画图、生成图片、设计海报等视觉内容时，'
    '不要编造图片链接，只输出一个标记：<image prompt="详细提示词（主体、风格、构图、光线）" />。'
    '系统会用图像模型生成图片并展示在对话中；其余对话正常回答。';

/// OpenAI 兼容实现（覆盖 DeepSeek / 豆包 / 硅基 / OneAPI / OpenRouter 等）。
class OpenAiDirectChatTransport implements DirectChatTransport {
  http.Client? _client;

  @override
  Stream<DirectChatEvent> streamChat({
    required DirectProvider provider,
    required String model,
    required List<DirectMessage> history,
  }) async* {
    final client = http.Client();
    _client = client;
    try {
      final base = provider.baseUrl.endsWith('/') ? provider.baseUrl.substring(0, provider.baseUrl.length - 1) : provider.baseUrl;
      final uri = Uri.parse('$base/chat/completions');
      final messages = <Map<String, String>>[
        if (provider.imageModel.isNotEmpty) {'role': 'system', 'content': _directImageSystemPrompt},
        ...history.where((m) => m.text.isNotEmpty).map((m) => {'role': m.role == DirectRole.user ? 'user' : 'assistant', 'content': m.text}),
      ];
      final request = http.Request('POST', uri)
        ..headers.addAll({
          'Authorization': 'Bearer ${provider.apiKey}',
          'Content-Type': 'application/json',
        })
        ..body = jsonEncode({'model': model, 'stream': true, 'messages': messages});
      final response = await client.send(request);
      if (response.statusCode != 200) {
        final body = await response.stream.bytesToString();
        throw DirectChatHttpException(response.statusCode, body);
      }
      final contentType = response.headers['content-type'] ?? '';
      if (!contentType.contains('text/event-stream')) {
        // 少数兼容层忽略 stream 参数，直接返回完整 JSON。
        final body = await response.stream.bytesToString();
        final json = jsonDecode(body);
        if (json is Map<String, Object?>) {
          for (final event in _eventsFromPayload(json)) {
            yield event;
          }
        }
        return;
      }
      await for (final raw in response.stream.transform(utf8.decoder).transform(const LineSplitter())) {
        if (!raw.startsWith('data: ')) continue;
        final data = raw.substring(6);
        if (data == '[DONE]') break;
        try {
          final json = jsonDecode(data);
          if (json is Map<String, Object?>) {
            for (final event in _eventsFromPayload(json)) {
              yield event;
            }
          }
        } on Object {
          // 忽略无法解析的中间帧。
        }
      }
    } finally {
      client.close();
      if (_client == client) _client = null;
    }
  }

  /// 从一帧响应里取 delta（流式）或 message（非流式）。
  Iterable<DirectChatEvent> _eventsFromPayload(Map<String, Object?> json) sync* {
    final choices = json['choices'];
    if (choices is! List || choices.isEmpty) return;
    final choice = choices.first;
    if (choice is! Map) return;
    final body = choice['delta'] ?? choice['message'];
    if (body is! Map) return;
    yield* _eventsFromBody(Map<String, Object?>.from(body));
  }

  Iterable<DirectChatEvent> _eventsFromBody(Map<String, Object?> body) sync* {
    final content = body['content'];
    if (content is String && content.isNotEmpty) {
      yield DirectChatText(content);
    } else if (content is List) {
      for (final part in content) {
        if (part is! Map) continue;
        if (part['type'] == 'text' && part['text'] is String) {
          final text = part['text'] as String;
          if (text.isNotEmpty) yield DirectChatText(text);
        }
        final source = _imageSource(part);
        if (source != null) yield DirectChatImage(source);
      }
    }
    // OpenRouter / xAI 等把图片放在 images 数组里。
    final images = body['images'];
    if (images is List) {
      for (final item in images) {
        final source = _imageSource(item);
        if (source != null) yield DirectChatImage(source);
      }
    }
    for (final key in const ['image_url', 'image']) {
      final source = _imageSource(body[key]);
      if (source != null) yield DirectChatImage(source);
    }
  }

  /// 兼容多种图片载荷：{type:image_url, image_url:{url}} / {url} / {b64_json} / 裸字符串。
  static String? _imageSource(Object? item) {
    if (item is String) return _validSource(item);
    if (item is! Map) return null;
    final nested = item['image_url'] ?? item['image'] ?? item['url'] ?? item['data'];
    if (nested is String) return _validSource(nested);
    if (nested is Map) {
      final url = nested['url'];
      if (url is String) return _validSource(url);
    }
    final b64 = item['b64_json'];
    if (b64 is String && b64.isNotEmpty) return 'data:image/png;base64,$b64';
    return null;
  }

  static String? _validSource(String value) {
    if (value.startsWith('data:image/') || value.startsWith('http://') || value.startsWith('https://')) return value;
    return null;
  }

  @override
  void cancel() => _client?.close();
}

class DirectChatHttpException implements Exception {
  DirectChatHttpException(this.statusCode, this.body);
  final int statusCode;
  final String body;

  @override
  String toString() => 'DirectChatHttpException($statusCode): ${body.length > 200 ? '${body.substring(0, 200)}…' : body}';
}

final directChatTransportProvider = Provider<DirectChatTransport>((ref) => OpenAiDirectChatTransport());

class _SelectedModelNotifier extends Notifier<String?> {
  @override
  String? build() => null;
  void set(String? model) => state = model;
}

/// 当前对话选择的模型（属于激活供应商的模型列表）；为 null 时用供应商首个模型。
final directSelectedModelProvider = NotifierProvider<_SelectedModelNotifier, String?>(_SelectedModelNotifier.new);

/// 会话列表：持久化于独立 sqlite，与引擎历史隔离。
class DirectConversationsNotifier extends Notifier<List<DirectConversation>> {
  final Completer<void> _ready = Completer<void>();

  @override
  List<DirectConversation> build() {
    _load();
    return const [];
  }

  Future<void> _load() async {
    try {
      final store = await ref.read(directChatStoreProvider.future);
      if (!ref.mounted) return;
      state = store.listConversations();
    } on Object {
      // 存储失败降级为空列表。
    } finally {
      if (!_ready.isCompleted) _ready.complete();
    }
  }

  Future<DirectConversation> create({String title = ''}) async {
    await _ready.future;
    final store = await ref.read(directChatStoreProvider.future);
    final conv = store.createConversation(title: title);
    state = [conv, ...state];
    return conv;
  }

  Future<void> rename(String id, String title) async {
    await _ready.future;
    final store = await ref.read(directChatStoreProvider.future);
    store.renameConversation(id, title);
    state = [for (final c in state) c.id == id ? c.copyWith(title: title) : c];
  }

  Future<void> remove(String id) async {
    await _ready.future;
    final store = await ref.read(directChatStoreProvider.future);
    store.deleteConversation(id);
    state = state.where((c) => c.id != id).toList();
  }

  /// 某会话有新消息后调用，按 updated_at 重排列表。
  Future<void> refresh() async {
    await _ready.future;
    final store = await ref.read(directChatStoreProvider.future);
    if (!ref.mounted) return;
    state = store.listConversations();
  }
}

final directConversationsProvider = NotifierProvider<DirectConversationsNotifier, List<DirectConversation>>(DirectConversationsNotifier.new);

class _ActiveConversationNotifier extends Notifier<String?> {
  @override
  String? build() => null;
  void set(String? id) => state = id;
}

/// 当前正在聊天的会话 id；为 null 时聊天退化为纯内存态（不读不写 sqlite）。
final directActiveConversationIdProvider = NotifierProvider<_ActiveConversationNotifier, String?>(_ActiveConversationNotifier.new);

/// 匹配模型请求 App 出图的标记，两种写法都支持：
/// `<image prompt="…" />` 与 `<image>…</image>`。
final _imageDirective = RegExp(r'''<image\s+prompt="([^"]+)"\s*/?>|<image>\s*([\s\S]*?)\s*</image>''', caseSensitive: false);

class DirectChatNotifier extends Notifier<List<DirectMessage>> {
  int _assistantSlot = -1;
  int? _assistantRowId;
  bool _sending = false;
  String? _conversationId;

  /// 每次发送 / 取消自增，用于丢弃已取消回合的迟到事件。
  int _seq = 0;

  @override
  List<DirectMessage> build() {
    final convId = ref.watch(directActiveConversationIdProvider);
    _conversationId = convId;
    _assistantSlot = -1;
    _assistantRowId = null;
    if (convId != null) _loadHistory(convId);
    return const [];
  }

  Future<void> _loadHistory(String convId) async {
    try {
      final store = await ref.read(directChatStoreProvider.future);
      if (!ref.mounted || _conversationId != convId) return;
      state = [for (final r in store.listMessages(convId)) r.toMessage()];
    } on Object {
      // 存储失败不影响内存聊天。
    }
  }

  Future<DirectChatStore?> _store() async {
    try {
      return await ref.read(directChatStoreProvider.future);
    } on Object {
      return null;
    }
  }

  bool get sending => _sending;

  ({DirectProvider provider, String model})? _target() {
    final provider = ref.read(directActiveProviderProvider);
    if (provider == null || provider.apiKey.isEmpty || provider.models.isEmpty) return null;
    final selected = ref.read(directSelectedModelProvider);
    final model = (selected != null && _modelsOf(provider).contains(selected)) ? selected : provider.models.first;
    return (provider: provider, model: model);
  }

  /// 对话可选模型 = 模型列表 + 可选的图像模型。
  static List<String> _modelsOf(DirectProvider provider) => [
        ...provider.models,
        if (provider.imageModel.isNotEmpty && !provider.models.contains(provider.imageModel)) provider.imageModel,
      ];

  static String _titleOf(String text) => text.length > 30 ? '${text.substring(0, 30)}…' : text;

  void _patch(int slot, DirectMessage Function(DirectMessage) update) {
    if (slot < 0 || slot >= state.length) return;
    state = [for (var i = 0; i < state.length; i++) i == slot ? update(state[i]) : state[i]];
  }

  Future<void> send(String text) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty || _sending) return;
    final target = _target();
    if (target == null) {
      state = [
        ...state,
        const DirectMessage(role: DirectRole.assistant, text: '', error: '请先在设置中配置模型供应商与 API Key。'),
      ];
      return;
    }
    _sending = true;
    final seq = ++_seq;

    // 先持久化 user 消息与 assistant 占位，再开始生成。
    final convId = _conversationId;
    final store = convId != null ? await _store() : null;
    if (store != null && convId != null) {
      if (store.listMessages(convId).isEmpty) store.renameConversation(convId, _titleOf(trimmed));
      store.insertMessage(convId, DirectRole.user, trimmed);
      _assistantRowId = store.insertMessage(convId, DirectRole.assistant, '');
      store.touchConversation(convId);
      unawaited(ref.read(directConversationsProvider.notifier).refresh());
    }

    // 本次请求的历史 = 已有对话 + 当前这条用户消息（模型必须看到刚发的问题）。
    final userMessage = DirectMessage(role: DirectRole.user, text: trimmed);
    final historySnapshot = [...state, userMessage];
    state = [
      ...state,
      userMessage,
      const DirectMessage(role: DirectRole.assistant, text: '', pending: true),
    ];
    _assistantSlot = state.length - 1;
    final slot = _assistantSlot;
    final rowId = _assistantRowId;

    try {
      if (target.provider.imageModel.isNotEmpty && target.model == target.provider.imageModel) {
        // 当前对话模型就是图像模型：直接把用户消息当作绘图提示词。
        await _generateImages(seq: seq, slot: slot, rowId: rowId, store: store, provider: target.provider, prompt: trimmed);
      } else {
        await _streamReply(seq: seq, slot: slot, rowId: rowId, store: store, provider: target.provider, model: target.model, history: historySnapshot);
      }
    } finally {
      if (_seq == seq) {
        _sending = false;
        _assistantSlot = -1;
        _assistantRowId = null;
      }
    }
  }

  Future<void> _streamReply({
    required int seq,
    required int slot,
    required int? rowId,
    required DirectChatStore? store,
    required DirectProvider provider,
    required String model,
    required List<DirectMessage> history,
  }) async {
    final transport = ref.read(directChatTransportProvider);
    final buffer = StringBuffer();
    try {
      await for (final event in transport.streamChat(provider: provider, model: model, history: history)) {
        if (_seq != seq) break;
        switch (event) {
          case DirectChatText(:final text):
            buffer.write(text);
            if (rowId != null && store != null) store.appendMessageText(rowId, text);
            _patch(slot, (m) => m.copyWith(text: '${m.text}$text'));
          case DirectChatImage(:final source):
            _patch(slot, (m) => m.copyWith(images: [...m.images, source]));
            if (rowId != null && store != null && slot < state.length) store.updateMessageImages(rowId, state[slot].images);
        }
      }
      if (_seq != seq) return;

      // 剥掉聊天模型输出的生图指令，并据此调用图像模型。
      final extracted = _extractDirectives(buffer.toString());
      if (extracted.text != buffer.toString()) {
        _patch(slot, (m) => m.copyWith(text: extracted.text));
        if (rowId != null && store != null) store.updateMessageText(rowId, extracted.text);
      }
      if (extracted.prompts.isNotEmpty && provider.imageModel.isNotEmpty) {
        _patch(slot, (m) => m.copyWith(pending: true));
        for (final prompt in extracted.prompts) {
          if (_seq != seq) return;
          await _generateImages(seq: seq, slot: slot, rowId: rowId, store: store, provider: provider, prompt: prompt);
        }
      }
      if (_seq != seq) return;
      if (rowId != null && store != null) store.finalizeMessage(rowId);
      _patch(slot, (m) => m.copyWith(pending: false, clearError: true));
    } on Object catch (error) {
      if (_seq != seq) return;
      final detail = error is DirectChatHttpException ? '请求失败（${error.statusCode}）' : '网络错误';
      if (rowId != null && store != null) store.finalizeMessage(rowId, error: detail);
      _patch(slot, (m) => m.copyWith(pending: false, error: detail));
    }
  }

  /// 调图像模型出图，把结果追加到 assistant 消息并落盘。
  Future<void> _generateImages({
    required int seq,
    required int slot,
    required int? rowId,
    required DirectChatStore? store,
    required DirectProvider provider,
    required String prompt,
  }) async {
    try {
      final images = await ref.read(directImageGeneratorProvider).generate(provider: provider, model: provider.imageModel, prompt: prompt);
      if (_seq != seq) return;
      final sources = [for (final bytes in images) 'data:image/png;base64,${base64Encode(bytes)}'];
      _patch(slot, (m) => m.copyWith(images: [...m.images, ...sources], pending: false, clearError: true));
      if (slot < 0 || slot >= state.length) return;
      if (rowId != null && store != null) {
        store.updateMessageImages(rowId, state[slot].images);
        store.finalizeMessage(rowId);
      }
    } on Object catch (error) {
      if (_seq != seq) return;
      final detail = error is DirectImageException ? '图像生成失败（${error.statusCode}）' : '图像生成失败：网络错误';
      if (rowId != null && store != null) store.finalizeMessage(rowId, error: detail);
      _patch(slot, (m) => m.copyWith(pending: false, error: detail));
    }
  }

  static ({String text, List<String> prompts}) _extractDirectives(String raw) {
    final prompts = <String>[];
    final text = raw.replaceAllMapped(_imageDirective, (match) {
      final prompt = (match.group(1) ?? match.group(2) ?? '').trim();
      if (prompt.isNotEmpty) prompts.add(prompt);
      return '';
    }).trim();
    return (text: text, prompts: prompts);
  }

  void cancel() {
    _seq++;
    ref.read(directChatTransportProvider).cancel();
    if (_assistantSlot >= 0 && _assistantSlot < state.length) {
      final current = state[_assistantSlot];
      state = [
        for (var i = 0; i < state.length; i++) i == _assistantSlot ? current.copyWith(pending: false) : state[i],
      ];
    }
    _sending = false;
    _assistantSlot = -1;
    _assistantRowId = null;
  }

  void clear() {
    cancel();
    state = const [];
  }
}

final directChatProvider = NotifierProvider<DirectChatNotifier, List<DirectMessage>>(DirectChatNotifier.new);
