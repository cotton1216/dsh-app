// 直连模式的实时通话会话：实现 [CallConversation]，可被语音通话页消费而不改引擎代码。
//
// 行为（满足 AC-7 / AC-8）：
//  - 若 realtime 已配置，先尝试 [directRealtimeTransportProvider].connect；
//    当前 stub 必失败 → 捕获后回落到「流式话轮」。
//  - 回落模式：把用户文本交给直连聊天（[directChatProvider]），把 assistant 的流式增量
//    映射为 [CallReply] 流（pending=false 时 done=true），实现不依赖引擎的流式话轮。
//  - 因此无论 realtime 是否就绪，send 都不会让通话页崩溃。
//
// 全双工音频（ASR/TTS 走 key 直连）的端到端联通由豆包接口合并后联调，本类先搭好骨架。

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../speech/call/voice_call.dart';
import '../speech/realtime/realtime_transport.dart';
import 'direct_chat.dart';
import 'direct_voice_settings.dart';

class DirectRealtimeConversation implements CallConversation {
  DirectRealtimeConversation(this._container);

  final ProviderContainer _container;
  final StreamController<CallReply> _replyCtrl = StreamController<CallReply>.broadcast();
  ProviderSubscription<List<DirectMessage>>? _chatSub;
  RealtimeTransport? _transport;

  /// 非 null 表示走了回落路径（用于 UI 提示 / 日志）。
  String? fallbackReason;

  @override
  Stream<CallReply> get replies => _replyCtrl.stream;

  @override
  bool get waiting => false;

  @override
  Future<bool> send(String text) async {
    final settings = _container.read(directRealtimeSettingsProvider);
    if (settings.configured) {
      try {
        _transport = _container.read(directRealtimeTransportProvider);
        await _transport!.connect(
          endpoint: settings.endpoint,
          appId: settings.appId,
          token: settings.token,
          model: settings.model,
        );
        // TODO(doubao-realtime): 真实全双工路径——sendAudio/sendText 桥接到 incomingAudio/incomingText → replies。
        // 当前 stub 的 connect 抛错，所以不会走到这里。
      } on Object catch (e) {
        fallbackReason = 'realtime connect failed: $e';
      }
    } else {
      fallbackReason = 'realtime not configured';
    }
    return _fallbackSend(text);
  }

  Future<bool> _fallbackSend(String text) async {
    _ensureChatListener();
    // 确保有活跃会话，让消息落库（与聊天页共享历史）。
    if (_container.read(directActiveConversationIdProvider) == null) {
      final conv = await _container.read(directConversationsProvider.notifier).create();
      _container.read(directActiveConversationIdProvider.notifier).set(conv.id);
    }
    await _container.read(directChatProvider.notifier).send(text);
    return true;
  }

  void _ensureChatListener() {
    _chatSub ??= _container.listen<List<DirectMessage>>(directChatProvider, (_, next) {
      final assistants = [for (final m in next) if (m.role == DirectRole.assistant) m];
      if (assistants.isEmpty) return;
      final last = assistants.last;
      _replyCtrl.add(CallReply(last.text, done: !last.pending));
    });
  }

  @override
  Future<void> interrupt() async {
    await _transport?.close();
    _transport = null;
    _container.read(directChatProvider.notifier).cancel();
  }

  @override
  void dispose() {
    _chatSub?.close();
    _chatSub = null;
    unawaited(_transport?.close());
    _transport = null;
    if (!_replyCtrl.isClosed) unawaited(_replyCtrl.close());
  }
}
