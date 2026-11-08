import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/remote/relay/iam_oidc_flow.dart';
import 'package:dsh_app/state/app_foreground.dart';
import 'package:dsh_app/state/app_info.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/ui/remote/iam_login_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../shell/golden_harness.dart';
import 'support/fake_relay.dart';

const _browserChannel = MethodChannel('dsh/app');
const _fakeToken = 'fake-relay-session';
const _fakeAccount = 'fake-iam-account';

class _MemoryHeaders implements HttpHeaders {
  @override
  ContentType? contentType;

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _MemoryResponse implements HttpClientResponse {
  _MemoryResponse(this.statusCode, this.body);

  @override
  final int statusCode;
  final String body;

  @override
  Stream<S> transform<S>(StreamTransformer<List<int>, S> streamTransformer) =>
      Stream<List<int>>.value(utf8.encode(body)).transform(streamTransformer);

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int>)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => Stream<List<int>>.value(utf8.encode(body)).listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _MemoryRequest implements HttpClientRequest {
  _MemoryRequest(this.client);

  final _MemoryClient client;
  final content = StringBuffer();

  @override
  final HttpHeaders headers = _MemoryHeaders();

  @override
  void write(Object? object) => content.write(object);

  @override
  Future<HttpClientResponse> close() async {
    client.bodies.add(jsonDecode(content.toString()) as Map<String, dynamic>);
    return _MemoryResponse(client.statusCode, client.responseBody);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _MemoryClient implements HttpClient {
  _MemoryClient({required this.statusCode, required this.responseBody});

  final int statusCode;
  final String responseBody;
  final urls = <Uri>[];
  final bodies = <Map<String, dynamic>>[];

  @override
  Future<HttpClientRequest> postUrl(Uri url) async {
    urls.add(url);
    expect(url, Uri.parse('$defaultRelayServer/api/v1/auth/iam/oidc'));
    return _MemoryRequest(this);
  }

  @override
  void close({bool force = false}) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

Future<void> _runPageCase(
  WidgetTester tester, {
  required Future<void> Function(IamOidcFlow flow, FakeRelayBackend backend, _MemoryClient http, List<Uri> opened,
          List<bool> results)
      verify,
  int statusCode = 200,
  String responseBody = '{"token":"$_fakeToken","account":"$_fakeAccount"}',
  bool orphan = false,
}) async {
  usePhoneSurface(tester);
  final flow = IamOidcFlow();
  final backend = FakeRelayBackend();
  final http = _MemoryClient(statusCode: statusCode, responseBody: responseBody);
  final opened = <Uri>[];
  final results = <bool>[];
  if (orphan) {
    expect(flow.deliver(Uri.parse('$iamOidcRedirectUri?code=stale&state=old')), isTrue);
  }

  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(_browserChannel, (call) async {
    expect(call.method, 'openSignInBrowser');
    final arguments = call.arguments as Map<Object?, Object?>;
    opened.add(Uri.parse(arguments['url'] as String));
    return true;
  });
  try {
    await HttpOverrides.runZoned(() async {
      await tester.pumpWidget(goldenApp(
        brightness: Brightness.light,
        overrides: [
          iamOidcFlowProvider.overrideWithValue(flow),
          relayBackendProvider.overrideWithValue(backend),
          appForegroundProvider.overrideWithValue(() async {}),
        ],
        home: Scaffold(
          body: Center(
            child: ElevatedButton(
              key: const ValueKey('open-iam-login'),
              onPressed: () async {
                final result = await Navigator.of(tester.element(find.byKey(const ValueKey('open-iam-login'))))
                    .push<bool>(MaterialPageRoute(builder: (_) => const IamLoginPage()));
                if (result != null) results.add(result);
              },
              child: const Text('打开 IAM 登录'),
            ),
          ),
        ),
      ));
      await tester.tap(find.byKey(const ValueKey('open-iam-login')));
      await tester.pumpAndSettle();
      await verify(flow, backend, http, opened, results);
    }, createHttpClient: (_) => http);
  } finally {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    messenger.setMockMethodCallHandler(_browserChannel, null);
    if (flow.active case final request?) flow.end(request);
    flow.dispose();
  }
}

Uri _callback(String code, String state) => Uri.parse(
  '$iamOidcRedirectUri?code=${Uri.encodeQueryComponent(code)}&state=${Uri.encodeQueryComponent(state)}',
);

void main() {
  testWidgets('授权 URL、换票、真实账号控制器注册并返回 true', (tester) async {
    await _runPageCase(tester, verify: (flow, backend, http, opened, results) async {
      final request = flow.active!;
      expect(opened, hasLength(1));
      final uri = opened.single;
      expect(uri.scheme, 'https');
      expect(uri.path, endsWith('/api/oidc/authorize'));
      expect(uri.queryParameters, {
        'response_type': 'code',
        'scope': 'openid profile email',
        'redirect_uri': iamOidcRedirectUri,
        'code_challenge_method': 'S256',
        'client_id': AppInfo.iamOidcClientId,
        'state': request.state,
        'nonce': request.nonce,
        'code_challenge': request.challenge,
      });
      expect(uri.toString(), isNot(contains(request.verifier)));
      expect(find.text(appL10n.iamLoginWaiting), findsOneWidget);
      expect(http.urls, isEmpty);
      expect(flow.deliver(_callback('fake-one-shot-code', request.state)), isTrue);
      for (var i = 0; i < 10; i++) {
        await tester.pump();
      }
      await tester.pumpAndSettle();
      expect(http.urls, hasLength(1));
      expect(http.bodies.single, {
        'code': 'fake-one-shot-code',
        'codeVerifier': request.verifier,
        'redirectUri': iamOidcRedirectUri,
        'nonce': request.nonce,
      });
      expect(backend.accountSessionLogins, [(_fakeToken, _fakeAccount)]);
      expect(backend.user?.provider, 'iam');
      expect(results, [true]);
      expect(find.byType(IamLoginPage), findsNothing);
    });
  });

  testWidgets('state 错误立即中止，不换票也不注册', (tester) async {
    await _runPageCase(tester, verify: (flow, backend, http, opened, results) async {
      expect(opened, hasLength(1));
      expect(find.text(appL10n.iamLoginWaiting), findsOneWidget);
      expect(flow.deliver(_callback('fake-code', 'wrong-state')), isTrue);
      await tester.pumpAndSettle();
      expect(find.text(appL10n.iamLoginStateMismatch), findsOneWidget);
      expect(http.urls, isEmpty);
      expect(backend.accountSessionLogins, isEmpty);
      expect(results, isEmpty);
    });
  });

  testWidgets('预置 orphan 显示中断，不开浏览器，重新发起后进入等待', (tester) async {
    await _runPageCase(tester, orphan: true, verify: (flow, backend, http, opened, results) async {
      expect(find.text(appL10n.iamLoginInterrupted), findsOneWidget);
      expect(opened, isEmpty);
      expect(http.urls, isEmpty);
      final oldRequest = flow.active!;
      await tester.tap(find.byKey(const ValueKey('iam-restart-sign-in')));
      await tester.pumpAndSettle();
      expect(flow.active, isNot(same(oldRequest)));
      expect(flow.active!.state, isNot(oldRequest.state));
      expect(opened, [flow.active!.authorizeUri]);
      expect(find.text(appL10n.iamLoginWaiting), findsOneWidget);
      expect(backend.accountSessionLogins, isEmpty);
      expect(results, isEmpty);
    });
  });

  testWidgets('换票 404 显示中继部署者提示，不注册', (tester) async {
    await _runPageCase(
      tester,
      statusCode: 404,
      responseBody: '{"error":{"code":"METHOD_NOT_FOUND"}}',
      verify: (flow, backend, http, opened, results) async {
        expect(opened, hasLength(1));
        expect(find.text(appL10n.iamLoginWaiting), findsOneWidget);
        expect(flow.deliver(_callback('fake-code', flow.active!.state)), isTrue);
        for (var i = 0; i < 10; i++) {
          await tester.pump();
        }
        await tester.pumpAndSettle();
        expect(http.urls, hasLength(1));
        expect(http.bodies.single['code'], 'fake-code');
        expect(find.text(appL10n.iamLoginNotConfigured), findsOneWidget);
        expect(backend.accountSessionLogins, isEmpty);
        expect(results, isEmpty);
      },
    );
  });
}
