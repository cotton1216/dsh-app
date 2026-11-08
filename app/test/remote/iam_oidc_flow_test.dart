import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:dsh_app/links/app_links.dart';
import 'package:dsh_app/remote/relay/iam_oidc_flow.dart';
import 'package:dsh_app/state/app_info.dart';
import 'package:flutter_test/flutter_test.dart';

/// 手机侧的 OIDC 契约：授权地址、回跳校验、深链分流。真 IAM 的换票与验签
/// 由中继负责（apps/server/tests/iam-oidc.test.ts），这里只管 App 不越界。
void main() {
  IamOidcRequest fixed() => newIamOidcRequest(
        random: Random(7),
        startedAt: DateTime.utc(2026, 11, 8),
      );

  Uri callback(String query) => Uri.parse('$iamOidcRedirectUri?$query');

  test('授权地址与 IAM 文档逐字一致', () {
    final request = fixed();
    final uri = request.authorizeUri;

    expect(uri.scheme, 'https');
    expect(uri.host, 'ai.thchengtay.com');
    expect(uri.path, '/iam/api/oidc/authorize');
    expect(uri.queryParameters, {
      'response_type': 'code',
      'client_id': AppInfo.iamOidcClientId,
      'redirect_uri': iamOidcRedirectUri,
      'scope': 'openid profile email',
      'state': request.state,
      'nonce': request.nonce,
      'code_challenge': request.challenge,
      'code_challenge_method': 'S256',
    });
    // redirect_uri 逐字编码、scope 用 %20 而不是 +、不带任何额外 query。
    expect(uri.toString(), contains('redirect_uri=dshgo%3A%2F%2Fauth%2Fcallback'));
    expect(uri.toString(), contains('scope=openid%20profile%20email'));
    expect(uri.toString().contains('+'), isFalse);
    expect(AppInfo.iamOidcClientId, 'dsh-remote-mobile');
  });

  test('PKCE S256：challenge 是 verifier 的哈希，答案不出现在授权地址里', () {
    final request = fixed();
    final expected = base64UrlEncode(sha256.convert(utf8.encode(request.verifier)).bytes).replaceAll('=', '');
    expect(request.challenge, expected);
    expect(request.challenge.contains('='), isFalse);
    expect(request.authorizeUri.toString().contains(request.verifier), isFalse);
    expect(request.state, isNot(request.nonce));
  });

  test('成功回跳：state 对得上才给 code', () {
    final request = fixed();
    final parsed = parseIamCallback(
      callback('code=one-shot&state=${request.state}'),
      expectedState: request.state,
    );
    expect(parsed.kind, IamCallbackKind.code);
    expect(parsed.code, 'one-shot');
  });

  test('state 不匹配 / 缺失 / 别的链接一律中止，不给 code', () {
    final request = fixed();
    IamCallbackKind kindOf(Uri uri) => parseIamCallback(uri, expectedState: request.state).kind;

    expect(kindOf(callback('code=x&state=someone-else')), IamCallbackKind.invalid);
    expect(kindOf(callback('code=x')), IamCallbackKind.invalid);
    expect(kindOf(callback('state=${request.state}')), IamCallbackKind.invalid);
    expect(kindOf(Uri.parse('dshgo://open/settings')), IamCallbackKind.invalid);
    expect(kindOf(Uri.parse('https://ai.thchengtay.com/iam/api/oidc/authorize')), IamCallbackKind.invalid);
    expect(kindOf(callback('code=x&state=someone-else&error=access_denied')), IamCallbackKind.invalid);
  });

  test('access_denied 单独分类，界面据此提示「没有权限」', () {
    final request = fixed();
    final parsed = parseIamCallback(
      callback('error=access_denied&state=${request.state}&error_description=no%20role'),
      expectedState: request.state,
    );
    expect(parsed.kind, IamCallbackKind.accessDenied);
    expect(parsed.code, isNull);
    // 错误回跳即使没带 state 也只用于提示，不会被拿去换票。
    expect(
      parseIamCallback(callback('error=access_denied'), expectedState: request.state).kind,
      IamCallbackKind.accessDenied,
    );
  });

  test('其它错误回跳只带错误码，不发 code', () {
    final parsed = parseIamCallback(
      callback('error=server_error&error_description=try%20later'),
      expectedState: 'state',
    );
    expect(parsed.kind, IamCallbackKind.error);
    expect(parsed.error, 'server_error');
    expect(parsed.description, 'try later');
    expect(parsed.code, isNull);
  });

  test('flow：活跃请求收到回跳；没有活跃请求时留作中断提示', () async {
    final flow = IamOidcFlow();
    final request = flow.begin(fixed());

    expect(flow.deliver(Uri.parse('dshgo://open/settings')), isFalse);
    final next = flow.callbacks.first;
    expect(flow.deliver(callback('code=x&state=${request.state}')), isTrue);
    expect((await next).queryParameters['code'], 'x');

    flow.end(request);
    expect(flow.hasActive, isFalse);
    expect(flow.deliver(callback('error=access_denied')), isTrue);
    expect(flow.takeOrphan(), isNotNull);
    expect(flow.takeOrphan(), isNull);

    // 重新发起后旧的 orphan 清掉，新 state 生效。
    final again = flow.begin(fixed());
    expect(flow.takeOrphan(), isNull);
    expect(parseIamCallback(callback('code=y&state=${again.state}'), expectedState: again.state).code, 'y');
    flow.dispose();
  });

  test('LinkRouter 的 auth/callback 只吃 IAM 回跳，不吞分享码与页面链接', () async {
    final router = LinkRouter(Stream<Uri>.empty());
    final hits = <Uri>[];
    router.registerLinkHandler(iamOidcCallbackRoute, (uri) async {
      hits.add(uri);
      return true;
    });

    expect(await router.open(callback('code=abc&state=s')), isTrue);
    expect(hits.single.queryParameters['code'], 'abc');
    // 没有注册别的 handler：这些应该无人认领，而不是被 IAM 吃掉。
    expect(await router.open(Uri.parse('dshgo://share/profile?p=abc')), isFalse);
    expect(await router.open(Uri.parse('dshgo://open/settings')), isFalse);
    expect(hits, hasLength(1));
    router.dispose();
  });
}
