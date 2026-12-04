import 'dart:convert';

import 'package:dsh_app/direct/direct_tts.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  test('synthesize 直调 /audio/speech 并返回 PCM 字节', () async {
    late http.Request seen;
    final client = DirectTtsClient(
      client: MockClient((request) async {
        seen = request;
        return http.Response.bytes([1, 2, 3, 4], 200);
      }),
    );

    final bytes = await client.synthesize(
      baseUrl: 'https://api.example.com/v1/',
      apiKey: 'sk-test',
      model: 'tts-1',
      voice: 'zh_female_x',
      text: '你好',
    );

    expect(bytes, [1, 2, 3, 4]);
    expect(seen.url.toString(), 'https://api.example.com/v1/audio/speech');
    expect(seen.headers['Authorization'], 'Bearer sk-test');
    final body = jsonDecode(seen.body) as Map<String, Object?>;
    expect(body['model'], 'tts-1');
    expect(body['voice'], 'zh_female_x');
    expect(body['input'], '你好');
    expect(body['response_format'], 'pcm');
  });

  test('未填发音人时不发送 voice 字段', () async {
    late http.Request seen;
    final client = DirectTtsClient(
      client: MockClient((request) async {
        seen = request;
        return http.Response.bytes([9], 200);
      }),
    );
    await client.synthesize(baseUrl: 'https://api.example.com/v1', apiKey: '', model: 'm', voice: '', text: 'hi');
    final body = jsonDecode(seen.body) as Map<String, Object?>;
    expect(body.containsKey('voice'), isFalse);
    expect(seen.headers.containsKey('Authorization'), isFalse);
  });

  test('非 2xx 抛 DirectTtsException', () async {
    final client = DirectTtsClient(
      client: MockClient((request) async => http.Response('bad voice', 400)),
    );
    expect(
      () => client.synthesize(baseUrl: 'https://api.example.com/v1', apiKey: 'k', model: 'm', voice: 'v', text: 'hi'),
      throwsA(isA<DirectTtsException>().having((e) => e.statusCode, 'statusCode', 400)),
    );
  });

  test('豆包语音根走 /tts/unidirectional，拼 JSON 帧里的 PCM', () async {
    late http.Request seen;
    final frames = '{"code":0,"data":"${base64Encode([5, 6, 7])}"}'
        '{"code":0,"data":"${base64Encode([8, 9])}"}';
    final client = DirectTtsClient(
      client: MockClient((request) async {
        seen = request;
        return http.Response(frames, 200, headers: {'content-type': 'text/plain; charset=utf-8'});
      }),
    );

    final bytes = await client.synthesize(
      baseUrl: 'https://ai.example.com/aiserver/v1/volc/api/v3/',
      apiKey: 'k',
      model: 'seed-tts-2.0',
      voice: '',
      text: '你好',
    );

    expect(bytes, [5, 6, 7, 8, 9]);
    expect(seen.url.toString(), 'https://ai.example.com/aiserver/v1/volc/api/v3/tts/unidirectional');
    expect(seen.headers['x-api-resource-id'], 'seed-tts-2.0');
    final body = jsonDecode(seen.body) as Map<String, Object?>;
    final params = body['req_params'] as Map<String, Object?>;
    expect(params['text'], '你好');
    expect(params['speaker'], directTtsVoiceDefault);
    expect(params['audio_params'], {'format': 'pcm', 'sample_rate': 24000});
  });

  test('豆包语音返回错误帧时带出服务端原因', () async {
    final client = DirectTtsClient(
      client: MockClient((request) async => http.Response(
            '{"code":55000000,"message":"resource ID is mismatched with speaker related resource"}',
            200,
            headers: {'content-type': 'text/plain'},
          )),
    );
    expect(
      () => client.synthesize(
        baseUrl: 'https://ai.example.com/aiserver/v1/volc/api/v3',
        apiKey: 'k',
        model: 'seed-tts-2.0',
        voice: 'zh_female_vv_jupiter_bigtts',
        text: '你好',
      ),
      throwsA(
        isA<DirectTtsException>().having(
          (e) => e.detail,
          'detail',
          contains('mismatched'),
        ),
      ),
    );
  });
}
