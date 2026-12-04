import 'dart:convert';

import 'package:dsh_app/remote/iam/iam_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  group('authorize', () {
    test('uses the app client, the dshgo callback and PKCE S256', () {
      final attempt = newIamAttempt(clientId: 'dsh-remote-mobile', redirectUri: 'dshgo://auth/callback');
      final uri = iamAuthorizeUri(attempt);
      expect(uri.path, '/iam/api/oidc/authorize');
      expect(uri.queryParameters['client_id'], 'dsh-remote-mobile');
      expect(uri.queryParameters['redirect_uri'], 'dshgo://auth/callback');
      expect(uri.queryParameters['code_challenge_method'], 'S256');
      expect(uri.queryParameters['state'], attempt.state);
      expect(uri.queryParameters['code_challenge'], attempt.challenge);
      expect(attempt.verifier.length, greaterThanOrEqualTo(43));
      expect(uri.queryParameters['nonce'], attempt.nonce);
    });

    test('prompt=none is used for the second, model-side authorization', () {
      final uri = iamAuthorizeUri(
        newIamAttempt(clientId: 'dsh-remote-mobile', redirectUri: 'dshgo://auth/callback'),
        prompt: 'none',
      );
      expect(uri.queryParameters['prompt'], 'none');
    });

    test('authorize goes to the IAM host while the key API stays on AI-Server', () {
      final uri = iamAuthorizeUri(
        newIamAttempt(clientId: 'dsh-remote-mobile', redirectUri: 'dshgo://auth/callback'),
      );
      // IAM 迁到 paas；AI-Server 没搬，两者的站点根必须分开。
      expect(uri.host, 'paas.thchengtay.com');
      expect(iamApiBase, 'https://ai.thchengtay.com/aiserver/v1');
    });

    test('relay callback is the same ruyiaiapp scheme on both platforms', () {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      expect(iamRelayRedirectUriForPlatform, 'ruyiaiapp://auth/callback');
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      expect(iamRelayRedirectUriForPlatform, 'ruyiaiapp://auth/callback');
      debugDefaultTargetPlatformOverride = null;
    });

    test('model callback uses the scheme registered on each mobile platform', () {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      expect(iamModelRedirectUriForPlatform, 'ruyiai://iam/callback');
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      expect(iamModelRedirectUriForPlatform, 'dshgo://iam/callback');
      debugDefaultTargetPlatformOverride = null;
    });
  });

  group('scope per client', () {
    // IAM 在 authorize 阶段就校验 scope；中继与模型是两个 client，
    // 后台登记的 scope 不一样，用错会直接 invalid_scope。
    test('relay client asks for openid profile email', () {
      final uri = iamAuthorizeUri(
        newIamAttempt(clientId: iamRelayClientId, redirectUri: iamRelayRedirectUriForPlatform),
        scope: iamRelayScope,
      );
      expect(uri.queryParameters['client_id'], 'dsh-remote-mobile');
      expect(uri.queryParameters['scope'], 'openid profile email');
    });

    test('model client keeps openid resource_access', () {
      final uri = iamAuthorizeUri(
        newIamAttempt(clientId: iamModelClientId, redirectUri: iamModelRedirectUriForPlatform),
        scope: iamModelScope,
      );
      expect(uri.queryParameters['client_id'], 'ruyi-android');
      expect(uri.queryParameters['scope'], 'openid resource_access');
    });
  });

  group('client probe', () {
    test('invalid_client in the redirect means not registered', () async {
      final auth = IamAuth(
        client: MockClient((request) async {
          expect(request.followRedirects, isFalse);
          return http.Response(
            '',
            302,
            headers: {
              'location': 'ruyiaiapp://auth/callback?error=invalid_client'
                  '&error_description=client+is+not+registered',
            },
          );
        }),
      );
      addTearDown(auth.close);
      expect(
        await auth.isClientRegistered(
          clientId: 'dsh-remote-mobile',
          redirectUri: 'ruyiaiapp://auth/callback',
          scope: iamRelayScope,
        ),
        isFalse,
      );
    });

    test('invalid_scope still counts as registered', () async {
      final auth = IamAuth(
        client: MockClient((request) async {
          expect(request.url.queryParameters['scope'], 'openid profile email');
          return http.Response(
            '',
            302,
            headers: {
              'location': 'ruyiaiapp://auth/callback?error=invalid_scope'
                  '&error_description=unsupported+scopes%3A+resource_access',
            },
          );
        }),
      );
      addTearDown(auth.close);
      expect(
        await auth.isClientRegistered(
          clientId: 'dsh-remote-mobile',
          redirectUri: 'ruyiaiapp://auth/callback',
          scope: iamRelayScope,
        ),
        isTrue,
      );
    });
  });

  group('finishRelay', () {
    test('sends only code, verifier, redirect and nonce to the relay', () async {
      final auth = IamAuth(
        client: MockClient((request) async {
          expect(request.method, 'POST');
          expect(request.url.toString(), 'https://ai-relay.thchengtay.com/api/v1/auth/iam/oidc');
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          expect(body['code'], 'relay-code');
          expect(body['codeVerifier'], 'relay-verifier');
          expect(body['redirectUri'], 'dshgo://auth/callback');
          expect(body['nonce'], 'relay-nonce');
          expect(body.containsKey('client_secret'), isFalse);
          return _json({'token': 'relay-account-token', 'account': 'iam:abc'});
        }),
      );
      addTearDown(auth.close);
      final attempt = IamAttempt(
        state: 'state',
        verifier: 'relay-verifier',
        clientId: 'dsh-remote-mobile',
        redirectUri: 'dshgo://auth/callback',
        nonce: 'relay-nonce',
      );
      final result = await auth.finishRelay(Uri.parse('dshgo://auth/callback?code=relay-code&state=state'), attempt);
      expect(result.token, 'relay-account-token');
      expect(result.account, 'iam:abc');
    });
  });

  group('finish', () {
    test('exchanges the code, reads the active key and lists models', () async {
      final requests = <String>[];
      final auth = IamAuth(
        client: MockClient((request) async {
          requests.add('${request.method} ${request.url}');
          switch (request.url.path) {
            case '/iam/api/oidc/token':
              expect(request.bodyFields['grant_type'], 'authorization_code');
              expect(request.bodyFields['redirect_uri'], 'dshgo://auth/callback');
              return _json({'access_token': 'iam-token'});
            case '/iam/api/oidc/resource-token':
              expect(request.headers['Authorization'], 'Bearer iam-token');
              expect(jsonDecode(request.body)['audience'], 'xingqiao');
              return _json({'access_token': 'resource-token'});
            case '/aiserver/api/v1/auth/desktop/iam-exchange':
              expect(request.headers['Authorization'], 'Bearer resource-token');
              return _json({
                'code': 0,
                'data': {
                  'access_token': 'ai-token',
                  'user': {'id': 7, 'name': '张三', 'email': 'zhang@example.com'},
                },
              });
            case '/aiserver/api/v1/keys':
              expect(request.headers['Authorization'], 'Bearer ai-token');
              expect(request.url.queryParameters['status'], 'active');
              return _json({
                'code': 0,
                'data': {
                  'items': [
                    {'id': 1, 'status': 'active', 'user_id': 8, 'key': 'someone-else'},
                    {'id': 2, 'status': 'disabled', 'user_id': 7, 'key': 'disabled-key'},
                    {'id': 3, 'status': 'active', 'user_id': 7, 'key': 'my-key', 'name': '手机'},
                  ],
                },
              });
            case '/aiserver/v1/models':
              expect(request.headers['Authorization'], 'Bearer my-key');
              if (request.url.queryParameters['type'] == 'voice') {
                return _json({
                  'data': [
                    {'id': 'seed-tts-2.0', 'voice_type': 'tts', 'name': 'Seed TTS 2.0'},
                    {'id': 'volc-asr', 'voice_type': 'asr'},
                    {'id': 'seed-tts-2.0', 'voice_type': 'tts'},
                    {'id': 'not-a-voice'},
                  ],
                });
              }
              return _json({
                'data': [
                  {'id': 'deepseek-chat', 'name': 'DeepSeek Chat', 'context_length': 64000},
                  {'id': 'deepseek-chat'},
                  {
                    'id': 'vision-model',
                    'architecture': {
                      'input_modalities': ['text', 'image'],
                    },
                    'max_tokens': 4096,
                  },
                  {'id': ''},
                ],
              });
            default:
              fail('unexpected request: ${request.url}');
          }
        }),
      );
      addTearDown(auth.close);
      final attempt = newIamAttempt(clientId: 'dsh-remote-mobile', redirectUri: 'dshgo://auth/callback');
      final result = await auth.finish(Uri.parse('dshgo://auth/callback?code=code-1&state=${attempt.state}'), attempt);

      expect(result.account.id, '7');
      expect(result.account.label, '张三');
      expect(result.key.value, 'my-key');
      expect(result.key.name, '手机');
      expect(result.models.map((m) => m.id), ['deepseek-chat', 'vision-model']);
      expect(result.models.first.contextWindow, 64000);
      expect(result.models.last.maxTokens, 4096);
      expect(result.models.last.input, ['text', 'image']);
      expect(result.voiceModels.map((m) => '${m.id}:${m.kind}'), ['seed-tts-2.0:tts', 'volc-asr:asr']);
      expect(requests, hasLength(6));
    });

    test('falls back to the next resource scope on a 400', () async {
      var scopeCalls = 0;
      final auth = IamAuth(
        client: MockClient((request) async {
          switch (request.url.path) {
            case '/iam/api/oidc/token':
              return _json({'access_token': 'iam-token'});
            case '/iam/api/oidc/resource-token':
              scopeCalls++;
              if (scopeCalls == 1) {
                expect(jsonDecode(request.body)['scope'], 'xingqiao.desktop.connect');
                return http.Response('{"error":"invalid_scope"}', 400);
              }
              expect(jsonDecode(request.body)['scope'], 'xingqiao.mobile.connect');
              return _json({'access_token': 'resource-token'});
            case '/aiserver/api/v1/auth/desktop/iam-exchange':
              return _json({
                'code': 0,
                'data': {
                  'access_token': 'ai-token',
                  'user': {'id': 7},
                },
              });
            case '/aiserver/api/v1/keys':
              return _json({
                'code': 0,
                'data': {
                  'items': [
                    {'id': 3, 'status': 'active', 'user_id': 7, 'key': 'my-key'},
                  ],
                },
              });
            case '/aiserver/v1/models':
              if (request.url.queryParameters['type'] == 'voice') {
                return _json({'data': <Object>[]});
              }
              return _json({
                'data': [
                  {'id': 'deepseek-chat'},
                ],
              });
            default:
              fail('unexpected request: ${request.url}');
          }
        }),
      );
      addTearDown(auth.close);
      final attempt = newIamAttempt(clientId: 'dsh-remote-mobile', redirectUri: 'dshgo://auth/callback');
      await auth.finish(Uri.parse('dshgo://auth/callback?code=code-1&state=${attempt.state}'), attempt);
      expect(scopeCalls, 2);
    });

    test('an error callback is a cancellation, a wrong state is rejected', () async {
      final auth = IamAuth(client: MockClient((_) async => http.Response('{}', 500)));
      addTearDown(auth.close);
      final attempt = newIamAttempt(clientId: 'dsh-remote-mobile', redirectUri: 'dshgo://auth/callback');
      await expectLater(
        auth.finish(Uri.parse('dshgo://auth/callback?error=access_denied'), attempt),
        throwsA(isA<IamAuthException>().having((e) => e.error, 'error', IamAuthError.cancelled)),
      );
      await expectLater(
        auth.finish(Uri.parse('dshgo://auth/callback?code=x&state=other'), attempt),
        throwsA(isA<IamAuthException>().having((e) => e.error, 'error', IamAuthError.rejected)),
      );
    });

    test('an account with no active key of its own fails before models', () async {
      final auth = IamAuth(
        client: MockClient((request) async {
          switch (request.url.path) {
            case '/iam/api/oidc/token':
              return _json({'access_token': 'iam-token'});
            case '/iam/api/oidc/resource-token':
              return _json({'access_token': 'resource-token'});
            case '/aiserver/api/v1/auth/desktop/iam-exchange':
              return _json({
                'code': 0,
                'data': {
                  'access_token': 'ai-token',
                  'user': {'id': 7},
                },
              });
            case '/aiserver/api/v1/keys':
              return _json({
                'code': 0,
                'data': {
                  'items': [
                    {'id': 1, 'status': 'active', 'user_id': 8, 'key': 'someone-else'},
                  ],
                },
              });
            default:
              fail('unexpected request: ${request.url}');
          }
        }),
      );
      addTearDown(auth.close);
      final attempt = newIamAttempt(clientId: 'dsh-remote-mobile', redirectUri: 'dshgo://auth/callback');
      await expectLater(
        auth.finish(Uri.parse('dshgo://auth/callback?code=x&state=${attempt.state}'), attempt),
        throwsA(isA<IamAuthException>().having((e) => e.error, 'error', IamAuthError.noKey)),
      );
    });
  });
}

http.Response _json(Object body) =>
    http.Response(jsonEncode(body), 200, headers: const {'content-type': 'application/json; charset=utf-8'});
