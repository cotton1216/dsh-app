// 企业 IAM OIDC 授权码流程：授权请求、回跳分类、以及「系统浏览器 → 登录页」的交接。
//
// 与旧的回环地址实现不同：redirect_uri 是 IAM 白名单里的自定义 scheme
// `dshgo://auth/callback`，登录在**系统浏览器**完成，IAM 用深链把结果送回 App
// （Android: links/LinksPlugin.kt；iOS: Runner/AppDelegate.swift 的同类通道）。
// 手机全程不接触 client_secret；code_verifier 只存在于内存，不落盘、不出 App。

import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/app_info.dart';

/// IAM 回调白名单里的地址：逐字一致，不能追加 query。
const iamOidcRedirectUri = 'dshgo://auth/callback';

/// 注册到 LinkRouter 的 `host/path`（见 lib/links/app_links.dart）。
const iamOidcCallbackRoute = 'auth/callback';

/// 一次登录的全部一次性随机值。每次重新发起都必须换一组。
class IamOidcRequest {
  const IamOidcRequest({
    required this.verifier,
    required this.state,
    required this.nonce,
    required this.startedAt,
  });

  /// PKCE 答案：只留在本进程内存，换票时才发给中继。
  final String verifier;

  /// 回跳时用来确认「这次回调确实是我发起的」。
  final String state;

  /// 中继验 id_token 时比对，防重放。
  final String nonce;

  final DateTime startedAt;

  /// PKCE 谜题：BASE64URL(SHA256(verifier))，去掉 `=` 填充。
  String get challenge => base64UrlEncode(sha256.convert(utf8.encode(verifier)).bytes).replaceAll('=', '');

  /// 系统浏览器要打开的地址。空格显式编码成 `%20`（不是 `+`），与 IAM 文档一致。
  Uri get authorizeUri {
    final issuer = AppInfo.iamOidcIssuer.endsWith('/')
        ? AppInfo.iamOidcIssuer.substring(0, AppInfo.iamOidcIssuer.length - 1)
        : AppInfo.iamOidcIssuer;
    String enc(String value) => Uri.encodeQueryComponent(value).replaceAll('+', '%20');
    const params = <String, String>{
      'response_type': 'code',
      'scope': 'openid profile email',
      'redirect_uri': iamOidcRedirectUri,
      'code_challenge_method': 'S256',
    };
    final query = <String, String>{
      ...params,
      'client_id': AppInfo.iamOidcClientId,
      'state': state,
      'nonce': nonce,
      'code_challenge': challenge,
    }.entries.map((e) => '${enc(e.key)}=${enc(e.value)}').join('&');
    return Uri.parse('$issuer/api/oidc/authorize?$query');
  }
}

/// 生成一组新的随机值。[random] / [startedAt] 只给测试用。
IamOidcRequest newIamOidcRequest({Random? random, DateTime? startedAt}) {
  final source = random ?? Random.secure();
  String token(int bytes) =>
      base64UrlEncode(List<int>.generate(bytes, (_) => source.nextInt(256))).replaceAll('=', '');
  return IamOidcRequest(
    verifier: token(48),
    state: token(24),
    nonce: token(24),
    startedAt: startedAt ?? DateTime.now(),
  );
}

/// 是 IAM 的回跳地址吗？其它 `dshgo://` 链接（分享码、论坛、页面跳转）不能吞掉。
bool isIamCallback(Uri uri) =>
    uri.scheme.toLowerCase() == 'dshgo' &&
    uri.host.toLowerCase() == 'auth' &&
    (uri.path == '/callback' || uri.path == 'callback');

enum IamCallbackKind {
  /// 拿到一次性授权码，可以交给中继换票。
  code,

  /// IAM 拒绝授权（应用入口权限未开通）。
  accessDenied,

  /// 其它错误回跳，只用于提示，不换票。
  error,

  /// 不是本次登录的回调 / 参数缺失 / state 不匹配：一律中止。
  invalid,
}

class IamCallback {
  const IamCallback(this.kind, {this.code, this.error, this.description});

  final IamCallbackKind kind;
  final String? code;
  final String? error;
  final String? description;
}

/// 解析回跳。**state 不匹配或缺失的成功回跳一律中止换票**；错误回跳不需要
/// state 也能给提示（它不含 code，不存在被拿来换票的风险）。
IamCallback parseIamCallback(Uri uri, {required String expectedState}) {
  if (!isIamCallback(uri)) return const IamCallback(IamCallbackKind.invalid);
  final params = uri.queryParameters;
  final state = params['state'];
  if (state != null && state != expectedState) {
    return const IamCallback(IamCallbackKind.invalid);
  }
  final error = params['error'];
  if (error != null) {
    return IamCallback(
      error == 'access_denied' ? IamCallbackKind.accessDenied : IamCallbackKind.error,
      error: error,
      description: params['error_description'],
    );
  }
  if (state != expectedState) return const IamCallback(IamCallbackKind.invalid);
  final code = params['code'];
  if (code == null || code.isEmpty) return const IamCallback(IamCallbackKind.invalid);
  return IamCallback(IamCallbackKind.code, code: code);
}

/// 一次登录的交接站：`IamLinkHost` 收到深链后投递进来，登录页订阅它。
///
/// 只有一份活跃请求。浏览器登录期间 App 若被系统回收，内存里的 verifier 就
/// 没了：此时回跳记成 orphan，页面重新打开时提示「重新发起」，绝不拿一个
/// 对不上的 verifier 去换票，也不把 verifier 写进磁盘。
class IamOidcFlow {
  IamOidcRequest? _active;
  Uri? _orphan;
  final _callbacks = StreamController<Uri>.broadcast();

  IamOidcRequest? get active => _active;
  bool get hasActive => _active != null;
  Stream<Uri> get callbacks => _callbacks.stream;

  /// 开始（或重新）一次登录，旧请求立即作废。
  IamOidcRequest begin([IamOidcRequest? request]) {
    _orphan = null;
    return _active = request ?? newIamOidcRequest();
  }

  void end(IamOidcRequest request) {
    if (identical(_active, request)) _active = null;
  }

  /// 返回 false 表示这不是 IAM 回跳，LinkRouter 会继续找别的 handler。
  bool deliver(Uri uri) {
    if (!isIamCallback(uri)) return false;
    if (_active == null) {
      _orphan = uri;
      return true;
    }
    _callbacks.add(uri);
    return true;
  }

  /// 页面打开时取走一次「没有活跃请求的回跳」，用于给出中断提示。
  Uri? takeOrphan() {
    final uri = _orphan;
    _orphan = null;
    return uri;
  }

  void dispose() {
    unawaited(_callbacks.close());
  }
}

final iamOidcFlowProvider = Provider<IamOidcFlow>((ref) {
  final flow = IamOidcFlow();
  ref.onDispose(flow.dispose);
  return flow;
});
