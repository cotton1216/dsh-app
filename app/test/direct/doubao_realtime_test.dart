import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dsh_app/direct/doubao_realtime.dart';
import 'package:dsh_app/speech/realtime/realtime_transport.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late HttpServer server;
  late List<Map<String, dynamic>> frames;
  late HttpHeaders? headers;
  late Uri? requestUri;

  setUp(() async {
    frames = [];
    headers = null;
    requestUri = null;
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      headers = request.headers;
      requestUri = request.uri;
      final ws = await WebSocketTransformer.upgrade(request);
      ws.listen((dynamic frame) {
        if (frame is! String) return;
        final data = jsonDecode(frame) as Map<String, dynamic>;
        frames.add(data);
        if (data['type'] == 'session.create') {
          ws.add(jsonEncode({
            'type': 'session.created',
            'session': {'id': 's1'},
          }));
          ws.add(jsonEncode({
            'type': 'response.output_audio.delta',
            'delta': base64Encode([1, 2, 3, 4]),
          }));
          ws.add(jsonEncode({
            'type': 'response.output_text.delta',
            'text': '你好',
          }));
        }
      });
    });
  });

  tearDown(() async {
    await server.close(force: true);
  });

  String endpointOf() => 'ws://127.0.0.1:${server.port}/api/v3/duplex/realtime/dialogue';

  test('Bearer 鉴权：建立会话、收音频/文本、发音频与关闭', () async {
    final transport = DoubaoRealtimeTransport();
    final audio = <int>[];
    final texts = <String>[];
    final states = <RealtimeState>[];
    final subs = [
      transport.incomingAudio.listen(audio.addAll),
      transport.incomingText.listen(texts.add),
      transport.state.listen(states.add),
    ];

    await transport.connect(
      endpoint: endpointOf(),
      appId: '',
      token: 'k-1',
      model: '1.2.6.1',
    );

    expect(headers?.value('authorization'), 'Bearer k-1');
    expect(requestUri?.queryParameters['model'], '1.2.6.1');
    expect(frames.first['type'], 'session.create');
    expect((frames.first['session'] as Map)['model'], '1.2.6.1');
    await Future<void>.delayed(Duration.zero);
    expect(states, contains(RealtimeState.connected));

    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(audio, [1, 2, 3, 4]);
    expect(texts, ['你好']);

    transport.sendAudio(Uint8List.fromList([9, 8, 7]));
    await Future<void>.delayed(const Duration(milliseconds: 100));
    final append = frames.lastWhere((f) => f['type'] == 'input_audio_buffer.append');
    expect(base64Decode(append['audio'] as String), [9, 8, 7]);

    await transport.close();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(states, contains(RealtimeState.closed));
    for (final sub in subs) {
      await sub.cancel();
    }
  });

  test('火山官方鉴权：填 appId 时带 App Id / Access Key 头', () async {
    final transport = DoubaoRealtimeTransport();
    await transport.connect(
      endpoint: endpointOf(),
      appId: 'app-9',
      token: 'access-9',
      model: '',
    );
    expect(headers?.value('authorization'), isNull);
    expect(headers?.value('x-api-app-id'), 'app-9');
    expect(headers?.value('x-api-access-key'), 'access-9');
    expect(headers?.value('x-api-resource-id'), 'volc.speech.dialog');
    expect(headers?.value('x-api-app-key'), isNotNull);
    expect((frames.first['session'] as Map)['model'], DoubaoRealtimeTransport.defaultModel);
    await transport.close();
  });

  test('缺少凭据直接失败', () async {
    final transport = DoubaoRealtimeTransport();
    await expectLater(
      transport.connect(endpoint: endpointOf(), appId: '', token: '', model: ''),
      throwsA(isA<DoubaoRealtimeException>()),
    );
  });
}
