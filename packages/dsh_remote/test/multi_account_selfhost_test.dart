// Integration test against an isolated, loopback-only multi-account Server.
// Set RELAY_TEST_BASE, RELAY_TEST_ALICE_PASSWORD and RELAY_TEST_BOB_PASSWORD.
// Never connects to a Host or sends model prompts.
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:dsh_remote/dsh_remote.dart';
import 'package:test/test.dart';

const _alice = 'alice@example.test';
const _bob = 'bob@example.test';
const _requestTimeout = Duration(seconds: 10);

void main() {
  test('真实 Dart 客户端在本地多账号中继上隔离、刷新、登出并切换账号', () async {
    final env = Platform.environment;
    final base = Uri.parse(
      env['RELAY_TEST_BASE'] ?? (throw StateError('缺少 RELAY_TEST_BASE')),
    );
    if (base.scheme != 'http' ||
        !{'127.0.0.1', 'localhost', '::1'}.contains(base.host) ||
        base.path.isNotEmpty && base.path != '/' ||
        base.hasQuery ||
        base.hasFragment ||
        base.userInfo.isNotEmpty) {
      throw StateError('RELAY_TEST_BASE 只能是本机 loopback HTTP origin');
    }
    final alicePassword =
        env['RELAY_TEST_ALICE_PASSWORD'] ??
        (throw StateError('缺少测试账号 Alice 密码'));
    final bobPassword =
        env['RELAY_TEST_BOB_PASSWORD'] ?? (throw StateError('缺少测试账号 Bob 密码'));
    final http = HttpClient()..connectionTimeout = _requestTimeout;
    final aliceSecrets = MemorySecretStore();
    final bobSecrets = MemorySecretStore();
    final alice = RemoteAccount(
      serverUrl: base,
      secrets: aliceSecrets,
      deviceName: 'test alice client',
    );
    final bob = RemoteAccount(
      serverUrl: base,
      secrets: bobSecrets,
      deviceName: 'test bob client',
    );
    final hostTokens = <String>[];
    try {
      final aliceHost = await _registerHost(
        http,
        base,
        _alice,
        alicePassword,
        'test alice host',
      );
      hostTokens.add(aliceHost.$2);
      final bobHost = await _registerHost(
        http,
        base,
        _bob,
        bobPassword,
        'test bob host',
      );
      hostTokens.add(bobHost.$2);

      await expectLater(
        alice.loginWithPassword(_alice, '$alicePassword-wrong'),
        throwsA(
          isA<RemoteConnectException>().having(
            (e) => e.code,
            'code',
            'AUTH_INVALID',
          ),
        ),
      );
      expect(await alice.currentUser(), isNull);

      final aliceUser = await alice.loginWithPassword(_alice, alicePassword);
      final bobUser = await bob.loginWithPassword(_bob, bobPassword);
      expect(aliceUser.account, _alice);
      expect(bobUser.account, _bob);
      expect(aliceUser.deviceId, isNot(bobUser.deviceId));
      expect((await alice.currentUser())?.account, _alice);
      expect((await bob.currentUser())?.account, _bob);
      _expectOnlyHost(await alice.listHosts(), aliceHost.$1, bobHost.$1);
      _expectOnlyHost(await bob.listHosts(), bobHost.$1, aliceHost.$1);

      final aliceAccess = await alice.accessToken();
      final bobAccess = await bob.accessToken();
      await expectLater(
        alice.api.device(aliceAccess, bobHost.$1),
        throwsA(
          isA<RemoteApiException>().having(
            (e) => e.code,
            'code',
            'DEVICE_NOT_FOUND',
          ),
        ),
      );
      await expectLater(
        bob.api.device(bobAccess, aliceHost.$1),
        throwsA(
          isA<RemoteApiException>().having(
            (e) => e.code,
            'code',
            'DEVICE_NOT_FOUND',
          ),
        ),
      );
      // A valid refresh token from account A must not refresh account B's device.
      final aliceRefresh = _refreshToken(aliceSecrets);
      final bobRefresh = _refreshToken(bobSecrets);
      await expectLater(
        alice.api.refresh(bobUser.deviceId, aliceRefresh),
        throwsA(
          isA<RemoteApiException>().having(
            (e) => e.code,
            'code',
            'AUTH_INVALID',
          ),
        ),
      );
      await expectLater(
        bob.api.refresh(aliceUser.deviceId, bobRefresh),
        throwsA(
          isA<RemoteApiException>().having(
            (e) => e.code,
            'code',
            'AUTH_INVALID',
          ),
        ),
      );

      await alice.refresh();
      await bob.refresh();
      expect(await alice.accessToken(), isNot(aliceAccess));
      expect(await bob.accessToken(), isNot(bobAccess));
      _expectOnlyHost(await alice.listHosts(), aliceHost.$1, bobHost.$1);
      _expectOnlyHost(await bob.listHosts(), bobHost.$1, aliceHost.$1);

      await alice.logout(); // Default revokes the old device and discards its identity.
      expect(await alice.currentUser(), isNull);
      await expectLater(
        alice.listHosts(),
        throwsA(
          isA<RemoteConnectException>().having(
            (e) => e.code,
            'code',
            'ACCOUNT_AUTH_REQUIRED',
          ),
        ),
      );
      final switched = await alice.loginWithPassword(_bob, bobPassword);
      expect(switched.account, _bob);
      expect(switched.deviceId, isNot(aliceUser.deviceId));
      expect((await alice.currentUser())?.account, _bob);
      _expectOnlyHost(await alice.listHosts(), bobHost.$1, aliceHost.$1);
      _expectOnlyHost(await bob.listHosts(), bobHost.$1, aliceHost.$1);
    } finally {
      try {
        await alice.logout();
      } finally {
        try {
          await bob.logout();
        } finally {
          for (final token in hostTokens) {
            try {
              await _request(
                http,
                base,
                'DELETE',
                '/api/v1/devices/self',
                bearer: token,
              );
            } on Object {
              // Preserve the test failure; a short-lived test server may already be gone.
            }
          }
          await alice.close();
          await bob.close();
          http.close(force: true);
        }
      }
    }
  },
      skip: Platform.environment['RELAY_TEST_BASE'] == null
          ? '需显式设置 RELAY_TEST_BASE 和两个测试账号密码，且仅针对隔离的本机服务运行'
          : false,
      timeout: const Timeout(Duration(minutes: 1)));
}

void _expectOnlyHost(List<RemoteHost> hosts, String ownId, String foreignId) {
  expect(hosts.map((host) => host.id), [ownId]);
  expect(hosts.single.identityKey, isNotNull);
  expect(hosts.single.trust, RemoteHostTrust.unpinned);
  expect(hosts.any((host) => host.id == foreignId), isFalse);
}

String _refreshToken(MemorySecretStore secrets) {
  final record = secrets.values.entries.singleWhere(
    (entry) => entry.key.endsWith('.credentials'),
  );
  return (jsonDecode(record.value) as Map<String, dynamic>)['refreshToken']
      as String;
}

Future<(String, String)> _registerHost(
  HttpClient http,
  Uri base,
  String email,
  String password,
  String name,
) async {
  final login = await _request(
    http,
    base,
    'POST',
    '/api/v1/auth/login',
    body: {'email': email, 'password': password},
  );
  expect(login.$1, 200, reason: '登录 $email: ${login.$2}');
  final accountToken = (login.$2 as Map<String, dynamic>)['token'] as String;
  final random = Random.secure();
  final uuid = Uint8List.fromList(
    List<int>.generate(16, (_) => random.nextInt(256)),
  );
  uuid[6] = (uuid[6] & 0x0f) | 0x40;
  uuid[8] = (uuid[8] & 0x3f) | 0x80;
  final hex = uuid.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
  final id =
      '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-'
      '${hex.substring(16, 20)}-${hex.substring(20)}';
  final key = base64Url
      .encode(
        Uint8List.fromList(List<int>.generate(32, (_) => random.nextInt(256))),
      )
      .replaceAll('=', '');
  final registration = await _request(
    http,
    base,
    'POST',
    '/api/v1/devices/register',
    bearer: accountToken,
    body: {
      'v': 1,
      'device': {
        'deviceId': id,
        'name': name,
        'role': 'host',
        'platform': 'darwin',
        'identityKey': key,
        'clientVersion': '0.1.0',
        'harnessVersion': '0.2.0',
      },
    },
  );
  expect(
    registration.$1,
    200,
    reason: '注册 $email 的测试 Host: ${registration.$2}',
  );
  final accessToken =
      (registration.$2 as Map<String, dynamic>)['accessToken'] as String;
  return (id, accessToken);
}

Future<(int, Object?)> _request(
  HttpClient http,
  Uri base,
  String method,
  String path, {
  Map<String, Object?>? body,
  String? bearer,
}) async {
  return (() async {
    final request = await http.openUrl(method, base.resolve(path));
    request.followRedirects = false;
    if (bearer != null) {
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $bearer');
    }
    if (body != null) {
      request.headers.contentType = ContentType.json;
      request.write(jsonEncode(body));
    }
    final response = await request.close();
    final text = await utf8.decodeStream(response);
    return (response.statusCode, text.isEmpty ? null : jsonDecode(text));
  })().timeout(_requestTimeout);
}
