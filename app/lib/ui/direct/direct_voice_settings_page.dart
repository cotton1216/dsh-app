// 直连实时语音配置页：编辑接入点 / 凭据 / 模型，持久化走 [directRealtimeSettingsProvider]
// （凭据进安全存储）。未配置时通话自动回落，见 [DirectRealtimeConversation]。
//
// 语音模型名从当前激活供应商的 `/models?type=voice` 拉取；但 TTS / ASR 的
// baseUrl 不是聊天接口，而是豆包（火山）语音服务根（默认 [directVoiceBaseDefault]）。

import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../direct/direct_model_catalog.dart';
import '../../direct/direct_models.dart';
import '../../direct/direct_tts.dart';
import '../../direct/direct_voice_settings.dart';
import '../../direct/doubao_realtime.dart';
import '../../l10n/l10n.dart';
import '../../speech/speech_audio.dart';

class DirectVoiceSettingsPage extends ConsumerStatefulWidget {
  const DirectVoiceSettingsPage({super.key});

  @override
  ConsumerState<DirectVoiceSettingsPage> createState() => _DirectVoiceSettingsPageState();
}

class _DirectVoiceSettingsPageState extends ConsumerState<DirectVoiceSettingsPage> {
  final _endpointCtrl = TextEditingController();
  final _appIdCtrl = TextEditingController();
  final _tokenCtrl = TextEditingController();
  final _modelCtrl = TextEditingController();
  final _voiceBaseCtrl = TextEditingController();
  final _ttsModelCtrl = TextEditingController();
  final _ttsVoiceCtrl = TextEditingController();
  final _asrModelCtrl = TextEditingController();
  final _audio = SpeechAudio();
  bool _enabled = false;
  bool _autoRead = true;
  bool _saving = false;
  bool _fetching = false;
  bool _previewing = false;
  bool _testingRealtime = false;
  StreamSubscription<Uint8List>? _realtimeSub;

  static const _previewId = 'direct-tts-preview';
  static const _realtimeId = 'direct-realtime-probe';

  @override
  void initState() {
    super.initState();
    final s = ref.read(directRealtimeSettingsProvider);
    // 接入点与模型给一个默认值：网关地址用如意 Key 就能连，豆包官方地址要 AppId/AccessKey。
    _endpointCtrl.text = s.endpoint.trim().isEmpty ? directRealtimeEndpointDefault : s.endpoint;
    _appIdCtrl.text = s.appId;
    _tokenCtrl.text = s.token;
    _modelCtrl.text = s.model.trim().isEmpty ? directRealtimeModelDefault : s.model;
    _voiceBaseCtrl.text = s.voiceBaseUrl;
    _ttsModelCtrl.text = s.ttsModel;
    _ttsVoiceCtrl.text = s.ttsVoice.isEmpty ? directTtsVoiceDefault : s.ttsVoice;
    _asrModelCtrl.text = s.asrModel;
    _enabled = s.enabled;
    _autoRead = s.autoRead;
  }

  @override
  void dispose() {
    unawaited(_realtimeSub?.cancel());
    unawaited(_audio.stop());
    _endpointCtrl.dispose();
    _appIdCtrl.dispose();
    _tokenCtrl.dispose();
    _modelCtrl.dispose();
    _voiceBaseCtrl.dispose();
    _ttsModelCtrl.dispose();
    _ttsVoiceCtrl.dispose();
    _asrModelCtrl.dispose();
    super.dispose();
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _save() async {
    final l10n = context.l10n;
    setState(() => _saving = true);
    try {
      await ref.read(directRealtimeSettingsProvider.notifier).update(DirectRealtimeConfig(
            enabled: _enabled,
            autoRead: _autoRead,
            endpoint: _endpointCtrl.text.trim(),
            appId: _appIdCtrl.text.trim(),
            token: _tokenCtrl.text.trim(),
            model: _modelCtrl.text.trim(),
            voiceBase: _voiceBaseCtrl.text.trim(),
            ttsModel: _ttsModelCtrl.text.trim(),
            ttsVoice: _ttsVoiceCtrl.text.trim(),
            asrModel: _asrModelCtrl.text.trim(),
          ));
      _toast(l10n.directVoiceSaved);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  /// 用当前供应商的 `/models?type=voice` 拉 TTS / ASR 模型，填入尚未填写的字段。
  Future<void> _fetchVoiceModels() async {
    final l10n = context.l10n;
    final provider = ref.read(directActiveProviderProvider);
    if (provider == null || provider.apiKey.isEmpty) {
      _toast(l10n.directVoiceNeedProvider);
      return;
    }
    setState(() => _fetching = true);
    try {
      final models = await ref
          .read(directModelCatalogProvider)
          .fetchVoiceModels(baseUrl: provider.baseUrl, apiKey: provider.apiKey);
      DirectVoiceModel? tts;
      DirectVoiceModel? asr;
      for (final m in models) {
        if (m.kind == 'tts' && tts == null) tts = m;
        if (m.kind == 'asr' && asr == null) asr = m;
      }
      if (tts == null && asr == null) {
        _toast(l10n.directFetchEmpty);
        return;
      }
      setState(() {
        if (tts != null && _ttsModelCtrl.text.trim().isEmpty) _ttsModelCtrl.text = tts.id;
        if (asr != null && _asrModelCtrl.text.trim().isEmpty) _asrModelCtrl.text = asr.id;
      });
    } on Object {
      _toast(l10n.directFetchFailed);
    } finally {
      if (mounted) setState(() => _fetching = false);
    }
  }

  /// 试听：直调豆包语音服务的 `/audio/speech` 拿 PCM，交给原生音频通道播放。
  Future<void> _previewTts() async {
    final l10n = context.l10n;
    final provider = ref.read(directActiveProviderProvider);
    final model = _ttsModelCtrl.text.trim();
    if (provider == null || provider.apiKey.isEmpty) {
      _toast(l10n.directVoiceNeedProvider);
      return;
    }
    if (model.isEmpty) {
      _toast(l10n.directTtsFailed);
      return;
    }
    setState(() => _previewing = true);
    try {
      final Uint8List bytes = await ref.read(directTtsClientProvider).synthesize(
            baseUrl: _voiceBaseCtrl.text.trim().isEmpty ? directVoiceBaseDefault : _voiceBaseCtrl.text.trim(),
            apiKey: provider.apiKey,
            model: model,
            voice: _ttsVoiceCtrl.text.trim(),
            text: l10n.directTtsPreviewText,
          );
      if (bytes.isEmpty) throw StateError('empty audio');
      final ok = await _audio.open(_previewId, rate: 24000);
      if (!ok) throw StateError('audio unavailable');
      await _audio.write(_previewId, bytes);
      await _audio.end(_previewId);
    } on DirectTtsException catch (e) {
      // 把服务端的原因带出来（发音人与模型不匹配、资源不对等）。
      final detail = e.detail;
      _toast(detail.isEmpty ? l10n.directTtsFailed : '${l10n.directTtsFailed}：${detail.length > 100 ? '${detail.substring(0, 100)}…' : detail}');
    } on Object {
      _toast(l10n.directTtsFailed);
    } finally {
      if (mounted) setState(() => _previewing = false);
    }
  }

  /// 用当前填写的接入点 / 凭据连一次豆包实时语音，让它说一句问候来验证链路。
  Future<void> _testRealtime() async {
    final l10n = context.l10n;
    final endpoint = _endpointCtrl.text.trim();
    final token = _tokenCtrl.text.trim();
    if (endpoint.isEmpty || token.isEmpty) {
      _toast(l10n.directRealtimeNeedConfig);
      return;
    }
    setState(() => _testingRealtime = true);
    final transport = DoubaoRealtimeTransport();
    final gotAudio = Completer<void>();
    try {
      await _audio.stop();
      _realtimeSub = transport.incomingAudio.listen((bytes) {
        if (!gotAudio.isCompleted) gotAudio.complete();
        unawaited(_audio.write(_realtimeId, bytes));
      });
      await transport.connect(
        endpoint: endpoint,
        appId: _appIdCtrl.text.trim(),
        token: token,
        model: _modelCtrl.text.trim(),
      );
      if (!await _audio.open(_realtimeId, rate: 24000)) throw StateError('audio unavailable');
      transport.sendText(l10n.directRealtimeProbeText);
      await gotAudio.future.timeout(const Duration(seconds: 15));
      _toast(l10n.directRealtimeTestOk);
      await Future<void>.delayed(const Duration(seconds: 3));
    } on Object {
      _toast(l10n.directRealtimeTestFailed);
    } finally {
      await _realtimeSub?.cancel();
      _realtimeSub = null;
      await _audio.stop();
      await transport.close();
      if (mounted) setState(() => _testingRealtime = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final settings = ref.watch(directRealtimeSettingsProvider);
    final provider = ref.watch(directActiveProviderProvider);

    return Scaffold(
      appBar: AppBar(title: Text(l10n.directVoiceRealtime), leading: const BackButton()),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: (settings.configured ? Colors.green : Colors.orange).withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              settings.configured
                  ? l10n.directVoiceConfigured
                  : settings.ttsConfigured
                  ? l10n.directVoiceModelReady
                  : l10n.directVoiceNotConfigured,
              style: TextStyle(color: settings.configured ? Colors.green.shade700 : Colors.orange.shade800),
            ),
          ),
          const SizedBox(height: 8),
          Text(l10n.directVoiceFallback, style: Theme.of(context).textTheme.bodySmall),
          if (!settings.configured) ...[
            const SizedBox(height: 6),
            Text(l10n.directRealtimeNeedsVolc, style: Theme.of(context).textTheme.bodySmall),
          ],
          const SizedBox(height: 16),
          SwitchListTile(
            title: Text(l10n.directVoiceEnable),
            value: _enabled,
            onChanged: (v) => setState(() => _enabled = v),
            contentPadding: EdgeInsets.zero,
          ),
          SwitchListTile(
            title: Text(l10n.directAutoRead),
            subtitle: Text(l10n.directAutoReadHint),
            value: _autoRead,
            onChanged: (v) => setState(() => _autoRead = v),
            contentPadding: EdgeInsets.zero,
          ),
          TextField(
            controller: _endpointCtrl,
            decoration: InputDecoration(labelText: l10n.directVoiceEndpoint, hintText: 'wss://ai.thchengtay.com/aiserver/v1/realtime', border: const OutlineInputBorder()),
          ),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: Wrap(
              spacing: 8,
              children: [
                ActionChip(
                  avatar: const Icon(Icons.public, size: 16),
                  label: Text(l10n.directVoiceUseDoubaoEndpoint),
                  onPressed: () => setState(() => _endpointCtrl.text = directRealtimeDoubaoEndpoint),
                ),
                if (settings.endpoint.trim() == directRealtimeDoubaoEndpoint)
                  ActionChip(
                    avatar: const Icon(Icons.hub_outlined, size: 16),
                    label: Text(l10n.directVoiceUseGatewayEndpoint),
                    onPressed: () => setState(() => _endpointCtrl.text = directRealtimeEndpointDefault),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(child: TextField(controller: _appIdCtrl, decoration: InputDecoration(labelText: l10n.directVoiceAppId, border: const OutlineInputBorder()))),
              const SizedBox(width: 8),
              Expanded(child: TextField(controller: _modelCtrl, decoration: InputDecoration(labelText: l10n.directVoiceModel, border: const OutlineInputBorder()))),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _tokenCtrl,
            obscureText: true,
            decoration: InputDecoration(labelText: l10n.directVoiceToken, border: const OutlineInputBorder()),
          ),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton.icon(
              onPressed: _testingRealtime ? null : _testRealtime,
              icon: _testingRealtime
                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.graphic_eq, size: 18),
              label: Text(l10n.directRealtimeTest),
            ),
          ),
          const Divider(height: 32),
          Text(l10n.directVoiceModelsSection, style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 4),
          Text(
            provider == null ? l10n.directVoiceNeedProvider : '${provider.displayName} · ${provider.baseUrl}',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _voiceBaseCtrl,
            decoration: InputDecoration(
              labelText: l10n.directVoiceBase,
              hintText: directVoiceBaseDefault,
              border: const OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _ttsModelCtrl,
                  decoration: InputDecoration(labelText: l10n.directTtsModel, hintText: 'seed-tts-2.0', border: const OutlineInputBorder()),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  controller: _ttsVoiceCtrl,
                  decoration: InputDecoration(labelText: l10n.directTtsVoice, hintText: directTtsVoiceDefault, border: const OutlineInputBorder()),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _asrModelCtrl,
            decoration: InputDecoration(labelText: l10n.directAsrModel, hintText: 'seed-asr-realtime-2.0', border: const OutlineInputBorder()),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              TextButton.icon(
                onPressed: _fetching ? null : _fetchVoiceModels,
                icon: _fetching
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.cloud_download_outlined, size: 18),
                label: Text(l10n.directFetchVoiceModels),
              ),
              const SizedBox(width: 8),
              TextButton.icon(
                onPressed: _previewing ? null : _previewTts,
                icon: _previewing
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.play_arrow, size: 18),
                label: Text(l10n.directTtsPreview),
              ),
            ],
          ),
          const SizedBox(height: 20),
          FilledButton.icon(
            onPressed: _saving ? null : _save,
            icon: _saving ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.save),
            label: Text(l10n.directVoiceSave),
          ),
        ],
      ),
    );
  }
}
