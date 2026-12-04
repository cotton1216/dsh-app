// 如意账号登录（IAM OIDC）→ AI-Server 换票 → 账号的推理 Key 与模型列表。
//
// 登录与中继注册走 Harness 同一条链路：第一次 IAM 授权只把 code 交给
// 中继 `/api/v1/auth/iam/oidc`，由中继自己换 id_token、验签并注册设备；
// 模型侧再用第二次 IAM 授权换 IAM token → `xingqiao` 资源票 → AI-Server
// token → Key/模型。IAM authorization code 是一次性的，所以中继与模型
// 必须各用一次授权；第二次优先 `prompt=none` 静默完成。

import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

/// 站点根。IAM 已迁到 `paas.thchengtay.com/iam`，AI-Server 仍在
/// `ai.thchengtay.com/aiserver`（新域下 `/aiserver` 是 404），两者不能再共用一个根。
const iamSiteOrigin = String.fromEnvironment('IAM_SITE_ORIGIN', defaultValue: 'https://paas.thchengtay.com');
const iamOrigin = '$iamSiteOrigin/iam';
const aiServerSiteOrigin = String.fromEnvironment('AISERVER_SITE_ORIGIN', defaultValue: 'https://ai.thchengtay.com');
const aiServerOrigin = '$aiServerSiteOrigin/aiserver';

/// 默认中继（Harness 同款部署）。自建中继可在 [IamAuth] 里覆盖。
const iamRelayBase = 'https://ai-relay.thchengtay.com';

/// 中继侧的 IAM 客户端：授权码由中继用自带的 client_secret 换票，
/// 所以第一次授权必须用中继配置的同一个 client_id。
const iamRelayClientId = String.fromEnvironment('IAM_RELAY_CLIENT_ID', defaultValue: 'dsh-remote-mobile');

/// 中继段回调两端统一用 `ruyiaiapp`：不再和桌面端、Mika 抢 `ruyiai` / `dshgo`，
/// IAM 那边只需要给这个 client 登记这一条。
const iamRelayRedirectUriDefault = 'ruyiaiapp://auth/callback';
const iamRelayRedirectUri = String.fromEnvironment('IAM_RELAY_REDIRECT_URI', defaultValue: iamRelayRedirectUriDefault);

/// 模型侧的 IAM 客户端：App 自己带 code_verifier 换票，必须是公开客户端。
/// 复用 Mika 已登记的 `ruyi-android`，回调按平台走 App 已注册的 scheme。
const iamModelClientId = String.fromEnvironment('IAM_MODEL_CLIENT_ID', defaultValue: 'ruyi-android');
const iamModelRedirectUriDefault = 'com.zl.ruyiai.yuan://iam/callback';
const iamModelRedirectUri = String.fromEnvironment('IAM_MODEL_REDIRECT_URI', defaultValue: iamModelRedirectUriDefault);
const iamModelRedirectUriIos = 'ruyiai://iam/callback';
const iamModelRedirectUriAndroid = 'dshgo://iam/callback';

/// 中继段回调两端一致，环境变量可覆盖。
String get iamRelayRedirectUriForPlatform => iamRelayRedirectUri;

/// 两个 client 在 IAM 后台登记的 scope 不一样，不能共用一套：
/// 中继的机密客户端 `dsh-remote-mobile` 只有 `openid profile email`，
/// 模型侧公开客户端 `ruyi-android` 只有 `openid resource_access`。
/// 用错时 IAM 在 authorize 阶段就回 `invalid_scope`，浏览器里连登录页都进不去。
const iamRelayScope = String.fromEnvironment('IAM_RELAY_SCOPE', defaultValue: 'openid profile email');
const iamModelScope = String.fromEnvironment('IAM_MODEL_SCOPE', defaultValue: 'openid resource_access');

/// 模型段：iOS 用如意 AI 已注册的 `ruyiai` scheme，Android 复用已注册的 `dshgo`。
/// 环境变量可覆盖两端，覆盖后不再按平台切换。
String get iamModelRedirectUriForPlatform => iamModelRedirectUri == iamModelRedirectUriDefault
    ? (defaultTargetPlatform == TargetPlatform.iOS ? iamModelRedirectUriIos : iamModelRedirectUriAndroid)
    : iamModelRedirectUri;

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

/// A voice-only model from `GET /v1/models?type=voice`. [kind] is `asr` or
/// `tts`; the gateway keeps these out of the text catalogue so they never
/// show up as chat models.
class IamVoiceModel {
  const IamVoiceModel({required this.id, required this.kind, this.name});

  final String id;

  /// `asr` (speech to text) or `tts` (text to speech).
  final String kind;
  final String? name;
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
  const IamSignIn({required this.account, required this.key, required this.models, this.voiceModels = const []});

  final IamAccount account;
  final IamKey key;
  final List<IamModel> models;

  /// Voice-only models (`asr` / `tts`) from `?type=voice`. A server that does
  /// not have the endpoint yet leaves this empty without failing sign-in.
  final List<IamVoiceModel> voiceModels;
}

/// The relay account session created from one IAM authorization code. The
/// token is a relay account token; `signInWithIamOidc` turns it into a device
/// registration.
class IamRelaySignIn {
  const IamRelaySignIn({required this.account, required this.token});

  final String account;
  final String token;
}

class IamAttempt {
  IamAttempt({
    required this.state,
    required this.verifier,
    required this.clientId,
    required this.redirectUri,
    required this.nonce,
  });

  final String state;
  final String verifier;
  final String clientId;
  final String redirectUri;
  final String nonce;

  String get challenge => _b64url(crypto.sha256.convert(utf8.encode(verifier)).bytes);
}

String _b64url(List<int> bytes) =>
    base64Url.encode(bytes).replaceAll('+', '-').replaceAll('/', '_').replaceAll('=', '');

String _random(int bytes) {
  final random = Random.secure();
  return _b64url(List<int>.generate(bytes, (_) => random.nextInt(256)));
}

/// 一次登录的浏览器授权地址与 PKCE 随机值。
IamAttempt newIamAttempt({required String clientId, required String redirectUri}) => IamAttempt(
  state: _random(32),
  verifier: _random(64),
  clientId: clientId,
  redirectUri: redirectUri,
  nonce: _random(32),
);

/// [prompt] is `login` for the first (relay) authorization, and `none` for
/// the model-side attempt so an existing IAM session can complete silently.
/// [scope] 必须与 [IamAttempt.clientId] 在 IAM 后台登记的 scope 一致：
/// 中继用 [iamRelayScope]，模型侧用 [iamModelScope]。
/// 规范入口在 /iam/api/oidc/authorize；/api/oidc/authorize 只是 302 到这里，
/// 探测时不跟随后就会把 302+HTML 误判成「客户端已注册」。
/// 注意 [iamOrigin] 已经带 `/iam`，这里只补 `/api/oidc/authorize`：
/// 拼成 `/iam/iam/...` 会落到 IAM 前端页面（200 HTML），登录后报「没有操作权限」。
Uri iamAuthorizeUri(IamAttempt attempt, {String prompt = 'login', String scope = iamModelScope}) =>
    Uri.parse('$iamOrigin/api/oidc/authorize').replace(
      queryParameters: {
        'client_id': attempt.clientId,
        'response_type': 'code',
        'prompt': prompt,
        'scope': scope,
        'redirect_uri': attempt.redirectUri,
        'state': attempt.state,
        'nonce': attempt.nonce,
        'code_challenge': attempt.challenge,
        'code_challenge_method': 'S256',
      },
    );

class IamAuth {
  IamAuth({
    http.Client? client,
    this.iamBase = iamOrigin,
    this.aiServerBase = aiServerOrigin,
    this.relayBase = iamRelayBase,
  }) : _client = client ?? http.Client(),
       _ownsClient = client == null;

  static const _timeout = Duration(seconds: 30);

  final http.Client _client;
  final bool _ownsClient;
  final String iamBase;
  final String aiServerBase;
  final String relayBase;

  void close() {
    if (_ownsClient) _client.close();
  }

  /// 第一次授权：只把一次性 code 交给中继，由中继换 id_token、验签并生成
  /// 中继账号会话。AI-Server 不参与这一步。
  Future<IamRelaySignIn> finishRelay(Uri callback, IamAttempt attempt) async {
    final code = _callbackCode(callback, attempt);
    final response = await _send(
      () => _client.post(
        Uri.parse('$relayBase/api/v1/auth/iam/oidc'),
        headers: const {'Accept': 'application/json', 'Content-Type': 'application/json'},
        body: jsonEncode({
          'code': code,
          'codeVerifier': attempt.verifier,
          'redirectUri': attempt.redirectUri,
          'nonce': attempt.nonce,
        }),
      ),
    );
    final json = _json(response);
    final token = _string(json?['token']);
    final account = _string(json?['account']);
    if (token == null || token.isEmpty || account == null || account.isEmpty) {
      throw const IamAuthException(IamAuthError.rejected, 'relay_oidc_body');
    }
    return IamRelaySignIn(account: account, token: token);
  }

  /// 浏览器回调 → 完整登录产物。码只兑换一次，失败后只能重新发起。
  Future<IamSignIn> finish(Uri callback, IamAttempt attempt) async {
    final code = _callbackCode(callback, attempt);
    final iamToken = await _step('iam_token', () => _exchangeCode(code, attempt));
    final assertion = await _step('resource_token', () => _resourceToken(iamToken));
    final exchanged = await _step('ai_exchange', () => _exchangeAiServer(assertion));
    final key = await _step('keys', () => _activeKey(exchanged.account, exchanged.token));
    final models = await _step('models', () => _models(key));
    if (models.isEmpty) throw const IamAuthException(IamAuthError.noModels);
    final voiceModels = await _step('voices', () => _voiceModels(key));
    return IamSignIn(account: exchanged.account, key: key, models: models, voiceModels: voiceModels);
  }

  Future<T> _step<T>(String name, Future<T> Function() action) async {
    try {
      return await action();
    } on IamAuthException catch (error) {
      throw IamAuthException(error.error, '$name:${error.detail}');
    }
  }

  String _callbackCode(Uri callback, IamAttempt attempt) {
    final params = callback.queryParameters;
    if (params['error'] case final error? when error.isNotEmpty) {
      throw IamAuthException(error == 'access_denied' ? IamAuthError.cancelled : IamAuthError.rejected, error);
    }
    if (params['state'] != attempt.state) throw const IamAuthException(IamAuthError.rejected, 'state');
    final code = params['code'];
    if (code == null || code.isEmpty) throw const IamAuthException(IamAuthError.cancelled, 'no_code');
    return code;
  }

  Future<String> _exchangeCode(String code, IamAttempt attempt) async {
    final response = await _send(
      () => _client.post(
        Uri.parse('$iamBase/api/oidc/token'),
        headers: const {'Accept': 'application/json'},
        body: {
          'grant_type': 'authorization_code',
          'client_id': attempt.clientId,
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
            headers: {
              'Accept': 'application/json',
              'Content-Type': 'application/json',
              'Authorization': 'Bearer $iamToken',
            },
            body: jsonEncode({'audience': iamResourceAudience, 'scope': scope}),
          ),
        );
        final token = _string(_json(response)?['access_token']);
        if (token == null || token.isEmpty) throw const IamAuthException(IamAuthError.rejected, 'no_resource_token');
        return token;
      } on IamAuthException catch (error) {
        // 400/403：当前资源 scope 未授权，换下一个可用 scope；其它错误直接抛。
        if (error.detail != 'http_400' && error.detail != 'http_403') rethrow;
        last = error;
      }
    }
    throw last ?? const IamAuthException(IamAuthError.rejected, 'resource_scope');
  }

  Future<({IamAccount account, String token})> _exchangeAiServer(String assertion) async {
    final response = await _send(
      () => _client.post(
        Uri.parse('$aiServerBase/api/v1/auth/desktop/iam-exchange'),
        headers: {
          'Accept': 'application/json',
          'Content-Type': 'application/json',
          'Authorization': 'Bearer $assertion',
        },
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
          Uri.parse('$aiServerBase/api/v1/keys')
              .replace(queryParameters: {'status': 'active', 'page': '$page', 'page_size': '100'}),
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
        return IamKey(id: _string(raw['id']) ?? '', value: value, name: _string(raw['name']));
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

  /// The gateway's voice-only catalogue. Kept separate from [models] so TTS
  /// and ASR never appear as chat choices. An older server without the
  /// endpoint simply contributes none; it must not fail an otherwise good
  /// sign-in.
  Future<List<IamVoiceModel>> _voiceModels(IamKey key) async {
    final http.Response response;
    try {
      response = await _send(
        () => _client.get(
          Uri.parse('$aiServerBase/v1/models').replace(queryParameters: {'type': 'voice'}),
          headers: {'Accept': 'application/json', 'Authorization': 'Bearer ${key.value}'},
        ),
      );
    } on IamAuthException catch (error) {
      debugPrint('[iam] voice models skipped ${error.detail}');
      return const [];
    }
    final root = _json(response);
    final items = root?['data'];
    if (items is! List) return const [];
    final models = <IamVoiceModel>[];
    final seen = <String>{};
    for (final raw in items) {
      if (raw is! Map) continue;
      final id = _string(raw['id'])?.trim();
      final kind = _string(raw['voice_type'])?.trim().toLowerCase();
      if (id == null || id.isEmpty || kind == null || (kind != 'asr' && kind != 'tts') || !seen.add(id)) continue;
      models.add(IamVoiceModel(id: id, kind: kind, name: _string(raw['name'])));
    }
    return models;
  }

  /// 这个 IAM 客户端注册过没有：只发一次 `prompt=none` 的授权请求，看服务端
  /// 是往回调地址跳（合法），还是直接回 `invalid_client`（没注册）。
  ///
  /// 内嵌浏览器里没注册的客户端只会停在一页 JSON 上，用户既登不进去也退不回，
  /// 所以授权前先问一句，避免把人困在错误页里。
  ///
  /// 不跟随重定向：回调地址是自定义 scheme，跟随必然抛错，只能把「注册正常」
  /// 和「网络故障」混在一起；直接读 `Location` 才能区分 `invalid_client`
  /// （没注册）、`invalid_scope`（scope 与后台登记不一致）和 `login_required`
  /// （正常，下一次授权会弹登录页）。
  Future<bool> isClientRegistered({
    required String clientId,
    required String redirectUri,
    String scope = iamModelScope,
  }) async {
    final probe = newIamAttempt(clientId: clientId, redirectUri: redirectUri);
    final request = http.Request('GET', iamAuthorizeUri(probe, prompt: 'none', scope: scope))
      ..followRedirects = false;
    try {
      final response = await _client.send(request).timeout(const Duration(seconds: 10));
      final location = response.headers['location'] ?? '';
      final target = location.isEmpty ? await response.stream.bytesToString() : location;
      if (target.contains('invalid_client') || target.contains('client is not registered')) {
        debugPrint('[iam] client $clientId not registered');
        return false;
      }
      if (target.contains('invalid_scope')) {
        // 客户端在，但 scope 与 IAM 后台登记的不一致；继续下去浏览器会停在
        // invalid_scope 页，先把原因写进日志。
        final match = RegExp(r'error_description=([^&]*)').firstMatch(target);
        debugPrint(
          '[iam] client $clientId rejects scope "$scope": '
          '${Uri.decodeQueryComponent(match?.group(1) ?? 'invalid_scope')}',
        );
      }
      return true;
    } on TimeoutException {
      // 探不出来就按可用处理：真不可用时用户能关掉浏览器退回来。
      debugPrint('[iam] client probe timeout for $clientId');
      return true;
    } catch (error) {
      debugPrint('[iam] client probe failed for $clientId: $error');
      return true;
    }
  }

  Future<http.Response> _send(Future<http.Response> Function() request) async {
    try {
      final response = await request().timeout(_timeout);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        final body = response.body;
        debugPrint('[iam] http ${response.statusCode} body=${body.length > 300 ? body.substring(0, 300) : body}');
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
