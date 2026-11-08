// IAM 登录的深链回跳：`dshgo://auth/callback`。
//
// 注册在 home shell 里，而不是登录页里 —— 系统浏览器登录期间 Android 可能
// 回收 App，回跳时页面还不存在；常驻的 handler 先把链接接住，再由
// IamOidcFlow 决定是交给页面，还是提示「登录已中断，请重新发起」。
//
// 原生投递：Android links/LinksPlugin.kt（已有）；iOS Runner/AppDelegate.swift
// 的 `dsh/links` 通道 + Info.plist 的 CFBundleURLTypes。

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../links/app_links.dart';
import '../../remote/relay/iam_oidc_flow.dart';

/// 画不出东西：和 LinkHost 一起放在 home shell 的 Stack 里。
class IamLinkHost extends ConsumerStatefulWidget {
  const IamLinkHost({super.key});

  @override
  ConsumerState<IamLinkHost> createState() => _IamLinkHostState();
}

class _IamLinkHostState extends ConsumerState<IamLinkHost> {
  late final VoidCallback _off;

  @override
  void initState() {
    super.initState();
    _off = ref.read(linkRouterProvider).registerLinkHandler(iamOidcCallbackRoute, _callback);
  }

  Future<bool> _callback(Uri uri) async {
    final flow = ref.read(iamOidcFlowProvider);
    if (!flow.deliver(uri)) return false; // 不是 IAM 回跳：别吞掉别人的链接
    if (!flow.hasActive && mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text(context.l10n.iamLoginInterrupted)),
      );
    }
    return true;
  }

  @override
  void dispose() {
    _off();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
