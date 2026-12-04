// 直连生图：App 直接调用用户配置的 OpenAI 兼容 /images/generations，不经过 dsh 引擎。
// 注入 [http.Client] 便于单测；返回解码后的图像字节（b64_json 或 url）。

import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import 'direct_models.dart';

class DirectImageException implements Exception {
  DirectImageException(this.statusCode, this.body);
  final int statusCode;
  final String body;

  @override
  String toString() => 'DirectImageException($statusCode): ${body.length > 200 ? '${body.substring(0, 200)}…' : body}';
}

class DirectImageGenerator {
  DirectImageGenerator([http.Client? client]) : _client = client ?? http.Client();
  final http.Client _client;

  Future<List<Uint8List>> generate({
    required DirectProvider provider,
    required String model,
    required String prompt,
    String? size,
    String? quality,
    int n = 1,
  }) async {
    final base = provider.baseUrl.endsWith('/') ? provider.baseUrl.substring(0, provider.baseUrl.length - 1) : provider.baseUrl;
    final uri = Uri.parse('$base/images/generations');
    final body = <String, Object?>{
      'model': model,
      'prompt': prompt,
      'n': n,
    };
    if (size != null) body['size'] = size;
    if (quality != null) body['quality'] = quality;

    final resp = await _client.post(
      uri,
      headers: {'Authorization': 'Bearer ${provider.apiKey}', 'Content-Type': 'application/json'},
      body: jsonEncode(body),
    );
    if (resp.statusCode != 200) {
      throw DirectImageException(resp.statusCode, resp.body);
    }
    final json = jsonDecode(resp.body) as Map<String, Object?>;
    final data = json['data'];
    if (data is! List || data.isEmpty) {
      throw DirectImageException(resp.statusCode, 'response has no data');
    }
    final out = <Uint8List>[];
    for (final item in data) {
      if (item is! Map) continue;
      final b64 = item['b64_json'];
      if (b64 is String && b64.isNotEmpty) {
        out.add(base64Decode(b64));
        continue;
      }
      final url = item['url'];
      if (url is String && url.isNotEmpty) {
        final r = await _client.get(Uri.parse(url));
        if (r.statusCode == 200) out.add(r.bodyBytes);
      }
    }
    if (out.isEmpty) {
      throw DirectImageException(resp.statusCode, 'no image data in response');
    }
    return out;
  }
}

final directImageGeneratorProvider = Provider<DirectImageGenerator>((ref) => DirectImageGenerator());
