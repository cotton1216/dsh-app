import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../l10n/l10n.dart';
import '../../links/app_links.dart';
import '../../state/hosts_state.dart';
import '../../state/onboarding_state.dart';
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
    IamLoginStage.injecting => appL10n.iamInjecting,
    IamLoginStage.done => appL10n.iamDone(accountName ?? '', modelCount),
  };
}

/// 一次如意账号登录：浏览器授权 → 换票 → 读模型 → 写进当前引擎的自定义
/// 服务商。引擎必须已连着（本机或远程主机），否则登录成果无处落。
class IamLoginController extends Notifier<IamLoginState> {
  IamAuth? _auth;
  StreamSubscription<Uri>? _links;

  @override
  IamLoginState build() {
    ref.onDispose(() {
      unawaited(_links?.cancel());
      _auth?.close();
    });
    return const IamLoginState();
  }

  void reset() => state = const IamLoginState();

  Future<void> signIn({bool modelsOnly = false}) async {
    if (state.busy) return;
    final skipRelay = modelsOnly && state.relaySignedIn;
    state = const IamLoginState(stage: IamLoginStage.relayWaiting);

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
        relayAccount = state.relayAccountName;
        hostCount = state.relayHostCount;
      } else {
        final relayAttempt = newIamAttempt(clientId: iamRelayClientId, redirectUri: iamRelayRedirectUriForPlatform);
        final relayCallback = await _authorize(relayAttempt, prompt: 'login');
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
      var modelCallback = await _authorize(modelAttempt, prompt: 'none');
      debugPrint(
        '[iam] model none error=${modelCallback.queryParameters['error']} code=${modelCallback.queryParameters['code'] != null}',
      );
      if (_needsInteraction(modelCallback)) {
        modelAttempt = newIamAttempt(clientId: iamModelClientId, redirectUri: iamModelRedirectUriForPlatform);
        modelCallback = await _authorize(modelAttempt, prompt: 'login');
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

      state = IamLoginState(
        stage: IamLoginStage.loadingModels,
        accountName: result.account.label,
        modelCount: result.models.length,
        relayAccountName: relayAccount,
        relayHostCount: hostCount,
        relaySignedIn: relayAccount != null,
      );
      final backend = await _waitForBackend();
      if (backend == null) {
        throw const IamAuthException(IamAuthError.rejected, 'engine');
      }

      state = IamLoginState(
        stage: IamLoginStage.injecting,
        accountName: result.account.label,
        modelCount: result.models.length,
        relayAccountName: relayAccount,
        relayHostCount: hostCount,
        relaySignedIn: relayAccount != null,
      );
      final existing = (await backend.read())?.profiles.where(
        (p) => p.baseUrl == iamApiBase || p.route == iamProviderRoute,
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

      // 登录本身就是“已经有模型可用”：哪怕引擎没把 Key 记到手机侧，
      // 也不要再让引导页卡在输入 Key。
      if (!ref.read(settingsProvider).hasModelAccess) {
        await ref.read(onboardingPrefsProvider.notifier).setKeySkipped(true);
      }
      // 语音目录单独配置到“朗读 / 她的声音”；不覆盖用户自己选的服务。
      await ref.read(ruyiVoiceAutoConfigProvider).apply(key: result.key.value, models: result.voiceModels);
      debugPrint(
        '[iam] voice models tts=${result.voiceModels.where((m) => m.kind == 'tts').length} '
        'asr=${result.voiceModels.where((m) => m.kind == 'asr').length}',
      );
      state = IamLoginState(
        stage: IamLoginStage.done,
        accountName: result.account.label,
        modelCount: result.models.length,
        providerId: providerId,
        relayAccountName: relayAccount,
        relayHostCount: hostCount,
        relaySignedIn: relayAccount != null,
        error: relayError,
      );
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

  /// 打开系统登录框等回调。iOS 用 `ASWebAuthenticationSession`，授权结束
  /// 自动回跳；没有该 channel 的平台回退到外部浏览器 + AppLinks。
  Future<Uri> _authorize(IamAttempt attempt, {required String prompt}) async {
    final authorize = iamAuthorizeUri(attempt, prompt: prompt);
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
    // `prompt=none` must never show UI. Anything except an explicit user
    // denial or a temporary outage means the session needs a visible login.
    return error != 'access_denied' && error != 'temporarily_unavailable';
  }

  /// 等当前引擎连上（登录前可能刚开始启动）。最多 45 秒。
  Future<ProviderBackend?> _waitForBackend() async {
    for (var i = 0; i < 90; i++) {
      final backend = ref.read(providerBackendProvider);
      if (backend != null) return backend;
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
    return null;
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
