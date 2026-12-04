// 直连模式的豆包实时语音传输：JSON WebSocket + Base64 PCM（协议形态见
// mika 的 VolcRealtimeProtocol）。
//
// 鉴权两选一：
//  - 填了 appId：走火山官方头（X-Api-App-Id / X-Api-Access-Key / Resource-Id）；
//  - 不填 appId：把 token 当 Bearer key，走如意网关或自建代理。
//
// 只覆盖开会话、收发音频与文本；电话按键、工具调用不在直连范围内。

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../speech/realtime/realtime_transport.dart';

class DoubaoRealtimeException implements Exception {
  const DoubaoRealtimeException(this.message);

  final String message;

  @override
  String toString() => '实时语音：$message';
}

class DoubaoRealtimeTransport implements RealtimeTransport {
  static const defaultModel = '1.2.6.1';
  static const _defaultVoice = 'zh_female_vv_jupiter_bigtts';
  static const _resource = 'volc.speech.dialog';
  static const _legacyAppKey = 'PlgvMymc7f3tQnJ6';

  final _stateCtrl = StreamController<RealtimeState>.broadcast();
  final _audioCtrl = StreamController<Uint8List>.broadcast();
  final _textCtrl = StreamController<String>.broadcast();
  final _userCtrl = StreamController<String>.broadcast();
  final _doneCtrl = StreamController<void>.broadcast();
  final _fullTextCtrl = StreamController<String>.broadcast();

  WebSocket? _ws;
  StreamSubscription<dynamic>? _sub;
  bool _closed = false;

  /// 会话建好（session.created）之前不发音频：mika 也只在 ACTIVE 阶段
  /// 才允许 sendPcm16，早发的帧服务端会当协议错误或直接丢掉。
  bool _ready = false;

  /// 收到的事件类型（排障）：真机上看不清状态机时，靠它判断服务端回了什么。
  final List<String> _trace = [];
  String? _closeReason;

  @override
  String? get closeReason => _closeReason;

  @override
  Stream<RealtimeState> get state => _stateCtrl.stream;

  /// s16le、单声道、24 kHz。
  @override
  Stream<Uint8List> get incomingAudio => _audioCtrl.stream;

  @override
  Stream<String> get incomingText => _textCtrl.stream;

  @override
  Stream<String> get incomingUserText => _userCtrl.stream;

  @override
  Stream<void> get incomingTurnDone => _doneCtrl.stream;

  @override
  Stream<String> get incomingFullText => _fullTextCtrl.stream;

  @override
  String get eventTrace => _trace.join(',');

  @override
  Future<void> connect({
    required String endpoint,
    required String appId,
    required String token,
    required String model,
  }) async {
    final url = _endpoint(endpoint, model);
    if (url == null) throw const DoubaoRealtimeException('缺少接入点或凭据');
    final app = appId.trim();
    final key = token.trim();
    if (key.isEmpty) throw const DoubaoRealtimeException('缺少接入点或凭据');

    _stateCtrl.add(RealtimeState.connecting);
    final headers = <String, String>{};
    if (app.isEmpty) {
      headers['authorization'] = 'Bearer $key';
    } else {
      headers['X-Api-App-Id'] = app;
      headers['X-Api-Access-Key'] = key;
      headers['X-Api-Resource-Id'] = _resource;
      headers['X-Api-App-Key'] = _legacyAppKey;
      headers['X-Api-Request-Id'] = _eventId();
    }

    final created = Completer<void>();
    final WebSocket ws;
    try {
      ws = await WebSocket.connect(url.toString(), headers: headers).timeout(const Duration(seconds: 12));
    } on Object catch (e) {
      _stateCtrl.add(RealtimeState.error);
      throw DoubaoRealtimeException('连接失败：$e');
    }
    _ws = ws;
    _sub = ws.listen(
      (dynamic frame) => _onFrame(frame, created),
      onError: (Object error, StackTrace _) {
        debugPrint('[doubao-realtime] socket error: $error');
        _stateCtrl.add(RealtimeState.error);
        if (!created.isCompleted) created.completeError(DoubaoRealtimeException('连接中断：$error'));
      },
      onDone: () {
        final reason = ws.closeReason;
        if (reason != null && reason.isNotEmpty) _closeReason = reason;
        debugPrint('[doubao-realtime] socket done: code=${ws.closeCode} reason=$reason');
        _stateCtrl.add(RealtimeState.closed);
        if (!created.isCompleted) created.completeError(const DoubaoRealtimeException('连接已断开'));
      },
    );
    ws.add(jsonEncode({
      'type': 'session.create',
      'event_id': _eventId(),
      'session': {
        'model': model.trim().isEmpty ? defaultModel : model.trim(),
        'audio': {
          'input': {
            'format': {'type': 'pcm', 'rate': 16000},
          },
          'output': {
            'format': {'type': 'pcm_s16le', 'rate': 24000},
            'voice': _defaultVoice,
          },
        },
      },
    }));
    try {
      await created.future.timeout(const Duration(seconds: 15));
    } on Object catch (e) {
      await close();
      throw DoubaoRealtimeException('建立会话失败：$e');
    }
    _stateCtrl.add(RealtimeState.connected);
  }

  /// [endpoint] 可以是完整地址（可带 `?model=`），也可以只写主机。
  Uri? _endpoint(String raw, String model) {
    var text = raw.trim();
    if (text.isEmpty) return null;
    if (!text.startsWith('ws://') && !text.startsWith('wss://')) {
      text = 'wss://${text.replaceFirst(RegExp(r'^https?://'), '')}';
    }
    final uri = Uri.tryParse(text);
    if (uri == null) return null;
    if (uri.queryParameters.containsKey('model')) return uri;
    return uri.replace(queryParameters: {...uri.queryParameters, 'model': model.trim().isEmpty ? defaultModel : model.trim()});
  }

  void _onFrame(dynamic frame, Completer<void> created) {
    if (frame is! String) return;
    final Object? decoded;
    try {
      decoded = jsonDecode(frame);
    } on FormatException {
      return;
    }
    if (decoded is! Map) return;
    final type = decoded['type']?.toString() ?? '';
    if (type != 'response.output_audio.delta' &&
        type != 'response.output_text.delta' &&
        type != 'response.output_audio_transcript.delta' &&
        type != 'conversation.item.input_audio_transcription.delta') {
      debugPrint('[doubao-realtime] <- $type');
      if (_trace.length < 40) _trace.add(type);
    }
    switch (type) {
      case 'session.created':
        _ready = true;
        if (!created.isCompleted) created.complete();
      case 'response.output_audio.delta':
        final delta = decoded['delta'];
        if (delta is String) {
          try {
            final bytes = base64Decode(delta);
            if (bytes.isNotEmpty) _audioCtrl.add(bytes);
          } on FormatException {
            // 坏帧丢掉，不打断整通会话。
          }
        }
      // 一轮回答结束：回到"在听"，不必等本地计时器。
      // 真机上看到的响应只有 done、没有 delta：done 里带着整句 text，
      // 字幕必须靠它，否则一轮回答下来屏幕上一片空白。
      case 'response.output_text.done':
        final text = decoded['text'];
        if (text is String && text.isNotEmpty) _fullTextCtrl.add(text);
        _doneCtrl.add(null);
      case 'response.output_audio.done':
        _doneCtrl.add(null);
      case 'response.output_text.delta':
        final text = decoded['text'];
        if (text is String && text.isNotEmpty) _textCtrl.add(text);
      // 双工对话协议里，模型语音的文字走 transcript，而不是 output_text。
      case 'response.output_audio_transcript.delta':
        final text = decoded['delta'] ?? decoded['text'];
        if (text is String && text.isNotEmpty) _textCtrl.add(text);
      // 人这一句：协议里 delta 也是整句快照，直接替换，不做累加。
      case 'input_audio_buffer.speech_started':
        _userCtrl.add('');
      case 'conversation.item.input_audio_transcription.delta':
      case 'conversation.item.input_audio_transcription.completed':
        final text = _asrText(decoded);
        if (text != null && text.isNotEmpty) _userCtrl.add(text);
      case 'conversation.item.input_audio_transcription.failed':
        debugPrint('[doubao-realtime] user transcription failed');
      case 'error' || 'session.failed':
        final error = decoded['error'];
        final message = error is Map ? (error['message']?.toString() ?? error.toString()) : type;
        debugPrint('[doubao-realtime] $type: $message');
        _closeReason = message;
        final failure = DoubaoRealtimeException(message);
        _stateCtrl.addError(failure);
        if (!created.isCompleted) created.completeError(failure);
      case 'session.closed':
        debugPrint('[doubao-realtime] session.closed: $frame');
        unawaited(close());
    }
  }

  /// 识别结果的文本字段：协议在不同版本里用 text / delta / transcript / content。
  static String? _asrText(Map<dynamic, dynamic> frame) {
    for (final key in const ['text', 'delta', 'transcript', 'content']) {
      final value = frame[key];
      if (value is String && value.isNotEmpty) return value;
    }
    final item = frame['item'];
    if (item is Map) {
      final content = item['content'];
      if (content is List) {
        for (final part in content) {
          if (part is Map) {
            final text = part['text'];
            if (text is String && text.isNotEmpty) return text;
          }
        }
      }
    }
    return null;
  }

  /// 16 kHz、单声道、s16le 的 PCM 帧（建议 20 ms，即 640 字节）。
  @override
  void sendAudio(Uint8List frame) {
    if (frame.isEmpty || !_ready) return;
    _send({'type': 'input_audio_buffer.append', 'event_id': _eventId(), 'audio': base64Encode(frame)});
  }

  /// 静音/恢复：协议用 input_audio_mute.commit / input_audio_unmute.commit。
  @override
  void sendMute(bool muted) {
    _send({
      'type': muted ? 'input_audio_mute.commit' : 'input_audio_unmute.commit',
      'event_id': _eventId(),
    });
  }

  /// 把一段文字当作用户说的话（联调时用来触发问候）。
  @override
  void sendText(String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return;
    _send({'type': 'speech_text_buffer.commit', 'event_id': _eventId(), 'text': trimmed});
  }

  void _send(Map<String, Object?> frame) {
    final ws = _ws;
    if (ws == null || _closed) return;
    try {
      ws.add(jsonEncode(frame));
    } on Object {
      // 连接已断：状态流会另行通知。
    }
  }

  static String _eventId() =>
      'evt_${DateTime.now().microsecondsSinceEpoch}_${DateTime.now().hashCode.abs()}';

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _send({'type': 'session.close', 'event_id': _eventId()});
    final sub = _sub;
    _sub = null;
    await sub?.cancel();
    final ws = _ws;
    _ws = null;
    try {
      await ws?.close(WebSocketStatus.normalClosure);
    } on Object {
      // 已经断开。
    }
    _stateCtrl.add(RealtimeState.closed);
    _ready = false;
    await _stateCtrl.close();
    await _audioCtrl.close();
    await _textCtrl.close();
    await _userCtrl.close();
    await _doneCtrl.close();
    await _fullTextCtrl.close();
  }
}
