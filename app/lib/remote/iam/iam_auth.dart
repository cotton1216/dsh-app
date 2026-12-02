// 如意账号登录（IAM OIDC）→ AI-Server 换票 → 账号的推理 Key 与模型列表。
//
// 浏览器完成 OIDC，回调 `dshgo://auth/callback`，App 自己用 PKCE 换 IAM
// 访问令牌；再申请 `xingqiao` 资源票，到 AI-Server 换账号会话，读 active
// Key 和该 Key 能用的模型。整条链路与 Mika 桌面端一致，只是客户端与回调
// 用 DSH Go 自己的 IAM 登记（`dsh-remote-mobile` / `dshgo://auth/callback`）。

import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart' as crypto;
import 'package:http/http.dart' as http;

/// 站点根；IAM 与 AI-Server 都在它下面。
const iamSiteOrigin = 'https://ai.thchengtay.com';
const iamOrigin = '$iamSiteOrigin/iam';
const aiServerOrigin = '$iamSiteOrigin/aiserver';

/// IAM 为 DSH Go 登记的公开客户端与回调。
const iamClientId = 'dsh-remote-mobile';
const iamRedirectUri = 'dshgo://auth/callback';
const iamCallbackScheme = 'dshgo';
const iamCallbackHost = 'auth';
const iamCallbackPath = '/callback';

/// 换到的 Key 调用的 OpenAI 兼容接口根。
const iamApiBase = '$aiServerOrigin/v1';

/// 资源票的 audience / scope。桌面端用的是同一份 `xingqiao` 资源。
const iamResourceAudience = 'xingqiao';
const iamResourceScopes = ['xingqiao.desktop.connect', 'xingqiao.mobile.connect'];

enum IamAuthError {
  /// 网络不可达、超时。
  network,

  /// 浏览器没有带回授权码（取消，或回调被系统吞掉）。
  cancelled,

  /// IAM / AI-Server 明确拒绝。
  rejected,

  /// AI-Server 要求二次验证。
  twoFactor,

  /// 账号下没有 active 的推理 Key。
  noKey,

  /// Key 能换到，但模型列表为空。
  noModels,
}

class IamAuthException implements Exception {
  const IamAuthException(this.error, [this.detail = '']);

  final IamAuthError error;
  final String detail;

  @override
  String toString() => 'IamAuthException(${error.name}${detail.isEmpty ? '' : ': $detail'})';
}

class IamModel {
  const IamModel({required this.id, this.name, this.contextWindow, this.maxTokens, this.input});

  final String id;
  final String? name;
  final int? contextWindow;
  final int? maxTokens;

  /// `text` / `image`；null 表示接口没说。
  final List<String>? input;
}

class IamAccount {
  const IamAccount({required this.id, this.name, this.email});

  final String id;
  final String? name;
  final String? email;

  String get label {
    for (final candidate in [name, email]) {
      if (candidate != null && candidate.trim().isNotEmpty) return candidate.trim();
    }
    return id;
  }
}

class IamKey {
  const IamKey({required this.id, required this.value, this.name});

  final String id;
  final String value;
  final String? name;
}

class IamSignIn {
  const IamSignIn({required this.account, required this.key, required this.models});

  final IamAccount account;
  final IamKey key;
  final List<IamModel> models;
}

class IamAttempt {
  IamAttempt({required this.state, required this.verifier, required this.redirectUri});

  final String state;
  final String verifier;
  final String redirectUri;

  String get challenge => _b64url(crypto.sha256.convert(utf8.encode(verifier)).bytes);
}

String _b64url(List<int> bytes) =>
    base64Url.encode(bytes).replaceAll('+', '-').replaceAll('/', '_').replaceAll('=', '');

String _random(int bytes) {
  final random = Random.secure();
  return _b64url(List<int>.generate(bytes, (_) => random.nextInt(256)));
}

/// 一次登录的浏览器授权地址与 PKCE 随机值。
IamAttempt newIamAttempt() =>
    IamAttempt(state: _random(32), verifier: _random(64), redirectUri: iamRedirectUri);

Uri iamAuthorizeUri(IamAttempt attempt) => Uri.parse('$iamOrigin/api/oidc/authorize').replace(
  queryParameters: {
    'client_id': iamClientId,
    'response_type': 'code',
    'prompt': 'login',
    'scope': 'openid resource_access',
    'redirect_uri': attempt.redirectUri,
    'state': attempt.state,
    'code_challenge': attempt.challenge,
    'code_challenge_method': 'S256',
  },
);

class IamAuth {
  IamAuth({http.Client? client, this.iamBase = iamOrigin, this.aiServerBase = aiServerOrigin})
    : _client = client ?? http.Client(),
      _ownsClient = client == null;

  static const _timeout = Duration(seconds: 30);

  final http.Client _client;
  final bool _ownsClient;
  final String iamBase;
  final String aiServerBase;

  void close() {
    if (_ownsClient) _client.close();
  }

  /// 浏览器回调 → 完整登录产物。码只兑换一次，失败后只能重新发起。
  Future<IamSignIn> finish(Uri callback, IamAttempt attempt) async {
    final params = callback.queryParameters;
    if (params['error'] case final error? when error.isNotEmpty) {
      throw IamAuthException(
        error == 'access_denied' ? IamAuthError.cancelled : IamAuthError.rejected,
        error,
      );
    }
    if (params['state'] != attempt.state) throw const IamAuthException(IamAuthError.rejected, 'state');
    final code = params['code'];
    if (code == null || code.isEmpty) throw const IamAuthException(IamAuthError.cancelled, 'no_code');

    final iamToken = await _exchangeCode(code, attempt);
    final assertion = await _resourceToken(iamToken);
    final exchanged = await _exchangeAiServer(assertion);
    final key = await _activeKey(exchanged.account, exchanged.token);
    final models = await _models(key);
    if (models.isEmpty) throw const IamAuthException(IamAuthError.noModels);
    return IamSignIn(account: exchanged.account, key: key, models: models);
  }

  Future<String> _exchangeCode(String code, IamAttempt attempt) async {
    final response = await _send(
      () => _client.post(
        Uri.parse('$iamBase/api/oidc/token'),
        headers: const {'Accept': 'application/json'},
        body: {
          'grant_type': 'authorization_code',
          'client_id': iamClientId,
          'code': code,
          'code_verifier': attempt.verifier,
          'redirect_uri': attempt.redirectUri,
        },
      ),
    );
    final json = _json(response);
    final token = _string(json?['access_token']);
    if (token == null || token.isEmpty) throw const IamAuthException(IamAuthError.rejected, 'no_iam_token');
    return token;
  }

  Future<String> _resourceToken(String iamToken) async {
    IamAuthException? last;
    for (final scope in iamResourceScopes) {
      try {
        final response = await _send(
          () => _client.post(
            Uri.parse('$iamBase/api/oidc/resource-token'),
            headers: {'Accept': 'application/json', 'Authorization': 'Bearer $iamToken'},
            body: jsonEncode({'audience': iamResourceAudience, 'scope': scope}),
          ),
        );
        final token = _string(_json(response)?['access_token']);
        if (token == null || token.isEmpty) throw const IamAuthException(IamAuthError.rejected, 'no_resource_token');
        return token;
      } on IamAuthException catch (error) {
        // 400 invalid_scope：换下一个可用 scope；其它错误直接抛。
        if (error.detail != 'http_400') rethrow;
        last = error;
      }
    }
    throw last ?? const IamAuthException(IamAuthError.rejected, 'resource_scope');
  }

  Future<({IamAccount account, String token})> _exchangeAiServer(String assertion) async {
    final response = await _send(
      () => _client.post(
        Uri.parse('$aiServerBase/api/v1/auth/desktop/iam-exchange'),
        headers: {'Accept': 'application/json', 'Authorization': 'Bearer $assertion'},
        body: '{}',
      ),
    );
    final root = _json(response);
    if (root == null || root['code'] != 0) throw const IamAuthException(IamAuthError.rejected, 'exchange');
    final data = root['data'];
    if (data is! Map) throw const IamAuthException(IamAuthError.rejected, 'exchange_body');
    if (data['requires_2fa'] == true) throw const IamAuthException(IamAuthError.twoFactor);
    final token = _string(data['access_token']);
    if (token == null || token.isEmpty) throw const IamAuthException(IamAuthError.rejected, 'no_ai_token');
    final user = data['user'];
    final userMap = user is Map ? user : const <String, Object?>{};
    final id = _string(userMap['id']) ?? _string(userMap['user_id']) ?? _string(data['user_id']);
    if (id == null || id.isEmpty) throw const IamAuthException(IamAuthError.rejected, 'no_user');
    return (
      account: IamAccount(
        id: id,
        name: _string(userMap['name']) ?? _string(userMap['nickname']) ?? _string(userMap['display_name']),
        email: _string(userMap['email']),
      ),
      token: token,
    );
  }

  Future<IamKey> _activeKey(IamAccount account, String aiToken) async {
    var pages = 1;
    for (var page = 1; page <= pages && page <= 10; page++) {
      final response = await _send(
        () => _client.get(
          Uri.parse('$aiServerBase/api/v1/keys').replace(
            queryParameters: {'status': 'active', 'page': '$page', 'page_size': '100'},
          ),
          headers: {'Accept': 'application/json', 'Authorization': 'Bearer $aiToken'},
        ),
      );
      final root = _json(response);
      final data = root?['data'];
      if (data is! Map) throw const IamAuthException(IamAuthError.rejected, 'keys_body');
      final reported = _int(data['pages']);
      if (reported != null && reported > pages) pages = reported;
      final items = data['items'];
      if (items is! List) throw const IamAuthException(IamAuthError.rejected, 'keys_body');
      for (final raw in items) {
        if (raw is! Map) continue;
        if (_string(raw['status']) != 'active') continue;
        if (_string(raw['user_id']) != account.id) continue;
        final value = _string(raw['key']);
        if (value == null || value.isEmpty) continue;
        return IamKey(
          id: _string(raw['id']) ?? '',
          value: value,
          name: _string(raw['name']),
        );
      }
    }
    throw const IamAuthException(IamAuthError.noKey);
  }

  Future<List<IamModel>> _models(IamKey key) async {
    final response = await _send(
      () => _client.get(
        Uri.parse('$aiServerBase/v1/models'),
        headers: {'Accept': 'application/json', 'Authorization': 'Bearer ${key.value}'},
      ),
    );
    final root = _json(response);
    final items = root?['data'];
    if (items is! List) throw const IamAuthException(IamAuthError.rejected, 'models_body');
    final models = <IamModel>[];
    final seen = <String>{};
    for (final raw in items) {
      if (raw is! Map) continue;
      final id = _string(raw['id'])?.trim();
      if (id == null || id.isEmpty || !seen.add(id)) continue;
      models.add(
        IamModel(
          id: id,
          name: _string(raw['name']),
          contextWindow: _int(raw['context_length']) ?? _int(raw['context_window']) ?? _int(raw['max_context_length']),
          maxTokens: _int(raw['max_tokens']) ?? _int(raw['max_output_tokens']),
          input: _inputModalities(raw),
        ),
      );
    }
    return models;
  }

  Future<http.Response> _send(Future<http.Response> Function() request) async {
    try {
      final response = await request().timeout(_timeout);
      if (response.statusCode == 401 || response.statusCode == 403) {
        throw IamAuthException(IamAuthError.rejected, 'http_${response.statusCode}');
      }
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw IamAuthException(IamAuthError.rejected, 'http_${response.statusCode}');
      }
      return response;
    } on IamAuthException {
      rethrow;
    } on TimeoutException {
      throw const IamAuthException(IamAuthError.network, 'timeout');
    } catch (error) {
      throw IamAuthException(IamAuthError.network, '$error');
    }
  }

  Map<String, Object?>? _json(http.Response response) {
    try {
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      return decoded is Map ? decoded.cast<String, Object?>() : null;
    } on FormatException {
      return null;
    }
  }

  static String? _string(Object? value) => switch (value) {
    String() => value,
    num() => '$value',
    _ => null,
  };

  static int? _int(Object? value) => switch (value) {
    int() => value,
    num() => value.toInt(),
    String() => int.tryParse(value),
    _ => null,
  };

  static List<String>? _inputModalities(Map raw) {
    final direct = raw['input'];
    if (direct is List) {
      final values = direct.whereType<String>().where((v) => v == 'text' || v == 'image').toList();
      if (values.isNotEmpty) return values;
    }
    final architecture = raw['architecture'];
    if (architecture is Map) {
      final modalities = architecture['input_modalities'];
      if (modalities is List) {
        final values = modalities.whereType<String>().where((v) => v == 'text' || v == 'image').toList();
        if (values.isNotEmpty) return values;
      }
    }
    return null;
  }
}
