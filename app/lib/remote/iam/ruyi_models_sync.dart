import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../direct/direct_model_catalog.dart';
import '../../direct/direct_models.dart';
import '../../direct/direct_ruyi_account.dart';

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

  /// 本地供应商里的模型清单是否被改写。
  final bool changed;
  final int modelCount;

  /// 节流/并发/还没有如意账号，没有发请求。
  final bool skipped;

  /// 端点明确拒绝了这把 Key（401/403）。
  final bool signedOut;

  final String? error;
}

/// 两份模型 id 清单是否等价：顺序也算，端点每次返回的顺序就是推荐顺序。
@visibleForTesting
bool ruyiModelsDiffer(List<String> current, List<String> next) {
  if (current.length != next.length) return true;
  for (var i = 0; i < current.length; i++) {
    if (current[i] != next[i]) return true;
  }
  return false;
}

/// 如意账号模型目录的静默同步。
///
/// 目录直接写进直连模式的本地供应商（App 自己的存储），不经过 dsh 引擎：
/// 手机没引擎、没连主机时也能拿到最新清单并立刻选模型。
class RuyiModelsSync {
  RuyiModelsSync(this._ref);

  final Ref _ref;
  final DirectModelCatalog _catalog = DirectModelCatalog();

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
    final notifier = _ref.read(directProvidersProvider.notifier);
    await notifier.load();
    final provider = directRuyiProviderOf(_ref.read(directProvidersProvider));
    if (provider == null) return const RuyiModelsRefresh(skipped: true);

    final List<String> models;
    try {
      models = await _catalog.fetchChatModels(baseUrl: provider.baseUrl, apiKey: provider.apiKey);
    } on DirectModelCatalogException catch (error) {
      final signedOut = error.statusCode == 401 || error.statusCode == 403;
      debugPrint('[ruyi-models] discover failed reason=$reason status=${error.statusCode} signedOut=$signedOut');
      return RuyiModelsRefresh(signedOut: signedOut, error: 'HTTP ${error.statusCode}');
    } catch (error) {
      debugPrint('[ruyi-models] discover failed reason=$reason $error');
      return RuyiModelsRefresh(error: '$error');
    }

    if (models.isEmpty) {
      debugPrint('[ruyi-models] empty catalog reason=$reason, keep the stored one');
      return RuyiModelsRefresh(modelCount: provider.models.length);
    }
    if (!ruyiModelsDiffer(provider.models, models)) {
      debugPrint('[ruyi-models] unchanged reason=$reason models=${models.length}');
      return RuyiModelsRefresh(modelCount: models.length);
    }

    final updated = await updateDirectRuyiModels(_ref, models);
    if (updated == null) return RuyiModelsRefresh(modelCount: models.length, error: 'provider-gone');
    debugPrint('[ruyi-models] updated reason=$reason models=${models.length}');
    return RuyiModelsRefresh(changed: true, modelCount: models.length);
  }
}

final ruyiModelsSyncProvider = Provider<RuyiModelsSync>(RuyiModelsSync.new);
