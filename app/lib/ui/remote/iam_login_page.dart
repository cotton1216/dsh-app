import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../l10n/l10n.dart';
import '../settings/settings_widgets.dart';
import '../theme/app_icons.dart';
import '../shell/page_frame.dart';
import '../theme/theme.dart';

/// 实验性：用内嵌 WebView 走 IAM 的 `/desktop/authorize`（OAuth2 + PKCE），
/// 回调地址用 App 自定义 scheme `dshgo://iam`。
///
/// 目的只有一个：**确认 IAM 是否认移动端回调、回传的是 code 还是 access_token**。
/// 拿到结果之前不做任何令牌交换，也不落盘任何凭据。
class IamLoginPage extends StatefulWidget {
  const IamLoginPage({super.key, required this.issuer});

  /// IAM 站点根，例如 https://ai.thchengtay.com/aiserver
  final String issuer;

  @override
  State<IamLoginPage> createState() => _IamLoginPageState();
}

class _IamLoginPageState extends State<IamLoginPage> {
  static const _scheme = 'dshgo';
  late final String _verifier = _randomToken(48);
  late final String _state = _randomToken(24);
  late final WebViewController _controller;
  String? _callback;
  String? _error;

  static String _randomToken(int bytes) {
    final random = Random.secure();
    final data = List<int>.generate(bytes, (_) => random.nextInt(256));
    return base64UrlEncode(data).replaceAll('=', '');
  }

  String get _authorizeUrl {
    final challenge = base64UrlEncode(sha256.convert(utf8.encode(_verifier)).bytes).replaceAll('=', '');
    final query = {
      'redirect_uri': '$_scheme://iam',
      'state': _state,
      'code_challenge': challenge,
      'code_challenge_method': 'S256',
    };
    final base = widget.issuer.endsWith('/') ? widget.issuer.substring(0, widget.issuer.length - 1) : widget.issuer;
    return Uri.parse('$base/desktop/authorize').replace(queryParameters: query).toString();
  }

  /// 回调里只关心三个字段；其余原样展示，方便判断 IAM 的真实行为。
  Map<String, String> _describe(Uri uri) {
    final keys = ['code', 'access_token', 'refresh_token', 'state', 'error', 'error_description'];
    return {
      for (final key in keys)
        if (uri.queryParameters[key] case final value?) key: key.contains('token') ? '${value.length} 字符' : value,
    };
  }

  @override
  void initState() {
    super.initState();
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(NavigationDelegate(
        onNavigationRequest: (request) {
          final uri = Uri.tryParse(request.url);
          if (uri != null && uri.scheme == _scheme) {
            setState(() {
              _callback = uri.toString();
              _error = uri.queryParameters['error_description'] ?? uri.queryParameters['error'];
            });
            return NavigationDecision.prevent;
          }
          return NavigationDecision.navigate;
        },
      ))
      ..loadRequest(Uri.parse(_authorizeUrl));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = DshColors.of(context);
    final uri = _callback == null ? null : Uri.tryParse(_callback!);
    return AppPage.list(
      title: l10n.iamLoginTitle,
      subtitle: Text(l10n.iamLoginSubtitle),
      children: [
        if (uri != null)
          SettingsSection(
            title: l10n.iamLoginResult,
            children: [
              for (final entry in _describe(uri).entries)
                SettingsTile(icon: AppIcons.info, title: entry.key, subtitle: entry.value),
            ],
          ),
        if (_error case final e?)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text(e, style: theme.textTheme.bodySmall?.copyWith(color: colors.danger)),
          ),
        SizedBox(
          height: 520,
          child: WebViewWidget(controller: _controller),
        ),
      ],
    );
  }
}
