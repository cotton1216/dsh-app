import 'dart:convert';

import 'package:dsh_app/direct/direct_image_gen.dart';
import 'package:dsh_app/direct/direct_models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

DirectProvider _provider() => const DirectProvider(
      id: 'p1',
      displayName: 'Test',
      baseUrl: 'https://api.example.com/v1',
      apiKey: 'sk-test',
      protocol: DirectProtocol.openaiCompatible,
      models: ['gpt-image-1'],
    );

void main() {
  test('b64_json 响应被解码为字节', () async {
    final bytes = <int>[1, 2, 3, 4, 5];
    final client = MockClient((req) async {
      expect(req.url.toString(), endsWith('/images/generations'));
      expect(req.headers['Authorization'], 'Bearer sk-test');
      final body = jsonDecode(req.body) as Map<String, Object?>;
      expect(body['model'], 'gpt-image-1');
      expect(body['prompt'], 'a cat');
      expect(body['size'], '1024x1024');
      return http.Response(jsonEncode({'data': [{'b64_json': base64Encode(bytes)}]}), 200);
    });
    final gen = DirectImageGenerator(client);
    final out = await gen.generate(provider: _provider(), model: 'gpt-image-1', prompt: 'a cat', size: '1024x1024');
    expect(out, hasLength(1));
    expect(out.first, bytes);
  });

  test('url 响应被下载为字节', () async {
    final client = MockClient((req) async {
      if (req.url.path.endsWith('/images/generations')) {
        return http.Response(jsonEncode({'data': [{'url': 'https://img.example.com/x.png'}]}), 200);
      }
      return http.Response.bytes([9, 8, 7], 200);
    });
    final out = await DirectImageGenerator(client).generate(provider: _provider(), model: 'm', prompt: 'x');
    expect(out.first, [9, 8, 7]);
  });

  test('非 200 抛 DirectImageException，不崩溃', () async {
    final client = MockClient((req) async => http.Response('unauthorized', 401));
    expect(
      DirectImageGenerator(client).generate(provider: _provider(), model: 'm', prompt: 'x'),
      throwsA(isA<DirectImageException>()),
    );
  });

  test('data 为空抛异常', () async {
    final client = MockClient((req) async => http.Response(jsonEncode({'data': []}), 200));
    expect(
      DirectImageGenerator(client).generate(provider: _provider(), model: 'm', prompt: 'x'),
      throwsA(isA<DirectImageException>()),
    );
  });
}
