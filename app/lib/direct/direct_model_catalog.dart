// 直连模式的模型目录：直接请求用户配置供应商的 OpenAI 兼容 `/models`，
// 与 dev 里如意 IAM 的解析方式保持一致（`GET {base}/models`、`?type=voice`）。
// 不依赖 dsh 引擎，也不复用如意登录态。

import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

/// 供应商语音目录里的一项：`tts` 或 `asr`。
class DirectVoiceModel {
  const DirectVoiceModel({required this.id, required this.kind, this.name});

  final String id;
  final String kind;
  final String? name;
}

class DirectModelCatalogException implements Exception {
  const DirectModelCatalogException(this.statusCode, this.body);

  final int statusCode;
  final String body;

  @override
  String toString() => 'DirectModelCatalogException($statusCode)';
}

class DirectModelCatalog {
  DirectModelCatalog({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;
  static const _timeout = Duration(seconds: 20);

  /// `{baseUrl}/models`，[type] 非空时带上 `?type=`（如意网关用 `voice` 过滤语音模型）。
  Uri _modelsUri(String baseUrl, {String? type}) {
    final base = baseUrl.endsWith('/') ? baseUrl.substring(0, baseUrl.length - 1) : baseUrl;
    final uri = Uri.parse('$base/models');
    return type == null ? uri : uri.replace(queryParameters: {'type': type});
  }

  Future<Map<String, Object?>> _get(Uri uri, String apiKey) async {
    final response = await _client.get(
      uri,
      headers: {
        'Accept': 'application/json',
        if (apiKey.isNotEmpty) 'Authorization': 'Bearer $apiKey',
      },
    ).timeout(_timeout);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw DirectModelCatalogException(response.statusCode, response.body);
    }
    final decoded = jsonDecode(response.body);
    return decoded is Map<String, Object?> ? decoded : const {};
  }

  static List<Map<String, Object?>> _items(Map<String, Object?> root) {
    final data = root['data'];
    if (data is! List) return const [];
    return [for (final raw in data) if (raw is Map) Map<String, Object?>.from(raw)];
  }

  /// 文本 / 多模态聊天模型；带 `voice_type` 的语音模型不混进聊天列表。
  Future<List<String>> fetchChatModels({required String baseUrl, required String apiKey}) async {
    final root = await _get(_modelsUri(baseUrl.trim()), apiKey);
    final ids = <String>[];
    for (final item in _items(root)) {
      if (item['voice_type'] != null) continue;
      final id = item['id'];
      if (id is String && id.trim().isNotEmpty && !ids.contains(id.trim())) ids.add(id.trim());
    }
    return ids;
  }

  /// 语音模型：`voice_type` 为 `tts` / `asr` 的条目。
  Future<List<DirectVoiceModel>> fetchVoiceModels({required String baseUrl, required String apiKey}) async {
    final root = await _get(_modelsUri(baseUrl.trim(), type: 'voice'), apiKey);
    final models = <DirectVoiceModel>[];
    for (final item in _items(root)) {
      final id = item['id'];
      final kind = item['voice_type'] is String ? (item['voice_type'] as String).toLowerCase() : null;
      if (id is! String || id.trim().isEmpty || (kind != 'asr' && kind != 'tts')) continue;
      final name = item['name'];
      models.add(DirectVoiceModel(id: id.trim(), kind: kind!, name: name is String ? name : null));
    }
    return models;
  }
}

final directModelCatalogProvider = Provider<DirectModelCatalog>((ref) => DirectModelCatalog());
