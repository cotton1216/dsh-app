import 'dart:convert';
import 'dart:io';

/// 中继在 IAM OIDC 换票后签发的账号会话。
class OidcAccountSession {
  const OidcAccountSession({required this.token, required this.account});

  /// 中继自己的账号会话令牌，用来把本机注册成设备。
  final String token;

  /// 账号展示名（不是内部账号键 `iam:<sub>`）。
  final String account;
}

/// 换票失败。
///
/// [notConfigured]（HTTP 404）要单独区分：它表示中继根本没配 OIDC，
/// 而不是用户这次登录失败——提示语和后续动作都不一样。
class OidcExchangeException implements Exception {
  const OidcExchangeException(this.status, [this.code]);

  final int status;
  final String? code;

  bool get notConfigured => status == 404;

  @override
  String toString() => code == null ? 'HTTP $status' : '$code (HTTP $status)';
}

/// 把 IAM 的授权码交给中继，换成中继账号会话。
///
/// 手机全程不接触 `client_secret`：只发送一次性 code、PKCE verifier、
/// redirectUri 与 nonce，由中继完成 code→id_token 的交换与验签。
Future<OidcAccountSession> exchangeOidcCode({
  required String relayBase,
  required String code,
  required String codeVerifier,
  required String redirectUri,
  required String nonce,
  HttpClient? client,
}) async {
  final http = client ?? (HttpClient()..connectionTimeout = const Duration(seconds: 20));
  final owned = client == null;
  try {
    final base = relayBase.endsWith('/') ? relayBase.substring(0, relayBase.length - 1) : relayBase;
    final request = await http.postUrl(Uri.parse('$base/api/v1/auth/iam/oidc'));
    request.headers.contentType = ContentType.json;
    request.write(jsonEncode({
      'code': code,
      'codeVerifier': codeVerifier,
      'redirectUri': redirectUri,
      'nonce': nonce,
    }));
    final response = await request.close();
    final body = await response.transform(utf8.decoder).join();
    if (response.statusCode != 200) {
      throw OidcExchangeException(response.statusCode, _errorCode(body));
    }
    final decoded = jsonDecode(body);
    if (decoded is! Map || decoded['token'] is! String || decoded['account'] is! String) {
      throw const OidcExchangeException(200, 'INVALID_RESPONSE');
    }
    return OidcAccountSession(
      token: decoded['token'] as String,
      account: decoded['account'] as String,
    );
  } finally {
    if (owned) http.close(force: true);
  }
}

/// 中继错误是 `{error:{code,message}}`；只取 code，不把整段 JSON 塞进界面。
String? _errorCode(String body) {
  try {
    final decoded = jsonDecode(body);
    if (decoded is Map && decoded['error'] is Map) {
      final code = (decoded['error'] as Map)['code'];
      if (code is String && code.isNotEmpty) return code;
    }
  } catch (_) {
    // 非 JSON（例如被网关拦截）时只保留状态码。
  }
  return null;
}
