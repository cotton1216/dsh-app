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

/// 豆包 TTS（单向）官方根：和实时语音同一套火山凭据，实测可直接合成。
/// 如意网关的 `/volc/api/v3/tts/unidirectional` 在真机上 30 秒不返回，故默认直连。
const directTtsVolcBase = 'https://openspeech.bytedance.com/api/v3';

/// 火山协议的 App Key（协议标识，不是密钥）。
const directTtsVolcAppKey = 'PlgvMymc7f3tQnJ6';

/// 豆包语音控制台的 AppId（公开标识，不是密钥）。
const directRealtimeDoubaoAppId = '2284702408';

/// 构建期内测注入的火山 AccessKey：`flutter build --dart-define=DIRECT_VOLC_ACCESS_KEY=…`。
/// 源码与仓库都不落密钥，正式发版不传即可退回「由用户自己填」。
const _volcAccessKeyFromBuild = String.fromEnvironment('DIRECT_VOLC_ACCESS_KEY');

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
    this.autoRead = true,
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

  /// 回复生成完自动朗读（不用再点气泡下的按钮）。
  final bool autoRead;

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
    bool? autoRead,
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
        autoRead: autoRead ?? this.autoRead,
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
  static const _autoReadKey = 'direct.realtime.autoRead.v1';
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
      final endpoint = (prefs.getString(_endpointKey) ?? '').trim();
      final appId = (await _secrets.read(key: _appIdSecret) ?? '').trim();
      final token = (await _secrets.read(key: _tokenSecret) ?? '').trim();
      // 旧配置里的网关地址与「如意 Key + 空 appId」自动迁到豆包官方入口。
      final useDoubao =
          endpoint.isEmpty || endpoint == directRealtimeDoubaoEndpoint || endpoint == directRealtimeEndpointDefault;
      final fillFromBuild = useDoubao && appId.isEmpty;
      state = DirectRealtimeConfig(
        enabled: prefs.getBool(_enabledKey) ?? true,
        // 没配过就走豆包官方入口（网关那条用如意 Key 走不通）。
        endpoint: useDoubao ? directRealtimeDoubaoEndpoint : endpoint,
        model: (prefs.getString(_modelKey) ?? '').trim().isEmpty ? directRealtimeModelDefault : prefs.getString(_modelKey) ?? '',
        ttsModel: prefs.getString(_ttsModelKey) ?? '',
        ttsVoice: prefs.getString(_ttsVoiceKey) ?? '',
        asrModel: prefs.getString(_asrModelKey) ?? '',
        voiceBase: prefs.getString(_voiceBaseKey) ?? '',
        autoRead: prefs.getBool(_autoReadKey) ?? true,
        // 豆包官方入口的空位用构建期注入的火山凭据补齐，用户手填覆盖。
        appId: fillFromBuild ? directRealtimeDoubaoAppId : appId,
        token: fillFromBuild && _volcAccessKeyFromBuild.isNotEmpty ? _volcAccessKeyFromBuild : token,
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
    await prefs.setBool(_autoReadKey, next.autoRead);
    await _secrets.write(key: _appIdSecret, value: next.appId);
    await _secrets.write(key: _tokenSecret, value: next.token);
    state = next;
  }
}

final directRealtimeSettingsProvider = NotifierProvider<DirectRealtimeSettingsNotifier, DirectRealtimeConfig>(DirectRealtimeSettingsNotifier.new);
