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
      model: 'seed-tts-2.0',
      voice: 'zh_female_x',
      text: '你好',
    );

    expect(bytes, [1, 2, 3, 4]);
    expect(seen.url.toString(), 'https://api.example.com/v1/audio/speech');
    expect(seen.headers['Authorization'], 'Bearer sk-test');
    final body = jsonDecode(seen.body) as Map<String, Object?>;
    expect(body['model'], 'seed-tts-2.0');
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
}
