import 'dart:convert';

import 'package:dsh_app/direct/direct_model_catalog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  test('fetchChatModels 解析 data[].id、去重并排除语音模型', () async {
    late Uri seen;
    final catalog = DirectModelCatalog(
      client: MockClient((request) async {
        seen = request.url;
        return http.Response(
          jsonEncode({
            'data': [
              {'id': 'gpt-4o-mini'},
              {'id': 'gpt-4o'},
              {'id': 'gpt-4o-mini'},
              {'id': 'seed-tts-2.0', 'voice_type': 'tts'},
              {'name': 'no id'},
            ],
          }),
          200,
        );
      }),
    );

    final models = await catalog.fetchChatModels(baseUrl: 'https://api.example.com/v1/', apiKey: 'sk-test');
    expect(models, ['gpt-4o-mini', 'gpt-4o']);
    expect(seen.toString(), 'https://api.example.com/v1/models');
  });

  test('fetchVoiceModels 带 type=voice，只保留 tts / asr', () async {
    late Uri seen;
    final catalog = DirectModelCatalog(
      client: MockClient((request) async {
        seen = request.url;
        return http.Response(
          jsonEncode({
            'data': [
              {'id': 'seed-tts-2.0', 'voice_type': 'tts', 'name': 'TTS'},
              {'id': 'seed-asr-realtime-2.0', 'voice_type': 'asr'},
              {'id': 'gpt-4o-mini'},
              {'id': 'weird', 'voice_type': 'image'},
            ],
          }),
          200,
        );
      }),
    );

    final models = await catalog.fetchVoiceModels(baseUrl: 'https://api.example.com/v1', apiKey: 'sk-test');
    expect(seen.queryParameters['type'], 'voice');
    expect(models.map((m) => m.id), ['seed-tts-2.0', 'seed-asr-realtime-2.0']);
    expect(models.map((m) => m.kind), ['tts', 'asr']);
  });

  test('非 2xx 抛 DirectModelCatalogException', () async {
    final catalog = DirectModelCatalog(
      client: MockClient((request) async => http.Response('unauthorized', 401)),
    );
    expect(
      () => catalog.fetchChatModels(baseUrl: 'https://api.example.com/v1', apiKey: 'bad'),
      throwsA(isA<DirectModelCatalogException>().having((e) => e.statusCode, 'statusCode', 401)),
    );
  });

  test('data 缺失时返回空列表', () async {
    final catalog = DirectModelCatalog(
      client: MockClient((request) async => http.Response('{}', 200)),
    );
    expect(await catalog.fetchChatModels(baseUrl: 'https://api.example.com/v1', apiKey: 'sk'), isEmpty);
  });
}
