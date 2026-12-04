// 直连实时语音的配置存储：与引擎配置完全隔离。
// 非敏感字段（enabled / endpoint / model / 语音服务地址）存 SharedPreferences；
// 凭据（appId / token）只进 AppSecureStorage。

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../secrets/secure_storage.dart';

/// 豆包（火山）语音服务根：TTS / ASR 走这里，而不是聊天接口的 baseUrl。
const directVoiceBaseDefault = 'https://ai.thchengtay.com/aiserver/v1/volc/api/v3';

/// 如意网关的实时语音入口：同一把推理 Key 鉴权，不填 appId 时走 Bearer。
/// （探测过 /aiserver/v1/realtime 存在并要 API Key；火山官方地址需要 AppId/AccessKey，
/// 账号体系里拿不到，所以默认走网关。）
const directRealtimeEndpointDefault = 'wss://ai.thchengtay.com/aiserver/v1/realtime';

/// 网关实时语音的模型名，与 mika 用的是同一个。
const directRealtimeModelDefault = '1.2.6.1';

/// 豆包（火山）官方端到端实时对话入口。协议与网关同一个 duplex realtime，
/// 但鉴权要求火山账号的 AppId / AccessKey（X-Api-* 头），不是如意账号的 Key。
const directRealtimeDoubaoEndpoint = 'wss://openspeech.bytedance.com/api/v3/duplex/realtime/dialogue';

class DirectRealtimeConfig {
  const DirectRealtimeConfig({
    this.enabled = false,
    this.endpoint = '',
    this.appId = '',
    this.token = '',
    this.model = '',
    this.voiceBase = '',
    this.ttsModel = '',
    this.ttsVoice = '',
    this.asrModel = '',
  });

  final bool enabled;
  final String endpoint;
  final String appId;
  final String token;
  final String model;

  /// 语音服务地址（豆包语音模型）；空时用 [directVoiceBaseDefault]。
  final String voiceBase;

  /// 语音模型：模型名从当前供应商的 `/models?type=voice` 取，合成走 [voiceBase]。
  final String ttsModel;
  final String ttsVoice;
  final String asrModel;

  /// TTS / ASR 实际使用的服务地址。
  String get voiceBaseUrl => voiceBase.trim().isEmpty ? directVoiceBaseDefault : voiceBase.trim();

  /// 配置完整、可发起 realtime 连接。
  bool get configured => enabled && endpoint.isNotEmpty && token.isNotEmpty;

  bool get ttsConfigured => ttsModel.isNotEmpty;

  DirectRealtimeConfig copyWith({
    bool? enabled,
    String? endpoint,
    String? appId,
    String? token,
    String? model,
    String? voiceBase,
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
        voiceBase: voiceBase ?? this.voiceBase,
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
  static const _voiceBaseKey = 'direct.realtime.voiceBase.v1';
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

  /// 第一次从磁盘读取完成（通话页等它，避免把「还没读完」当成未配置）。
  Future<void> ready() => _ready.future;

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
        voiceBase: prefs.getString(_voiceBaseKey) ?? '',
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
    await prefs.setString(_voiceBaseKey, next.voiceBase);
    await _secrets.write(key: _appIdSecret, value: next.appId);
    await _secrets.write(key: _tokenSecret, value: next.token);
    state = next;
  }
}

final directRealtimeSettingsProvider = NotifierProvider<DirectRealtimeSettingsNotifier, DirectRealtimeConfig>(DirectRealtimeSettingsNotifier.new);
