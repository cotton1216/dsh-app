// 授权码绑定：手机端不碰 IAM 凭据，用一次性码换取设备令牌。
// 这个用例锁定请求形状（路径/字段/大小写归一）与错误透传，
// 因为服务端 IAM 对企业账号禁用了口令登录，这条路径是唯一可行入口。
import 'dart:convert';
import 'dart:io';

import 'package:dsh_remote/dsh_remote.dart';
import 'package:test/test.dart';

class _CodeServer {
  _CodeServer(this._server) {
    _server.listen((request) async {
      lastPath = request.uri.path;
      lastBody = jsonDecode(await utf8.decoder.bind(request).join()) as Map<String, Object?>;
      request.response
        ..statusCode = status
        ..headers.contentType = ContentType.json
        ..write(jsonEncode(body));
      await request.response.close();
    });
  }

  final HttpServer _server;
  int status = 200;
  Map<String, Object?> body = {};
  String? lastPath;
  Map<String, Object?>? lastBody;

  Uri get url => Uri.parse('http://127.0.0.1:${_server.port}');
  Future<void> close() => _server.close(force: true);
}

const _tokens = {
  'accessToken': 'access-token-0123456789',
  'accessTokenExpiresAt': 1900000000000,
  'refreshToken': 'refresh-token-0123456789',
  'refreshTokenExpiresAt': 1900000000000,
};

void main() {
  late _CodeServer server;
  late RemoteServerApi api;

  setUp(() async {
    server = _CodeServer(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));
    api = RemoteServerApi(server.url);
  });

  tearDown(() async {
    api.close();
    await server.close();
  });

  test('用授权码注册设备：走 register-with-code，码统一转大写', () async {
    server.body = _tokens;
    final device = DeviceDescriptor(deviceId: 'a1b2c3d4-0000-4000-8000-000000000001', name: 'phone', role: 'client', platform: 'android', identityKey: '${'A' * 42}A', clientVersion: '1.0.8');

    final pair = await api.redeemRegistrationCode('ab12-cd34', device);

    expect(server.lastPath, '/api/v1/devices/register-with-code');
    expect(server.lastBody?['v'], 1);
    expect(server.lastBody?['code'], 'AB12-CD34', reason: '大小写不影响兑换');
    expect((server.lastBody?['device'] as Map)['role'], 'client');
    expect(pair.accessToken, _tokens['accessToken']);
  });

  test('码无效时把服务端错误码原样抛出（AUTH_INVALID）', () async {
    server.status = 401;
    server.body = {
      'error': {'code': 'AUTH_INVALID', 'message': 'AUTH_INVALID', 'requestId': 'r1', 'retryable': false},
    };
    final device = DeviceDescriptor(deviceId: 'a1b2c3d4-0000-4000-8000-000000000002', name: 'phone', role: 'client', platform: 'android', identityKey: '${'A' * 42}A', clientVersion: '1.0.8');

    await expectLater(
      api.redeemRegistrationCode('ZZZZ-ZZZZ', device),
      throwsA(isA<RemoteApiException>().having((e) => e.code, 'code', 'AUTH_INVALID')),
    );
  });
}
