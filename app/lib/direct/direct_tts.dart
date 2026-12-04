// 直连模式的 TTS：直调用户配置供应商的 OpenAI 兼容 `/audio/speech`
// （如意网关 / OpenAI / 豆包等同一形态），拿回 24kHz PCM16 交给原生音频通道播放。
// 不读取任何引擎或如意账号的语音设置。

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

class DirectTtsException implements Exception {
  const DirectTtsException(this.statusCode, this.body);

  final int statusCode;
  final String body;

  @override
  String toString() => 'DirectTtsException($statusCode)';
}

class DirectTtsClient {
  DirectTtsClient({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;
  static const _timeout = Duration(seconds: 30);

  /// 合成 [text]，返回 24kHz、16-bit、单声道 PCM。
  Future<Uint8List> synthesize({
    required String baseUrl,
    required String apiKey,
    required String model,
    required String voice,
    required String text,
  }) async {
    final base = baseUrl.endsWith('/') ? baseUrl.substring(0, baseUrl.length - 1) : baseUrl;
    final response = await _client.post(
      Uri.parse('$base/audio/speech'),
      headers: {
        'Content-Type': 'application/json',
        if (apiKey.isNotEmpty) 'Authorization': 'Bearer $apiKey',
      },
      body: jsonEncode({
        'model': model,
        if (voice.isNotEmpty) 'voice': voice,
        'input': text,
        'response_format': 'pcm',
      }),
    ).timeout(_timeout);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw DirectTtsException(response.statusCode, utf8.decode(response.bodyBytes, allowMalformed: true));
    }
    return response.bodyBytes;
  }
}

final directTtsClientProvider = Provider<DirectTtsClient>((ref) => DirectTtsClient());
