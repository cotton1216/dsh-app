// 客户端分页回归：`listHosts` 必须跟随 nextCursor 读完所有页，
// 同时兼容“老服务端一次返回全量、没有 nextCursor”的行为。
import 'dart:convert';
import 'dart:io';

import 'package:dsh_remote/dsh_remote.dart';
import 'package:test/test.dart';

Map<String, Object?> _host(int index) => {
  'deviceId': 'device-${index.toString().padLeft(3, '0')}',
  'name': 'host-$index',
  'role': 'host',
  'platform': 'linux',
  'membershipId': 'account:test',
  'online': index.isEven,
  'clientVersion': '0.6.3',
  'harnessVersion': '0.2.2',
  'lastSeenAt': 1730000000000,
};

class _FakeServer {
  _FakeServer(this._server) {
    _server.listen((request) async {
      requests.add(request.uri.queryParameters);
      final cursor = request.uri.queryParameters['cursor'];
      final limit = int.tryParse(request.uri.queryParameters['limit'] ?? '') ?? 0;
      late Map<String, Object?> body;
      if (onRequest != null) {
        body = onRequest!(cursor, limit);
      } else {
        body = _paged(cursor, limit);
      }
      request.response
        ..statusCode = 200
        ..headers.contentType = ContentType.json
        ..write(jsonEncode(body));
      await request.response.close();
    });
  }

  final HttpServer _server;
  final List<Map<String, String>> requests = [];
  Map<String, Object?> Function(String? cursor, int limit)? onRequest;

  Uri get url => Uri.parse('http://127.0.0.1:${_server.port}');

  /// 3 页：2 + 2 + 1，游标为不透明串。
  Map<String, Object?> _paged(String? cursor, int limit) {
    const pages = {
      null: ['c1', [0, 1]],
      'c1': ['c2', [2, 3]],
      'c2': [null, [4]],
    };
    final page = pages[cursor];
    if (page == null) return {'items': <Object?>[], 'nextCursor': null};
    final ids = page[1] as List<int>;
    return {
      'items': ids.map(_host).toList(),
      'nextCursor': page[0] as String?,
    };
  }

  Future<void> close() => _server.close(force: true);
}

void main() {
  late _FakeServer server;
  late RemoteServerApi api;

  setUp(() async {
    server = _FakeServer(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));
    api = RemoteServerApi(server.url);
  });

  tearDown(() async {
    api.close();
    await server.close();
  });

  test('跟随 nextCursor 读完所有页', () async {
    final hosts = await api.listHosts('token');
    expect(hosts.map((h) => h.deviceId), ['device-000', 'device-001', 'device-002', 'device-003', 'device-004']);
    expect(hosts.first.online, isTrue);
    expect(hosts[1].online, isFalse);
    expect(server.requests.length, 3, reason: '应请求三页');
    expect(server.requests[0]['cursor'], isNull);
    expect(server.requests[1]['cursor'], 'c1');
    expect(server.requests[2]['cursor'], 'c2');
    expect(server.requests.every((q) => q['limit'] == '100'), isTrue, reason: '每页都请求最大页长');
  });

  test('老服务端无 nextCursor 时只请求一次', () async {
    server.onRequest = (_, _) => {
      'items': [_host(0), _host(1)],
    };
    final hosts = await api.listHosts('token');
    expect(hosts.length, 2);
    expect(server.requests.length, 1);
  });

  test('服务端重复返回同一游标时报错而不是死循环', () async {
    server.onRequest = (_, _) => {'items': [_host(0)], 'nextCursor': 'same'};
    await expectLater(
      api.listHosts('token'),
      throwsA(isA<RemoteApiException>().having((e) => e.code, 'code', 'INVALID_MESSAGE')),
    );
    expect(server.requests.length, 2, reason: '第二次拿到重复游标即停');
  });
}
