import 'package:flutter/services.dart';

/// 系统 OIDC 登录框（iOS 的 `ASWebAuthenticationSession`）。
///
/// 共享 Safari 登录态并在授权结束时自动回跳，避免外部浏览器里
/// “在 DSH Go 中打开”的确认，也让第二次 `prompt=none` 能复用 SSO Cookie。
/// 其他平台没有这个 channel，调用方会回退到 `url_launcher` + `AppLinks`。
class IamWebAuth {
  const IamWebAuth();

  static const _channel = MethodChannel('dsh/auth');

  Future<Uri> authorize(Uri url, {required String callbackUri}) async {
    final callbackUrl = Uri.parse(callbackUri);
    final raw = await _channel.invokeMethod<String>('authorize', {
      'url': url.toString(),
      'callbackScheme': callbackUrl.scheme,
      'callbackHost': callbackUrl.host,
      'callbackPath': callbackUrl.path,
    });
    final callback = raw == null ? null : Uri.tryParse(raw);
    if (callback == null) {
      throw const FormatException('authorization returned no callback URL');
    }
    return callback;
  }

  Future<void> cancel() async {
    try {
      await _channel.invokeMethod<void>('cancel');
    } on MissingPluginException {
      // 非 iOS 平台没有系统登录框。
    }
  }
}
