// 手机端生成配对码：发码端点只认 Bearer（设备令牌或账号会话令牌）、没有请求体，
// 码绑定在发码人的账号下。锁定请求形状与响应校验，避免把码或 token 写进 body。
import 'dart:convert';
import 'dart:io';

import 'package:dsh_remote/dsh_remote.dart';
import 'package:test/test.dart';

class _IssuerServer {
  _IssuerServer(this._server) {
    _server.listen((request) async {
      lastPath = request.uri.path;
      lastMethod = request.method;
      lastAuthorization = request.headers.value(HttpHeaders.authorizationHeader);
      lastBody = await utf8.decoder.bind(request).join();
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
  String? lastMethod;
  String? lastAuthorization;
  String? lastBody;

  Uri get url => Uri.parse('http://127.0.0.1:${_server.port}');
  Future<void> close() => _server.close(force: true);
}

const _expiresAt = 1900000000000;
const _token = 'device-access-token-0123456789';

void main() {
  late _IssuerServer server;
  late RemoteServerApi api;

  setUp(() async {
    server = _IssuerServer(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));
    api = RemoteServerApi(server.url);
  });

  tearDown(() async {
    api.close();
    await server.close();
  });

  test('生成配对码：POST + Bearer 设备令牌、无请求体，解析码与过期时间', () async {
    server.body = {'code': 'ABCD-EFGH', 'expiresAt': _expiresAt};

    final code = await api.createRegistrationCode(_token);

    expect(server.lastMethod, 'POST');
    expect(server.lastPath, '/api/v1/account/registration-codes');
    expect(server.lastAuthorization, 'Bearer $_token');
    expect(server.lastBody, isEmpty, reason: '发码不需要任何请求体，账号由 token 决定');
    expect(code.code, 'ABCD-EFGH');
    expect(code.expiresAt, DateTime.fromMillisecondsSinceEpoch(_expiresAt));
  });

  test('设备未授权时把服务端错误码原样抛出', () async {
    server.status = 401;
    server.body = {
      'error': {'code': 'AUTH_REQUIRED', 'message': 'AUTH_REQUIRED', 'requestId': 'r1', 'retryable': false},
    };

    await expectLater(
      api.createRegistrationCode(_token),
      throwsA(isA<RemoteApiException>().having((e) => e.code, 'code', 'AUTH_REQUIRED')),
    );
  });

  test('响应不是合法的 XXXX-XXXX 码时拒绝，不把脏数据显示给用户', () async {
    for (final bad in <Map<String, Object?>>[
      {'code': 'not-a-code', 'expiresAt': _expiresAt},
      {'code': 'abcd-efgh', 'expiresAt': _expiresAt},
      {'code': 'ABCDEFGH', 'expiresAt': _expiresAt},
      {'code': 'ABCD-EFGH'},
      {'code': 'ABCD-EFGH', 'expiresAt': 0},
      {
        'code': 'ABCD-EFGH',
        'expiresAt': _expiresAt,
        'accountId': 'leaked',
      },
    ]) {
      server.body = bad;
      await expectLater(
        api.createRegistrationCode(_token),
        throwsA(isA<RemoteApiException>().having((e) => e.code, 'code', 'INVALID_MESSAGE')),
        reason: 'bad response: $bad',
      );
    }
  });
}
