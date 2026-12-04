import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/providers_state.dart';
import 'iam_auth.dart' show iamApiBase;
import 'iam_login_controller.dart' show iamProviderRoute;

/// 谁触发了这次静默刷新（只用于日志与节流口径）。
enum RuyiRefreshReason { launch, sheet, pick, manual }

class RuyiModelsRefresh {
  const RuyiModelsRefresh({
    this.changed = false,
    this.modelCount = 0,
    this.skipped = false,
    this.signedOut = false,
    this.error,
  });

  /// 服务商里的模型清单是否被改写（引擎会因此广播 adapters 更新）。
  final bool changed;
  final int modelCount;

  /// 节流/并发/没有如意服务商，没有发请求。
  final bool skipped;

  /// 端点明确拒绝了已存 Key（401/403）。
  final bool signedOut;

  final String? error;
}

/// 判断两份模型清单是否等价：顺序、id、展示名与三项元数据都算。
///
/// 端点每次返回的顺序就是它的推荐顺序，顺序变了也值得回写一次。
@visibleForTesting
bool ruyiModelsDiffer(List<ProviderModelSpec> current, List<ProviderModelSpec> next) {
  if (current.length != next.length) return true;
  for (var i = 0; i < current.length; i++) {
    final a = current[i];
    final b = next[i];
    if (a.id != b.id ||
        (a.name ?? '') != (b.name ?? '') ||
        a.contextWindow != b.contextWindow ||
        a.maxTokens != b.maxTokens ||
        (a.input ?? const <String>[]).join(',') != (b.input ?? const <String>[]).join(',')) {
      return true;
    }
  }
  return false;
}

/// 从已配置的服务商里认领「如意账号」：按 route 认，老配置再按 Base URL 兜底。
CustomProvider? ruyiProviderOf(ProvidersSnapshot snapshot) {
  for (final provider in snapshot.providers) {
    if (provider.id == iamProviderRoute) return provider;
  }
  for (final provider in snapshot.providers) {
    if (provider.baseUrl == iamApiBase) return provider;
  }
  return null;
}

/// 如意账号模型目录的静默同步。
///
/// 登录时写进引擎的模型清单是一份快照；后台随时可能新增、下线模型。
/// 引擎的 `llm/discoverModels` 传 `provider` 时不传 Key 就用已存凭据，
/// 所以这里不需要用户重新登录，也不需要在手机上另存明文 Key。
class RuyiModelsSync {
  RuyiModelsSync(this._ref);

  final Ref _ref;

  /// 两个触发点（开弹窗、选完模型）会连着来，30 秒内的重复请求直接复用上一次结果。
  static const throttle = Duration(seconds: 30);

  DateTime? _lastAttempt;
  Future<RuyiModelsRefresh>? _inFlight;

  Future<RuyiModelsRefresh> refresh({RuyiRefreshReason reason = RuyiRefreshReason.manual, bool force = false}) {
    final inFlight = _inFlight;
    if (inFlight != null) return inFlight;

    final last = _lastAttempt;
    if (!force && last != null && DateTime.now().difference(last) < throttle) {
      return Future.value(const RuyiModelsRefresh(skipped: true));
    }

    final run = _refresh(reason).whenComplete(() => _inFlight = null);
    _inFlight = run;
    _lastAttempt = DateTime.now();
    return run;
  }

  Future<RuyiModelsRefresh> _refresh(RuyiRefreshReason reason) async {
    // 引擎没连上时既读不到服务商也发不出请求，等下一次触发。
    if (_ref.read(providerBackendProvider) == null) return const RuyiModelsRefresh(skipped: true);
    final snapshot = await _ref.read(customProvidersProvider.future);
    if (snapshot == null) return const RuyiModelsRefresh(skipped: true);
    final provider = ruyiProviderOf(snapshot);
    if (provider == null) return const RuyiModelsRefresh(skipped: true);

    // 如意网关是 OpenAI 兼容协议；老配置里可能没写 protocol。
    final api = provider.api ?? ProviderApi.openaiCompletions;
    final List<DiscoveredModel> discovered;
    try {
      discovered = await _ref
          .read(providerActionsProvider)
          .discover(api: api, baseUrl: provider.baseUrl, existingId: provider.id)
          .then((result) => result.models);
    } on DshRemoteException catch (error) {
      final signedOut = _isUnauthorized(error.message);
      debugPrint('[ruyi-models] discover failed reason=$reason signedOut=$signedOut ${error.message}');
      return RuyiModelsRefresh(signedOut: signedOut, error: error.message);
    } catch (error) {
      debugPrint('[ruyi-models] discover failed reason=$reason $error');
      return RuyiModelsRefresh(error: '$error');
    }

    if (discovered.isEmpty) {
      debugPrint('[ruyi-models] empty catalog reason=$reason, keep the stored one');
      return const RuyiModelsRefresh();
    }

    final next = [for (final model in discovered) model.toSpec()];
    if (!ruyiModelsDiffer(provider.models, next)) {
      debugPrint('[ruyi-models] unchanged reason=$reason models=${next.length}');
      return RuyiModelsRefresh(modelCount: next.length);
    }

    try {
      await _ref
          .read(providerActionsProvider)
          .save(
            ProviderDraft(
              name: provider.displayName,
              api: api,
              baseUrl: provider.baseUrl,
              // 空的 apiKey = 保留引擎里已有的 Key。
              models: next,
              headers: provider.headers,
            ),
            existing: provider,
          );
    } on ProviderFailure catch (error) {
      debugPrint('[ruyi-models] write failed reason=$reason ${error.message}');
      return RuyiModelsRefresh(modelCount: next.length, error: error.message);
    }

    debugPrint('[ruyi-models] updated reason=$reason models=${next.length}');
    return RuyiModelsRefresh(changed: true, modelCount: next.length);
  }

  static bool _isUnauthorized(String message) =>
      RegExp(r'\b(401|403)\b').hasMatch(message) || message.contains('unauthorized');
}

/// 引擎报错里带的是 HTTP 状态，discoverModels 不收 4xx 也不重试。
/// 这里的 provider 是常量对象，读写都不持有连接。
final ruyiModelsSyncProvider = Provider<RuyiModelsSync>(RuyiModelsSync.new);
