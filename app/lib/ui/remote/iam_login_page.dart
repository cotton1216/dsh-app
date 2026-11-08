import 'dart:async';
import 'dart:io' show SocketException;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show MethodChannel, MissingPluginException, PlatformException;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../l10n/l10n.dart';
import '../../remote/relay/iam_oidc_client.dart';
import '../../remote/relay/iam_oidc_flow.dart';
import '../../state/app_foreground.dart';
import '../../state/app_info.dart';
import '../../state/hosts_state.dart';
import '../shell/page_frame.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';

/// IAM 统一登录（标准 OIDC 授权码 + PKCE）。
///
/// 登录在**系统浏览器**里完成，IAM 回跳 `dshgo://auth/callback`；深链由
/// `IamLinkHost`（lib/ui/remote/iam_link_host.dart）交给 IamOidcFlow，本页只
/// 负责校验 state、把 code 交给中继换票、再用中继会话把本机注册成设备。
///
/// 手机全程不接触 `client_secret`；`code_verifier` 只存在于本进程内存，
/// App 在浏览器登录期间被回收就作废这次登录，让用户重新发起。
class IamLoginPage extends ConsumerStatefulWidget {
  const IamLoginPage({super.key});

  /// IAM 白名单里的回调地址，逐字一致。
  static const redirectUri = iamOidcRedirectUri;

  @override
  ConsumerState<IamLoginPage> createState() => _IamLoginPageState();
}

enum _Stage { opening, waiting, exchanging, registering, done, failed }

class _IamLoginPageState extends ConsumerState<IamLoginPage> {
  static const _nativeBrowser = MethodChannel('dsh/app');

  late final IamOidcFlow _flow;
  late IamOidcRequest _request;
  StreamSubscription<Uri>? _subscription;
  Timer? _timeout;
  _Stage _stage = _Stage.opening;
  String? _message;

  String get _relayBase {
    final server = ref.read(relayServerProvider) ?? defaultRelayServer;
    return server.endsWith('/') ? server.substring(0, server.length - 1) : server;
  }

  @override
  void initState() {
    super.initState();
    final flow = _flow = ref.read(iamOidcFlowProvider);
    // 先取回冷启动的孤立回跳；begin() 会清除旧回跳并创建新 PKCE 请求。
    final interrupted = flow.takeOrphan() != null;
    _request = flow.begin();
    _subscription = flow.callbacks.listen(_onCallback);

    if (interrupted) {
      // 冷启动回跳：进程已经换过，verifier 不在了，只能重新发起。
      _stage = _Stage.failed;
      _message = appL10n.iamLoginInterrupted;
    } else if (AppInfo.iamOidcClientId.isEmpty) {
      _stage = _Stage.failed;
      _message = null; // 用 build 里的专门文案
    } else {
      unawaited(_start());
    }
  }

  /// 系统浏览器打开授权页。Android 先走原生通道，绕开会**把 IAM 的 Vue
  /// 登录页渲染成纯白屏**的第三方默认浏览器（夸克真机实测）；没有该通道
  /// 时（iOS / 桌面 / widget 测试）回退到 url_launcher 的外部浏览器。
  Future<bool> _launchBrowser() async {
    final uri = _request.authorizeUri;
    try {
      final opened = await _nativeBrowser.invokeMethod<bool>(
        'openSignInBrowser',
        <String, Object?>{'url': uri.toString()},
      );
      if (opened == true) return true;
    } on MissingPluginException {
      // 没有原生侧：走下面的 url_launcher。
    } on PlatformException {
      // 原生侧打不开浏览器：同样回退。
    }
    try {
      return await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      // 没有浏览器 / 平台通道不可用（widget 测试）时给出可操作的提示。
      return false;
    }
  }

  Future<void> _start() async {
    _timeout?.cancel();
    _timeout = Timer(const Duration(minutes: 5), () {
      if (!mounted || _stage == _Stage.done) return;
      setState(() {
        _stage = _Stage.failed;
        _message = appL10n.iamLoginTimedOut;
      });
    });
    final launched = await _launchBrowser();
    if (!mounted) return;
    if (!launched) {
      _fail(appL10n.iamLoginBrowserUnavailable);
      return;
    }
    setState(() => _stage = _Stage.waiting);
  }

  /// 用户从浏览器切回来但还没登录完：用同一组 state/PKCE 再打开一次。
  Future<void> _resumeInBrowser() async {
    final launched = await _launchBrowser();
    if (!mounted) return;
    if (!launched) _fail(appL10n.iamLoginBrowserUnavailable);
  }

  /// 重新发起：整组随机值换掉，旧回调自然因 state 不匹配被丢弃。
  void _restart() {
    _request = ref.read(iamOidcFlowProvider).begin();
    setState(() {
      _message = null;
      _stage = _Stage.opening;
    });
    unawaited(_start());
  }

  Future<void> _onCallback(Uri uri) async {
    if (!mounted ||
        _stage == _Stage.exchanging ||
        _stage == _Stage.registering ||
        _stage == _Stage.done ||
        _stage == _Stage.failed) {
      return;
    }
    // 浏览器可能还压在 App 上（尤其 Custom Tab）：回跳到了就把结果页带回来。
    unawaited(ref.read(appForegroundProvider)());
    final parsed = parseIamCallback(uri, expectedState: _request.state);
    switch (parsed.kind) {
      case IamCallbackKind.accessDenied:
        _fail(appL10n.iamLoginAccessDenied);
        return;
      case IamCallbackKind.error:
        final detail = [parsed.error, parsed.description].whereType<String>().where((s) => s.isNotEmpty).join('：');
        _fail('${appL10n.iamLoginFailed}$detail');
        return;
      case IamCallbackKind.invalid:
        // state 不匹配 / 缺参数：直接中止，不做换票。
        _fail(appL10n.iamLoginStateMismatch);
        return;
      case IamCallbackKind.code:
        break;
    }

    setState(() => _stage = _Stage.exchanging);
    try {
      final session = await _exchange(parsed.code!);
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
  Future<OidcAccountSession> _exchange(String code) async {
    try {
      return await exchangeOidcCode(
        relayBase: _relayBase,
        code: code,
        codeVerifier: _request.verifier,
        redirectUri: iamOidcRedirectUri,
        nonce: _request.nonce,
      );
    } on OidcExchangeException catch (e) {
      // 404 是中继没配 OIDC，和「码无效」不是同一回事，提示要分开。
      throw _IamLoginFailure(e.notConfigured ? appL10n.iamLoginNotConfigured : '$e');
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
    unawaited(_subscription?.cancel());
    // dispose 时 WidgetRef 已不可用；使用初始化时持有的流程对象清理请求。
    _flow.end(_request);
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
              Icon(AppIcons.info, size: 16, color: failed ? colors.danger : colors.textTertiary),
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
        if (_stage == _Stage.waiting)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
            child: FilledButton.icon(
              key: const ValueKey('iam-open-browser'),
              onPressed: () => unawaited(_resumeInBrowser()),
              icon: const Icon(AppIcons.link, size: 18),
              label: Text(l10n.iamLoginOpenBrowser),
            ),
          ),
        if (!missingClient && (failed || _stage == _Stage.waiting))
          Padding(
            padding: const EdgeInsets.only(top: 12, left: 16, right: 16),
            child: OutlinedButton(
              key: const ValueKey('iam-restart-sign-in'),
              onPressed: _restart,
              child: Text(l10n.iamLoginRestart),
            ),
          ),
        if (failed && missingClient)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: OutlinedButton(onPressed: null, child: Text(l10n.iamLoginRestart)),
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
