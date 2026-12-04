import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../direct/direct_models.dart';
import '../../direct/direct_ruyi_account.dart';
import 'ruyi_models_sync.dart';

enum RuyiAccountState {
  /// 还没看过（刚启动）。
  unknown,

  /// 正在核对本地这把 Key。
  checking,

  /// 本地有如意账号，端点也接受了它的 Key。
  signedIn,

  /// 没有如意账号，或端点拒绝了 Key：需要走一次如意登录。
  signedOut,

  /// 有账号但这次核对没得到结论（离线）。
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
/// 判定口径：直连模式的本地供应商里有如意账号、Key 非空，并且端点接受了它。
/// 只看手机自己的存储，与有没有引擎、有没有连远程主机都无关。
class RuyiAccountGate extends Notifier<RuyiAccountStatus> {
  bool _verified = false;

  @override
  RuyiAccountStatus build() {
    // 本地配置是同步可读的，启动就判一次。
    Future.microtask(() => unawaited(verify()));
    return const RuyiAccountStatus();
  }

  Future<void> verify({bool force = false}) async {
    if (state.state == RuyiAccountState.checking) return;
    if (_verified && !force && state.state != RuyiAccountState.unknown) return;
    _verified = true;
    state = RuyiAccountStatus(state: RuyiAccountState.checking, modelCount: state.modelCount);

    final notifier = ref.read(directProvidersProvider.notifier);
    try {
      await notifier.load();
    } catch (error) {
      debugPrint('[ruyi-gate] providers unreadable: $error');
      state = RuyiAccountStatus(state: RuyiAccountState.unreachable, error: '$error');
      return;
    }

    final provider = directRuyiProviderOf(ref.read(directProvidersProvider));
    if (provider == null) {
      debugPrint('[ruyi-gate] no ruyi account stored: signed out');
      state = const RuyiAccountStatus(state: RuyiAccountState.signedOut);
      return;
    }
    if (provider.apiKey.isEmpty) {
      debugPrint('[ruyi-gate] ruyi account has no key: signed out');
      state = const RuyiAccountStatus(state: RuyiAccountState.signedOut, error: 'missing-key');
      return;
    }

    // 顺便用这把 Key 拉一次目录：既核对了 Key，也把模型清单同步成最新的。
    final refresh = await ref.read(ruyiModelsSyncProvider).refresh(reason: RuyiRefreshReason.launch, force: true);
    if (refresh.signedOut) {
      state = RuyiAccountStatus(state: RuyiAccountState.signedOut, error: refresh.error);
      return;
    }
    // 离线拿到不了结论时，只要本地还有配置和清单就算登录着，照常用。
    state = RuyiAccountStatus(
      state: RuyiAccountState.signedIn,
      modelCount: refresh.modelCount > 0 ? refresh.modelCount : provider.models.length,
      error: refresh.error,
    );
  }

  /// 登录页走完授权：配置已经写进直连供应商。
  void markSignedIn({required int modelCount}) {
    _verified = true;
    state = RuyiAccountStatus(state: RuyiAccountState.signedIn, modelCount: modelCount);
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
