import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../l10n/l10n.dart';
import '../../links/app_links.dart';
import '../../state/onboarding_state.dart';
import '../../state/providers_state.dart';
import '../../state/settings_state.dart';
import 'iam_auth.dart';

enum IamLoginStage { idle, waiting, exchanging, loadingModels, injecting, done }

class IamLoginState {
  const IamLoginState({
    this.stage = IamLoginStage.idle,
    this.accountName,
    this.modelCount = 0,
    this.providerId,
    this.error,
  });

  final IamLoginStage stage;
  final String? accountName;
  final int modelCount;
  final String? providerId;
  final String? error;

  bool get busy =>
      stage == IamLoginStage.waiting ||
      stage == IamLoginStage.exchanging ||
      stage == IamLoginStage.loadingModels ||
      stage == IamLoginStage.injecting;

  bool get signedIn => stage == IamLoginStage.done;

  /// 按钮下面的进度文案；空闲时为 null。
  String? get statusText => switch (stage) {
    IamLoginStage.idle => null,
    IamLoginStage.waiting => appL10n.iamWaiting,
    IamLoginStage.exchanging => appL10n.iamExchanging,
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

  Future<void> signIn() async {
    if (state.busy) return;
    state = const IamLoginState(stage: IamLoginStage.waiting);

    final attempt = newIamAttempt();
    final callback = Completer<Uri>();
    _links = ref.read(appLinksProvider).links.listen((uri) {
      if (uri.scheme == iamCallbackScheme &&
          uri.host == iamCallbackHost &&
          uri.path == iamCallbackPath &&
          !callback.isCompleted) {
        callback.complete(uri);
      }
    });

    try {
      final authorize = iamAuthorizeUri(attempt);
      if (!await launchUrl(authorize, mode: LaunchMode.externalApplication)) {
        throw const IamAuthException(IamAuthError.network, 'browser');
      }
      final uri = await callback.future.timeout(const Duration(minutes: 5));
      state = IamLoginState(stage: IamLoginStage.exchanging);
      final auth = _auth ??= IamAuth();
      final result = await auth.finish(uri, attempt);

      state = IamLoginState(stage: IamLoginStage.loadingModels);
      final backend = await _waitForBackend();
      if (backend == null) throw const IamAuthException(IamAuthError.rejected, 'engine');

      state = IamLoginState(
        stage: IamLoginStage.injecting,
        accountName: result.account.label,
        modelCount: result.models.length,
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
      state = IamLoginState(
        stage: IamLoginStage.done,
        accountName: result.account.label,
        modelCount: result.models.length,
        providerId: providerId,
      );
    } on TimeoutException {
      state = IamLoginState(stage: IamLoginStage.idle, error: appL10n.iamErrCancelled);
    } on IamAuthException catch (error) {
      state = IamLoginState(stage: IamLoginStage.idle, error: _message(error));
    } on ProviderFailure catch (error) {
      state = IamLoginState(stage: IamLoginStage.idle, error: error.message);
    } catch (_) {
      state = IamLoginState(stage: IamLoginStage.idle, error: appL10n.iamErrGeneric);
    } finally {
      await _links?.cancel();
      _links = null;
    }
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
