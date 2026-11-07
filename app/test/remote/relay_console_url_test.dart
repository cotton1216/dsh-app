// 网页控制台地址必须跟随当前中继，而不是写死托管域名。
//
// 中继对任何非 API 的 GET 都回同一个 SPA，所以自建中继也有 `/app`。写死
// `dsh.r2049.cn` 会把自建用户送到别人的站点上（而且看起来像"自己的控制台"）。

import 'package:dsh_app/remote/relay/relay_defaults.dart';
import 'package:dsh_app/state/app_info.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('自建中继的控制台就在它自己的 /app 下', () {
    expect(
      relayConsoleUrl('https://118.196.18.181:8443'),
      'https://118.196.18.181:8443/app',
    );
  });

  test('末尾斜杠不会拼出双斜杠', () {
    expect(relayConsoleUrl('https://relay.example.com/'), 'https://relay.example.com/app');
    expect(relayConsoleUrl('  https://relay.example.com//  '), 'https://relay.example.com/app');
  });

  test('默认（托管）中继的控制台与托管的控制台地址同源', () {
    expect(
      relayHostOf(relayConsoleUrl(defaultRelayServer)),
      relayHostOf(AppInfo.remoteConsole),
      reason: '默认中继是托管服务商，两者的主机名必须一致',
    );
  });

  test('自建中继不会被误判成托管方', () {
    expect(
      relayHostOf(relayConsoleUrl('https://118.196.18.181:8443')),
      isNot(relayHostOf(AppInfo.remoteConsole)),
      reason: '自建地址不该被当成第三方页面',
    );
  });
}
