// 如意AI 语音输入：直连网关的火山实时 ASR，而不是 iOS 系统听写。
//
// 登录如意账号后，TTS 的 Key 和网关地址会写进「朗读」设置；这里复用同一份
// Key，把录好的 WAV 按网关协议（session.create / input_audio_buffer.append /
// session.close）送进 `seed-asr-realtime-2.0`，取定稿字幕。
//
// 仅在「朗读」的音源是如意（CompanionVoiceSource.ruyi）时启用；用户自己选了
// DeepSeek、OpenAI 或自定义识别时保持原样。

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../companion/companion_voice_source.dart';
import 'deepseek_speech.dart';
import 'speech_settings.dart';
import 'voice_cloud.dart';

/// 网关语音目录里的实时 ASR 模型。
const ruyiAsrModel = 'seed-asr-realtime-2.0';

/// 网关的火山语音根，与 TTS 自动配置一致。
const _ruyiVoiceBase = 'https://ai.thchengtay.com/aiserver/v1/volc/api/v3';

class RuyiRealtimeVoiceCloud implements VoiceCloud {
  RuyiRealtimeVoiceCloud({required this.key, String? base, this.model = ruyiAsrModel})
      : base = (base == null || base.trim().isEmpty) ? _ruyiVoiceBase : base.trim();

  final String key;
  final String base;
  final String model;

  @override
  int get maxSeconds => 300;

  Uri get _endpoint {
    final root = base.replaceFirst(RegExp(r'https?://'), '');
    final secure = base.startsWith('https://');
    final host = root.replaceAll(RegExp(r'/+$'), '');
    return Uri.parse('${secure ? 'wss' : 'ws'}://$host/speech-to-text/realtime?model=$model');
  }

  @override
  Future<String> transcribe(Uint8List wav) async {
    final pcm = _pcm(wav);
    if (pcm.isEmpty) throw const DeepSeekSpeechError(DeepSeekSpeechFailure.tooLarge, 'empty audio');
    final ws = await WebSocket.connect(_endpoint.toString(), headers: {
      'authorization': 'Bearer $key',
    }).timeout(const Duration(seconds: 12));
    final created = Completer<void>();
    final finished = Completer<String>();
    var partial = '';
    late StreamSubscription<dynamic> sub;
    sub = ws.listen(
      (dynamic frame) {
        if (frame is! String) return;
        final Object? decoded;
        try {
          decoded = jsonDecode(frame);
        } on FormatException {
          return;
        }
        if (decoded is! Map) return;
        final type = '${decoded['type']}';
        switch (type) {
          case 'session.created':
            if (!created.isCompleted) created.complete();
          case 'conversation.item.input_audio_transcription.partial':
            partial = '${decoded['transcript'] ?? ''}'.trim();
          case 'conversation.item.input_audio_transcription.completed':
            final text = '${decoded['transcript'] ?? ''}'.trim();
            if (!finished.isCompleted) finished.complete(text.isEmpty ? partial : text);
          case 'session.failed':
            final error = decoded['error'];
            final message = error is Map ? '${error['message'] ?? error}' : 'session failed';
            if (!finished.isCompleted) {
              finished.completeError(DeepSeekSpeechError(DeepSeekSpeechFailure.rejected, message));
            }
          case 'session.closed':
            if (!finished.isCompleted) finished.complete(partial);
        }
      },
      onError: (Object error, StackTrace stack) {
        if (!finished.isCompleted) {
          finished.completeError(DeepSeekSpeechError(DeepSeekSpeechFailure.network, '$error'));
        }
      },
      onDone: () {
        if (!finished.isCompleted) finished.complete(partial);
      },
      cancelOnError: false,
    );

    try {
      ws.add(jsonEncode({
        'type': 'session.create',
        'session': {
          'model': model,
          'audio': {
            'input': {
              'format': {'type': 'pcm', 'rate': 16000},
              'transcription': {'model': model, 'language': 'zh-CN'},
            },
          },
        },
      }));
      await created.future.timeout(const Duration(seconds: 12));

      // 100 ms 一帧。网关的 VAD 按送达节奏判断停顿：一次性灌入会在第一个词后
      // 误判语音结束，10 倍速也会切碎；4 倍速（25 ms 一帧）能拿到完整字幕。
      const frameBytes = 3200;
      for (var offset = 0; offset < pcm.length; offset += frameBytes) {
        final end = offset + frameBytes > pcm.length ? pcm.length : offset + frameBytes;
        ws.add(jsonEncode({
          'type': 'input_audio_buffer.append',
          'audio': base64Encode(pcm.sublist(offset, end)),
        }));
        await Future<void>.delayed(const Duration(milliseconds: 25));
      }
      ws.add(jsonEncode({'type': 'session.close'}));

      final text = await finished.future.timeout(const Duration(seconds: 20));
      return text;
    } on TimeoutException {
      throw const DeepSeekSpeechError(DeepSeekSpeechFailure.busy, 'timeout');
    } finally {
      await sub.cancel();
      await ws.close();
    }
  }

  /// WAV (16 kHz mono PCM16) 里的 `data` 块。
  Uint8List _pcm(Uint8List wav) {
    var offset = 12;
    while (offset + 8 <= wav.length) {
      final id = String.fromCharCodes(wav.sublist(offset, offset + 4));
      final size = ByteData.sublistView(wav, offset + 4, offset + 8).getUint32(0, Endian.little);
      final start = offset + 8;
      if (id == 'data') {
        final end = start + size > wav.length ? wav.length : start + size;
        return Uint8List.sublistView(wav, start, end);
      }
      offset = start + size + (size.isOdd ? 1 : 0);
    }
    return Uint8List(0);
  }
}

/// 如意语音识别；未配置如意音源时返回 null，让原来的识别方式接手。
final ruyiRealtimeAsrProvider = Provider<Future<VoiceCloud?> Function()>((ref) {
  return () async {
    try {
      final settings = await ref.read(speechVoiceSettingsProvider.notifier).ready();
      if (settings.source != CompanionVoiceSource.ruyi) return null;
      final key = settings.openaiKey.trim();
      if (key.isEmpty) return null;
      return RuyiRealtimeVoiceCloud(key: key, base: settings.openaiBase);
    } catch (_) {
      // 读不到设置或 Key 时退回原来的识别方式，不让通话直接失败。
      return null;
    }
  };
});
