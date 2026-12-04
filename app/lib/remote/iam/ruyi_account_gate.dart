import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../state/providers_state.dart';
import 'ruyi_models_sync.dart';

enum RuyiAccountState {
  /// 还没看过（引擎没连上、或刚启动）。
  unknown,

  /// 正在核对已存 Key。
  checking,

  /// 引擎里有「如意账号」服务商，端点接受了它的 Key。
  signedIn,

  /// 没有如意服务商，或端点拒绝了 Key：需要走一次如意登录。
  signedOut,

  /// 有服务商但这次核对没得到结论（离线、引擎还没起来）。
  ///
  /// 不能因为网络抖动就把用户挡在登录页外面。
  unreachable,
}

class RuyiAccountStatus {
  const RuyiAccountStatus({this.state = RuyiAccountState.unknown, this.modelCount = 0, this.error});

  final RuyiAccountState state;
  final int modelCount;
  final String? error;

  bool get needsLogin => state == RuyiAccountState.signedOut;
}

/// 启动后判断「如意账号是否登录」。
///
/// 判定口径：引擎里有 `ruyi-account` 服务商、Key 已存，并且端点接受了它。
/// 只做一次联网核对；之后由 [RuyiModelsSync] 的刷新结果顺带维持状态。
class RuyiAccountGate extends Notifier<RuyiAccountStatus> {
  /// 这台手机成功登录过一次如意账号（重装或清数据后才消失）。
  ///
  /// 引擎还没连上时靠它区分「新装、从没登录过」和「老用户、这次只是没联网」：
  /// 前者先请登录，后者不拿网络抖动挡人。
  static const _signedInKey = 'ruyi_account_signed_in';

  bool _verified = false;

  Future<bool> _signedInBefore() async {
    try {
      return (await SharedPreferences.getInstance()).getBool(_signedInKey) ?? false;
    } catch (_) {
      return false;
    }
  }

  @override
  RuyiAccountStatus build() {
    // 引擎/远程主机可能在启动门决定之后才连上：连上那一刻再核对。
    ref.listen<ProviderBackend?>(providerBackendProvider, (previous, next) {
      if (next != null && previous == null) unawaited(verify());
    });
    // 启动就判一次：引擎还没连上时按「有没有登录过」判，不干等连接。
    Future.microtask(() => unawaited(verify()));
    return const RuyiAccountStatus();
  }

  Future<void> verify({bool force = false}) async {
    if (state.state == RuyiAccountState.checking) return;
    if (_verified && !force && state.state == RuyiAccountState.signedIn) return;
    _verified = true;
    state = RuyiAccountStatus(state: RuyiAccountState.checking, modelCount: state.modelCount);

    if (ref.read(providerBackendProvider) == null) {
      final seen = await _signedInBefore();
      debugPrint('[ruyi-gate] no engine yet, signed in before=$seen');
      state = RuyiAccountStatus(state: seen ? RuyiAccountState.unreachable : RuyiAccountState.signedOut);
      return;
    }

    final ProvidersSnapshot? snapshot;
    try {
      snapshot = await ref.read(customProvidersProvider.future);
    } catch (error) {
      debugPrint('[ruyi-gate] providers unreadable: $error');
      state = RuyiAccountStatus(state: RuyiAccountState.unreachable, error: '$error');
      return;
    }
    if (snapshot == null) {
      // 引擎在，但服务商快照还没读到：当作暂时不可达，不拿它拦人。
      state = const RuyiAccountStatus(state: RuyiAccountState.unreachable);
      return;
    }

    final provider = ruyiProviderOf(snapshot);
    if (provider == null) {
      debugPrint('[ruyi-gate] no ruyi provider: signed out');
      state = const RuyiAccountStatus(state: RuyiAccountState.signedOut);
      return;
    }
    if (!snapshot.keyStored(provider)) {
      debugPrint('[ruyi-gate] ruyi provider has no key: signed out');
      state = const RuyiAccountStatus(state: RuyiAccountState.signedOut, error: 'missing-key');
      return;
    }

    // 用已存 Key 拉一次目录：既核对了 Key，也顺手把模型清单同步成最新的。
    final refresh = await ref.read(ruyiModelsSyncProvider).refresh(reason: RuyiRefreshReason.launch, force: true);
    if (refresh.signedOut) {
      state = RuyiAccountStatus(state: RuyiAccountState.signedOut, error: refresh.error);
      return;
    }
    if (refresh.error != null) {
      state = RuyiAccountStatus(
        state: RuyiAccountState.unreachable,
        modelCount: provider.models.length,
        error: refresh.error,
      );
      return;
    }
    state = RuyiAccountStatus(
      state: RuyiAccountState.signedIn,
      modelCount: refresh.modelCount > 0 ? refresh.modelCount : provider.models.length,
    );
  }

  /// 登录页走完授权、模型已写进引擎。
  void markSignedIn({required int modelCount}) {
    _verified = true;
    state = RuyiAccountStatus(state: RuyiAccountState.signedIn, modelCount: modelCount);
    unawaited(
      SharedPreferences.getInstance()
          .then((prefs) => prefs.setBool(_signedInKey, true))
          .catchError((Object _) => false),
    );
  }
}

/// 距上次「稍后再说」多久之内不再弹登录页。
///
/// 跳过不等于放弃：过期后下次启动会再问一次，但不会每开一次 App 就拦一次。
const ruyiLoginSnooze = Duration(days: 3);

class RuyiLoginSnooze {
  const RuyiLoginSnooze({this.loaded = false, this.until});

  /// 已经从磁盘读过一次；未读完之前不弹登录页，避免闪一下。
  final bool loaded;
  final DateTime? until;

  bool get hidden => until?.isAfter(DateTime.now()) ?? false;
}

class RuyiLoginSnoozeController extends Notifier<RuyiLoginSnooze> {
  static const _key = 'ruyi_login_snooze_until';

  @override
  RuyiLoginSnooze build() {
    unawaited(_load());
    return const RuyiLoginSnooze();
  }

  Future<void> _load() async {
    DateTime? until;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key);
      until = raw == null ? null : DateTime.tryParse(raw);
    } catch (error) {
      debugPrint('[ruyi-gate] snooze unreadable: $error');
    }
    if (ref.mounted) state = RuyiLoginSnooze(loaded: true, until: until);
  }

  Future<void> snooze() async {
    final until = DateTime.now().add(ruyiLoginSnooze);
    state = RuyiLoginSnooze(loaded: true, until: until);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_key, until.toIso8601String());
    } catch (error) {
      debugPrint('[ruyi-gate] snooze unwritable: $error');
    }
  }

  Future<void> clear() async {
    state = const RuyiLoginSnooze(loaded: true);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_key);
    } catch (_) {}
  }
}

final ruyiAccountGateProvider = NotifierProvider<RuyiAccountGate, RuyiAccountStatus>(RuyiAccountGate.new);

final ruyiLoginSnoozeProvider = NotifierProvider<RuyiLoginSnoozeController, RuyiLoginSnooze>(
  RuyiLoginSnoozeController.new,
);
