// 直连实时语音的配置存储：与引擎配置完全隔离。
// 非敏感字段（enabled / endpoint / model）存 SharedPreferences；
// 凭据（appId / token）只进 AppSecureStorage。

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../secrets/secure_storage.dart';

class DirectRealtimeConfig {
  const DirectRealtimeConfig({
    this.enabled = false,
    this.endpoint = '',
    this.appId = '',
    this.token = '',
    this.model = '',
    this.ttsModel = '',
    this.ttsVoice = '',
    this.asrModel = '',
  });

  final bool enabled;
  final String endpoint;
  final String appId;
  final String token;
  final String model;

  /// 语音模型：复用当前供应商的 baseUrl / apiKey，直调 OpenAI 兼容语音接口。
  final String ttsModel;
  final String ttsVoice;
  final String asrModel;

  /// 配置完整、可发起 realtime 连接。
  bool get configured => enabled && endpoint.isNotEmpty && token.isNotEmpty;

  bool get ttsConfigured => ttsModel.isNotEmpty;

  DirectRealtimeConfig copyWith({
    bool? enabled,
    String? endpoint,
    String? appId,
    String? token,
    String? model,
    String? ttsModel,
    String? ttsVoice,
    String? asrModel,
  }) =>
      DirectRealtimeConfig(
        enabled: enabled ?? this.enabled,
        endpoint: endpoint ?? this.endpoint,
        appId: appId ?? this.appId,
        token: token ?? this.token,
        model: model ?? this.model,
        ttsModel: ttsModel ?? this.ttsModel,
        ttsVoice: ttsVoice ?? this.ttsVoice,
        asrModel: asrModel ?? this.asrModel,
      );
}

class DirectRealtimeSettingsNotifier extends Notifier<DirectRealtimeConfig> {
  static const _enabledKey = 'direct.realtime.enabled.v1';
  static const _endpointKey = 'direct.realtime.endpoint.v1';
  static const _modelKey = 'direct.realtime.model.v1';
  static const _ttsModelKey = 'direct.realtime.ttsModel.v1';
  static const _ttsVoiceKey = 'direct.realtime.ttsVoice.v1';
  static const _asrModelKey = 'direct.realtime.asrModel.v1';
  static const _appIdSecret = 'direct.realtime.appId';
  static const _tokenSecret = 'direct.realtime.token';

  final AppSecureStorage _secrets = const AppSecureStorage();
  final Completer<void> _ready = Completer<void>();

  @override
  DirectRealtimeConfig build() {
    unawaited(_load());
    return const DirectRealtimeConfig();
  }

  Future<void> load() async => _load();

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      state = DirectRealtimeConfig(
        enabled: prefs.getBool(_enabledKey) ?? false,
        endpoint: prefs.getString(_endpointKey) ?? '',
        model: prefs.getString(_modelKey) ?? '',
        ttsModel: prefs.getString(_ttsModelKey) ?? '',
        ttsVoice: prefs.getString(_ttsVoiceKey) ?? '',
        asrModel: prefs.getString(_asrModelKey) ?? '',
        appId: await _secrets.read(key: _appIdSecret) ?? '',
        token: await _secrets.read(key: _tokenSecret) ?? '',
      );
    } on Object {
      // 配置损坏降级为空，不崩溃。
      state = const DirectRealtimeConfig();
    } finally {
      if (!_ready.isCompleted) _ready.complete();
    }
  }

  Future<void> update(DirectRealtimeConfig next) async {
    await _ready.future;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_enabledKey, next.enabled);
    await prefs.setString(_endpointKey, next.endpoint);
    await prefs.setString(_modelKey, next.model);
    await prefs.setString(_ttsModelKey, next.ttsModel);
    await prefs.setString(_ttsVoiceKey, next.ttsVoice);
    await prefs.setString(_asrModelKey, next.asrModel);
    await _secrets.write(key: _appIdSecret, value: next.appId);
    await _secrets.write(key: _tokenSecret, value: next.token);
    state = next;
  }
}

final directRealtimeSettingsProvider = NotifierProvider<DirectRealtimeSettingsNotifier, DirectRealtimeConfig>(DirectRealtimeSettingsNotifier.new);
