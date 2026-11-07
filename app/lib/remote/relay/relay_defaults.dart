/// 默认中继地址与相关派生值。
///
/// 构建时可覆盖：
///   flutter build apk --dart-define=DSH_DEFAULT_RELAY=https://relay.example.com
///
/// 不传则沿用托管的 `dsh.r2049.cn`，因此默认构建行为与以前一致。
library;

const defaultRelayServer = String.fromEnvironment(
  'DSH_DEFAULT_RELAY',
  defaultValue: 'https://dsh.r2049.cn',
);

/// [defaultRelayServer] 的主机名，供 UI 标签使用，避免再写死域名。
final String defaultRelayHost = Uri.parse(defaultRelayServer).host;

/// 任意中继地址的主机名；解析失败时原样返回，便于日志与提示。
String relayHostOf(String serverUrl) {
  final uri = Uri.tryParse(serverUrl.trim());
  final host = uri?.host;
  return host == null || host.isEmpty ? serverUrl : host;
}

/// 当前中继的网页版控制台地址。
///
/// 中继对任何非 API 的 GET 都返回同一个 SPA（`/app` 走前端路由），所以自建
/// 中继同样提供控制台。这里必须跟着当前服务器走：写死托管域名会把自建用户
/// 送到别人的站点上。
String relayConsoleUrl(String serverUrl) {
  final base = serverUrl.trim().replaceFirst(RegExp(r'/+$'), '');
  return '$base/app';
}
