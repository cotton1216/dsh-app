// 实时语音传输抽象（直连模式）。
//
// 真实豆包 Realtime 接口由另一工作树对接，本文件只定义窄接口与一个 stub：
// stub 的 connect() 抛出 UnimplementedError，使 [DirectRealtimeConversation]
// 能捕获并回落到「流式话轮」（key 直连 ASR/TTS + 直连聊天），保证通话页不崩溃。
// 豆包适配完成后，把 [directRealtimeTransportProvider] 的实现替换为真正的适配即可，
// 通话页与回落逻辑无需改动。
//
// TODO(doubao-realtime): 接入豆包 Realtime（火山方舟）——确认协议形态（WebSocket / WebRTC）
// 与鉴权后，实现 DoubaoRealtimeTransport，在 directRealtimeTransportProvider 中按需返回。

import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

enum RealtimeState { disconnected, connecting, connected, error, closed }

/// 全双工实时语音传输：发音频帧、收音频帧与文本事件、状态流。
abstract class RealtimeTransport {
  Stream<RealtimeState> get state;
  Stream<Uint8List> get incomingAudio;

  /// 模型这一轮说的话（逐段增量，用于打字机字幕）。
  Stream<String> get incomingText;

  /// 人这一句的识别结果：每次是**整句快照**（协议里的 delta 也是快照，
  /// 见 mika VolcRealtimeClient 对 USER_DELTA 的注释），空串表示开始新的一句。
  Stream<String> get incomingUserText;

  /// 一轮回答的完整文本（output_text.done 里带的整句）：有的会话不发
  /// delta，只发 done，字幕只能靠它。
  Stream<String> get incomingFullText => const Stream<String>.empty();

  /// 服务端这一轮回答说完了（output_text.done / output_audio.done）。
  Stream<void> get incomingTurnDone => const Stream<void>.empty();

  /// 最近收到的事件类型轨迹（排障用，只留最后几十条）。
  String get eventTrace => '';

  Future<void> connect({
    required String endpoint,
    required String appId,
    required String token,
    required String model,
  });

  void sendAudio(Uint8List frame);
  void sendText(String text);

  /// 告诉服务端麦克风被静音/恢复：只停发帧会让服务端按 VAD 判停去回答，
  /// 静音反而触发一轮回复。
  void sendMute(bool muted) {}
  Future<void> close();

  /// 服务端给出的断开原因（如有），用于重连失败时说明情况。
  String? get closeReason => null;
}

/// 占位实现：connect 直接抛出，触发回落；音频/文本流为空。
class StubRealtimeTransport implements RealtimeTransport {
  final _stateCtrl = StreamController<RealtimeState>.broadcast();
  final _audioCtrl = StreamController<Uint8List>.broadcast();
  final _textCtrl = StreamController<String>.broadcast();

  @override
  Stream<RealtimeState> get state => _stateCtrl.stream;
  @override
  Stream<Uint8List> get incomingAudio => _audioCtrl.stream;
  @override
  Stream<String> get incomingText => _textCtrl.stream;

  @override
  Stream<String> get incomingUserText => const Stream<String>.empty();

  @override
  Stream<void> get incomingTurnDone => const Stream<void>.empty();

  @override
  Stream<String> get incomingFullText => const Stream<String>.empty();

  @override
  String get eventTrace => '';

  @override
  String? get closeReason => null;

  @override
  Future<void> connect({required String endpoint, required String appId, required String token, required String model}) async {
    // TODO(doubao-realtime): 真正建立连接。当前 stub 始终失败，驱动回落路径。
    _stateCtrl.add(RealtimeState.connecting);
    await Future<void>.delayed(const Duration(milliseconds: 10));
    _stateCtrl.addError(UnimplementedError('doubao realtime adapter not integrated yet'));
    _stateCtrl.add(RealtimeState.error);
    throw UnimplementedError('doubao realtime adapter not integrated yet');
  }

  @override
  void sendAudio(Uint8List frame) {}
  @override
  void sendText(String text) {}

  @override
  void sendMute(bool muted) {}

  @override
  Future<void> close() async {
    await _stateCtrl.close();
    await _audioCtrl.close();
    await _textCtrl.close();
  }
}

/// 传输实例：默认返回 stub，可被测试 / 未来适配 override。
final directRealtimeTransportProvider = Provider<RealtimeTransport>((ref) => StubRealtimeTransport());
