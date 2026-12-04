// 直连模式的 TTS：模型名来自供应商的 `/models?type=voice`，但合成地址是
// 豆包（火山）语音服务根，而不是聊天接口：
//  - 如意网关 / 火山路由（seed-tts-2.0）：`{voiceBase}/tts/unidirectional`，
//    请求体是 `req_params`，`x-api-resource-id` 选资源；回复是一串 JSON，
//    `data` 里是 base64 PCM，拼起来交给原生音频通道播放。
//  - 其它 OpenAI 兼容服务：`{voiceBase}/audio/speech`，直接返回音频字节。
// 不读取任何引擎或如意账号的语音设置。

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import 'direct_voice_settings.dart' show directTtsVolcAppKey;

/// 豆包 TTS 2.0 的默认发音人（与 `seed-tts-2.0` 资源匹配）。
const directTtsVoiceDefault = 'zh_female_vv_uranus_bigtts';

/// 语音设置里没填模型时的兜底：豆包 TTS 2.0。
const directTtsModelDefault = 'seed-tts-2.0';

class DirectTtsException implements Exception {
  const DirectTtsException(this.statusCode, this.body);

  final int statusCode;
  final String body;

  /// 给用户看的一行原因。
  String get detail => body.trim().replaceAll('\n', ' ');

  @override
  String toString() => 'DirectTtsException($statusCode)';
}

class DirectTtsClient {
  DirectTtsClient({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;
  static const _timeout = Duration(seconds: 8);
  static const _successCodes = {0, 20000000};

  /// 合成 [text]，返回 24kHz、16-bit、单声道 PCM。
  /// [appId] 只在直连火山官方 TTS 时用（`openspeech.bytedance.com`）。
  Future<Uint8List> synthesize({
    required String baseUrl,
    required String apiKey,
    required String model,
    required String voice,
    required String text,
    String appId = '',
  }) async {
    final base = baseUrl.endsWith('/') ? baseUrl.substring(0, baseUrl.length - 1) : baseUrl;
    if (_isVolc(base, model)) return _volcTts(base, apiKey, appId, model, voice, text);
    return _openAi(base, apiKey, model, voice, text);
  }

  /// 火山 / 如意网关的 TTS 走它自己的资源路由，不认 `/audio/speech`。
  static bool _isVolc(String base, String model) => base.contains('/volc/api/v3') || model.startsWith('seed-tts');

  Future<Uint8List> _openAi(String base, String apiKey, String model, String voice, String text) async {
    final response = await _client
        .post(
          Uri.parse('$base/audio/speech'),
          headers: {'Content-Type': 'application/json', if (apiKey.isNotEmpty) 'Authorization': 'Bearer $apiKey'},
          body: jsonEncode({
            'model': model,
            if (voice.isNotEmpty) 'voice': voice,
            'input': text,
            'response_format': 'pcm',
          }),
        )
        .timeout(_timeout);
    _check(response);
    return response.bodyBytes;
  }

  Future<Uint8List> _volcTts(String base, String apiKey, String appId, String model, String voice, String text) async {
    // 直连火山官方走它自己的头（AppId + AccessKey）；走如意网关则用 Bearer Key。
    final official = base.contains('openspeech.bytedance.com');
    final response = await _client
        .post(
          Uri.parse('$base/tts/unidirectional'),
          headers: {
            'Content-Type': 'application/json',
            'Accept': '*/*',
            if (official) ...{
              'X-Api-App-Id': appId,
              'X-Api-Access-Key': apiKey,
              'X-Api-Resource-Id': model,
              'X-Api-App-Key': directTtsVolcAppKey,
              'X-Api-Connect-Id': '${DateTime.now().microsecondsSinceEpoch}',
            } else ...{
              'x-api-resource-id': model,
              if (apiKey.isNotEmpty) 'Authorization': 'Bearer $apiKey',
            },
          },
          body: jsonEncode({
            'req_params': {
              'text': text,
              'speaker': voice.trim().isEmpty ? directTtsVoiceDefault : voice,
              'audio_params': {'format': 'pcm', 'sample_rate': 24000},
            },
          }),
        )
        .timeout(_timeout);
    _check(response);
    final type = response.headers['content-type'] ?? '';
    if (type.startsWith('audio/')) return response.bodyBytes;

    final audio = BytesBuilder(copy: false);
    String? failure;
    for (final raw in _jsonObjects(utf8.decode(response.bodyBytes, allowMalformed: true))) {
      final Map<String, Object?> frame;
      try {
        final decoded = jsonDecode(raw);
        if (decoded is! Map) continue;
        frame = decoded.cast<String, Object?>();
      } on FormatException {
        continue;
      }
      final code = frame['code'];
      if (code is num && !_successCodes.contains(code)) {
        failure = '${frame['message'] ?? frame['error'] ?? code}';
        continue;
      }
      final data = frame['data'];
      if (data is String && data.trim().isNotEmpty) {
        try {
          audio.add(base64Decode(base64.normalize(data.replaceAll(RegExp(r'\s'), ''))));
        } on FormatException {
          // 坏帧丢掉，别把整段声音丢了。
        }
      }
    }
    if (failure != null) throw DirectTtsException(200, failure);
    final bytes = audio.takeBytes();
    if (bytes.isEmpty) throw const DirectTtsException(200, 'empty audio');
    return bytes;
  }

  void _check(http.Response response) {
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw DirectTtsException(response.statusCode, utf8.decode(response.bodyBytes, allowMalformed: true));
    }
  }

  /// 网关把多个 JSON 对象连在一起返回（中间可能没有换行）。
  Iterable<String> _jsonObjects(String text) sync* {
    var start = text.indexOf('{');
    while (start >= 0) {
      var depth = 0;
      var inString = false;
      var escaped = false;
      var end = -1;
      for (var i = start; i < text.length; i++) {
        final c = text.codeUnitAt(i);
        if (inString) {
          if (escaped) {
            escaped = false;
          } else if (c == 0x5C) {
            escaped = true;
          } else if (c == 0x22) {
            inString = false;
          }
        } else if (c == 0x22) {
          inString = true;
        } else if (c == 0x7B) {
          depth++;
        } else if (c == 0x7D) {
          depth--;
          if (depth == 0) {
            end = i + 1;
            break;
          }
        }
      }
      if (end < 0) return;
      yield text.substring(start, end);
      start = text.indexOf('{', end);
    }
  }
}

final directTtsClientProvider = Provider<DirectTtsClient>((ref) => DirectTtsClient());
