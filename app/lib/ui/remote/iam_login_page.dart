import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../l10n/l10n.dart';
import '../../remote/relay/iam_oidc_client.dart';
import '../../state/app_info.dart';
import '../../state/hosts_state.dart';
import '../shell/page_frame.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';

/// IAM 统一登录（标准 OIDC 授权码 + PKCE）。
///
/// 与之前那个走 `/desktop/authorize` 的实验不同，这里用的是 IAM 文档给出的
/// 标准 OIDC 端点，回调落在回环地址 `http://127.0.0.1:8765/callback`
/// （RFC 8252 给原生 App 的做法，也满足「redirect_uri 必须是绝对 HTTP(S)」）。
///
/// 手机只拿到一次性 `code`；换票由中继完成，`client_secret` 永远不进 App。
/// 换到的中继会话再用来把本机注册成 client 设备。
class IamLoginPage extends ConsumerStatefulWidget {
  const IamLoginPage({super.key});

  /// 固定端口：`redirect_uri` 必须与 IAM 注册值逐字一致，不能随机。
  static const redirectPort = 8765;
  static const redirectUri = 'http://127.0.0.1:$redirectPort/callback';

  @override
  ConsumerState<IamLoginPage> createState() => _IamLoginPageState();
}

enum _Stage { opening, waiting, exchanging, registering, done, failed }

class _IamLoginPageState extends ConsumerState<IamLoginPage> {
  late final String _verifier = _randomToken(48);
  late final String _state = _randomToken(24);
  late final String _nonce = _randomToken(24);
  late final WebViewController _controller;

  _Stage _stage = _Stage.opening;
  String? _message;
  Timer? _timeout;
  HttpServer? _loopback;

  static String _randomToken(int bytes) {
    final random = Random.secure();
    return base64UrlEncode(List<int>.generate(bytes, (_) => random.nextInt(256))).replaceAll('=', '');
  }

  String get _challenge =>
      base64UrlEncode(sha256.convert(utf8.encode(_verifier)).bytes).replaceAll('=', '');

  String get _issuerBase {
    final issuer = AppInfo.iamOidcIssuer;
    return issuer.endsWith('/') ? issuer.substring(0, issuer.length - 1) : issuer;
  }

  String get _relayBase {
    final server = ref.read(relayServerProvider) ?? defaultRelayServer;
    return server.endsWith('/') ? server.substring(0, server.length - 1) : server;
  }

  String get _authorizeUrl => Uri.parse('$_issuerBase/api/oidc/authorize').replace(queryParameters: {
    'response_type': 'code',
    'client_id': AppInfo.iamOidcClientId,
    'redirect_uri': IamLoginPage.redirectUri,
    'scope': 'openid profile email',
    'state': _state,
    'nonce': _nonce,
    'code_challenge': _challenge,
    'code_challenge_method': 'S256',
  }).toString();

  @override
  void initState() {
    super.initState();
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(NavigationDelegate(
        onNavigationRequest: (request) {
          final uri = Uri.tryParse(request.url);
          if (uri != null && uri.host == '127.0.0.1' && uri.port == IamLoginPage.redirectPort && uri.path == '/callback') {
            unawaited(_onCallback(uri));
            return NavigationDecision.prevent;
          }
          return NavigationDecision.navigate;
        },
        onPageFinished: (url) {
          if (_stage == _Stage.opening) setState(() => _stage = _Stage.waiting);
        },
      ));

    // 没配 client_id 时不必把用户带进一个必然失败的页面。
    if (AppInfo.iamOidcClientId.isEmpty) {
      _stage = _Stage.failed;
      _message = null; // 用专门的文案，见 build
      return;
    }
    unawaited(_listenLoopback());
    _start();
  }

  /// 除 WebView 的导航拦截之外，再在回环端口上等一次回调。
  ///
  /// 正常情况下 WebView 会先截住 `http://127.0.0.1:8765/callback`；但若 IAM
  /// 用 `window.open` 或跳系统浏览器把回调交出去，只有真正监听这个端口才能
  /// 接住它。端口被别的应用占住时静默降级为仅拦截。
  Future<void> _listenLoopback() async {
    try {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, IamLoginPage.redirectPort);
      _loopback = server;
      server.listen((request) async {
        final response = request.response;
        if (request.uri.path != '/callback') {
          response.statusCode = HttpStatus.notFound;
          await response.close();
          return;
        }
        response.headers.contentType = ContentType.html;
        response.write(
          '<!doctype html><meta charset="utf-8"><title>DSH</title>'
          '<p style="font:16px -apple-system,system-ui,sans-serif;padding:24px;line-height:1.6">'
          '登录已完成，可以返回 DSH Go。</p>',
        );
        await response.close();
        unawaited(_onCallback(request.uri));
      });
    } on SocketException {
      // 端口被占：保留导航拦截这条路。
    }
  }

  void _start() {
    _timeout?.cancel();
    _timeout = Timer(const Duration(minutes: 5), () {
      if (!mounted || _stage == _Stage.done) return;
      setState(() {
        _stage = _Stage.failed;
        _message = context.l10n.iamLoginTimedOut;
      });
    });
    _stage = _Stage.opening;
    unawaited(_controller.loadRequest(Uri.parse(_authorizeUrl)));
  }

  Future<void> _onCallback(Uri uri) async {
    if (_stage == _Stage.exchanging || _stage == _Stage.registering || _stage == _Stage.done) return;
    final params = uri.queryParameters;
    final error = params['error'];
    if (error != null) {
      _fail(params['error_description'] ?? error);
      return;
    }
    // state 不匹配说明回调不是这次发起的登录，直接中止，不做换票。
    if (params['state'] != _state) {
      _fail(context.l10n.iamLoginStateMismatch);
      return;
    }
    final code = params['code'];
    if (code == null || code.isEmpty) {
      _fail(context.l10n.iamLoginStateMismatch);
      return;
    }
    final l10n = context.l10n;
    setState(() => _stage = _Stage.exchanging);
    try {
      final session = await _exchange(code, l10n);
      if (!mounted) return;
      setState(() => _stage = _Stage.registering);
      await ref.read(relayAccountProvider.notifier).signInWithAccountSession(session.token, session.account);
      if (!mounted) return;
      _timeout?.cancel();
      setState(() => _stage = _Stage.done);
      Navigator.of(context).pop(true);
    } catch (e) {
      _fail('$e');
    }
  }

  /// 把 code 交给中继换票（`client_secret` 留在中继，手机只有 code）。
  Future<OidcAccountSession> _exchange(String code, L10n l10n) async {
    try {
      return await exchangeOidcCode(
        relayBase: _relayBase,
        code: code,
        codeVerifier: _verifier,
        redirectUri: IamLoginPage.redirectUri,
        nonce: _nonce,
      );
    } on OidcExchangeException catch (e) {
      // 404 是中继没配 OIDC，和「码无效」不是同一回事，提示要分开。
      throw _IamLoginFailure(e.notConfigured ? l10n.iamLoginNotConfigured : '$e');
    } on SocketException catch (e) {
      throw _IamLoginFailure(e.message);
    }
  }

  void _fail(String message) {
    _timeout?.cancel();
    if (!mounted) return;
    setState(() {
      _stage = _Stage.failed;
      _message = message;
    });
  }

  @override
  void dispose() {
    _timeout?.cancel();
    unawaited(_loopback?.close(force: true));
    super.dispose();
  }

  String _statusText(L10n l10n) => switch (_stage) {
    _Stage.opening => l10n.iamLoginOpening,
    _Stage.waiting => l10n.iamLoginWaiting,
    _Stage.exchanging => l10n.iamLoginExchanging,
    _Stage.registering => l10n.iamLoginRegistering,
    _Stage.done => l10n.iamLoginDone,
    _Stage.failed => _message ?? l10n.iamLoginMissingClient,
  };

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = DshColors.of(context);
    final failed = _stage == _Stage.failed;
    final missingClient = AppInfo.iamOidcClientId.isEmpty;

    return AppPage.list(
      title: l10n.iamLoginTitle,
      subtitle: Text(l10n.iamLoginSubtitle),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: Row(
            children: [
              Icon(failed ? AppIcons.info : AppIcons.info, size: 16, color: failed ? colors.danger : colors.textTertiary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  _statusText(l10n),
                  style: theme.textTheme.bodySmall?.copyWith(color: failed ? colors.danger : colors.textTertiary),
                ),
              ),
            ],
          ),
        ),
        if (!missingClient && !failed)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text(
              '${l10n.iamLoginRedirectHint}\n${IamLoginPage.redirectUri}',
              style: theme.textTheme.labelSmall?.copyWith(color: colors.textTertiary),
            ),
          ),
        if (failed)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: OutlinedButton(
              onPressed: missingClient
                  ? null
                  : () {
                      setState(() {
                        _message = null;
                        _stage = _Stage.opening;
                      });
                      _start();
                    },
              child: Text(l10n.iamLoginRestart),
            ),
          ),
        if (!missingClient)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: SizedBox(
              height: 520,
              child: WebViewWidget(controller: _controller),
            ),
          ),
      ],
    );
  }
}

class _IamLoginFailure implements Exception {
  const _IamLoginFailure(this.message);
  final String message;
  @override
  String toString() => message;
}
