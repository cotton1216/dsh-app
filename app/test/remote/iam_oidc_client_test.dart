import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/remote/relay/iam_oidc_client.dart';
import 'package:flutter_test/flutter_test.dart';

/// 用本地 HTTP 服务器冒充中继，验证手机发出去的报文与对返回值的解析。
///
/// 真 IAM 的换票（code→id_token、验签）已经在服务端测过；这里只关心
/// App 这一侧：字段名对不对、404 与授权码无效是否被区分、异常返回是否被挡住。
void main() {
  HttpServer? server;

  tearDown(() async {
    await server?.close(force: true);
    server = null;
  });

  /// 起一个只回一次响应的服务器，并把收到的请求体交给调用方断言。
  Future<String> serve({
    required int status,
    required String body,
    required void Function(Uri uri, Map<String, Object?> json) onRequest,
  }) async {
    final started = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server = started;
    started.listen((request) async {
      final raw = await utf8.decoder.bind(request).join();
      onRequest(request.uri, jsonDecode(raw) as Map<String, Object?>);
      request.response
        ..statusCode = status
        ..headers.contentType = ContentType.json
        ..write(body);
      await request.response.close();
    });
    return 'http://127.0.0.1:${started.port}';
  }

  test('换票成功时发送 code / codeVerifier / redirectUri / nonce', () async {
    Uri? path;
    Map<String, Object?>? sent;
    final base = await serve(
      status: 200,
      body: jsonEncode({'token': 'relay-session', 'account': '许彬彬', 'expiresAt': 1}),
      onRequest: (uri, json) {
        path = uri;
        sent = json;
      },
    );

    final session = await exchangeOidcCode(
      relayBase: base,
      code: 'one-shot-code',
      codeVerifier: 'verifier-abc',
      redirectUri: 'http://127.0.0.1:8765/callback',
      nonce: 'nonce-xyz',
    );

    expect(path?.path, '/api/v1/auth/iam/oidc');
    expect(sent, {
      'code': 'one-shot-code',
      'codeVerifier': 'verifier-abc',
      'redirectUri': 'http://127.0.0.1:8765/callback',
      'nonce': 'nonce-xyz',
    });
    expect(session.token, 'relay-session');
    expect(session.account, '许彬彬');
  });

  test('末尾带斜杠的中继地址不会拼出双斜杠', () async {
    Uri? path;
    final base = await serve(
      status: 200,
      body: jsonEncode({'token': 't', 'account': 'a'}),
      onRequest: (uri, _) => path = uri,
    );

    await exchangeOidcCode(
      relayBase: '$base/',
      code: 'c',
      codeVerifier: 'v',
      redirectUri: 'http://127.0.0.1:8765/callback',
      nonce: 'n',
    );

    expect(path?.path, '/api/v1/auth/iam/oidc');
  });

  test('404 表示中继没配 OIDC，与服务端错误区分开', () async {
    final base = await serve(
      status: 404,
      body: jsonEncode({
        'error': {'code': 'METHOD_NOT_FOUND', 'message': 'METHOD_NOT_FOUND'},
      }),
      onRequest: (uri, json) {},
    );

    await expectLater(
      exchangeOidcCode(
        relayBase: base,
        code: 'c',
        codeVerifier: 'v',
        redirectUri: 'http://127.0.0.1:8765/callback',
        nonce: 'n',
      ),
      throwsA(isA<OidcExchangeException>()
          .having((e) => e.notConfigured, 'notConfigured', isTrue)
          .having((e) => e.status, 'status', 404)),
    );
  });

  test('授权码无效时带出中继的错误码', () async {
    final base = await serve(
      status: 401,
      body: jsonEncode({
        'error': {'code': 'AUTH_INVALID', 'message': 'AUTH_INVALID'},
      }),
      onRequest: (uri, json) {},
    );

    await expectLater(
      exchangeOidcCode(
        relayBase: base,
        code: 'expired',
        codeVerifier: 'v',
        redirectUri: 'http://127.0.0.1:8765/callback',
        nonce: 'n',
      ),
      throwsA(isA<OidcExchangeException>()
          .having((e) => e.notConfigured, 'notConfigured', isFalse)
          .having((e) => e.code, 'code', 'AUTH_INVALID')),
    );
  });

  test('200 但缺字段时按无效响应拒绝，不把空令牌当成功', () async {
    final base = await serve(
      status: 200,
      body: jsonEncode({'ok': true}),
      onRequest: (uri, json) {},
    );

    await expectLater(
      exchangeOidcCode(
        relayBase: base,
        code: 'c',
        codeVerifier: 'v',
        redirectUri: 'http://127.0.0.1:8765/callback',
        nonce: 'n',
      ),
      throwsA(isA<OidcExchangeException>().having((e) => e.code, 'code', 'INVALID_RESPONSE')),
    );
  });
}
