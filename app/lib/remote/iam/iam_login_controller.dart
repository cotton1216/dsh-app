import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dsh_client/dsh_client.dart' show providerRoutePattern;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../l10n/l10n.dart';
import '../../links/app_links.dart';
import '../../state/connection_state.dart';
import '../../state/hosts_state.dart';
import '../../state/onboarding_state.dart';
import '../../direct/direct_ruyi_account.dart';
import '../../state/providers_state.dart';
import '../../state/settings_state.dart';
import 'iam_auth.dart';
import 'iam_web_auth.dart';
import 'ruyi_voice_auto_config.dart';

enum IamLoginStage {
  idle,
  relayWaiting,
  relayExchanging,
  relayRegistering,
  modelWaiting,
  modelExchanging,
  loadingModels,
  modelsReady,
  injecting,
  done,
}

class IamLoginState {
  const IamLoginState({
    this.stage = IamLoginStage.idle,
    this.accountName,
    this.modelCount = 0,
    this.providerId,
    this.relayAccountName,
    this.relayHostCount = 0,
    this.relaySignedIn = false,
    this.error,
  });

  final IamLoginStage stage;
  final String? accountName;
  final int modelCount;
  final String? providerId;

  /// 中继侧已用同一个 IAM 身份登录；即使模型侧失败也保持为 true。
  final String? relayAccountName;
  final int relayHostCount;
  final bool relaySignedIn;
  final String? error;

  bool get busy => switch (stage) {
    IamLoginStage.relayWaiting ||
    IamLoginStage.relayExchanging ||
    IamLoginStage.relayRegistering ||
    IamLoginStage.modelWaiting ||
    IamLoginStage.modelExchanging ||
    IamLoginStage.loadingModels ||
    IamLoginStage.modelsReady ||
    IamLoginStage.injecting => true,
    _ => false,
  };

  bool get signedIn => stage == IamLoginStage.done;

  /// 按钮下面的进度文案；空闲时为 null。
  String? get statusText => switch (stage) {
    IamLoginStage.idle => relaySignedIn ? appL10n.iamRelaySignedInOnly : null,
    IamLoginStage.relayWaiting => appL10n.iamRelayWaiting,
    IamLoginStage.relayExchanging => appL10n.iamRelayExchanging,
    IamLoginStage.relayRegistering => appL10n.iamRelayRegistering,
    IamLoginStage.modelWaiting => appL10n.iamModelWaiting,
    IamLoginStage.modelExchanging => appL10n.iamModelExchanging,
    IamLoginStage.loadingModels => appL10n.iamLoadingModels,
    IamLoginStage.modelsReady => appL10n.iamModelsReadyWaiting(modelCount),
    IamLoginStage.injecting => appL10n.iamInjecting,
    IamLoginStage.done => appL10n.iamDone(accountName ?? '', modelCount),
  };
}

/// 一次如意账号登录：浏览器授权 → 换票 → 读模型 → 写进当前引擎的自定义
/// 服务商。引擎必须已连着（本机或远程主机），否则登录成果无处落。
class IamLoginController extends Notifier<IamLoginState> {
  IamAuth? _auth;
  StreamSubscription<Uri>? _links;
  IamSignIn? _pending;
  String? _pendingRelayAccount;
  int _pendingRelayHosts = 0;
  String? _pendingRelayError;
  bool _importing = false;

  @override
  IamLoginState build() {
    ref.onDispose(() {
      unawaited(_links?.cancel());
      _auth?.close();
    });
    // 引擎/远程主机随时可能连上；模型目录已经拿到时，不等登录流程，
    // 一旦后端可用就自动写入，避免“连接失败”和“模型导入失败”互相拖累。
    ref.listen<ProviderBackend?>(providerBackendProvider, (previous, next) {
      if (next != null) unawaited(_drainPending(next));
    });
    return const IamLoginState();
  }

  void reset() => state = const IamLoginState();

  /// 仅调试：从 App 沙盒 Documents/iam_debug.json 读取授权码并完成导入，
  /// 供模拟器无法点击系统“打开”确认框时使用。
  Future<void> debugFromFile() async {
    final dir = await getApplicationDocumentsDirectory();
    final file = File('${dir.path}/iam_debug.json');
    debugPrint('[iam] debug file ${file.path} exists=${await file.exists()}');
    if (!await file.exists()) return;
    try {
      final json = jsonDecode(await file.readAsString()) as Map<String, Object?>;
      await file.delete();
      await debugComplete(code: '${json['code']}', stateValue: '${json['state']}', verifier: '${json['verifier']}');
    } catch (error) {
      debugPrint('[iam] debug file failed $error');
    }
  }

  /// 仅调试：把外部已经换到的授权码直接送进同一条 finish/导入链路，
  /// 用于 UI 自动化不可用时验证模型与语音落库。不进正式入口。
  Future<void> debugComplete({required String code, required String stateValue, required String verifier}) async {
    final attempt = IamAttempt(
      state: stateValue,
      verifier: verifier,
      clientId: iamModelClientId,
      redirectUri: iamModelRedirectUriForPlatform,
      nonce: 'debug',
    );
    final auth = _auth = IamAuth(relayBase: ref.read(relayServerProvider) ?? defaultRelayServer);
    final callback = Uri.parse(attempt.redirectUri).replace(queryParameters: {'code': code, 'state': stateValue});
    try {
      final result = await auth.finish(callback, attempt);
      _pending = result;
      state = IamLoginState(
        stage: IamLoginStage.modelsReady,
        accountName: result.account.label,
        modelCount: result.models.length,
      );
      var backend = ref.read(providerBackendProvider);
      for (var i = 0; backend == null && i < 60; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 500));
        backend = ref.read(providerBackendProvider);
      }
      if (backend != null) {
        debugPrint('[iam] debug importing ${result.models.length} models');
        await _importPending(backend);
        debugPrint('[iam] debug imported stage=${state.stage} error=${state.error}');
      } else {
        debugPrint('[iam] debug models ready=${result.models.length}; waiting for backend');
      }
    } catch (error) {
      debugPrint('[iam] debug failed $error');
      rethrow;
    }
  }

  Future<void> signIn({bool modelsOnly = false}) async {
    if (state.busy) return;
    // 先取旧状态：下面会重置 stage，若再从 state 读中继账号会丢。
    final previous = state;
    final skipRelay = modelsOnly && previous.relaySignedIn;
    state = IamLoginState(
      stage: IamLoginStage.relayWaiting,
      relayAccountName: previous.relayAccountName,
      relayHostCount: previous.relayHostCount,
      relaySignedIn: previous.relaySignedIn,
    );

    _auth?.close();
    final relayBase = ref.read(relayServerProvider) ?? defaultRelayServer;
    final auth = _auth = IamAuth(relayBase: relayBase);

    String? relayAccount;
    String? relayError;
    var hostCount = 0;
    debugPrint('[iam] signIn start relay=$relayBase modelsOnly=$skipRelay');
    try {
      // ① 中继登录：IAM code → 中继账号 → 设备注册。
      // 中继已经登录时只补模型侧，避免再让用户输一次密码。
      if (skipRelay) {
        relayAccount = previous.relayAccountName;
        hostCount = previous.relayHostCount;
      } else if (!await auth.isClientRegistered(
        clientId: iamRelayClientId,
        redirectUri: iamRelayRedirectUriForPlatform,
        scope: iamRelayScope,
      )) {
        // 中继的 IAM 客户端在服务端没注册：内嵌浏览器只会停在一页 invalid_client，
        // 用户退不出来。跳过中继，先把如意账号和模型登录做完。
        relayError = appL10n.iamErrRelayClientMissing;
        debugPrint('[iam] relay client unregistered, models only');
      } else {
        final relayAttempt = newIamAttempt(clientId: iamRelayClientId, redirectUri: iamRelayRedirectUriForPlatform);
        // 中继是机密客户端，scope 只用它在 IAM 后台登记的 openid profile email。
        final relayCallback = await _authorize(relayAttempt, prompt: 'login', scope: iamRelayScope);
        debugPrint(
          '[iam] relay callback error=${relayCallback.queryParameters['error']} code=${relayCallback.queryParameters['code'] != null}',
        );
        state = IamLoginState(stage: IamLoginStage.relayExchanging);

        state = IamLoginState(stage: IamLoginStage.relayRegistering);
        // 中继只负责远程主机和设备注册；它不可用时，模型授权与目录仍是
        // 独立的 IAM 链路，不能让中继的故障把模型入口一起挡掉。
        try {
          final relayUser = await ref
              .read(relayAccountProvider.notifier)
              .signInWithIamOidc(
                code: relayCallback.queryParameters['code'] ?? '',
                codeVerifier: relayAttempt.verifier,
                redirectUri: relayAttempt.redirectUri,
                nonce: relayAttempt.nonce,
              );
          relayAccount = relayUser.displayName;
          final account = ref.read(relayAccountProvider).value;
          hostCount = account?.hosts.length ?? 0;
          debugPrint('[iam] relay ok user=$relayAccount hosts=$hostCount');

          // 已 pin 的在线 Host 可以无感连上；首次连接仍需用户核对指纹。
          // 用户解绑过主机或关闭「连接上次使用的主机」后，登录只恢复账号与主机
          // 列表，必须由用户手动点选，避免解绑后又被自动连回去。
          final pinned = account?.hosts.where((h) => h.online && h.trust == RelayTrust.pinned).firstOrNull;
          if (pinned != null && ref.read(remoteAutoConnectProvider)) {
            ref.read(activeHostProvider.notifier).select(HostRef.relay(pinned.id, name: pinned.name));
          }
        } on HostLinkError catch (error) {
          relayError = error.message;
          debugPrint('[iam] relay unavailable, continue with models: ${error.detail ?? error.message}');
        } catch (error) {
          relayError = appL10n.iamErrGeneric;
          debugPrint('[iam] relay failed, continue with models: $error');
        }
      }

      // ② 模型侧第二次授权。IAM 会话还在时 prompt=none 可静默完成。
      state = IamLoginState(
        stage: IamLoginStage.modelWaiting,
        relayAccountName: relayAccount,
        relayHostCount: hostCount,
        relaySignedIn: relayAccount != null,
        error: relayError,
      );
      var modelAttempt = newIamAttempt(clientId: iamModelClientId, redirectUri: iamModelRedirectUriForPlatform);
      var modelCallback = await _authorize(modelAttempt, prompt: 'none', scope: iamModelScope);
      debugPrint(
        '[iam] model none error=${modelCallback.queryParameters['error']} code=${modelCallback.queryParameters['code'] != null}',
      );
      if (_needsInteraction(modelCallback)) {
        modelAttempt = newIamAttempt(clientId: iamModelClientId, redirectUri: iamModelRedirectUriForPlatform);
        modelCallback = await _authorize(modelAttempt, prompt: 'login', scope: iamModelScope);
        debugPrint(
          '[iam] model login error=${modelCallback.queryParameters['error']} code=${modelCallback.queryParameters['code'] != null}',
        );
      }

      state = IamLoginState(
        stage: IamLoginStage.modelExchanging,
        relayAccountName: relayAccount,
        relayHostCount: hostCount,
        relaySignedIn: relayAccount != null,
      );
      final result = await auth.finish(modelCallback, modelAttempt);
      debugPrint('[iam] finish ok account=${result.account.label} models=${result.models.length}');

      // 先把 Key 与模型落进直连模式的本地供应商：没有引擎、没连主机也能立刻用。
      try {
        await importRuyiSignIn(ref, result);
        await rememberRuyiVoiceModels(ref, result.voiceModels, key: result.key.value);
      } catch (error) {
        debugPrint('[iam] direct import failed: $error');
      }

      _pending = result;
      _pendingRelayAccount = relayAccount;
      _pendingRelayHosts = hostCount;
      _pendingRelayError = relayError;
      state = IamLoginState(
        stage: IamLoginStage.modelsReady,
        accountName: result.account.label,
        modelCount: result.models.length,
        relayAccountName: relayAccount,
        relayHostCount: hostCount,
        relaySignedIn: relayAccount != null,
        error: relayError,
      );
      // 浏览器授权会把 App 压到后台；回来时底层 socket 可能已经断了。
      // 主动踢一次连接，而不是把“模型导入”当成登录失败。
      final host = ref.read(activeHostProvider);
      if (!host.isLocal) {
        try {
          ref.read(remoteConnectionProvider(host).notifier).retry();
        } catch (error) {
          debugPrint('[iam] reconnect kick skipped: $error');
        }
      }

      // 目录已经拿到；后端不可用不算登录失败。主机/引擎稍后连上时，
      // build 里的 providerBackendProvider 监听会继续写入模型。
      final backend = ref.read(providerBackendProvider);
      if (backend != null) {
        await _importPending(backend);
      } else {
        // 直连供应商已经拿到 Key 与完整目录：没有引擎也等于登录完成，
        // 不再把「等主机连接」当成一次登录没做完。
        debugPrint('[iam] direct provider saved, engine absent: done');
        state = IamLoginState(
          stage: IamLoginStage.done,
          accountName: result.account.label,
          modelCount: result.models.length,
          relayAccountName: relayAccount,
          relayHostCount: hostCount,
          relaySignedIn: relayAccount != null,
          error: relayError,
        );
      }
    } on TimeoutException {
      state = IamLoginState(
        stage: IamLoginStage.idle,
        relayAccountName: relayAccount,
        relayHostCount: hostCount,
        relaySignedIn: relayAccount != null,
        error: appL10n.iamErrCancelled,
      );
    } on IamAuthException catch (error) {
      debugPrint('[iam] failed IamAuthException ${error.error} ${error.detail}');
      state = IamLoginState(
        stage: IamLoginStage.idle,
        relayAccountName: relayAccount,
        relayHostCount: hostCount,
        relaySignedIn: relayAccount != null,
        error: _message(error),
      );
    } on ProviderFailure catch (error) {
      state = IamLoginState(
        stage: IamLoginStage.idle,
        relayAccountName: relayAccount,
        relayHostCount: hostCount,
        relaySignedIn: relayAccount != null,
        error: error.message,
      );
    } catch (error, stack) {
      debugPrint('[iam] failed ${error.runtimeType} $error');
      debugPrint('[iam] stack ${stack.toString().split('\n').take(4).join(' | ')}');
      state = IamLoginState(
        stage: IamLoginStage.idle,
        relayAccountName: relayAccount,
        relayHostCount: hostCount,
        relaySignedIn: relayAccount != null,
        error: appL10n.iamErrGeneric,
      );
    } finally {
      await _links?.cancel();
      _links = null;
    }
  }

  Future<void> _drainPending(ProviderBackend backend) async {
    if (_importing || _pending == null || state.stage == IamLoginStage.done) return;
    await _importPending(backend);
  }

  /// 把已拿到的模型目录写进当前引擎；失败只影响导入，不改写中继登录状态。
  Future<void> _importPending(ProviderBackend backend) async {
    final result = _pending;
    if (result == null || _importing) return;
    _importing = true;
    final relayAccount = _pendingRelayAccount;
    final relayHosts = _pendingRelayHosts;
    final relayError = _pendingRelayError;
    state = IamLoginState(
      stage: IamLoginStage.injecting,
      accountName: result.account.label,
      modelCount: result.models.length,
      relayAccountName: relayAccount,
      relayHostCount: relayHosts,
      relaySignedIn: relayAccount != null,
    );
    try {
      final existing = (await backend.read())?.profiles.where(
        (p) => (p.baseUrl == iamApiBase || p.route == iamProviderRoute) && providerRoutePattern.hasMatch(p.route),
      );
      final profile = existing == null || existing.isEmpty ? null : existing.first;
      final providerId = await ref
          .read(providerActionsProvider)
          .save(
            ProviderDraft(
              name: appL10n.iamProviderName,
              api: ProviderApi.openaiCompletions,
              baseUrl: iamApiBase,
              apiKey: result.key.value,
              models: [
                for (final model in result.models)
                  ProviderModelSpec(
                    id: model.id,
                    name: model.name,
                    contextWindow: model.contextWindow,
                    maxTokens: model.maxTokens,
                    input: model.input,
                  ),
              ],
            ),
            existing: profile == null ? null : CustomProvider.fromProfile(profile),
          );

      if (!ref.read(settingsProvider).hasModelAccess) {
        await ref.read(onboardingPrefsProvider.notifier).setKeySkipped(true);
      }
      // 语音目录是附加能力：失败只留日志，不能把已经写好的模型判成登录失败。
      try {
        await ref.read(ruyiVoiceAutoConfigProvider).apply(key: result.key.value, models: result.voiceModels);
        debugPrint(
          '[iam] voice models tts=${result.voiceModels.where((m) => m.kind == 'tts').length} '
          'asr=${result.voiceModels.where((m) => m.kind == 'asr').length}',
        );
      } catch (error) {
        debugPrint('[iam] voice config skipped: $error');
      }
      _pending = null;
      state = IamLoginState(
        stage: IamLoginStage.done,
        accountName: result.account.label,
        modelCount: result.models.length,
        providerId: providerId,
        relayAccountName: relayAccount,
        relayHostCount: relayHosts,
        relaySignedIn: relayAccount != null,
        error: relayError,
      );
    } on ProviderFailure catch (error) {
      debugPrint('[iam] import failed ProviderFailure ${error.message}');
      state = IamLoginState(
        stage: IamLoginStage.idle,
        accountName: result.account.label,
        modelCount: result.models.length,
        relayAccountName: relayAccount,
        relayHostCount: relayHosts,
        relaySignedIn: relayAccount != null,
        error: error.message,
      );
    } catch (error, stack) {
      debugPrint('[iam] import failed ${error.runtimeType} $error');
      debugPrint('[iam] import stack ${stack.toString().split('\n').take(4).join(' | ')}');
      state = IamLoginState(
        stage: IamLoginStage.idle,
        accountName: result.account.label,
        modelCount: result.models.length,
        relayAccountName: relayAccount,
        relayHostCount: relayHosts,
        relaySignedIn: relayAccount != null,
        error: appL10n.iamErrGeneric,
      );
    } finally {
      _importing = false;
    }
  }

  /// 打开系统登录框等回调。iOS 用 `ASWebAuthenticationSession`，授权结束
  /// 自动回跳；没有该 channel 的平台回退到外部浏览器 + AppLinks。
  Future<Uri> _authorize(IamAttempt attempt, {required String prompt, required String scope}) async {
    final authorize = iamAuthorizeUri(attempt, prompt: prompt, scope: scope);
    const browser = IamWebAuth();
    try {
      return await browser.authorize(authorize, callbackUri: attempt.redirectUri).timeout(const Duration(minutes: 5));
    } on MissingPluginException {
      return _authorizeWithLinks(authorize, Uri.parse(attempt.redirectUri));
    } on PlatformException catch (error) {
      if (error.code == 'CANCELED') {
        throw const IamAuthException(IamAuthError.cancelled, 'browser');
      }
      throw const IamAuthException(IamAuthError.network, 'browser');
    } on TimeoutException {
      await browser.cancel();
      rethrow;
    }
  }

  Future<Uri> _authorizeWithLinks(Uri authorize, Uri expectedCallback) async {
    final callback = Completer<Uri>();
    final subscription = ref.read(appLinksProvider).links.listen((uri) {
      if (uri.scheme == expectedCallback.scheme &&
          uri.host == expectedCallback.host &&
          uri.path == expectedCallback.path &&
          !callback.isCompleted) {
        callback.complete(uri);
      }
    });
    _links = subscription;
    try {
      if (!await launchUrl(authorize, mode: LaunchMode.externalApplication)) {
        throw const IamAuthException(IamAuthError.network, 'browser');
      }
      return await callback.future.timeout(const Duration(minutes: 5));
    } finally {
      await subscription.cancel();
      if (identical(_links, subscription)) _links = null;
    }
  }

  static bool _needsInteraction(Uri callback) {
    final error = callback.queryParameters['error'];
    if (error == null || error.isEmpty) return false;
    // `prompt=none` must never show UI. Any error other than a temporary
    // outage means the next step needs an explicit login, including
    // `login_required` (no SSO session) and `access_denied` (no consent yet).
    return error != 'temporarily_unavailable';
  }

  String _message(IamAuthException error) => switch (error.error) {
    IamAuthError.network => error.detail == 'browser' ? appL10n.iamErrBrowser : appL10n.iamErrNetwork,
    IamAuthError.cancelled => appL10n.iamErrCancelled,
    IamAuthError.rejected => error.detail == 'engine' ? appL10n.iamErrEngine : appL10n.iamErrRejected,
    IamAuthError.twoFactor => appL10n.iamErrTwoFactor,
    IamAuthError.noKey => appL10n.iamErrNoKey,
    IamAuthError.noModels => appL10n.iamErrNoModels,
  };
}

/// 新登录写入的服务商 route；再登录时按同一条 route 更新模型列表。
const iamProviderRoute = 'ruyi-account';

final iamLoginProvider = NotifierProvider<IamLoginController, IamLoginState>(IamLoginController.new);
